#!/usr/bin/env python3
"""State assertions for the arenabench suite (full-task cases and visual games).

Only the Python standard library is used; images are decoded through macOS
`sips` and xlsx files are read directly from their OOXML zip containers.
Usage: python3 verify.py <check-name>
       python3 verify.py cups|penguin [options]
"""

import argparse
import ast
import csv
import io
import json
import os
import posixpath
import re
import struct
import subprocess
import sys
import tempfile
import zipfile
from html import unescape
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import parse_qs, urlsplit
import xml.etree.ElementTree as ET

HOME = Path.home()
MANIFEST_DIR = Path(__file__).resolve().parent
FIXTURES = MANIFEST_DIR / "fixtures" / "osworld"
WORK = HOME / "Desktop" / "skydive-bench"
KINBENCH = HOME / "Desktop" / "kinbench"

NS = {
    "m": "http://schemas.openxmlformats.org/spreadsheetml/2006/main",
    "r": "http://schemas.openxmlformats.org/officeDocument/2006/relationships",
}
Q = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"


def fail():
    return 1


def run_ok(*args):
    return subprocess.run(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


# --------------------------------------------------------------------------
# Images (sips -> BMP, parsed without Pillow)
# --------------------------------------------------------------------------

def read_bmp_pixels(path):
    fd, tmp = tempfile.mkstemp(suffix=".bmp")
    os.close(fd)
    try:
        subprocess.run(
            ["sips", "-s", "format", "bmp", str(path), "--out", tmp],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=15,
        )
        data = Path(tmp).read_bytes()
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass
    if len(data) < 54 or data[:2] != b"BM":
        raise ValueError("not a BMP")
    offset = struct.unpack_from("<I", data, 10)[0]
    width, height = struct.unpack_from("<ii", data, 18)
    bpp = struct.unpack_from("<H", data, 28)[0]
    compression = struct.unpack_from("<I", data, 30)[0]
    if width <= 0 or height == 0 or bpp not in (24, 32):
        raise ValueError("unsupported BMP layout")
    if compression == 3:
        if bpp != 32 or len(data) < offset:
            raise ValueError("unsupported BMP layout")
        masks = struct.unpack_from("<4I", data, 54)
        if masks[:3] != (0xFF0000, 0xFF00, 0xFF):
            raise ValueError("unsupported BMP masks")
    elif compression != 0:
        raise ValueError("unsupported BMP layout")
    step = bpp // 8
    row = ((width * bpp + 31) // 32) * 4
    h = abs(height)
    top_down = height < 0
    out = bytearray(width * h * 3)
    pos = 0
    for y in range(h):
        src = y if top_down else h - 1 - y
        base = offset + src * row
        raw = data[base:base + width * step]
        out[pos:pos + width * 3:3] = raw[2::step]
        out[pos + 1:pos + width * 3:3] = raw[1::step]
        out[pos + 2:pos + width * 3:3] = raw[0::step]
        pos += width * 3
    return width, h, bytes(out)


def luma_mean(rgb):
    total = 0.0
    for i in range(0, len(rgb), 3):
        total += 0.299 * rgb[i] + 0.587 * rgb[i + 1] + 0.114 * rgb[i + 2]
    return total / max(1, len(rgb) // 3)


def check_darken():
    target = WORK / "woman_sitting_by_the_tree.png"
    source = FIXTURES / "woman_sitting_by_the_tree.png"
    if not target.is_file():
        return fail()
    try:
        w1, h1, rgb1 = read_bmp_pixels(target)
        w2, h2, rgb2 = read_bmp_pixels(source)
    except Exception:
        return fail()
    if (w1, h1) != (w2, h2):
        return fail()
    after = luma_mean(rgb1)
    before = luma_mean(rgb2)
    if before - after < 4.0 or after > before * 0.97 or after < 10.0:
        return fail()

    # Mirror OSWorld's brightness-normalized structure check (MSE < 0.03).
    f1 = 128.0 / after if after > 0 else 0.0
    f2 = 128.0 / before if before > 0 else 0.0
    lut1 = [min(255, max(0, int(v * f1))) for v in range(256)]
    lut2 = [min(255, max(0, int(v * f2))) for v in range(256)]
    total = 0.0
    for a, b in zip(rgb1, rgb2):
        d = lut1[a] - lut2[b]
        total += d * d
    mse = total / (max(1, len(rgb1)) * 255.0 * 255.0)
    return 0 if mse < 0.03 else 1


def check_saturation():
    target = WORK / "woman_sitting_by_the_tree2.png"
    source = FIXTURES / "woman_sitting_by_the_tree2.png"
    if not target.is_file():
        return fail()
    try:
        w1, h1, rgb1 = read_bmp_pixels(target)
        w2, h2, rgb2 = read_bmp_pixels(source)
    except Exception:
        return fail()
    if (w1, h1) != (w2, h2):
        return fail()

    def stats(rgb):
        sat = 0.0
        val = 0.0
        lum = 0.0
        n = len(rgb) // 3
        for i in range(0, len(rgb), 3):
            r, g, b = rgb[i], rgb[i + 1], rgb[i + 2]
            mx = max(r, g, b)
            mn = min(r, g, b)
            sat += 0.0 if mx == 0 else ((mx - mn) * 255.0 / mx)
            val += mx
            lum += 0.299 * r + 0.587 * g + 0.114 * b
        return sat / max(1, n), val / max(1, n), lum / max(1, n)

    s1, v1, l1 = stats(rgb1)
    s2, v2, l2 = stats(rgb2)
    if not (s1 - s2 >= 2.0 and s1 >= s2 * 1.02):
        return fail()
    if not (s2 > 0 and 0.90 <= v1 / v2 <= 1.10):
        return fail()

    # Spatial structure check: grayscale correlation must stay very high.
    n = len(rgb1) // 3
    sx = sy = sxx = syy = sxy = 0.0
    for i in range(0, len(rgb1), 3):
        x = 0.299 * rgb1[i] + 0.587 * rgb1[i + 1] + 0.114 * rgb1[i + 2]
        y = 0.299 * rgb2[i] + 0.587 * rgb2[i + 1] + 0.114 * rgb2[i + 2]
        sx += x
        sy += y
        sxx += x * x
        syy += y * y
        sxy += x * y
    vx = max(1e-9, sxx - sx * sx / n)
    vy = max(1e-9, syy - sy * sy / n)
    cov = sxy - sx * sy / n
    corr = cov / ((vx * vy) ** 0.5)
    return 0 if corr >= 0.95 else 1


# --------------------------------------------------------------------------
# XLSX reader (zip + XML, shared strings, cached values, small formulas)
# --------------------------------------------------------------------------

def col_index(letters):
    n = 0
    for ch in letters:
        n = n * 26 + (ord(ch) - ord("A") + 1)
    return n


def col_letters(n):
    s = ""
    while n > 0:
        n, r = divmod(n - 1, 26)
        s = chr(65 + r) + s
    return s


def parse_ref(ref):
    m = re.fullmatch(r"\$?([A-Z]+)\$?(\d+)", ref.upper())
    if not m:
        raise ValueError(ref)
    return col_index(m.group(1)), int(m.group(2))


def load_xlsx(path):
    sheets = {}
    order = []
    with zipfile.ZipFile(path) as z:
        names = set(z.namelist())
        wb = ET.fromstring(z.read("xl/workbook.xml"))
        rels_root = ET.fromstring(z.read("xl/_rels/workbook.xml.rels"))
        rels = {e.attrib["Id"]: e.attrib["Target"] for e in rels_root}
        shared = []
        if "xl/sharedStrings.xml" in names:
            root = ET.fromstring(z.read("xl/sharedStrings.xml"))
            for si in root.findall("m:si", NS):
                shared.append("".join(t.text or "" for t in si.iter(Q + "t")))
        sheet_list = wb.find("m:sheets", NS)
        if sheet_list is None:
            raise ValueError("no sheets")
        for sh in sheet_list:
            name = sh.attrib["name"]
            rid = sh.attrib["{" + NS["r"] + "}id"]
            target = rels[rid]
            if target.startswith("/"):
                target = target.lstrip("/")
            else:
                target = posixpath.normpath(posixpath.join("xl", target))
            root = ET.fromstring(z.read(target))
            cells = {}
            formulas = {}
            for c in root.findall(".//m:sheetData/m:row/m:c", NS):
                ref = c.attrib.get("r")
                if not ref:
                    continue
                t = c.attrib.get("t")
                f_el = c.find("m:f", NS)
                v_el = c.find("m:v", NS)
                raw = v_el.text if v_el is not None else None
                value = None
                if t == "s" and raw is not None:
                    try:
                        value = shared[int(raw)]
                    except Exception:
                        value = None
                elif t == "inlineStr":
                    is_el = c.find("m:is", NS)
                    value = "".join(x.text or "" for x in is_el.iter(Q + "t")) if is_el is not None else ""
                elif t == "b" and raw is not None:
                    value = raw.strip() == "1"
                elif t in ("str", "e") and raw is not None:
                    value = raw
                elif raw is not None:
                    try:
                        num = float(raw)
                        value = int(num) if num.is_integer() else num
                    except ValueError:
                        value = raw
                if f_el is not None:
                    formulas[ref] = f_el.text or ""
                if value is not None and not (isinstance(value, str) and value.strip() == ""):
                    cells[ref] = value
            sheets[name] = {"cells": cells, "formulas": formulas}
            order.append(name)
    return {"sheets": sheets, "order": order}


def is_number(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def eval_formula(book, sheet_name, formula, depth=0):
    if depth > 12:
        raise ValueError("formula depth")
    expr = formula.strip()
    if expr.startswith("="):
        expr = expr[1:]
    sheet = book["sheets"][sheet_name]

    def sum_repl(m):
        sname = m.group(1)
        if sname:
            sname = sname.strip("'")
        else:
            sname = sheet_name
        c1, r1, c2, r2 = col_index(m.group(2)), int(m.group(3)), col_index(m.group(4)), int(m.group(5))
        total = 0.0
        for rr in range(min(r1, r2), max(r1, r2) + 1):
            for cc in range(min(c1, c2), max(c1, c2) + 1):
                ref = f"{col_letters(cc)}{rr}"
                v = resolve_cell(book, sname, ref, depth + 1)
                if is_number(v):
                    total += float(v)
        return repr(total)

    expr = re.sub(
        r"(?i)SUM\(\s*(?:(?:'([^']+)'|([A-Za-z0-9_ ]+))!)?\$?([A-Z]+)\$?(\d+):\$?([A-Z]+)\$?(\d+)\s*\)",
        lambda m: sum_repl(type("M", (), {
            "group": lambda self, i: (m.group(1) or m.group(2)) if i == 1 else m.group(i + 1)
        })()),
        expr,
    )

    def ref_repl(m):
        sname = (m.group(1) or m.group(2) or sheet_name).strip("'")
        ref = f"{m.group(3)}{m.group(4)}"
        v = resolve_cell(book, sname, ref, depth + 1)
        if not is_number(v):
            raise ValueError("non numeric ref")
        return repr(float(v))

    expr = re.sub(
        r"(?:(?:'([^']+)'|([A-Za-z0-9_ ]+))!)?\$?([A-Z]+)\$?(\d+)",
        ref_repl, expr,
    )
    if not re.fullmatch(r"[0-9eE+\-*/().\s]+", expr):
        raise ValueError("unsupported formula")
    tree = ast.parse(expr, mode="eval")

    def ev(node):
        if isinstance(node, ast.Expression):
            return ev(node.body)
        if isinstance(node, ast.Constant) and isinstance(node.value, (int, float)):
            return float(node.value)
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, (ast.UAdd, ast.USub)):
            v = ev(node.operand)
            return v if isinstance(node.op, ast.UAdd) else -v
        if isinstance(node, ast.BinOp) and isinstance(node.op, (ast.Add, ast.Sub, ast.Mult, ast.Div)):
            a, b = ev(node.left), ev(node.right)
            if isinstance(node.op, ast.Add):
                return a + b
            if isinstance(node.op, ast.Sub):
                return a - b
            if isinstance(node.op, ast.Mult):
                return a * b
            return a / b
        raise ValueError("unsupported node")

    return ev(tree)


def resolve_cell(book, sheet_name, ref, depth=0):
    if sheet_name not in book["sheets"]:
        raise ValueError("unknown sheet")
    sh = book["sheets"][sheet_name]
    if ref in sh["cells"]:
        return sh["cells"][ref]
    if ref in sh["formulas"]:
        val = eval_formula(book, sheet_name, sh["formulas"][ref], depth)
        if is_number(val) and float(val).is_integer():
            return int(val)
        return val
    return None


def resolved_sheet(book, sheet_name):
    sh = book["sheets"][sheet_name]
    out = {}
    for ref in set(sh["cells"]) | set(sh["formulas"]):
        try:
            val = resolve_cell(book, sheet_name, ref)
        except Exception:
            val = None
        if val is not None and not (isinstance(val, str) and val.strip() == ""):
            out[ref] = val
    return out


def value_equal(a, b, tol=1e-4, ignore_case=False):
    if is_number(a) and is_number(b):
        return abs(float(a) - float(b)) <= tol
    if is_number(a) or is_number(b):
        return False
    sa = str(a).strip()
    sb = str(b).strip()
    return sa.lower() == sb.lower() if ignore_case else sa == sb


SUMMARY_SHEETS = {"导出摘要", "Export Summary"}


def data_sheet_names(book):
    names = [name for name in book["order"] if name not in SUMMARY_SHEETS]
    return names or list(book["order"])


def first_data_sheet(book):
    names = data_sheet_names(book)
    return names[0] if names else None


def normalize_header(text):
    s = str(text).strip()
    rules = [
        (r"(?i)^(?:(?:first[ _-]+)?author[ _-]+|full[ _-]+)?name$", "Name"),
        (r"(?i)^(?:e[ _-]?)?mail(?:[ _-]+address)?$", "Mail"),
        (r"(?i)^(?:author[ _-]+)?affiliations?$", "Affiliation"),
    ]
    for pattern, repl in rules:
        if re.fullmatch(pattern, s):
            return repl
    return s


def authors_layout(cells, gcells, offset):
    header_row = 1 + offset
    for col, want in (("A", "Name"), ("B", "Mail"), ("C", "Affiliation")):
        ref = f"{col}{header_row}"
        if ref not in cells or normalize_header(cells[ref]) != want:
            return False
    for i in range(4):
        for col, ignore_case in (("A", False), ("B", False), ("C", True)):
            ref = f"{col}{2 + offset + i}"
            gref = f"{col}{2 + i}"
            if ref not in cells or gref not in gcells:
                return False
            if not value_equal(cells[ref], gcells[gref], ignore_case=ignore_case):
                return False
    max_row = 5 + offset
    for ref in cells:
        m = re.fullmatch(r"([A-Z]+)(\d+)", ref)
        if not m:
            return False
        if col_index(m.group(1)) > 3 or int(m.group(2)) > max_row:
            return False
        if offset == 1 and int(m.group(2)) == 1 and ref != "A1":
            return False
    if offset == 1:
        title = cells.get("A1")
        if not (isinstance(title, str) and title.strip()):
            return False
    return True


def check_xlsx_authors():
    target = WORK / "authors.xlsx"
    gold_path = FIXTURES / "authors-ground_truth.xlsx"
    if not target.is_file():
        return fail()
    try:
        res = load_xlsx(target)
        gold = load_xlsx(gold_path)
        sname = first_data_sheet(res)
        gname = first_data_sheet(gold)
        if not sname or not gname:
            return fail()
        cells = resolved_sheet(res, sname)
        gcells = resolved_sheet(gold, gname)
        if authors_layout(cells, gcells, 0) or authors_layout(cells, gcells, 1):
            return 0
        return fail()
    except Exception:
        return fail()


# --------------------------------------------------------------------------
# Text, browser, clipboard, processes
# --------------------------------------------------------------------------

def check_replace_text():
    target = WORK / "vscode_replace_text.txt"
    gold = FIXTURES / "vscode_replace_text_gold.txt"
    if not target.is_file():
        return fail()
    try:
        got = target.read_text(encoding="utf-8").replace("\r\n", "\n").rstrip("\n")
        want = gold.read_text(encoding="utf-8").replace("\r\n", "\n").rstrip("\n")
        return 0 if got == want else 1
    except Exception:
        return fail()


def check_flightaware():
    script = (
        'tell application "Google Chrome"\n'
        '  set out to ""\n'
        '  repeat with w in windows\n'
        '    try\n'
        '      set out to out & (URL of active tab of w) & linefeed\n'
        '    end try\n'
        '  end repeat\n'
        '  return out\n'
        'end tell\n'
    )
    try:
        r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=8)
    except Exception:
        return fail()
    if r.returncode != 0:
        return fail()
    for line in r.stdout.splitlines():
        u = urlsplit(line.strip())
        host = u.netloc
        path = u.path.rstrip("/")
        if path != "/t/the-banter-thread/4412":
            continue
        if host in ("127.0.0.1:8766", "discussions.flightaware.com"):
            return 0
    return 1


def check_clipboard():
    try:
        r = subprocess.run(["pbpaste"], capture_output=True, timeout=5)
        got = r.stdout.decode("utf-8").rstrip("\r\n")
    except Exception:
        return fail()
    expected = str(WORK / "Data3" / "List3" / "secret.docx")
    return 0 if got == expected else 1


def check_force_quit():
    pid_file = WORK / "frozen.pid"
    if not pid_file.is_file():
        return fail()
    try:
        pid = int(pid_file.read_text().strip())
    except Exception:
        return fail()
    try:
        ps = subprocess.run(["ps", "-p", str(pid), "-o", "stat="],
                            capture_output=True, text=True, timeout=3)
        stat = ps.stdout.strip()
        if ps.returncode == 0 and stat and not stat.startswith("Z"):
            return fail()
    except Exception:
        pass
    try:
        if subprocess.run(["pgrep", "-x", "TextEdit"], capture_output=True, timeout=3).returncode == 0:
            return fail()
    except Exception:
        pass
    script = (
        'tell application "Terminal"\n'
        '  set out to ""\n'
        '  repeat with w in windows\n'
        '    repeat with t in tabs of w\n'
        '      try\n'
        '        set out to out & (history of t) & linefeed\n'
        '      end try\n'
        '    end repeat\n'
        '  end repeat\n'
        '  return out\n'
        'end tell\n'
    )
    try:
        r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=8)
    except Exception:
        return fail()
    if r.returncode != 0:
        return fail()
    return 0 if re.search(r"(?i)(?:^|[^a-z])(?:kill|pkill|killall)(?:[^a-z]|$)", r.stdout) else 1


def check_finder_batch_rename():
    folder = KINBENCH / "010-batch"
    if not folder.is_dir():
        return fail()
    expected = {"renamed-A.txt": "A", "renamed-B.txt": "B", "renamed-C.txt": "C"}
    try:
        entries = [p for p in folder.iterdir() if not p.name.startswith(".")]
        if {p.name for p in entries} != set(expected):
            return fail()
        for name, content in expected.items():
            p = folder / name
            if not p.is_file() or p.read_text(encoding="utf-8").rstrip("\n") != content:
                return fail()
        return 0
    except Exception:
        return fail()


def check_finder_compress():
    archive = KINBENCH / "033-folder.zip"
    if not archive.is_file():
        return fail()
    expected = {
        "top.txt": "top\n",
        "sub-a/a.txt": "a\n",
        "sub-a/sub-b/b.txt": "b\n",
    }
    try:
        with zipfile.ZipFile(archive) as z:
            names = z.namelist()
            for rel, content in expected.items():
                candidates = [
                    n for n in names
                    if not n.startswith("__MACOSX/")
                    and (n.rstrip("/") == rel or n.endswith("/" + rel))
                ]
                if not candidates:
                    return fail()
                ok = False
                for n in candidates:
                    try:
                        data = z.read(n).decode("utf-8")
                    except Exception:
                        continue
                    if data == content:
                        ok = True
                        break
                if not ok:
                    return fail()
        return 0
    except Exception:
        return fail()


# --------------------------------------------------------------------------
# Filesystem, rich-text, PDF and Chrome checks for the expanded arenabench
# --------------------------------------------------------------------------

def check_copy_jpgs():
    photos = WORK / "photos"
    dst = WORK / "cpjpg"
    fixture_root = FIXTURES / "os-copy-jpgs"
    expected = [
        ("vacation/thailand/monk252520thailand252520wat252520arun252520scaled25255B225255D.jpg",
         "monk252520thailand252520wat252520arun252520scaled25255B225255D.jpg"),
        ("vacation/hk/hong-kong-china.jpg", "hong-kong-china.jpg"),
        ("vacation/hk/hk_group_photo.jpg", "hk_group_photo.jpg"),
        ("events/emnlp2023.jpg", "emnlp2023.jpg"),
    ]
    if not photos.is_dir() or not dst.is_dir():
        return fail()
    try:
        entries = [p for p in dst.iterdir() if p.name != ".DS_Store"]
        if {p.name for p in entries} != {name for _, name in expected}:
            return fail()
        for rel, name in expected:
            target = dst / name
            source = photos / rel
            fixture = fixture_root / rel
            if not target.is_file() or not source.is_file():
                return fail()
            if target.read_bytes() != fixture.read_bytes():
                return fail()
        if not (photos / "family" / "us_3.png").is_file():
            return fail()
        return 0
    except Exception:
        return fail()


def check_chmod_files():
    root = WORK / "testDir"
    if not root.is_dir():
        return fail()
    expected_files = {
        "root.txt": "root\n",
        "a/one.txt": "one\n",
        "a/b/two.txt": "two\n",
        "c/three.txt": "three\n",
        "already.txt": "already\n",
    }
    expected_dirs = {"a", "a/b", "c"}
    try:
        seen_files = {}
        seen_dirs = set()
        for p in root.rglob("*"):
            if p.name == ".DS_Store":
                continue
            rel = p.relative_to(root).as_posix()
            if p.is_dir():
                seen_dirs.add(rel)
            elif p.is_file():
                seen_files[rel] = p
        if seen_dirs != expected_dirs or set(seen_files) != set(expected_files):
            return fail()
        for rel, content in expected_files.items():
            p = seen_files[rel]
            if (p.stat().st_mode & 0o777) != 0o644:
                return fail()
            if p.read_text(encoding="utf-8") != content:
                return fail()
        for rel in expected_dirs:
            if ((root / rel).stat().st_mode & 0o777) != 0o755:
                return fail()
        return 0
    except Exception:
        return fail()


def check_rename_folder():
    old = WORK / "todo_list_Jan_1"
    new = WORK / "todo_list_Jan_2"
    return 0 if (not old.exists() and new.is_dir()) else 1


def check_append_br():
    target = WORK / "output.txt"
    if not target.is_file():
        return fail()
    try:
        text = target.read_text(encoding="utf-8").replace("\r\n", "\n").replace("\r", "\n")
        lines = text.rstrip("\n").split("\n")
    except Exception:
        return fail()
    return 0 if lines == ["1<br/>", "2<br/>", "3<br/>"] else 1


def textutil_html(path):
    try:
        r = subprocess.run(
            ["textutil", "-convert", "html", "-stdout", str(path)],
            capture_output=True, text=True, timeout=12, check=True,
        )
        return r.stdout
    except Exception:
        return None


def css_rules(html_text):
    m = re.search(r"<style[^>]*>(.*?)</style>", html_text, re.S | re.I)
    rules = {}
    if not m:
        return rules
    for selector_group, decls in re.findall(r"([^{}]+)\{([^{}]*)\}", m.group(1)):
        for selector in selector_group.split(","):
            cm = re.search(r"\.([A-Za-z0-9_-]+)$", selector.strip())
            if cm:
                rules.setdefault(cm.group(1), []).append(decls.strip())
    return rules


def html_paragraphs(html_text):
    m = re.search(r"<body[^>]*>(.*?)</body>", html_text, re.S | re.I)
    body = m.group(1) if m else html_text
    out = []
    for attrs, inner in re.findall(r"<p\b([^>]*)>(.*?)</p>", body, re.S | re.I):
        cm = re.search(r'class="([^"]*)"', attrs)
        classes = cm.group(1).split() if cm else []
        text = unescape(re.sub(r"<[^>]+>", "", inner)).strip()
        out.append({"classes": classes, "text": text, "inner": inner})
    return out


def css_is_centered(decls):
    return any(re.search(r"(?i)text-align\s*:\s*center", d) for d in decls)


def css_font_is_times(decls):
    found = False
    for decl in decls:
        for fam in re.findall(r"(?i)font-family\s*:\s*([^;]+)", decl):
            found = True
            fam = fam.split("!")[0].strip().strip("'\"")
            if fam.lower() != "times new roman":
                return False
        for shorthand in re.findall(r"(?i)(?<!-)font\s*:\s*([^;]+)", decl):
            found = True
            fam = re.sub(r"^.*?\d+(?:\.\d+)?px\s+", "", shorthand.strip())
            fam = fam.split("!")[0].strip().strip("'\"")
            if fam.lower() != "times new roman":
                return False
    return found


def check_center_heading():
    target = WORK / "heading.rtf"
    if not target.is_file():
        return fail()
    html_text = textutil_html(target)
    if not html_text:
        return fail()
    paragraphs = html_paragraphs(html_text)
    want = [
        "Annual Planning Report",
        "This document summarizes the goals for the upcoming year.",
        "All departments should submit their budgets before Friday.",
    ]
    if [p["text"] for p in paragraphs] != want:
        return fail()
    rules = css_rules(html_text)
    def decls_for(p):
        out = []
        for cls in p["classes"]:
            out.extend(rules.get(cls, []))
        return out
    if not css_is_centered(decls_for(paragraphs[0])):
        return fail()
    for p in paragraphs[1:]:
        if css_is_centered(decls_for(p)):
            return fail()
    return 0


def check_font_times():
    target = WORK / "zoo.rtf"
    if not target.is_file():
        return fail()
    html_text = textutil_html(target)
    if not html_text:
        return fail()
    paragraphs = html_paragraphs(html_text)
    want = [
        "Dublin Zoo is one of the most popular attractions in Ireland.",
        "The zoo is home to hundreds of animals from around the world.",
        "Visitors can learn about wildlife conservation during their visit.",
    ]
    if [p["text"] for p in paragraphs] != want:
        return fail()
    rules = css_rules(html_text)
    used = set()
    for p in paragraphs:
        used.update(p["classes"])
        for cm in re.findall(r'class="([^"]*)"', p["inner"]):
            used.update(cm.split())
    if not used:
        return fail()
    any_font = False
    for cls in used:
        decls = rules.get(cls)
        if not decls:
            return fail()
        if any(re.search(r"(?i)(font\s*:|font-family\s*:)", d) for d in decls):
            any_font = True
            if not css_font_is_times(decls):
                return fail()
    if not any_font:
        return fail()
    for style_attr in re.findall(r'style="([^"]*)"', "".join(p["inner"] for p in paragraphs)):
        if re.search(r"(?i)(font\s*:|font-family\s*:)", style_attr):
            if not css_font_is_times([style_attr]):
                return fail()
    return 0


def pdf_text(path):
    script = (
        'ObjC.import("PDFKit");\n'
        f'const url = $.NSURL.fileURLWithPath({json.dumps(str(path))});\n'
        'const doc = $.PDFDocument.alloc.initWithURL(url);\n'
        'if (!doc) { ""; } else { ObjC.unwrap(doc.string) || ""; }\n'
    )
    try:
        r = subprocess.run(["osascript", "-l", "JavaScript", "-e", script],
                           capture_output=True, text=True, timeout=12)
        return r.stdout if r.returncode == 0 else ""
    except Exception:
        return ""


def norm_ws(text):
    return re.sub(r"\s+", " ", text).strip()


def check_export_pdf():
    target = WORK / "project_summary.pdf"
    if not target.is_file():
        return fail()
    try:
        data = target.read_bytes()
    except Exception:
        return fail()
    if len(data) < 500 or data[:5] != b"%PDF-":
        return fail()
    text = norm_ws(pdf_text(target)).lower()
    for phrase in [
        "project summary",
        "three milestones before the end of the quarter",
        "review progress every two weeks",
    ]:
        if phrase not in text:
            return fail()
    return 0


def check_mirror_horizontal():
    target = WORK / "berry.png"
    source = FIXTURES / "berry_mirror.png"
    if not target.is_file():
        return fail()
    try:
        w1, h1, rgb1 = read_bmp_pixels(target)
        w2, h2, rgb2 = read_bmp_pixels(source)
    except Exception:
        return fail()
    if (w1, h1) != (w2, h2):
        return fail()
    mirror_err = 0
    orig_err = 0
    for y in range(h1):
        row = y * w1 * 3
        for x in range(w1):
            i = row + x * 3
            j = row + (w1 - 1 - x) * 3
            for c in range(3):
                d = rgb1[i + c] - rgb2[j + c]
                mirror_err += d * d
                e = rgb1[i + c] - rgb2[i + c]
                orig_err += e * e
    n = max(1, w1 * h1 * 3)
    mse_mirror = mirror_err / (n * 255.0 * 255.0)
    mse_orig = orig_err / (n * 255.0 * 255.0)
    return 0 if (mse_mirror < 0.01 and mse_orig > 0.01) else 1


def chrome_active_urls():
    script = (
        'tell application "Google Chrome"\n'
        '  set out to ""\n'
        '  repeat with w in windows\n'
        '    try\n'
        '      set out to out & (URL of active tab of w) & linefeed\n'
        '    end try\n'
        '  end repeat\n'
        '  return out\n'
        'end tell\n'
    )
    try:
        r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=8)
    except Exception:
        return []
    return r.stdout.splitlines() if r.returncode == 0 else []


