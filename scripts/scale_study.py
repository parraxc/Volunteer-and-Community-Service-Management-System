#!/usr/bin/env python3
"""Scale study for volunteer_db (Principle 9). Run it on the LARGE data set.

    ./build.sh --rebuild && python3 scripts/generate_data.py --size large
    python3 scripts/scale_study.py                      # everything
    python3 scripts/scale_study.py --skip-view          # skip the slow audit-view measurement
    python3 scripts/scale_study.py --skip-concurrency   # indexes and pagination only

What it measures, each as a before/after with the SQL and the output saved to logs/scale_study_<time>.txt:
  S1  range filter       VolunteerShift rows checked in during one week: no index vs an index on CheckInTime
  S2  covering index     the same week, returning columns: index on CheckInTime (row lookups) vs a covering
                         index on (CheckInTime, CheckOutTime) (answered from the index alone)
  S3  keyset pagination  last page of VolunteerShiftHistory: OFFSET vs a keyset cursor (and the first page)
  S4  audit view         v_AuditTrail first page and a deep page as the manager (an observation, not a fix)
  C1  capacity race      8 sessions fight over a shift with 100 seats: exactly 100 may be held, none more
  C2  throughput         1 session vs 8 sessions scheduling on separate shifts

The indexes are created for the experiment and dropped again. Keep the ones that help by adding them to the v2
migration (Principle 8). Timings are server-side (NOW(6) before and after), data is in memory, so absolute
numbers are small; the ratios and the plans are the evidence.

Logins: BUILD_CNF or ~/.volunteer_build.cnf (admin), TEST_CNF_MGR or ~/.volunteer_test_mgr.cnf (mgr_test).
"""
from __future__ import annotations

import argparse
import collections
import datetime as dt
import os
import re
import statistics
import subprocess
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import generate_data as gd  # noqa: E402  (reuse the mysql helpers and discovery)

OUT = []


def say(text=""):
    print(text, flush=True)
    OUT.append(text)


# ------------------------------------------------------------------ measuring
def time_query(cnf: str, sql: str, runs: int, timeout: int = 600):
    """Run `sql` runs+1 times in ONE session (the first is a warm-up) and return server-side milliseconds."""
    body = []
    for _ in range(runs + 1):
        body.append(f"SET @t0 = NOW(6);\n{sql.rstrip().rstrip(';')};\n"
                    "SELECT CONCAT('TIME ', TIMESTAMPDIFF(MICROSECOND, @t0, NOW(6)));")
    try:
        p = subprocess.run(gd.mysql_cmd(cnf), input="\n".join(body) + "\n", text=True, capture_output=True,
                           timeout=timeout)
    except subprocess.TimeoutExpired:
        return None, f"timed out after {timeout}s"
    if p.returncode != 0:
        return None, p.stderr.strip()[:300]
    ms = [int(m.group(1)) / 1000 for m in re.finditer(r"^TIME (\d+)$", p.stdout, re.M)]
    return ms[1:], None


def explain(cnf: str, sql: str) -> str:
    """EXPLAIN as this server prints it: a text tree (MySQL 8+); older servers give a table, parsed by name."""
    cmd = [c for c in gd.mysql_cmd(cnf) if c != "--skip-column-names"]
    p = subprocess.run(cmd, input="EXPLAIN " + sql.rstrip().rstrip(";") + ";\n", text=True, capture_output=True)
    if p.returncode != 0:
        return "explain failed: " + p.stderr.strip()[:200]
    out = p.stdout.strip()
    if "->" in out:                                     # tree format: batch mode escapes newlines as \n
        text = out.replace("\\n", "\n")
        lines = [ln.rstrip() for ln in text.splitlines() if ln.strip() and ln.strip() != "EXPLAIN"]
        return "\n".join(ln[:230] for ln in lines)
    rows = [line.split("\t") for line in out.splitlines() if line.strip()]
    if len(rows) < 2:
        return "explain returned nothing: " + out[:200]
    head = [h.lower() for h in rows[0]]
    res = []
    for r in rows[1:]:
        d = dict(zip(head, r))
        res.append(f"table={d.get('table')}  type={d.get('type')}  key={d.get('key')}  "
                   f"rows~{d.get('rows')}  Extra={d.get('extra')}")
    return "\n".join(res)


