#!/usr/bin/env python3
"""ER diagram for volunteer_db, generated from the live schema (Principle 1).

    python3 docs/er/generate_er.py                 write docs/er/ods.drawio (keeps box positions you moved)
    python3 docs/er/generate_er.py --check         compare ods.drawio with the live schema; exit 1 on drift
    python3 docs/er/generate_er.py --markdown F    also write a keys / participation table (Markdown)
    python3 docs/er/generate_er.py --export        also export ods.png and ods.svg with the draw.io CLI
    python3 docs/er/generate_er.py --tsv FILE      read the schema from a tab-separated file instead of MySQL

The .drawio file is the source and is kept in Git. The PNG/SVG are exports of it: never edit a
picture, change the schema (or this script) and regenerate. You may drag boxes around in draw.io;
regenerating keeps their positions. `--check` is what makes a schema/diagram disagreement a failing test.

What the drawing says, all derived from the schema:
  * primary key columns are underlined, foreign key columns are marked FK, nullable ones NULL
  * strong entity: plain box. Weak entity: double border (part of its key comes from its parent,
    e.g. IndicatorValue, VolunteerHours). Associative entity: dashed box (its key combines two or
    more parents, e.g. VolunteerShift, RoleEntitlement).
  * relationship lines are crow's-foot: the parent end shows mandatory (|) or optional (o) from the
    foreign key's NOT NULL; the child end shows many or one. Lines that carry part of the child's
    primary key are drawn thick (identifying).

Login: BUILD_CNF or ~/.volunteer_build.cnf (the same option file the build uses).
"""
from __future__ import annotations

import argparse
import collections
import os
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "ods.drawio")
DB = "volunteer_db"
W = 290                     # box width
HEAD, ROW, PAD = 34, 18, 12
COL_GAP, ROW_GAP = 150, 36

QUERY = f"""
SELECT c.TABLE_NAME, c.ORDINAL_POSITION, c.COLUMN_NAME, c.COLUMN_TYPE, c.IS_NULLABLE, c.COLUMN_KEY,
       IFNULL(k.CONSTRAINT_NAME,''), IFNULL(k.REFERENCED_TABLE_NAME,''), IFNULL(k.REFERENCED_COLUMN_NAME,''),
       IFNULL(k.ORDINAL_POSITION,0)
FROM information_schema.COLUMNS c
JOIN information_schema.TABLES t
  ON t.TABLE_SCHEMA = c.TABLE_SCHEMA AND t.TABLE_NAME = c.TABLE_NAME AND t.TABLE_TYPE = 'BASE TABLE'
LEFT JOIN information_schema.KEY_COLUMN_USAGE k
  ON k.TABLE_SCHEMA = c.TABLE_SCHEMA AND k.TABLE_NAME = c.TABLE_NAME
 AND k.COLUMN_NAME = c.COLUMN_NAME AND k.REFERENCED_TABLE_NAME IS NOT NULL
WHERE c.TABLE_SCHEMA = '{DB}'
  AND c.TABLE_NAME NOT LIKE '%History' AND c.TABLE_NAME <> 'AuditRejectedAttempt'
ORDER BY c.TABLE_NAME, c.ORDINAL_POSITION, k.CONSTRAINT_NAME
"""


# ------------------------------------------------------------------ model
@dataclass
class Col:
    name: str
    type: str
    nullable: bool
    key: str            # PRI / UNI / MUL / ''


@dataclass
class FK:
    name: str
    cols: list = field(default_factory=list)
    ref_table: str = ""
    ref_cols: list = field(default_factory=list)


@dataclass
class Table:
    name: str
    cols: list = field(default_factory=list)
    fks: list = field(default_factory=list)

    @property
    def pk(self):
        return [c.name for c in self.cols if c.key == "PRI"]