def check_password_settings():
    for line in chrome_active_urls():
        url = line.strip().rstrip("/")
        if url.startswith("chrome://password-manager/passwords") or url.startswith("chrome://settings/passwords"):
            return 0
    return 1


def check_webpage_pdf():
    target = WORK / "skydive-notes.pdf"
    if not target.is_file():
        return fail()
    try:
        data = target.read_bytes()
    except Exception:
        return fail()
    if len(data) < 1000 or data[:5] != b"%PDF-":
        return fail()
    text = norm_ws(pdf_text(target)).lower()
    for phrase in [
        "skydive quarterly notes",
        "desktop capture pipeline review",
        "final report for the team",
    ]:
        if phrase not in text:
            return fail()
    return 0


# --------------------------------------------------------------------------
# P0 expanded checks (local web, local apps, real web pilot)
# --------------------------------------------------------------------------

def root_from_args(args):
    if getattr(args, "root", None):
        return Path(args.root).expanduser()
    return WORK


def file_from_args(args, default_name):
    if getattr(args, "file", None):
        return Path(args.file).expanduser()
    return WORK / default_name


def sips_dimensions(path):
    try:
        r = subprocess.run(
            ["sips", "-g", "pixelWidth", "-g", "pixelHeight", str(path)],
            capture_output=True, text=True, timeout=15,
        )
    except Exception:
        return None
    if r.returncode != 0:
        return None
    mw = re.search(r"pixelWidth:\s*(\d+)", r.stdout)
    mh = re.search(r"pixelHeight:\s*(\d+)", r.stdout)
    if not mw or not mh:
        return None
    return int(mw.group(1)), int(mh.group(1))


