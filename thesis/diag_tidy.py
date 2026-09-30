#!/usr/bin/env python3
"""diag_tidy.py -- resume o diagnostico D1 (diag-zfp-numa.sh): por (no, bench, modo de clock, afinidade),
a mediana de cada processo e a mediana/IQR do conjunto, para compressao e descompressao.
Uso: diag_tidy.py [results] -> imprime a tabela e escreve results/<no>/D1-zfp-numa/summary.csv"""
import csv, glob, os, sys, statistics as st, collections
ROOT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "results")
def q(v, p):
    v = sorted(v); i = (len(v) - 1) * p; lo = int(i); hi = min(lo + 1, len(v) - 1); return v[lo] + (v[hi] - v[lo]) * (i - lo)
for f in sorted(glob.glob(f"{ROOT}/*/D[0-9]*-*/perrep.csv")):
    node = f.split("/")[-3] + " " + f.split("/")[-2]; d = collections.defaultdict(lambda: collections.defaultdict(list))
    for r in csv.DictReader(open(f)):
        if r["Tag"] == "Tag": continue
        mode, cond, proc, bench = r["Tag"].split("_")
        d[(bench, mode, cond)][proc].append((float(r["CompThroughputGBs"]), float(r["DecompThroughputGBs"])))
    rows = []; print(f"== {node}")
    print(f"  {'bench':9s}{'clock':6s}{'numa':6s}{'n':>4s}  {'comp med':>9s} {'q1':>8s} {'q3':>8s} {'iqr%':>6s}  {'por processo':24s}  {'dec med':>9s} {'iqr%':>6s}")
    for (bench, mode, cond), procs in sorted(d.items(), key=lambda k: (k[0][0], k[0][1], ["free", "near", "far"].index(k[0][2]))):
        c = [x[0] for p in procs.values() for x in p]; dc = [x[1] for p in procs.values() for x in p]
        pm = [st.median(x[0] for x in p) for _, p in sorted(procs.items())]
        cm, c1, c3 = st.median(c), q(c, .25), q(c, .75); dm, d1, d3 = st.median(dc), q(dc, .25), q(dc, .75)
        print(f"  {bench:9s}{mode:6s}{cond:6s}{len(c):4d}  {cm:9.2f} {c1:8.2f} {c3:8.2f} {100*(c3-c1)/cm:6.1f}  {' '.join(f'{x:7.2f}' for x in pm):24s}  {dm:9.2f} {100*(d3-d1)/dm:6.1f}")
        rows.append([node, bench, mode, cond, len(c), f"{cm:.4f}", f"{c1:.4f}", f"{c3:.4f}", f"{dm:.4f}", f"{d1:.4f}", f"{d3:.4f}", " ".join(f"{x:.4f}" for x in pm)])
    with open(os.path.join(os.path.dirname(f), "summary.csv"), "w", newline="") as fh:
        w = csv.writer(fh); w.writerow(["node", "bench", "clock", "numa", "n", "comp_med", "comp_q1", "comp_q3", "dec_med", "dec_q1", "dec_q3", "comp_med_per_process"]); w.writerows(rows)
