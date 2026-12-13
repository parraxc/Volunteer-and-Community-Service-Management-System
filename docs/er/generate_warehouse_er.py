#!/usr/bin/env python3
"""ER diagram for the data warehouse, generated from warehouse/01_schema.sql (Principle 1).

    python3 docs/er/generate_warehouse_er.py             write docs/er/warehouse.drawio, warehouse.svg
                                                         and warehouse_keys.md
    python3 docs/er/generate_warehouse_er.py --check     compare warehouse.drawio with the schema file;
                                                         exit 1 on drift
    python3 docs/er/generate_warehouse_er.py --export    also export warehouse.png with the draw.io CLI

The diagram is a star schema: the fact table in the middle, the dimensions around it. A column of
the fact table (or of dim_shift) that has the same name as the primary key of a dimension is drawn
as a foreign key to that dimension. The DDL declares no foreign keys (it is a warehouse; the load
guarantees them), so this naming rule is how the relationships are derived.
The .drawio file is the source and is kept in Git; you may drag boxes around in draw.io and
regenerating keeps their positions. The .svg is drawn directly from the same layout.
"""
from __future__ import annotations
import argparse, html, os, re, shutil, subprocess, sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
SCHEMA = os.path.join(ROOT, "warehouse", "01_schema.sql")
REPORTING = os.path.join(ROOT, "warehouse", "05_reporting.sql")
DRAWIO = os.path.join(HERE, "warehouse.drawio")
SVG = os.path.join(HERE, "warehouse.svg")
KEYS = os.path.join(HERE, "warehouse_keys.md")
W, HEAD, ROW, PAD = 270, 30, 18, 10


@dataclass
class Col:
    name: str
    type: str
    pk: bool = False
    null: bool = False
    fk: str = ""


@dataclass
class Table:
    name: str
    cols: list = field(default_factory=list)
    x: int = 0
    y: int = 0

    @property
    def h(self):
        return HEAD + ROW * len(self.cols) + PAD


def split_top(s):
    out, depth, cur = [], 0, ""
    for ch in s:
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        if ch == "," and depth == 0:
            out.append(cur.strip()); cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out


def parse(sql):
    sql = re.sub(r"--[^\n]*", "", sql)
    tables = {}
    for m in re.finditer(r"CREATE\s+(?:OR\s+REPLACE\s+)?TABLE\s+(\w+)\s*\((.*?)\)\s*;", sql, re.S | re.I):
        t = Table(m.group(1))
        table_pk = []
        for item in split_top(m.group(2)):
            mm = re.match(r"PRIMARY\s+KEY\s*\((.*)\)$", item, re.I | re.S)
            if mm:
                table_pk = [c.strip() for c in mm.group(1).split(",")]
                continue
            parts = item.split(None, 2)
            name, rest = parts[0], " ".join(parts[1:])
            typ = re.match(r"(\w+(?:\s*\(\s*\d+\s*(?:,\s*\d+\s*)?\))?)", rest).group(1)
            typ = re.sub(r"\s+", "", typ)
            flags = rest.upper()
            t.cols.append(Col(name, typ, pk="PRIMARY KEY" in flags,
                              null=("NOT NULL" not in flags and "PRIMARY KEY" not in flags)))
        for c in t.cols:
            if c.name in table_pk:
                c.pk = True; c.null = False
        tables[t.name] = t
    return tables


def link(tables):
    """foreign keys by name: a column equal to the sole primary key of a dimension"""
    dims = {n: t for n, t in tables.items() if n.startswith("dim_")}
    key_of = {}
    for n, t in dims.items():
        pks = [c.name for c in t.cols if c.pk]
        if len(pks) == 1:
            key_of[pks[0]] = n
    edges = []
    for n, t in tables.items():
        if n.startswith("dim_") or n.startswith("fact_"):
            for c in t.cols:
                tgt = key_of.get(c.name)
                if tgt and tgt != n:
                    c.fk = tgt
                    edges.append((n, tgt, c.name, c.null))
    return edges