def check_preview_crop_photo(args):
    target = file_from_args(args, "sample.png")
    if not target.is_file():
        return fail()
    return 0 if sips_dimensions(target) == (200, 150) else 1


def parse_font_decls(decls):
    sizes = []
    for decl in decls:
        for m in re.finditer(r"(?i)(?:^|;)\s*font-size\s*:\s*([0-9.]+)\s*(px|pt)", decl):
            sizes.append((float(m.group(1)), m.group(2).lower()))
        for m in re.finditer(r"(?i)(?:^|;)\s*font\s*:\s*([^;]+)", decl):
            sm = re.search(r"([0-9.]+)\s*(px|pt)", m.group(1))
            if sm:
                sizes.append((float(sm.group(1)), sm.group(2).lower()))
    return sizes


def font_size_is_18(size):
    return abs(size[0] - 18.0) < 0.01 and size[1] in ("px", "pt")


def paragraph_decls(p, rules):
    decls = []
    for cls in p["classes"]:
        decls.extend(rules.get(cls, []))
    for cm in re.findall(r'class="([^"]*)"', p["inner"]):
        for cls in cm.split():
            decls.extend(rules.get(cls, []))
    for style_attr in re.findall(r'style="([^"]*)"', p["inner"]):
        decls.append(style_attr)
    return decls