def parse_rows(rows: list) -> dict:
    """rows: tuples from QUERY. Returns {table name: Table}; foreign key parents use the canonical
    spelling of the table name (MySQL on macOS reports ASSET and Asset for the same table)."""
    tables: dict = {}
    fk_pos: dict = collections.defaultdict(dict)       # (table, constraint) -> {kcu position: (col, ref col)}
    ref_name: dict = {}
    for tname, _pos, cname, ctype, nullable, key, con, reft, refc, kpos in rows:
        t = tables.setdefault(tname, Table(tname))
        if not any(c.name == cname for c in t.cols):
            t.cols.append(Col(cname, ctype, nullable.upper() == "YES", key))
        if con:
            fk_pos[(tname, con)][int(kpos)] = (cname, refc)
            ref_name[(tname, con)] = reft
    canon = {n.lower(): n for n in tables}
    for (tname, con), cols in sorted(fk_pos.items()):
        ordered = [cols[i] for i in sorted(cols)]
        tables[tname].fks.append(FK(con, [a for a, _ in ordered],
                                    canon.get(ref_name[(tname, con)].lower(), ref_name[(tname, con)]),
                                    [b for _, b in ordered]))
    return tables


def load_live() -> dict:
    cnf = os.environ.get("BUILD_CNF") or os.path.expanduser("~/.volunteer_build.cnf")
    cmd = ["mysql"] + ([f"--defaults-extra-file={cnf}"] if os.path.isfile(cnf) else []) + ["-N", "-B", DB, "-e", QUERY]
    p = subprocess.run(cmd, capture_output=True, text=True)
    if p.returncode != 0:
        raise SystemExit(f"could not read the schema: {p.stderr.strip()[:300]}")
    return parse_rows([tuple(line.split("\t")) for line in p.stdout.splitlines() if line.strip()])


def load_tsv(path: str) -> dict:
    with open(path) as fh:
        return parse_rows([tuple(line.rstrip("\n").split("\t")) for line in fh if line.strip()])


def classify(t: Table) -> str:
    """strong | weak | associative, from how the primary key is built."""
    pk = set(t.pk)
    key_fks = [fk for fk in t.fks if set(fk.cols) <= pk]
    parents = {fk.ref_table.lower() for fk in key_fks}
    if len(parents) >= 2:
        return "associative"
    if key_fks:
        return "weak"
    return "strong"


def edges(tables: dict) -> list:
    """One entry per foreign key: child, parent, columns, mandatory, child_side, identifying."""
    out = []
    for t in sorted(tables.values(), key=lambda x: x.name.lower()):
        cols = {c.name: c for c in t.cols}
        pk = set(t.pk)
        for fk in sorted(t.fks, key=lambda f: f.cols):
            mandatory = all(not cols[c].nullable for c in fk.cols)
            one = set(fk.cols) == pk or (len(fk.cols) == 1 and cols[fk.cols[0]].key == "UNI")
            out.append(dict(child=t.name, parent=fk.ref_table, cols=list(fk.cols), mandatory=mandatory,
                            child_side="one" if one else "many", identifying=set(fk.cols) <= pk))
    return out


# ------------------------------------------------------------------ layout
def box_height(t: Table) -> int:
    return HEAD + ROW * len(t.cols) + PAD


def layout(tables: dict, keep: dict) -> dict:
    """Layered left to right: parents first. Returns {name: (x, y)}; positions in `keep` win."""
    level: dict = {}

    def depth(name, seen=()):
        if name in level:
            return level[name]
        parents = [fk.ref_table for fk in tables[name].fks if fk.ref_table != name and fk.ref_table not in seen]
        level[name] = 0 if not parents else 1 + max(depth(p, seen + (name,)) for p in parents)
        return level[name]

    for n in tables:
        depth(n)
    by_level = collections.defaultdict(list)
    for n, lv in level.items():
        by_level[lv].append(n)

    pos, ycenter = {}, {}
    for lv in sorted(by_level):
        def bary(n):
            ps = [ycenter[fk.ref_table] for fk in tables[n].fks if fk.ref_table in ycenter]
            return (sum(ps) / len(ps)) if ps else 0
        names = sorted(by_level[lv], key=lambda n: (bary(n), n.lower())) if lv else sorted(by_level[lv], key=str.lower)
        y = 40
        for n in names:
            pos[n] = (40 + lv * (W + COL_GAP), y)
            ycenter[n] = y + box_height(tables[n]) / 2
            y += box_height(tables[n]) + ROW_GAP
    pos.update({n: xy for n, xy in keep.items() if n in tables})
    return pos