def summarize(label, ms):
    if not ms:
        return f"  {label:<34} no result"
    return f"  {label:<34} median {statistics.median(ms):9.2f} ms   min {min(ms):9.2f} ms   ({len(ms)} runs)"


def compare(cnf, title, sql, variants, runs):
    """variants: [(label, setup_sql_list)]; each setup is applied (as admin) before measuring."""
    say(f"\n{title}")
    say("SQL: " + " ".join(sql.split()))
    medians = []
    for label, setup in variants:
        for stmt in setup:
            p = gd.run_sql(ROOT_CNF, stmt)
            if p.returncode != 0:
                raise SystemExit(f"setup failed: {stmt}\n{p.stderr[:300]}")
        gd.run_sql(ROOT_CNF, "ANALYZE TABLE VolunteerShift")
        ms, err = time_query(cnf, sql, runs)
        say(summarize(label, ms) if ms else f"  {label}: {err}")
        say("    plan: " + explain(cnf, sql).replace("\n", "\n          "))
        medians.append(statistics.median(ms) if ms else None)
    if medians[0] and medians[-1]:
        say(f"  -> first vs last variant: {medians[0] / medians[-1]:.1f}x")
    return medians


# ------------------------------------------------------------------ studies
def study_indexes(runs):
    week = ("2026-06-01", "2026-06-08")
    where = f"WHERE CheckInTime >= '{week[0]}' AND CheckInTime < '{week[1]}'"
    n = gd.scalar_rows(ROOT_CNF, f"SELECT COUNT(*) FROM VolunteerShift {where}")[0][0]
    total = gd.scalar_rows(ROOT_CNF, "SELECT COUNT(*) FROM VolunteerShift")[0][0]
    say(f"VolunteerShift has {int(total):,} rows; the week {week[0]} to {week[1]} matches {int(n):,} of them.")
    drop = ["DROP INDEX zz_ix_checkin ON VolunteerShift", "DROP INDEX zz_ix_checkin_out ON VolunteerShift"]
    for stmt in drop:                                   # leftovers from an interrupted run
        gd.run_sql(ROOT_CNF, stmt)
    try:
        compare(ROOT_CNF, "S1  range filter (count)", f"SELECT COUNT(*) FROM VolunteerShift {where}", [
            ("no index on CheckInTime", []),
            ("index (CheckInTime)", ["CREATE INDEX zz_ix_checkin ON VolunteerShift (CheckInTime)"]),
        ], runs)
        gd.run_sql(ROOT_CNF, drop[0])
        compare(ROOT_CNF, "S2  covering index (rows returned)",
                f"SELECT VolunteerID, ShiftID, CheckInTime, CheckOutTime FROM VolunteerShift {where}", [
                    ("no index", []),
                    ("index (CheckInTime): row lookups", ["CREATE INDEX zz_ix_checkin ON VolunteerShift (CheckInTime)"]),
                    ("covering (CheckInTime, CheckOutTime)",
                     ["DROP INDEX zz_ix_checkin ON VolunteerShift",
                      "CREATE INDEX zz_ix_checkin_out ON VolunteerShift (CheckInTime, CheckOutTime)"]),
                ], runs)
    finally:
        for stmt in drop:
            gd.run_sql(ROOT_CNF, stmt)
        gd.run_sql(ROOT_CNF, "ANALYZE TABLE VolunteerShift")
    say("  (indexes dropped again; add the useful ones to the v2 migration)")