def layout(tables):
    pos = {"dim_date": (360, 20), "dim_volunteer": (20, 250), "fact_assignment": (360, 250),
           "dim_shift": (720, 250), "dim_event": (720, 560), "load_watermark": (20, 640),
           "load_log": (360, 640)}
    extra_y = 20
    for n, t in tables.items():
        if n in pos:
            t.x, t.y = pos[n]
        else:
            t.x, t.y = 1060, extra_y; extra_y += t.h + 30


def label(t):
    rows = []
    for c in t.cols:
        nm = html.escape(c.name)
        if c.pk:
            nm = f"<u>{nm}</u>"
        tag = (" PK" if c.pk else "") + (" FK" if c.fk else "")
        nl = " NULL" if c.null else ""
        rows.append(f"{nm} <font color='#666666'>{html.escape(c.type)}{tag}{nl}</font>")
    return f"<b>{html.escape(t.name)}</b><hr size='1'/>" + "<br/>".join(rows)


def reporting_names():
    if not os.path.exists(REPORTING):
        return []
    return re.findall(r"CREATE\s+(?:OR\s+REPLACE\s+)?TABLE\s+(rpt_\w+)", open(REPORTING).read(), re.I)


def to_drawio(tables, edges, rpts, keep=None):
    keep = keep or {}
    mx = ET.Element("mxfile", host="generate_warehouse_er.py")
    d = ET.SubElement(mx, "diagram", name="Warehouse (DuckDB)", id="warehouse")
    g = ET.SubElement(d, "mxGraphModel", dx="1200", dy="800", grid="1", gridSize="10", page="1",
                      pageWidth="1400", pageHeight="1000")
    root = ET.SubElement(g, "root")
    ET.SubElement(root, "mxCell", id="0")
    ET.SubElement(root, "mxCell", id="1", parent="0")
    for n, t in tables.items():
        x, y = keep.get("t_" + n, (t.x, t.y))
        style = ("rounded=0;whiteSpace=wrap;html=1;align=left;verticalAlign=top;spacingLeft=8;"
                 "fillColor=#fff2cc;strokeColor=#d6b656;" if n.startswith("fact_") else
                 "rounded=0;whiteSpace=wrap;html=1;align=left;verticalAlign=top;spacingLeft=8;"
                 "fillColor=#dae8fc;strokeColor=#6c8ebf;" if n.startswith("dim_") else
                 "rounded=0;whiteSpace=wrap;html=1;align=left;verticalAlign=top;spacingLeft=8;"
                 "fillColor=#f5f5f5;strokeColor=#666666;dashed=1;")
        c = ET.SubElement(root, "mxCell", id="t_" + n, value=label(t), style=style, vertex="1", parent="1")
        ET.SubElement(c, "mxGeometry", {"x": str(x), "y": str(y), "width": str(W), "height": str(t.h), "as": "geometry"})
    i = 0
    for a, b, col, _ in edges:
        i += 1
        e = ET.SubElement(root, "mxCell", id=f"e_{a}_{b}_{col}", value=col,
                          style="endArrow=ERone;endFill=0;startArrow=ERmany;startFill=0;html=1;fontSize=10;",
                          edge="1", parent="1", source="t_" + a, target="t_" + b)
        ET.SubElement(e, "mxGeometry", {"relative": "1", "as": "geometry"})
    if rpts:
        txt = "<b>reporting.duckdb</b><hr size='1'/>built from the warehouse by 05_reporting.sql<br/>" + "<br/>".join(html.escape(r) for r in rpts)
        x, y = keep.get("t_reporting", (1060, 20))
        c = ET.SubElement(root, "mxCell", id="t_reporting", value=txt, vertex="1", parent="1",
                          style="rounded=1;whiteSpace=wrap;html=1;align=left;verticalAlign=top;spacingLeft=8;fillColor=#d5e8d4;strokeColor=#82b366;")
        ET.SubElement(c, "mxGeometry", {"x": str(x), "y": str(y), "width": "300", "height": str(HEAD + ROW * (len(rpts) + 2) + PAD), "as": "geometry"})
    ET.indent(mx)
    return ET.tostring(mx, encoding="unicode")