# ------------------------------------------------------------------ drawio output
KIND_STYLE = {
    "strong": "rounded=0;",
    "weak": "shape=ext;double=1;rounded=0;",
    "associative": "rounded=0;dashed=1;",
}
KIND_NOTE = {"strong": "", "weak": " <i>(weak)</i>", "associative": " <i>(associative)</i>"}


def esc(s: str) -> str:
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def label_html(t: Table, kind: str) -> str:
    fkcols = {c for fk in t.fks for c in fk.cols}
    lines = [f"<b>{esc(t.name)}</b>{KIND_NOTE[kind]}", "<hr size=\"1\">"]
    for c in t.cols:
        name = f"<u>{esc(c.name)}</u>" if c.key == "PRI" else esc(c.name)
        tags = (" FK" if c.name in fkcols else "") + (" NULL" if c.nullable else "")
        lines.append(f"{name} <font color=\"#666666\">{esc(c.type)}{tags}</font>")
    return "<br>".join(lines)


def to_xml(tables: dict, pos: dict) -> ET.ElementTree:
    mxfile = ET.Element("mxfile", host="app.diagrams.net")
    diagram = ET.SubElement(mxfile, "diagram", name="ODS", id="ods")
    model = ET.SubElement(diagram, "mxGraphModel", dx="1400", dy="900", grid="1", gridSize="10", page="0")
    root = ET.SubElement(model, "root")
    ET.SubElement(root, "mxCell", id="0")
    ET.SubElement(root, "mxCell", id="1", parent="0")

    ids = {}
    for name in sorted(tables, key=str.lower):
        t, kind = tables[name], classify(tables[name])
        ids[name] = f"e_{name}"
        obj = ET.SubElement(root, "object", id=ids[name], label=label_html(t, kind), entity=name, kind=kind,
                            cols=";".join(f"{c.name}|{c.type}|{'Y' if c.nullable else 'N'}|{c.key}" for c in t.cols))
        style = (KIND_STYLE[kind] + "whiteSpace=wrap;html=1;align=left;verticalAlign=top;spacingLeft=8;"
                 "spacingTop=4;fillColor=#FFFFFF;strokeColor=#333333;fontSize=11;")
        cell = ET.SubElement(obj, "mxCell", style=style, vertex="1", parent="1")
        x, y = pos[name]
        ET.SubElement(cell, "mxGeometry", {"x": str(int(x)), "y": str(int(y)), "width": str(W),
                                           "height": str(box_height(t)), "as": "geometry"})

    for i, e in enumerate(edges(tables)):
        parent_end = "ERmandOne" if e["mandatory"] else "ERzeroToOne"
        child_end = "ERzeroToOne" if e["child_side"] == "one" else "ERzeroToMany"
        width = "3" if e["identifying"] else "1"
        obj = ET.SubElement(root, "object", id=f"r_{i}", label=", ".join(e["cols"]), relation="fk",
                            child=e["child"], parent=e["parent"], fkcols=",".join(e["cols"]),
                            mandatory="Y" if e["mandatory"] else "N")
        style = (f"edgeStyle=entityRelationEdgeStyle;html=1;fontSize=9;startFill=0;endFill=0;"
                 f"startArrow={child_end};endArrow={parent_end};strokeWidth={width};")
        cell = ET.SubElement(obj, "mxCell", style=style, edge="1", parent="1",
                             source=ids[e["child"]], target=ids[e["parent"]])
        ET.SubElement(cell, "mxGeometry", {"relative": "1", "as": "geometry"})

    maxy = max(y + box_height(tables[n]) for n, (x, y) in pos.items()) + 60
    legend = ET.SubElement(root, "object", id="legend", label=(
        "<b>How to read this</b><br>"
        "Underlined = primary key. FK = foreign key. NULL = may be empty.<br>"
        "Double border = weak entity (part of its key comes from its parent).<br>"
        "Dashed border = associative entity (its key joins two or more parents).<br>"
        "Crow's foot: | = mandatory, o = optional, fork = many. Thick line = part of the child's key.<br>"
        "<br><i>Generated from the live schema by docs/er/generate_er.py. Not drawn: the 16 generated "
        "&lt;Table&gt;History audit tables (one per table, see audit/) and AuditRejectedAttempt.</i>"))
    lcell = ET.SubElement(legend, "mxCell", style="text;html=1;align=left;verticalAlign=top;whiteSpace=wrap;fontSize=11;",
                          vertex="1", parent="1")
    ET.SubElement(lcell, "mxGeometry", {"x": "40", "y": str(maxy), "width": "900", "height": "110", "as": "geometry"})
    ET.indent(mxfile)
    return ET.ElementTree(mxfile)


