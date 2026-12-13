#!/usr/bin/env python3
"""Write docs/er/data_dictionary.md from the live schema (read-only)."""
import argparse, os, pathlib, re, subprocess, sys

ap = argparse.ArgumentParser()
ap.add_argument("--cnf", default=os.path.expanduser("~/.volunteer_build.cnf"))
ap.add_argument("--db", default="volunteer_db")
ap.add_argument("--out", default="docs/er/data_dictionary.md")
ap.add_argument("--mysql", default="mysql")
a = ap.parse_args()


def q(sql):
    r = subprocess.run([a.mysql, f"--defaults-extra-file={a.cnf}", "-N", "-B", a.db, "-e", sql],
                       capture_output=True, text=True)
    if r.returncode:
        sys.exit("mysql failed: " + r.stderr.strip())
    rows = []
    for line in r.stdout.splitlines():
        rows.append([c.replace("\\n", " ").replace("\\t", " ") for c in line.split("\t")])
    return rows


names = {}
for p in pathlib.Path(".").rglob("*.sql"):
    if any(part in (".git", "logs", "node_modules") for part in p.parts):
        continue
    for m in re.finditer(r"CREATE\s+(?:OR\s+REPLACE\s+)?(?:TABLE|VIEW)\s+(?:IF\s+NOT\s+EXISTS\s+)?`?(\w+)`?",
                         p.read_text(errors="ignore"), re.I):
        names.setdefault(m.group(1).lower(), m.group(1))


def nm(x):
    if x.lower() in names:
        return names[x.lower()]
    if x.lower().endswith("history") and x[:-7].lower() in names:
        return names[x[:-7].lower()] + "History"
    return x


def esc(s):
    return s.replace("|", "\\|")


S = f"'{a.db}'"
version = q("SELECT VERSION()")[0][0]
tables = [r[0] for r in q(f"SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA={S} "
                          "AND TABLE_TYPE='BASE TABLE' ORDER BY TABLE_NAME")]
cols = q("SELECT TABLE_NAME,COLUMN_NAME,COLUMN_TYPE,IS_NULLABLE,COLUMN_DEFAULT,COLUMN_KEY,EXTRA,COLUMN_COMMENT "
         f"FROM information_schema.COLUMNS WHERE TABLE_SCHEMA={S} ORDER BY TABLE_NAME,ORDINAL_POSITION")
fks = q("SELECT k.TABLE_NAME,k.COLUMN_NAME,k.REFERENCED_TABLE_NAME,k.REFERENCED_COLUMN_NAME,rc.DELETE_RULE,"
        "rc.UPDATE_RULE FROM information_schema.KEY_COLUMN_USAGE k "
        "JOIN information_schema.REFERENTIAL_CONSTRAINTS rc ON rc.CONSTRAINT_SCHEMA=k.TABLE_SCHEMA "
        "AND rc.CONSTRAINT_NAME=k.CONSTRAINT_NAME AND rc.TABLE_NAME=k.TABLE_NAME "
        f"WHERE k.TABLE_SCHEMA={S} AND k.REFERENCED_TABLE_NAME IS NOT NULL "
        "ORDER BY k.TABLE_NAME,k.CONSTRAINT_NAME,k.ORDINAL_POSITION")
checks = q("SELECT tc.TABLE_NAME,cc.CONSTRAINT_NAME,cc.CHECK_CLAUSE FROM information_schema.CHECK_CONSTRAINTS cc "
           "JOIN information_schema.TABLE_CONSTRAINTS tc ON tc.CONSTRAINT_SCHEMA=cc.CONSTRAINT_SCHEMA "
           "AND tc.CONSTRAINT_NAME=cc.CONSTRAINT_NAME AND tc.CONSTRAINT_TYPE='CHECK' "
           f"WHERE cc.CONSTRAINT_SCHEMA={S} ORDER BY tc.TABLE_NAME,cc.CONSTRAINT_NAME")
idx = q("SELECT TABLE_NAME,INDEX_NAME,NON_UNIQUE,GROUP_CONCAT(COLUMN_NAME ORDER BY SEQ_IN_INDEX) "
        f"FROM information_schema.STATISTICS WHERE TABLE_SCHEMA={S} "
        "GROUP BY TABLE_NAME,INDEX_NAME,NON_UNIQUE ORDER BY TABLE_NAME,INDEX_NAME")
