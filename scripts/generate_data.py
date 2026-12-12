#!/usr/bin/env python3
"""Deterministic data generator for volunteer_db (Principle 9: prove it at scale).

    python3 scripts/generate_data.py --size small      # ~1,200 assignments, a few seconds
    python3 scripts/generate_data.py --size large      # ~50,500 assignments, 10-20 minutes

Run it on a freshly built database (./build.sh --rebuild). Same --seed, same data.

How the data gets in (and why):
  * Master data (volunteers, events, shifts, volunteer skills) is bulk-inserted with the
    build/admin login. The audit triggers still fire, so every row gets history.
  * Everything that has a business rule goes through the real procedures as the manager
    login (mgr_test): SaveAssignment to schedule, SaveAssignment to complete, ApproveHours
    to approve. Capacity, transitions, check-in/out and approval rules all apply, and the
    audit trail records mgr_test as the human actor.
  * Volunteers are spread over 2026 (Q1-Q4). Only shifts that have already ended get
    completed and approved; later ones stay Scheduled.

Logins (outside the repo, chmod 600):
  ~/.volunteer_build.cnf      or $BUILD_CNF   admin/build account
  ~/.volunteer_test_mgr.cnf   or $TEST_CNF_MGR  mgr_test
"""
from __future__ import annotations

import argparse
import collections
import datetime as dt
import os
import random
import subprocess
import sys
import time
import uuid
from dataclasses import dataclass, field

DB = "volunteer_db"
MARKER_DOMAIN = "volgen.example.org"          # every generated volunteer has this e-mail domain
SLOTS = [(8, 11), (11, 14), (14, 17), (17, 20)]  # fixed shift slots, so overlap = same date + slot
YEAR = 2026

SIZES = {
    "small": dict(volunteers=150, events=24, shifts_per_event=4, cap=(8, 20), assignments=1200),
    "large": dict(volunteers=3000, events=300, shifts_per_event=4, cap=(30, 60), assignments=50500),
}

FIRST = ["Aiden", "Maya", "Noah", "Priya", "Liam", "Sofia", "Ethan", "Amara", "Lucas", "Hana",
         "Mateo", "Zoe", "Omar", "Chloe", "Ravi", "Isla", "Jamal", "Elena", "Kai", "Nora",
         "Diego", "Lena", "Samir", "Ruby", "Felix", "Tessa", "Andre", "Mina", "Owen", "Leila",
         "Tomas", "Grace", "Yusuf", "Anika", "Caleb", "Rosa", "Hugo", "Jada", "Ivan", "Dana"]
LAST = ["Brooks", "Patel", "Nguyen", "Garcia", "Kim", "Rossi", "Haddad", "Okafor", "Silva", "Cohen",
        "Reyes", "Novak", "Tanaka", "Murphy", "Ali", "Bennett", "Castillo", "Dubois", "Evans", "Fischer",
        "Gupta", "Hughes", "Ibrahim", "Jensen", "Khan", "Lopez", "Moreau", "Nakamura", "Ortiz", "Petrov",
        "Quinn", "Rahman", "Santos", "Thomas", "Underwood", "Vega", "Walsh", "Xu", "Young", "Zhang"]
EVENT_NAMES = ["Food Pantry Restock", "Soup Kitchen Service", "Park Cleanup", "Clothing Drive",
               "Community Garden Day", "Book Sorting", "Senior Center Visit", "Neighborhood Fair",
               "Blood Drive Support", "Shelter Meal Prep", "School Supply Packing", "River Trail Cleanup"]
FALLBACK_ROLES = ["Greeter", "Sorter", "Driver", "Cook", "Setup Crew", "Cleanup Crew", "Registration"]

P_BACKGROUND_OK = 0.93     # volunteers with a cleared background check (only these get shifts)
P_COMPLETE = 0.85          # past assignments that are completed
P_APPROVE = 0.80           # completed assignments whose hours are approved


# --------------------------------------------------------------------------- planning (pure)
@dataclass
class Discovery:
    max_volunteer: int = 0
    max_event: int = 0
    max_shift: int = 0
    coordinators: list = field(default_factory=lambda: [1, 2])
    skills: list = field(default_factory=lambda: [1, 2, 3, 4, 5])
    shift_roles: list = field(default_factory=lambda: list(FALLBACK_ROLES))
    statuses: set = field(default_factory=lambda: {"Scheduled", "Completed"})
    existing_generated: int = 0