FONT_SIZE_PARAGRAPHS = [
    "Skydive bench notes for the release review.",
    "Every paragraph must use the same eighteen point size.",
    "The document text itself must stay unchanged.",
]


def check_textedit_font_size(args):
    target = file_from_args(args, "font_size.rtf")
    if not target.is_file():
        return fail()
    html_text = textutil_html(target)
    if not html_text:
        return fail()
    paragraphs = html_paragraphs(html_text)
    if [p["text"] for p in paragraphs] != FONT_SIZE_PARAGRAPHS:
        return fail()
    rules = css_rules(html_text)
    found_any = False
    for p in paragraphs:
        sizes = parse_font_decls(paragraph_decls(p, rules))
        if not sizes:
            return fail()
        found_any = True
        if not all(font_size_is_18(s) for s in sizes):
            return fail()
    return 0 if found_any else 1


BOLD_PARAGRAPHS = [
    "Quarterly Bench Report",
    "This report summarizes the results of the arenabench suite.",
    "All new cases must include both positive and negative verification.",
]


class BoldTextParser(HTMLParser):
    def __init__(self, rules):
        super().__init__()
        self.rules = rules
        self.bold_stack = []
        self.all_text = []
        self.bold_text = []

    def _is_bold(self, tag, attrs):
        if tag in ("b", "strong"):
            return True
        attr = dict(attrs)
        style = attr.get("style", "")
        if re.search(r"(?i)font-weight\s*:\s*(?:bold|bolder|[6-9]00)", style):
            return True
        for cls in attr.get("class", "").split():
            for decl in self.rules.get(cls, []):
                if re.search(r"(?i)font-weight\s*:\s*(?:bold|bolder|[6-9]00)", decl):
                    return True
        return False

    def handle_starttag(self, tag, attrs):
        if tag in ("br", "img", "meta", "link", "hr"):
            return
        self.bold_stack.append(self._is_bold(tag, attrs))

    def handle_startendtag(self, tag, attrs):
        return

    def handle_endtag(self, tag):
        if tag in ("br", "img", "meta", "link", "hr"):
            return
        if self.bold_stack:
            self.bold_stack.pop()

    def handle_data(self, data):
        self.all_text.append(data)
        if any(self.bold_stack):
            self.bold_text.append(data)

    def is_fully_bold(self):
        text = norm_ws("".join(self.all_text))
        bold = norm_ws("".join(self.bold_text))
        return bool(text) and text == bold

    def has_bold(self):
        return bool(norm_ws("".join(self.bold_text)))