def study_keyset(runs):
    table = "VolunteerShiftHistory"
    n = int(gd.scalar_rows(ROOT_CNF, f"SELECT COUNT(*) FROM {table}")[0][0])
    off = max(0, n - 50)
    cols = "AuditVersionId, AuditValidFrom, AuditOperation, AuditHumanActor"
    cursor = gd.scalar_rows(ROOT_CNF, f"SELECT AuditVersionId FROM {table} ORDER BY AuditVersionId DESC "
                                      f"LIMIT 1 OFFSET {max(0, off - 1)}")[0][0]
    say(f"\nS3  keyset pagination on {table} ({n:,} rows): the last page of 50")
    offset_sql = f"SELECT {cols} FROM {table} ORDER BY AuditVersionId DESC LIMIT 50 OFFSET {off}"
    keyset_sql = f"SELECT {cols} FROM {table} WHERE AuditVersionId < {cursor} ORDER BY AuditVersionId DESC LIMIT 50"
    first_sql = f"SELECT {cols} FROM {table} ORDER BY AuditVersionId DESC LIMIT 50"
    a, b = gd.run_sql(ROOT_CNF, offset_sql), gd.run_sql(ROOT_CNF, keyset_sql)
    say(f"  both return the same rows: {'yes' if a.stdout == b.stdout and a.stdout else 'NO'}"
        f" ({len(a.stdout.splitlines())} rows)")
    meds = {}
    for label, sql in (("first page", first_sql), ("last page, OFFSET", offset_sql), ("last page, keyset", keyset_sql)):
        ms, err = time_query(ROOT_CNF, sql, runs)
        say(summarize(label, ms) if ms else f"  {label}: {err}")
        say("    plan: " + explain(ROOT_CNF, sql).replace("\n", "\n          "))
        meds[label] = statistics.median(ms) if ms else None
    if meds["last page, OFFSET"] and meds["last page, keyset"]:
        say(f"  -> OFFSET vs keyset on the last page: {meds['last page, OFFSET'] / meds['last page, keyset']:.1f}x")


def study_view():
    say("\nS4  the audit view as the manager (observation; v_AuditTrail unions 62 per-column selects)")
    base = "SELECT EntityName, RecordKey, VersionId, ChangedAt, Operation, AttributeName, OldValue, NewValue FROM v_AuditTrail"
    total = gd.scalar_rows(ROOT_CNF, "SELECT COUNT(*) FROM v_AuditTrail")[0][0]
    say(f"  v_AuditTrail has {int(total):,} rows")
    for label, sql in (("first page of 50", f"{base} ORDER BY ChangedAt DESC, VersionId DESC LIMIT 50"),
                       ("page 400 (OFFSET 19950)", f"{base} ORDER BY ChangedAt DESC, VersionId DESC LIMIT 50 OFFSET 19950")):
        ms, err = time_query(MGR_CNF, sql, 2, timeout=300)
        say(summarize(label, ms) if ms else f"  {label}: {err}")


# ------------------------------------------------------------------ concurrency
def parse_states(stderr: str):
    c = collections.Counter()
    for line in stderr.splitlines():
        m = re.match(r"ERROR (\d+) \((\w+)\)", line)
        if m:
            c[f"{m.group(2)}/{m.group(1)}"] += 1
    return c


def session(script: str, result: list, idx: int):
    p = subprocess.run(gd.mysql_cmd(MGR_CNF, force=True), input=script, text=True, capture_output=True)
    m = re.search(r"^TIME (\d+)$", p.stdout, re.M)
    result[idx] = (int(m.group(1)) / 1000 if m else None, parse_states(p.stderr), p.stderr)