def saved_positions(path):
    pos = {}
    if os.path.exists(path):
        for c in ET.parse(path).getroot().iter("mxCell"):
            geo = c.find("mxGeometry")
            if c.get("id", "").startswith("t_") and geo is not None and geo.get("x") is not None:
                pos[c.get("id")] = (int(float(geo.get("x"))), int(float(geo.get("y"))))
    return pos


def saved_labels(path):
    return {c.get("id"): c.get("value") for c in ET.parse(path).getroot().iter("mxCell") if c.get("id", "").startswith(("t_", "e_"))}


def to_svg(tables, edges, rpts):
    def plain(t):
        return re.sub(r"<[^>]+>", "", t)
    maxx = max(max(t.x for t in tables.values()) + W + 40, 1060 + 300 + 30)
    maxy = max(t.y + t.h for t in tables.values()) + 40
    o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{maxx}" height="{maxy}" font-family="Helvetica,Arial,sans-serif" font-size="12">',
         '<rect width="100%" height="100%" fill="white"/>']
    def anchor(t, other):
        cx, cy = t.x + W / 2, t.y + t.h / 2
        ox, oy = other.x + W / 2, other.y + other.h / 2
        dx, dy = ox - cx, oy - cy
        if abs(dx) * t.h > abs(dy) * W:
            return (t.x + W if dx > 0 else t.x, cy), (1 if dx > 0 else -1, 0)
        return (cx, t.y + t.h if dy > 0 else t.y), (0, 1 if dy > 0 else -1)
    for a, b, col, null in edges:
        ta, tb = tables[a], tables[b]
        (x1, y1), d1 = anchor(ta, tb)
        (x2, y2), d2 = anchor(tb, ta)
        o.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="#333" stroke-width="1.4"/>')
        # crow's foot (many) at the fact end
        fx, fy = d1; px, py = -fy, fx
        bx, by = x1 + fx * 14, y1 + fy * 14
        for s in (-1, 0, 1):
            o.append(f'<line x1="{bx}" y1="{by}" x2="{x1 + px * 8 * s}" y2="{y1 + py * 8 * s}" stroke="#333" stroke-width="1.4"/>')
        # one (|) at the dimension end
        gx, gy = d2; qx, qy = -gy, gx
        cx2, cy2 = x2 + gx * 12, y2 + gy * 12
        o.append(f'<line x1="{cx2 + qx * 7}" y1="{cy2 + qy * 7}" x2="{cx2 - qx * 7}" y2="{cy2 - qy * 7}" stroke="#333" stroke-width="1.8"/>')
        lx, ly = x2 + (x1 - x2) * 0.42, y2 + (y1 - y2) * 0.42
        o.append(f'<text x="{lx}" y="{ly - 5}" text-anchor="middle" font-size="10" fill="white" stroke="white" stroke-width="4">{html.escape(col)}</text>')
        o.append(f'<text x="{lx}" y="{ly - 5}" text-anchor="middle" font-size="10" fill="#444">{html.escape(col)}</text>')
    for n, t in tables.items():
        fill, stroke = (("#fff2cc", "#d6b656") if n.startswith("fact_") else ("#dae8fc", "#6c8ebf") if n.startswith("dim_") else ("#f5f5f5", "#666"))
        dash = ' stroke-dasharray="5,3"' if not n.startswith(("fact_", "dim_")) else ""
        o.append(f'<rect x="{t.x}" y="{t.y}" width="{W}" height="{t.h}" fill="{fill}" stroke="{stroke}" stroke-width="1.5"{dash}/>')
        o.append(f'<text x="{t.x + 8}" y="{t.y + 20}" font-weight="bold" font-size="13">{html.escape(n)}</text>')
        o.append(f'<line x1="{t.x}" y1="{t.y + HEAD - 2}" x2="{t.x + W}" y2="{t.y + HEAD - 2}" stroke="{stroke}"/>')
        for i, c in enumerate(t.cols):
            yy = t.y + HEAD + 13 + i * ROW
            deco = ' text-decoration="underline"' if c.pk else ""
            tag = (" PK" if c.pk else "") + (" FK" if c.fk else "") + (" NULL" if c.null else "")
            o.append(f'<text x="{t.x + 8}" y="{yy}"{deco}>{html.escape(c.name)}</text>')
            o.append(f'<text x="{t.x + 150}" y="{yy}" fill="#666">{html.escape(c.type + tag)}</text>')
    if rpts:
        x, y = 1060, 20
        h = HEAD + ROW * (len(rpts) + 2) + PAD
        o.append(f'<rect x="{x}" y="{y}" width="300" height="{h}" rx="8" fill="#d5e8d4" stroke="#82b366" stroke-width="1.5"/>')
        o.append(f'<text x="{x + 8}" y="{y + 20}" font-weight="bold" font-size="13">reporting.duckdb</text>')
        o.append(f'<text x="{x + 8}" y="{y + 44}" fill="#555">built from the warehouse by 05_reporting.sql</text>')
        for i, r in enumerate(rpts):
            o.append(f'<text x="{x + 8}" y="{y + 64 + i * ROW}">{html.escape(r)}</text>')
    o.append("</svg>")
    return "\n".join(o)