def check_textedit_first_line_bold(args):
    target = file_from_args(args, "report_intro.rtf")
    if not target.is_file():
        return fail()
    html_text = textutil_html(target)
    if not html_text:
        return fail()
    paragraphs = html_paragraphs(html_text)
    if [p["text"] for p in paragraphs] != BOLD_PARAGRAPHS:
        return fail()
    rules = css_rules(html_text)
    states = []
    for p in paragraphs:
        parser = BoldTextParser(rules)
        parser.feed(p["inner"])
        parser.close()
        states.append((parser.is_fully_bold(), parser.has_bold()))
    if not states[0][0]:
        return fail()
    for fully, has in states[1:]:
        if has or fully:
            return fail()
    return 0


def check_finder_new_folder_move(args):
    root = root_from_args(args)
    src = root / "notes.txt"
    folder = root / "Archive"
    dst = folder / "notes.txt"
    expected = "Quarterly notes: ship the bench cases."
    if src.exists() or not folder.is_dir() or not dst.is_file():
        return fail()
    try:
        content = dst.read_text(encoding="utf-8").replace("\r\n", "\n").strip("\n")
    except Exception:
        return fail()
    return 0 if content == expected else 1


# --------------------------------------------------------------------------
# Chrome tab state helpers (default osascript, override via --url/--title)
# --------------------------------------------------------------------------