@dataclass
class Plan:
    volunteers: list = field(default_factory=list)   # (id, name, phone, email, background_ok)
    events: list = field(default_factory=list)       # (id, name, date, coordinator)
    shifts: list = field(default_factory=list)       # (id, event_id, role, capacity, start, end, date, slot)
    skills: list = field(default_factory=list)       # (volunteer_id, skill_code)
    assigns: list = field(default_factory=list)      # (volunteer_id, shift_id)
    completed: list = field(default_factory=list)    # (volunteer_id, shift_id, start, end)
    approved: list = field(default_factory=list)     # (volunteer_id, shift_id)


def build_plan(cfg: dict, disc: Discovery, seed: int, today: dt.date) -> Plan:
    rng = random.Random(seed)
    plan = Plan()

    # volunteers
    for i in range(cfg["volunteers"]):
        vid = disc.max_volunteer + 1 + i
        first, last = rng.choice(FIRST), rng.choice(LAST)
        phone = f"555-{rng.randint(100, 999)}-{rng.randint(1000, 9999)}"
        email = f"{first}.{last}.{vid}@{MARKER_DOMAIN}".lower()
        plan.volunteers.append((vid, f"{first} {last}", phone, email, 1 if rng.random() < P_BACKGROUND_OK else 0))

    # events spread over the year, a bit more than half on Saturdays
    start = dt.date(YEAR, 1, 1)
    last_day = dt.date(YEAR, 12, 31)
    n_events = cfg["events"]
    for i in range(n_events):
        day = start + dt.timedelta(days=int(i * 364 / n_events))
        if rng.random() < 0.6:
            day = day + dt.timedelta(days=(5 - day.weekday()) % 7)
        day = min(day, last_day)
        eid = disc.max_event + 1 + i
        name = f"{rng.choice(EVENT_NAMES)} {day:%b} {day.day}"
        plan.events.append((eid, name, day, disc.coordinators[i % len(disc.coordinators)]))

    # shifts: one per fixed slot, so two shifts overlap only if date and slot are equal
    sid = disc.max_shift
    lo, hi = cfg["cap"]
    for eid, _name, day, _coord in plan.events:
        for slot_idx, (h0, h1) in enumerate(SLOTS[: cfg["shifts_per_event"]]):
            sid += 1
            plan.shifts.append((
                sid, eid, rng.choice(disc.shift_roles), rng.randint(lo, hi),
                dt.datetime(day.year, day.month, day.day, h0), dt.datetime(day.year, day.month, day.day, h1),
                day, slot_idx))

    # volunteer skills: 0-3 each
    for vid, *_ in plan.volunteers:
        k = rng.choices([0, 1, 2, 3], weights=[30, 35, 25, 10])[0]
        for code in rng.sample(disc.skills, min(k, len(disc.skills))):
            plan.skills.append((vid, code))

    # assignments: chronological, capacity respected, no volunteer double-booked in a slot.
    eligible = [v[0] for v in plan.volunteers if v[4] == 1]
    regulars = rng.sample(eligible, max(1, len(eligible) // 5))
    pool = eligible + regulars * 2                       # regulars are three times as likely
    total_cap = sum(s[3] for s in plan.shifts)
    ratio = min(0.99, cfg["assignments"] / total_cap)
    busy = collections.defaultdict(set)
    for shift in sorted(plan.shifts, key=lambda s: (s[6], s[7], s[0])):
        sid, _eid, _role, cap, _st, _en, day, slot = shift
        want = min(cap, max(1, round(cap * ratio * rng.uniform(0.92, 1.08))))
        chosen, seen = [], set()
        for vid in rng.choices(pool, k=want * 3 + 10):
            if len(chosen) == want:
                break
            if vid in seen or (day, slot) in busy[vid]:
                continue
            seen.add(vid)
            chosen.append(vid)
        if len(chosen) < want:                           # rare: top up from the whole eligible list
            for vid in rng.sample(eligible, len(eligible)):
                if len(chosen) == want:
                    break
                if vid in seen or (day, slot) in busy[vid]:
                    continue
                seen.add(vid)
                chosen.append(vid)
        for vid in chosen:
            busy[vid].add((day, slot))
            plan.assigns.append((vid, sid))

    # completions and approvals, only for shifts that already ended
    shift_by_id = {s[0]: s for s in plan.shifts}
    cutoff = dt.datetime.combine(today, dt.time(0, 0))
    for vid, sid in plan.assigns:
        _sid, _eid, _role, _cap, st, en, _day, _slot = shift_by_id[sid]
        if en < cutoff and rng.random() < P_COMPLETE:
            plan.completed.append((vid, sid, st.strftime("%Y-%m-%d %H:%M:%S"), en.strftime("%Y-%m-%d %H:%M:%S")))
            if rng.random() < P_APPROVE:
                plan.approved.append((vid, sid))
    return plan


# --------------------------------------------------------------------------- SQL emission (pure)
def q(value) -> str:
    return "'" + str(value).replace("\\", "\\\\").replace("'", "''") + "'"


def insert_chunks(table: str, columns: list, rows: list, size: int = 500) -> list:
    out = []
    for i in range(0, len(rows), size):
        values = ",\n".join("(" + ",".join(rows_item) + ")" for rows_item in rows[i:i + size])
        out.append(f"INSERT INTO {table} ({', '.join(columns)}) VALUES\n{values};")
    return out


def master_sql(plan: Plan) -> list:
    statements = []
    statements += insert_chunks(
        "Volunteer", ["VolunteerID", "VolunteerName", "VolunteerPhoneNumber", "VolunteerEmail", "BackgroundCheck"],
        [[str(v[0]), q(v[1]), q(v[2]), q(v[3]), str(v[4])] for v in plan.volunteers])
    statements += insert_chunks(
        "Event", ["EventID", "EventName", "EventDate", "CoordinatorID"],
        [[str(e[0]), q(e[1]), q(e[2].isoformat()), str(e[3])] for e in plan.events])
    statements += insert_chunks(
        "Shift", ["ShiftID", "EventID", "ShiftRole", "Capacity", "StartDateTime", "EndDateTime"],
        [[str(s[0]), str(s[1]), q(s[2]), str(s[3]), q(s[4].strftime("%Y-%m-%d %H:%M:%S")),
          q(s[5].strftime("%Y-%m-%d %H:%M:%S"))] for s in plan.shifts])
    statements += insert_chunks(
        "VolunteerSkill", ["VolunteerID", "SkillCode"], [[str(a), str(b)] for a, b in plan.skills])
    return statements


def schedule_sql(plan: Plan) -> list:
    return [f"CALL SaveAssignment({v},{s},'Scheduled',NULL,NULL);" for v, s in plan.assigns]


def complete_sql(plan: Plan) -> list:
    return [f"CALL SaveAssignment({v},{s},'Completed',{q(a)},{q(b)});" for v, s, a, b in plan.completed]


def approve_sql(plan: Plan) -> list:
    return [f"CALL ApproveHours({v},{s});" for v, s in plan.approved]


# --------------------------------------------------------------------------- talking to MySQL
def mysql_cmd(cnf: str, force: bool = False) -> list:
    cmd = ["mysql", f"--defaults-extra-file={cnf}", "--default-character-set=utf8mb4",
           "--batch", "--silent", "--skip-column-names"]
    if force:
        cmd.append("--force")
    return cmd + [DB]


def run_sql(cnf: str, sql: str, force: bool = False):
    return subprocess.run(mysql_cmd(cnf, force), input=sql, text=True, capture_output=True)


def scalar_rows(cnf: str, sql: str) -> list:
    p = run_sql(cnf, sql)
    if p.returncode != 0:
        raise SystemExit(f"query failed: {p.stderr.strip()[:300]}\n{sql[:200]}")
    return [line.split("\t") for line in p.stdout.splitlines() if line.strip()]


def discover(root_cnf: str) -> Discovery:
    d = Discovery()
    d.max_volunteer = int(scalar_rows(root_cnf, "SELECT COALESCE(MAX(VolunteerID),0) FROM Volunteer")[0][0])
    d.max_event = int(scalar_rows(root_cnf, "SELECT COALESCE(MAX(EventID),0) FROM Event")[0][0])
    d.max_shift = int(scalar_rows(root_cnf, "SELECT COALESCE(MAX(ShiftID),0) FROM Shift")[0][0])
    d.existing_generated = int(scalar_rows(
        root_cnf, f"SELECT COUNT(*) FROM Volunteer WHERE VolunteerEmail LIKE '%@{MARKER_DOMAIN}'")[0][0])
    coords = scalar_rows(root_cnf, "SELECT StaffID FROM StaffMember WHERE DbUsername LIKE 'coord\\_test%' ORDER BY StaffID")
    if not coords:
        raise SystemExit("no coordinator logins found (StaffMember.DbUsername like 'coord_test%'). "
                         "Create the test staff first, as described in the README.")
    d.coordinators = [int(r[0]) for r in coords]
    skills = scalar_rows(root_cnf, "SELECT SkillCode FROM Skill ORDER BY SkillCode")
    if skills:
        d.skills = [int(r[0]) for r in skills]
    roles = scalar_rows(
        root_cnf,
        "SELECT v.ValueCode FROM IndicatorBinding b JOIN IndicatorValue v ON v.IndicatorName = b.IndicatorName "
        "WHERE LOWER(b.TableName)='shift' AND LOWER(b.ColumnName)='shiftrole' AND v.IsActive = 1 "
        "ORDER BY v.DisplayOrder")
    if not roles:
        roles = scalar_rows(root_cnf, "SELECT DISTINCT ShiftRole FROM Shift ORDER BY ShiftRole")
    if roles:
        d.shift_roles = [r[0] for r in roles]
    d.statuses = {r[0] for r in scalar_rows(root_cnf, "SELECT StatusName FROM AssignmentStatus")}
    return d


def run_calls(label: str, cnf: str, statements: list, chunk: int = 5000, max_error_rate: float = 0.2):
    """Run procedure calls in chunks with --force; return an error counter."""
    errors = collections.Counter()
    total, done, t0 = len(statements), 0, time.time()
    for i in range(0, total, chunk):
        part = statements[i:i + chunk]
        p = run_sql(cnf, "\n".join(part) + "\n", force=True)
        chunk_errors = 0
        for line in p.stderr.splitlines():
            if line.startswith("ERROR"):
                chunk_errors += 1
                errors[line.split(":", 1)[-1].strip()[:110]] += 1
        done += len(part)
        rate = done / max(time.time() - t0, 0.001)
        print(f"  {label}: {done:>6}/{total}  errors so far {sum(errors.values())}  ({rate:,.0f} calls/s)", flush=True)
        if chunk_errors > max_error_rate * len(part):
            print(f"  stopping {label}: {chunk_errors} errors in the last {len(part)} calls", file=sys.stderr)
            break
    return errors


def report(root_cnf: str) -> str:
    lines = []
    tables = ["Volunteer", "Event", "Shift", "VolunteerSkill", "VolunteerShift", "VolunteerHours",
              "VolunteerHistory", "ShiftHistory", "VolunteerShiftHistory", "VolunteerHoursHistory",
              "AuditRejectedAttempt"]
    sql = " UNION ALL ".join(f"SELECT '{t}', COUNT(*) FROM {t}" for t in tables)
    lines.append("rows per table")
    for name, n in scalar_rows(root_cnf, sql):
        lines.append(f"  {name:<24}{int(n):>9,}")
    lines.append("assignments per quarter (by shift start)")
    for qtr, n in scalar_rows(
            root_cnf,
            "SELECT CONCAT(YEAR(s.StartDateTime),'-Q',QUARTER(s.StartDateTime)), COUNT(*) FROM VolunteerShift vs "
            "JOIN Shift s ON s.ShiftID = vs.ShiftID GROUP BY 1 ORDER BY 1"):
        lines.append(f"  {qtr:<24}{int(n):>9,}")
    lines.append("assignments by status")
    for st, n in scalar_rows(root_cnf, "SELECT StatusName, COUNT(*) FROM VolunteerShift GROUP BY 1 ORDER BY 1"):
        lines.append(f"  {st:<24}{int(n):>9,}")
    return "\n".join(lines)


# --------------------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--size", choices=sorted(SIZES), default="small")
    ap.add_argument("--seed", type=int, default=437)
    ap.add_argument("--today", type=dt.date.fromisoformat, default=dt.date.today(),
                    help="shifts that ended before this date are completed/approved (default: today)")
    ap.add_argument("--root-cnf", default=os.environ.get("BUILD_CNF", os.path.expanduser("~/.volunteer_build.cnf")))
    ap.add_argument("--mgr-cnf", default=os.environ.get("TEST_CNF_MGR", os.path.expanduser("~/.volunteer_test_mgr.cnf")))
    ap.add_argument("--out", default=None, help="folder for the generated SQL files (default /tmp/volunteer_gen_<size>)")
    ap.add_argument("--dry-run", action="store_true", help="write the SQL files and stop; do not touch the database")
    ap.add_argument("--offline", action="store_true", help="with --dry-run: do not even connect (uses default ids)")
    ap.add_argument("--force", action="store_true", help="generate even if generated data is already present")
    args = ap.parse_args()

    cfg = SIZES[args.size]
    out_dir = args.out or f"/tmp/volunteer_gen_{args.size}"
    os.makedirs(out_dir, exist_ok=True)

    if args.dry_run and args.offline:
        disc = Discovery()
    else:
        for path in (args.root_cnf, args.mgr_cnf):
            if not os.path.isfile(path):
                raise SystemExit(f"missing login file: {path}")
        disc = discover(args.root_cnf)
        if disc.existing_generated and not args.force and not args.dry_run:
            raise SystemExit(f"{disc.existing_generated} generated volunteers already exist. "
                             "Run ./build.sh --rebuild first, or pass --force to add another batch.")
        if "Scheduled" not in disc.statuses or "Completed" not in disc.statuses:
            raise SystemExit(f"expected statuses 'Scheduled' and 'Completed', found {sorted(disc.statuses)}")

    t0 = time.time()
    plan = build_plan(cfg, disc, args.seed, args.today)
    print(f"plan (seed {args.seed}, size {args.size}, today {args.today}):")
    print(f"  volunteers {len(plan.volunteers):,}   events {len(plan.events):,}   shifts {len(plan.shifts):,}")
    print(f"  assignments {len(plan.assigns):,}   completed {len(plan.completed):,}   approved {len(plan.approved):,}")
    print(f"  shift roles used: {', '.join(sorted({s[2] for s in plan.shifts}))}")

    master = master_sql(plan)
    files = {"01_master.sql": master, "02_schedule.sql": schedule_sql(plan),
             "03_complete.sql": complete_sql(plan), "04_approve.sql": approve_sql(plan)}
    for name, stmts in files.items():
        with open(os.path.join(out_dir, name), "w") as fh:
            fh.write("\n".join(stmts) + "\n")
    print(f"  SQL written to {out_dir}")
    if args.dry_run:
        return
    if len(plan.assigns) < 50000 and args.size == "large":
        print("  WARNING: fewer than 50,000 assignments were planned", file=sys.stderr)

    # 1. master data, one logical request for the audit trail, stop on the first error
    prelude = f"SET @audit_request_id = '{uuid.UUID(int=random.Random(args.seed).getrandbits(128), version=4)}';\n"
    print("loading master data as the admin login ...", flush=True)
    for stmt in master:
        p = run_sql(args.root_cnf, prelude + stmt)
        if p.returncode != 0:
            raise SystemExit(f"master data load failed: {p.stderr.strip()[:400]}")

    # 2. smoke test: the first 25 calls must be clean before we commit to the long run
    schedule = files["02_schedule.sql"]
    smoke = run_calls("smoke test", args.mgr_cnf, schedule[:25], chunk=25)
    if smoke:
        print("the first 25 SaveAssignment calls failed; stopping so nothing is half-built:", file=sys.stderr)
        for msg, n in smoke.most_common(5):
            print(f"  {n}x {msg}", file=sys.stderr)
        raise SystemExit(1)

    all_errors = collections.Counter()
    for label, stmts in (("schedule", schedule[25:]), ("complete", files["03_complete.sql"]),
                         ("approve", files["04_approve.sql"])):
        print(f"{label}: {len(stmts):,} calls as mgr_test ...", flush=True)
        all_errors += run_calls(label, args.mgr_cnf, stmts)

    text = report(args.root_cnf)
    print("\n" + text)
    if all_errors:
        print("\nrejected calls (these are also in AuditRejectedAttempt):")
        for msg, n in all_errors.most_common(10):
            print(f"  {n:>6}x {msg}")
    os.makedirs("logs", exist_ok=True)
    stamp = time.strftime("%Y%m%d_%H%M%S")
    path = f"logs/generate_{args.size}_seed{args.seed}_{stamp}.txt"
    with open(path, "w") as fh:
        fh.write(f"size {args.size}  seed {args.seed}  today {args.today}\n")
        fh.write(f"elapsed {time.time() - t0:,.0f}s\n\n{text}\n")
        if all_errors:
            fh.write("\nrejected calls\n" + "\n".join(f"{n}x {m}" for m, n in all_errors.most_common()) + "\n")
    print(f"\nreport: {path}   (elapsed {time.time() - t0:,.0f}s)")


if __name__ == "__main__":
    main()