# ------------------------------------------------------------------ read back, check, markdown
def read_drawio(path: str):
    """Returns (entities {name: [(col, type, nullable, key)]}, relations set, positions {name: (x, y)})."""
    root = ET.parse(path).getroot()
    entities, rels, pos = {}, set(), {}
    for obj in root.iter("object"):
        if obj.get("entity"):
            cols = []
            for part in (obj.get("cols") or "").split(";"):
                if part:
                    n, ty, nl, key = part.split("|")
                    cols.append((n, ty, nl == "Y", key))
            entities[obj.get("entity")] = cols
            g = obj.find("mxCell/mxGeometry")
            if g is not None and g.get("x") is not None:
                pos[obj.get("entity")] = (float(g.get("x") or 0), float(g.get("y") or 0))
        elif obj.get("relation") == "fk":
            rels.add((obj.get("child").lower(), obj.get("parent").lower(), obj.get("fkcols").lower(),
                      obj.get("mandatory")))
    return entities, rels, pos


def diff(tables: dict, path: str) -> list:
    problems = []
    if not os.path.isfile(path):
        return [f"{path} does not exist; run generate_er.py"]
    ents, rels, _ = read_drawio(path)
    live = {n.lower(): n for n in tables}
    drawn = {n.lower(): n for n in ents}
    for n in sorted(set(live) - set(drawn)):
        problems.append(f"table {live[n]} is in the database but not in the diagram")
    for n in sorted(set(drawn) - set(live)):
        problems.append(f"{drawn[n]} is in the diagram but not in the database")
    for n in sorted(set(live) & set(drawn)):
        want = [(c.name, c.type, c.nullable, c.key) for c in tables[live[n]].cols]
        have = ents[drawn[n]]
        if want != have:
            wn, hn = {c[0] for c in want}, {c[0] for c in have}
            for c in sorted(wn - hn):
                problems.append(f"{live[n]}.{c} is in the database but not in the diagram")
            for c in sorted(hn - wn):
                problems.append(f"{live[n]}.{c} is in the diagram but not in the database")
            for c in sorted(wn & hn):
                a = next(x for x in want if x[0] == c)
                b = next(x for x in have if x[0] == c)
                if a != b:
                    problems.append(f"{live[n]}.{c} differs: database {a[1:]} vs diagram {b[1:]}")
    want_rels = {(e["child"].lower(), e["parent"].lower(), ",".join(e["cols"]).lower(), "Y" if e["mandatory"] else "N")
                 for e in edges(tables)}
    for r in sorted(want_rels - rels):
        problems.append(f"relationship {r[0]}({r[2]}) -> {r[1]} (mandatory={r[3]}) is in the database but not in the diagram")
    for r in sorted(rels - want_rels):
        problems.append(f"relationship {r[0]}({r[2]}) -> {r[1]} (mandatory={r[3]}) is in the diagram but not in the database")
    return problems


