#!/usr/bin/env python3
"""Gop ket qua tb_vad_compare thanh bang. Chay: python tools/vad_report.py build/sim_vad"""
import json, os, statistics, sys

d = sys.argv[1]
rows, wait = [], {0: {}, 1: {}, 2: {}}
for c in json.load(open(os.path.join(d, "cases.json"), encoding="utf-8")):
    lines = open(os.path.join(d, "out", c["name"], "o.txt")).read().split("\n")
    assert any(x.startswith("DONE") for x in lines), c["name"]
    cells = []
    for k in range(3):
        ev = [(x.split()[1], int(x.split()[2])) for x in lines if x.startswith(f"{k} ")]
        st = [t for e, t in ev if e == "S"]
        if any(t < c["start"] - 50 for t in st):
            cells.append("kích nhầm trước khi nói"); continue
        if not st:
            cells.append("không nghe thấy"); continue
        en = [t for e, t in ev if e == "E"]
        if not en:
            cells.append("không chốt được (>4 s)"); continue
        w = en[0] - c["end"]
        if w < 0:
            cells.append("cắt giữa câu"); continue
        late = st[0] - c["start"]
        wait[k][c["name"]] = w
        cells.append(f"{w / 1000:.2f} s" + (f" (bắt trễ {late:.0f} ms)" if late > 300 else ""))
    rows.append([c["kind"], c["text"].replace("|", " … "), f"{(c['end'] - c['start']) / 1000:.2f} s"] + cells)
print("| Loại | Input | Dài | Bản gốc | V2 cũ | V3 |\n|---|---|---|---|---|---|")
for r in rows:
    print("| " + " | ".join(r) + " |")
common = set(wait[0]) & set(wait[1]) & set(wait[2])
for k, n in enumerate(("Goc", "V2 cu", "V3")):
    v = [wait[k][x] for x in common]
    print(f"{n}: chot dung {len(wait[k])}/{len(rows)} | tren {len(v)} ca chung: "
          f"giua {statistics.median(v)/1000:.2f} s, tb {statistics.mean(v)/1000:.2f} s, max {max(v)/1000:.2f} s")
print("V3 cham hon ban goc:", {x: round(wait[2][x] - wait[0][x]) for x in common if wait[2][x] > wait[0][x]})