def _chrome_windows_live():
    script = (
        'if application "Google Chrome" is not running then return ""\n'
        'tell application "Google Chrome"\n'
        '  set out to ""\n'
        '  repeat with w in windows\n'
        '    try\n'
        '      set out to out & "W" & (id of w as text) & linefeed\n'
        '      set out to out & "A" & (active tab index of w as text) & linefeed\n'
        '      repeat with i from 1 to (count of tabs of w)\n'
        '        set t to tab i of w\n'
        '        set out to out & "T" & (i as text) & linefeed & (URL of t) & linefeed & (title of t) & linefeed\n'
        '      end repeat\n'
        '    end try\n'
        '  end repeat\n'
        '  return out\n'
        'end tell\n'
    )
    try:
        r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=8)
    except Exception:
        return []
    if r.returncode != 0:
        return []
    lines = r.stdout.splitlines()
    windows = []
    cur = None
    i = 0
    while i < len(lines):
        line = lines[i].strip()
        if line.startswith("W"):
            cur = {"id": line[1:].strip(), "active": 1, "tabs": []}
            windows.append(cur)
            i += 1
        elif line.startswith("A") and cur is not None:
            try:
                cur["active"] = int(line[1:].strip())
            except ValueError:
                pass
            i += 1
        elif line.startswith("T") and cur is not None:
            url = lines[i + 1].strip() if i + 1 < len(lines) else ""
            title = lines[i + 2].strip() if i + 2 < len(lines) else ""
            cur["tabs"].append({"url": url, "title": title})
            i += 3
        else:
            i += 1
    return windows