def markdown(tables: dict) -> str:
    out = ["# ODS keys and participation rules", "",
           "Generated by `docs/er/generate_er.py` from the live schema. Do not edit by hand.", "",
           "| Entity | Kind | Primary key | Foreign keys and participation |", "|---|---|---|---|"]
    es = edges(tables)
    for name in sorted(tables, key=str.lower):
        t = tables[name]
        fks = []
        for e in (x for x in es if x["child"] == name):
            fks.append(f"`{', '.join(e['cols'])}` → {e['parent']} — parent {'mandatory' if e['mandatory'] else 'optional'}, "
                       f"{'one-to-one' if e['child_side'] == 'one' else 'many-to-one'}"
                       f"{', identifying' if e['identifying'] else ''}")
        out.append(f"| {name} | {classify(t)} | {', '.join(f'`{c}`' for c in t.pk) or '—'} | "
                   f"{'<br>'.join(fks) or '—'} |")
    out += ["", "**Reading the table.** *Mandatory* means the foreign key is `NOT NULL`: every row must have a parent. "
            "*Optional* means it may be empty. *Identifying* means the foreign key is part of the child's primary key, "
            "so the child cannot exist, or be named, without its parent. A *weak* entity borrows part or all of its key "
            "from one parent; an *associative* entity's key joins two or more parents."]
    return "\n".join(out) + "\n"


def export(path: str) -> None:
    candidates = [shutil.which("drawio"), shutil.which("draw.io"),
                  "/Applications/draw.io.app/Contents/MacOS/draw.io"]
    cli = next((c for c in candidates if c and os.path.exists(c)), None)
    if not cli:
        print("draw.io CLI not found. Open ods.drawio in draw.io and use File > Export as > PNG / SVG, "
              "or install the desktop app (brew install --cask drawio).")
        return
    base = os.path.splitext(path)[0]
    for fmt, extra in (("png", ["-s", "2"]), ("svg", [])):
        p = subprocess.run([cli, "-x", "-f", fmt, *extra, "-o", f"{base}.{fmt}", path], capture_output=True, text=True)
        print(f"{'wrote' if p.returncode == 0 else 'FAILED'} {base}.{fmt}"
              + ("" if p.returncode == 0 else f"  {p.stderr.strip()[:200]}"))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="compare the saved diagram with the live schema")
    ap.add_argument("--tsv", help="read the schema from this file instead of MySQL")
    ap.add_argument("--out", default=OUT)
    ap.add_argument("--markdown", help="also write the keys table to this file")
    ap.add_argument("--export", action="store_true", help="export png and svg with the draw.io CLI")
    args = ap.parse_args()

    tables = load_tsv(args.tsv) if args.tsv else load_live()
    if not tables:
        raise SystemExit("no tables found")

    if args.check:
        problems = diff(tables, args.out)
        if problems:
            print(f"ER diagram is out of date ({len(problems)} difference(s)):")
            for p in problems:
                print("  -", p)
            sys.exit(1)
        print(f"ER diagram matches the schema ({len(tables)} entities, {len(edges(tables))} relationships)")
        return

    keep = read_drawio(args.out)[2] if os.path.isfile(args.out) else {}
    to_xml(tables, layout(tables, keep)).write(args.out, encoding="utf-8", xml_declaration=False)
    kinds = collections.Counter(classify(t) for t in tables.values())
    print(f"wrote {args.out}: {len(tables)} entities ({dict(kinds)}), {len(edges(tables))} relationships")
    if args.markdown:
        with open(args.markdown, "w") as fh:
            fh.write(markdown(tables))
        print(f"wrote {args.markdown}")
    if args.export:
        export(args.out)


if __name__ == "__main__":
    main()