trg = q("SELECT TRIGGER_NAME,EVENT_OBJECT_TABLE,ACTION_TIMING,EVENT_MANIPULATION FROM information_schema.TRIGGERS "
        f"WHERE TRIGGER_SCHEMA={S} ORDER BY EVENT_OBJECT_TABLE,ACTION_TIMING,EVENT_MANIPULATION,TRIGGER_NAME")
rtn = q("SELECT ROUTINE_NAME,ROUTINE_TYPE,SECURITY_TYPE FROM information_schema.ROUTINES "
        f"WHERE ROUTINE_SCHEMA={S} ORDER BY ROUTINE_TYPE,ROUTINE_NAME")
views = [r[0] for r in q(f"SELECT TABLE_NAME FROM information_schema.VIEWS WHERE TABLE_SCHEMA={S} ORDER BY TABLE_NAME")]

by_table = {}
for c in cols:
    by_table.setdefault(c[0], []).append(c)
fk_by = {}
for f in fks:
    fk_by.setdefault((f[0], f[1]), f)

out = ["# Data dictionary", "",
       f"Generated from the live schema `{a.db}` (MySQL {version}) by `docs/er/generate_dictionary.py`. "
       "Do not edit by hand: change the build SQL and generate again.", ""]


def table_section(t):
    out.append(f"### {nm(t)}")
    out.append("")
    out.append("| Column | Type | Null | Default | Key | Notes |")
    out.append("|---|---|---|---|---|---|")
    for _, col, typ, nul, dflt, key, extra, cmt in by_table.get(t, []):
        keytxt = {"PRI": "PK", "UNI": "UQ", "MUL": ""}.get(key, "")
        fk = fk_by.get((t, col))
        if fk:
            keytxt = (keytxt + " " if keytxt else "") + f"FK → {nm(fk[2])}.{fk[3]}"
        notes = "; ".join(x for x in (extra if extra != "NULL" else "", cmt) if x)
        out.append(f"| {col} | {esc(typ)} | {'yes' if nul == 'YES' else 'no'} | "
                   f"{'—' if dflt == 'NULL' else esc(dflt)} | {keytxt} | {esc(notes)} |")
    cs = [c for c in checks if c[0] == t]
    if cs:
        out.append("")
        out.append("Checks: " + "; ".join(f"`{esc(c[1])}`: {esc(c[2])}" for c in cs))
    ix = [i for i in idx if i[0] == t and i[1] != "PRIMARY"]
    if ix:
        out.append("")
        out.append("Indexes: " + "; ".join(f"`{i[1]}` ({'unique ' if i[2] == '0' else ''}{i[3]})" for i in ix))
    out.append("")


ops = [t for t in tables if not t.lower().endswith("history")]
hist = [t for t in tables if t.lower().endswith("history")]
out += ["## 1. Operational and configuration tables", ""]
for t in ops:
    table_section(t)
out += ["## 2. History tables (generated by `audit/generate_history.py`)", ""]
for t in hist:
    table_section(t)

out += ["## 3. Foreign keys", "", "| Table | Column | References | On delete | On update |", "|---|---|---|---|---|"]
for f in fks:
    out.append(f"| {nm(f[0])} | {f[1]} | {nm(f[2])}.{f[3]} | {f[4]} | {f[5]} |")
out.append("")
out += ["## 4. Views", ""] + [f"- {nm(v)}" for v in views] + [""]
out += ["## 5. Routines", "", "| Name | Type | Runs as |", "|---|---|---|"]
for r in rtn:
    out.append(f"| {r[0]} | {r[1].lower()} | {r[2].lower()} |")
out.append("")
out += ["## 6. Triggers", "", "| Trigger | Table | Timing | Event |", "|---|---|---|---|"]
for t in trg:
    out.append(f"| {t[0]} | {nm(t[1])} | {t[2].lower()} | {t[3].lower()} |")
out.append("")

p = pathlib.Path(a.out)
p.parent.mkdir(parents=True, exist_ok=True)
p.write_text("\n".join(out), encoding="utf-8")
print(f"wrote {p}: {len(ops)} tables, {len(hist)} history tables, {len(fks)} foreign key columns, "
      f"{len(views)} views, {len(rtn)} routines, {len(trg)} triggers")