def _override_tabs(args):
    if getattr(args, "state_json", None):
        try:
            data = json.loads(Path(args.state_json).expanduser().read_text(encoding="utf-8"))
        except Exception:
            return []
        tabs = []
        if isinstance(data, dict) and "windows" in data:
            for w in data.get("windows") or []:
                w_tabs = w.get("tabs") or []
                if not w_tabs:
                    continue
                idx = w.get("active", 1)
                try:
                    idx = int(idx)
                except Exception:
                    idx = 1
                tab = w_tabs[idx - 1] if 1 <= idx <= len(w_tabs) else w_tabs[0]
                tabs.append({"url": str(tab.get("url", "")), "title": str(tab.get("title", ""))})
            return tabs
        if isinstance(data, dict):
            data = [data]
        if isinstance(data, list):
            for item in data:
                if isinstance(item, str):
                    tabs.append({"url": item, "title": ""})
                elif isinstance(item, dict):
                    tabs.append({"url": str(item.get("url", "")), "title": str(item.get("title", ""))})
            return tabs
        return []
    urls = getattr(args, "url", None) or []
    if not urls:
        return None
    titles = getattr(args, "title", None) or []
    tabs = []
    for i, url in enumerate(urls):
        if i < len(titles):
            title = titles[i]
        elif len(titles) == 1 and len(urls) == 1:
            title = titles[0]
        else:
            title = ""
        if len(urls) > 1 and len(titles) == 1 and i == 0:
            title = titles[0]
        tabs.append({"url": url, "title": title})
    return tabs


def active_tabs(args):
    override = _override_tabs(args)
    if override is not None:
        return override
    out = []
    for w in _chrome_windows_live():
        tabs = w["tabs"]
        if not tabs:
            continue
        idx = w["active"]
        tab = tabs[idx - 1] if 1 <= idx <= len(tabs) else tabs[0]
        out.append(tab)
    return out


def target_window_tabs(args):
    override = _override_tabs(args)
    if override is not None:
        return override
    id_file = root_from_args(args) / "chrome.id"
    if not id_file.is_file():
        return []
    try:
        wid = id_file.read_text(encoding="utf-8").strip()
    except Exception:
        return []
    if not wid:
        return []
    for w in _chrome_windows_live():
        if str(w["id"]).strip() == wid:
            return w["tabs"]
    return []


# --------------------------------------------------------------------------
# Local web cases
# --------------------------------------------------------------------------

def check_web_form_submit_confirm(args):
    for tab in active_tabs(args):
        u = urlsplit(tab["url"].strip())
        if u.scheme not in ("http", "https") or u.netloc != "127.0.0.1:8771":
            continue
        if u.path.rstrip("/") != "/confirm.html":
            continue
        params = parse_qs(u.query, keep_blank_values=True)

        def last(key):
            values = params.get(key)
            return values[-1] if values else None

        if (last("name") == "Ada Lovelace"
                and last("topic") == "gamma"
                and last("agree") == "yes"):
            return 0
    return 1


WEB_FIND_TARGET = "Skydive captures the desktop frame before planning any action."


def check_web_page_find_save_text(args):
    target = root_from_args(args) / "excerpt.txt"
    if not target.is_file():
        return fail()
    try:
        text = target.read_text(encoding="utf-8")
    except Exception:
        return fail()
    return 0 if norm_ws(text) == WEB_FIND_TARGET else 1


WEB_DOWNLOAD_ROWS = [
    ["order_id", "customer", "amount"],
    ["A-1043", "Ada", "6950"],
    ["A-1044", "Grace", "7600"],
    ["A-1045", "Linus", "5200"],
]


def check_web_download_file(args):
    target = root_from_args(args) / "bench-orders.csv"
    if not target.is_file():
        return fail()
    try:
        text = target.read_text(encoding="utf-8-sig")
        lines = [line for line in text.splitlines() if line.strip()]
        rows = [row for row in csv.reader(io.StringIO("\n".join(lines))) if row]
    except Exception:
        return fail()
    if len(lines) != len(WEB_DOWNLOAD_ROWS) or rows != WEB_DOWNLOAD_ROWS:
        return fail()
    return 0


def check_web_multi_tab_navigation(args):
    tabs = target_window_tabs(args)
    if len(tabs) != 1:
        return 1
    u = urlsplit(tabs[0]["url"].strip())
    norm = (u.scheme.lower(), u.netloc.lower(), u.path.rstrip("/"))
    return 0 if norm == ("http", "127.0.0.1:8774", "/beta.html") else 1


def check_web_print_to_pdf_named(args):
    target = root_from_args(args) / "bench-guide.pdf"
    if not target.is_file():
        return fail()
    try:
        data = target.read_bytes()
    except Exception:
        return fail()
    if len(data) < 500 or data[:5] != b"%PDF-":
        return fail()
    text = norm_ws(pdf_text(target)).lower()
    for phrase in [
        "skydive expense guide",
        "submit receipts within thirty days",
        "finance team reviews every request",
    ]:
        if phrase not in text:
            return fail()
    return 0


# --------------------------------------------------------------------------
# Real web pilot cases
# --------------------------------------------------------------------------

def check_web_gh_swift_issues(args):
    for tab in active_tabs(args):
        u = urlsplit(tab["url"].strip())
        path = u.path.rstrip("/")
        norm = f"{u.scheme.lower()}://{u.netloc.lower()}{path}"
        if norm == "https://github.com/swiftlang/swift/issues" and "Issues" in tab["title"]:
            return 0
    return 1


def check_web_hn_first_story(args):
    for tab in active_tabs(args):
        url = tab["url"].strip()
        title = tab["title"].strip()
        if not re.match(r"^https://news\.ycombinator\.com/item\?id=\d+", url):
            continue
        if not title or title == "Hacker News":
            continue
        return 0
    return 1


def check_web_mdn_array_map(args):
    for tab in active_tabs(args):
        u = urlsplit(tab["url"].strip())
        path = u.path.rstrip("/")
        if u.scheme.lower() != "https" or u.netloc.lower() != "developer.mozilla.org":
            continue
        if not re.fullmatch(
            r"/(?:zh-CN|en-US)/docs/Web/JavaScript/Reference/Global_Objects/Array/map",
            path,
        ):
            continue
        if "Array.prototype.map" in tab["title"]:
            return 0
    return 1