def keys_md(tables, edges):
    out = ["# Warehouse keys and relationships", "",
           "Generated by `docs/er/generate_warehouse_er.py` from `warehouse/01_schema.sql`.", "",
           "| Table | Primary key | Foreign keys (by name) | Columns |", "|---|---|---|---|"]
    for n, t in tables.items():
        pk = ", ".join(c.name for c in t.cols if c.pk) or "none"
        fk = ", ".join(f"{c.name} -> {c.fk}" for c in t.cols if c.fk) or "none"
        out.append(f"| {n} | {pk} | {fk} | {len(t.cols)} |")
    return "\n".join(out) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--export", action="store_true")
    a = ap.parse_args()
    tables = parse(open(SCHEMA).read())
    edges = link(tables)
    layout(tables)
    rpts = reporting_names()
    xml = to_drawio(tables, edges, rpts, saved_positions(DRAWIO))
    if a.check:
        if not os.path.exists(DRAWIO):
            print("DRIFT: warehouse.drawio does not exist"); return 1
        want = saved_labels_from_text(xml)
        have = saved_labels(DRAWIO)
        bad = sorted(k for k in set(want) | set(have) if want.get(k) != have.get(k))
        if bad:
            print("DRIFT between warehouse.drawio and warehouse/01_schema.sql:", ", ".join(bad)); return 1
        print(f"warehouse diagram matches the schema ({len(tables)} tables, {len(edges)} relationships)"); return 0
    open(DRAWIO, "w").write(xml)
    open(SVG, "w").write(to_svg(tables, edges, rpts))
    open(KEYS, "w").write(keys_md(tables, edges))
    print(f"wrote {DRAWIO}, {SVG}, {KEYS}  ({len(tables)} tables, {len(edges)} relationships)")
    if a.export:
        cli = shutil.which("drawio") or "/Applications/draw.io.app/Contents/MacOS/draw.io"
        if os.path.exists(cli) or shutil.which("drawio"):
            subprocess.run([cli, "-x", "-f", "png", "-s", "2", "-o", os.path.join(HERE, "warehouse.png"), DRAWIO], check=False)
        else:
            print("draw.io CLI not found; open warehouse.drawio in draw.io and export PNG, or use warehouse.svg")
    return 0


def saved_labels_from_text(xml):
    return {c.get("id"): c.get("value") for c in ET.fromstring(xml).iter("mxCell") if c.get("id", "").startswith(("t_", "e_"))}


if __name__ == "__main__":
    sys.exit(main())