def run_parallel(scripts):
    results = [None] * len(scripts)
    threads = [threading.Thread(target=session, args=(s, results, i)) for i, s in enumerate(scripts)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    return results


def study_concurrency():
    disc = gd.discover(ROOT_CNF)
    eligible = [int(r[0]) for r in gd.scalar_rows(
        ROOT_CNF, "SELECT VolunteerID FROM Volunteer WHERE BackgroundCheck = 1 ORDER BY VolunteerID")]
    per_session = min(50, len(eligible) // 8)
    if per_session < 5:
        say("\nC1/C2 skipped: not enough eligible volunteers")
        return
    capacity = per_session * 2                             # half of the attempts can win
    event_id = disc.max_event + 1
    base_shift = disc.max_shift + 1
    role = disc.shift_roles[0]
    # Dates nobody used before: a repeat run moves forward (volunteers booked by an earlier run would clash).
    prev = int(gd.scalar_rows(ROOT_CNF, "SELECT COUNT(*) FROM Event WHERE EventName LIKE 'ZZ Concurrency Test %'")[0][0])
    first_day = dt.date(2026, 12, 20) + dt.timedelta(days=prev)
    shifts = [(base_shift + i, first_day + dt.timedelta(days=i)) for i in range(10)]  # 0 race, 1-8 parallel, 9 single
    stmts = []
    for i, (sid, day) in enumerate(shifts):                 # a shift must start and end on its event's date
        cap = capacity if i == 0 else 2000
        stmts.append(f"INSERT INTO Event (EventID, EventName, EventDate, CoordinatorID) VALUES "
                     f"({event_id + i}, 'ZZ Concurrency Test {i}', '{day}', {disc.coordinators[0]})")
        stmts.append(f"INSERT INTO Shift (ShiftID, EventID, ShiftRole, Capacity, StartDateTime, EndDateTime) VALUES "
                     f"({sid}, {event_id + i}, {gd.q(role)}, {cap}, '{day} 21:00:00', '{day} 23:00:00')")
    for s in stmts:
        p = gd.run_sql(ROOT_CNF, s)
        if p.returncode != 0:
            raise SystemExit(f"could not create the test event/shifts: {p.stderr[:300]}")
    say(f"\nC1  capacity race: 8 sessions x {per_session} volunteers each (distinct), one shift with {capacity} seats")
    start = gd.scalar_rows(ROOT_CNF, "SELECT DATE_FORMAT(DATE_ADD(NOW(6), INTERVAL 4 SECOND), '%Y-%m-%d %H:%i:%s.%f')")[0][0]
    gate = f"SELECT SLEEP(GREATEST(0, TIMESTAMPDIFF(MICROSECOND, NOW(6), '{start}') / 1000000));\n"
    race = shifts[0][0]
    scripts = []
    for t in range(8):
        vols = eligible[t * per_session:(t + 1) * per_session]
        calls = "\n".join(f"CALL SaveAssignment({v},{race},'Scheduled',NULL,NULL);" for v in vols)
        scripts.append(gate + "SET @t0 = NOW(6);\n" + calls + "\nSELECT CONCAT('TIME ', TIMESTAMPDIFF(MICROSECOND,@t0,NOW(6)));\n")
    res = run_parallel(scripts)
    states = collections.Counter()
    for r in res:
        states.update(r[1])
    held = int(gd.scalar_rows(
        ROOT_CNF, f"SELECT COUNT(*) FROM VolunteerShift vs JOIN AssignmentStatus a ON a.StatusName = vs.StatusName "
                  f"WHERE vs.ShiftID = {race} AND a.HoldSeat = 1")[0][0])
    say(f"  attempts {8 * per_session}, seats held afterwards {held} (capacity {capacity}) -> "
        f"{'OK, never over capacity' if held <= capacity else 'OVER CAPACITY'}"
        f"{'' if held == capacity else '  (note: fewer than capacity were held)'}")
    say("  rejected by class: " + (", ".join(f"{k} x{v}" for k, v in sorted(states.items())) or "none"))
    retryable = sum(v for k, v in states.items() if k.startswith("40001") or "/1213" in k or "/1205" in k)
    say(f"  deadlock / lock-wait / retry errors seen: {retryable}")

    n_calls = min(300, len(eligible) // 9)                 # 9 disjoint volunteer groups: 1 for the single run, 8 for the parallel run
    say(f"\nC2  throughput: {n_calls} SaveAssignment calls per session, separate shifts, separate volunteers")
    say("  (each call locks the volunteer row and the shift row, so sessions must not share volunteers)")

    def script_for(group, shift_id):
        vols = eligible[group * n_calls:(group + 1) * n_calls]
        calls = "\n".join(f"CALL SaveAssignment({v},{shift_id},'Scheduled',NULL,NULL);" for v in vols)
        return "SET @t0 = NOW(6);\n" + calls + "\nSELECT CONCAT('TIME ', TIMESTAMPDIFF(MICROSECOND,@t0,NOW(6)));\n"

    single = run_parallel([script_for(0, shifts[9][0])])[0]
    start = gd.scalar_rows(ROOT_CNF, "SELECT DATE_FORMAT(DATE_ADD(NOW(6), INTERVAL 4 SECOND), '%Y-%m-%d %H:%i:%s.%f')")[0][0]
    gate = f"SELECT SLEEP(GREATEST(0, TIMESTAMPDIFF(MICROSECOND, NOW(6), '{start}') / 1000000));\n"
    multi = run_parallel([gate + script_for(i, shifts[i][0]) for i in range(1, 9)])
    errs = collections.Counter(single[1])
    for m in multi:
        errs.update(m[1])
    if errs:
        say("  INVALID: calls failed, so the timings do not measure saved assignments: "
            + ", ".join(f"{k} x{v}" for k, v in sorted(errs.items())))
    elif single[0] and all(m[0] for m in multi):
        s_rate = n_calls / (single[0] / 1000)
        wall = max(m[0] for m in multi) / 1000
        m_rate = 8 * n_calls / wall
        say(f"  1 session : {n_calls} calls in {single[0] / 1000:.2f}s = {s_rate:,.0f} calls/s")
        say(f"  8 sessions: {8 * n_calls} calls in {wall:.2f}s = {m_rate:,.0f} calls/s  ({m_rate / s_rate:.1f}x one session)")
        say("  errors: none")
    else:
        say("  a session did not report a time; stderr of the first: " + (multi[0][2][:200] if multi[0] else ""))
    say("  (the test events 'ZZ Concurrency Test n' and their assignments stay in the database, and in the audit history)")


# ------------------------------------------------------------------ main
def main():
    global ROOT_CNF, MGR_CNF
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--runs", type=int, default=7)
    ap.add_argument("--skip-view", action="store_true")
    ap.add_argument("--skip-concurrency", action="store_true")
    ap.add_argument("--allow-small", action="store_true", help="run even if the large data set is not loaded")
    ap.add_argument("--root-cnf", default=os.environ.get("BUILD_CNF", os.path.expanduser("~/.volunteer_build.cnf")))
    ap.add_argument("--mgr-cnf", default=os.environ.get("TEST_CNF_MGR", os.path.expanduser("~/.volunteer_test_mgr.cnf")))
    args = ap.parse_args()
    ROOT_CNF, MGR_CNF = args.root_cnf, args.mgr_cnf
    for path in (ROOT_CNF, MGR_CNF):
        if not os.path.isfile(path):
            raise SystemExit(f"missing login file: {path}")

    n = int(gd.scalar_rows(ROOT_CNF, "SELECT COUNT(*) FROM VolunteerShift")[0][0])
    if n < 40000 and not args.allow_small:
        raise SystemExit(f"VolunteerShift has only {n:,} rows. Load the large data set first "
                         "(python3 scripts/generate_data.py --size large) or pass --allow-small.")
    server = gd.scalar_rows(ROOT_CNF, "SELECT VERSION()")[0][0]
    say(f"scale study {time.strftime('%Y-%m-%d %H:%M:%S')}  MySQL {server}")
    commit = subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    say(f"commit {commit or 'unknown'}")
    rows = gd.scalar_rows(ROOT_CNF, " UNION ALL ".join(
        f"SELECT '{t}', COUNT(*) FROM {t}" for t in ["Volunteer", "Event", "Shift", "VolunteerShift", "VolunteerHours",
                                                    "VolunteerShiftHistory", "VolunteerHoursHistory"]))
    say("rows: " + ", ".join(f"{a} {int(b):,}" for a, b in rows))

    study_indexes(args.runs)
    study_keyset(args.runs)
    if not args.skip_view:
        study_view()
    if not args.skip_concurrency:
        study_concurrency()

    os.makedirs("logs", exist_ok=True)
    path = f"logs/scale_study_{time.strftime('%Y%m%d_%H%M%S')}.txt"
    with open(path, "w") as fh:
        fh.write("\n".join(OUT) + "\n")
    say(f"\nsaved {path}")


ROOT_CNF = MGR_CNF = ""

if __name__ == "__main__":
    main()