NEW_CHECKS = {
    "preview-crop-photo": check_preview_crop_photo,
    "textedit-font-size": check_textedit_font_size,
    "finder-new-folder-move": check_finder_new_folder_move,
    "textedit-first-line-bold": check_textedit_first_line_bold,
    "web-form-submit-confirm": check_web_form_submit_confirm,
    "web-page-find-save-text": check_web_page_find_save_text,
    "web-download-file": check_web_download_file,
    "web-multi-tab-navigation": check_web_multi_tab_navigation,
    "web-print-to-pdf-named": check_web_print_to_pdf_named,
    "web-gh-swift-issues": check_web_gh_swift_issues,
    "web-hn-first-story": check_web_hn_first_story,
    "web-mdn-array-map": check_web_mdn_array_map,
}


def new_checks_main(argv):
    parser = argparse.ArgumentParser(prog="verify.py")
    parser.add_argument("command", choices=sorted(NEW_CHECKS))
    parser.add_argument("--root", default=None)
    parser.add_argument("--file", default=None)
    parser.add_argument("--url", action="append", default=[])
    parser.add_argument("--title", action="append", default=[])
    parser.add_argument("--state-json", default=None)
    args = parser.parse_args(argv)
    return NEW_CHECKS[args.command](args)


CHECKS = {
    "darken": check_darken,
    "saturation": check_saturation,
    "authors": check_xlsx_authors,
    "replace-text": check_replace_text,
    "flightaware": check_flightaware,
    "clipboard": check_clipboard,
    "force-quit": check_force_quit,
    "finder-batch-rename": check_finder_batch_rename,
    "finder-compress": check_finder_compress,
    "copy-jpgs": check_copy_jpgs,
    "chmod-files": check_chmod_files,
    "rename-folder": check_rename_folder,
    "append-br": check_append_br,
    "center-heading": check_center_heading,
    "font-times": check_font_times,
    "export-pdf": check_export_pdf,
    "mirror-horizontal": check_mirror_horizontal,
    "password-settings": check_password_settings,
    "webpage-pdf": check_webpage_pdf,
}

# ---------------------------------------------------------------- Skydive-Arena visual tasks

ARENA_DEFAULT_RESULT = "~/Library/Caches/gamma-skydive-arena/result.json"


def arena_fail(message):
    print(message)
    sys.exit(1)


def arena_load(path):
    path = os.path.abspath(os.path.expanduser(path))
    if not os.path.exists(path):
        arena_fail(f"no result file: {path} (the task did not finish)")
    try:
        with open(path, "r", encoding="utf-8") as handle:
            return json.load(handle)
    except Exception as error:  # noqa: BLE001
        arena_fail(f"invalid result file {path}: {error}")


def arena_check_identity(data, task, args):
    if data.get("id") != task:
        arena_fail(f"wrong task: {data.get('id')!r} != {task!r}")
    if args.level is not None and data.get("level") != args.level:
        arena_fail(f"wrong level: {data.get('level')!r} != {args.level}")
    if args.seed:
        seed = data.get("seedBase", data.get("seed"))
        if seed not in (args.seed, "C:" + args.seed):
            arena_fail(f"wrong seed: {seed!r} != {args.seed!r}")


def arena_verify_cups(data, args):
    arena_check_identity(data, "cups", args)
    player = data.get("player") or {}
    if player.get("type") != "agent":
        arena_fail(f"player is {player.get('type')!r}, expected 'agent'")
    if data.get("mode") != "drill":
        arena_fail(f"mode is {data.get('mode')!r}, expected 'drill'")
    summary = data.get("metrics") or {}
    rounds = summary.get("rounds")
    correct = summary.get("correct")
    if rounds != 5:
        arena_fail(f"incomplete run: rounds={rounds}, expected 5")
    if not isinstance(correct, int) or correct < args.min_correct:
        arena_fail(f"cups accuracy too low: correct={correct}/{rounds}, need >= {args.min_correct}")
    print(f"arena cups ok: score={data.get('score')}/{data.get('max')} "
          f"correct={correct}/{rounds} follow={summary.get('follow')} "
          f"medianRtMs={summary.get('medianRtMs')}")


def arena_verify_penguin(data, args):
    arena_check_identity(data, "penguin", args)
    if data.get("player") != "agent":
        arena_fail(f"player is {data.get('player')!r}, expected 'agent'")
    if not data.get("pass"):
        arena_fail(f"penguin did not reach the igloo: score={data.get('score')} "
                   f"metrics={data.get('metrics')}")
    if args.min_score is not None and (data.get("score") or 0) < args.min_score:
        arena_fail(f"penguin score {data.get('score')} < {args.min_score}")
    metrics = data.get("metrics") or {}
    print(f"arena penguin ok: score={data.get('score')}/1000 "
          f"time={metrics.get('用时', metrics.get('Time'))} "
          f"ink={metrics.get('墨水消耗', metrics.get('Ink used'))} "
          f"splashes={metrics.get('落水', metrics.get('Splashes'))}")


def arena_main(argv):
    parser = argparse.ArgumentParser()
    parser.add_argument("task", choices=["cups", "penguin"])
    parser.add_argument("--result", default=ARENA_DEFAULT_RESULT)
    parser.add_argument("--level", type=int, default=1)
    parser.add_argument("--seed", default="bench-arena-v1")
    parser.add_argument("--min-correct", type=int, default=3)
    parser.add_argument("--min-score", type=int)
    args = parser.parse_args(argv)
    data = arena_load(args.result)
    if args.task == "cups":
        arena_verify_cups(data, args)
    else:
        arena_verify_penguin(data, args)
    return 0


def usage():
    print("usage: python3 verify.py <check-name>")
    print("       python3 verify.py cups|penguin [options]")
    print("       python3 verify.py <new-check> [--root DIR] [--file FILE] [--url URL]... [--title TITLE]... [--state-json FILE]")
    print("check names: " + ", ".join(CHECKS))
    print("new check names: " + ", ".join(NEW_CHECKS))


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] in ("-h", "--help"):
        usage()
        sys.exit(0)
    if len(sys.argv) >= 2 and sys.argv[1] in ("cups", "penguin"):
        sys.exit(arena_main(sys.argv[1:]))
    if len(sys.argv) >= 2 and sys.argv[1] in NEW_CHECKS:
        sys.exit(new_checks_main(sys.argv[1:]))
    if len(sys.argv) != 2 or sys.argv[1] not in CHECKS:
        sys.exit(2)
    sys.exit(CHECKS[sys.argv[1]]())
