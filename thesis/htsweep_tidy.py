#!/usr/bin/env python3
"""htsweep_tidy.py -- junta a varredura da tabela de hash (K4) num CSV arrumado: gpu, chunk, ht, n, comp, dec, ratio, mb, source.
Fontes, na ordem de preferencia por GPU: thesis/results/<no>/K4/runs (protocolo: t050 x512, 30 reps),
depois as campanhas de 14/09 (MI300A/X, mesmo protocolo) e por fim as de agosto (MI210, MI50: 3 reps; RX: 5 reps,
input diferente), marcadas em `source` para a figura dizer o que e o que.
Uso: htsweep_tidy.py --out DIR  (escreve DIR/htsweep.csv)"""
import argparse, glob, os, re, pandas as pd
HERE = os.path.dirname(os.path.abspath(__file__)); CE = os.path.dirname(HERE)
GPU = {"lunaris": "RX 7900 XT", "mi300a": "MI300A", "vianden-mi300x": "MI300X", "larochette-mi210": "MI210", "neowise-mi50": "MI50"}
COL = "Compression throughput (uncompressed) in GB/s"; DCOL = "Decompression throughput (uncompressed) in GB/s"
def load(files, pat, gpu, source):
    rows = []
    for f in files:
        m = re.search(pat, os.path.basename(f))
        if not m: continue
        try: d = pd.read_csv(f)
        except Exception: continue
        if len(d) == 0: continue
        g = m.groupdict()
        rows.append(dict(gpu=gpu, ht=int(g["ht"]), chunk=int(g.get("chunk") or 65536), rep=int(g["rep"]), comp=d[COL].iloc[0], dec=d[DCOL].iloc[0], ratio=d["Compression ratio"].iloc[0], mb=d["Size in MB"].iloc[0], source=source))
    return rows
ap = argparse.ArgumentParser(); ap.add_argument("--out", required=True); a = ap.parse_args()
rows = []; have = set()
P = r"ht(?P<ht>\d+)_c(?P<chunk>\d+)_r(?P<rep>\d+)\.csv"
# Todas as corridas do K4 de um no entram (K4/, K4-run1/, ...) e tambem os processos do D5 (mesmos binarios e
# mesma linha de comando): a mediana e do conjunto de processos, sem escolher corrida. O ponto de 16384 entradas
# tem niveis por processo (D5 na MI300X: 13.3, 12.3 e 11.5 GB/s, em fracao que muda com o tempo).
PD5 = r"ht(?P<ht>\d+)_rd(?P<rd>\d+)_r(?P<rep>\d+)\.csv"
for node, gpu in GPU.items():
    for i, rd in enumerate(sorted(glob.glob(f"{HERE}/results/{node}/K4*/runs"))):
        r = load(glob.glob(f"{rd}/ht*_c*_r*.csv"), P, gpu, "K4")
        for x in r: x["rep"] += 1000 * i
        if r: rows += r; have.add(gpu)
    r = load(glob.glob(f"{HERE}/results/{node}/D5-process-modes/runs/ht*_rd*_r*.csv"), PD5, gpu, "K4")
    for x in r: x["rep"] += 100000
    rows += r
C = f"{CE}/experiments/ht-occupancy"
for gpu, d in [("MI300A", "campaign-mi300a-2026-09-14-htsweep/runs"), ("MI300X", "campaign-mi300x-2026-09-14-htsweep/runs")]:
    if gpu not in have: rows += load(glob.glob(f"{C}/{d}/ht*_c*_r*.csv"), P, gpu, "2026-09-14"); have.add(gpu)
if "RX 7900 XT" not in have: rows += load(glob.glob(f"{C}/campaign-2026-08-19/results/results_htsweep/ht*_c*_r*.csv"), P, "RX 7900 XT", "2026-08-19"); have.add("RX 7900 XT")
PA = r"dense_(?:c(?P<chunk>\d+)_)?ht(?P<ht>\d+)_r(?P<rep>\d+)\.csv"
if "MI210" not in have: rows += load(glob.glob(f"{C}/campaign-2026-08-19/results-mi210/results_mi210_big/dense_*ht*_r*.csv"), PA, "MI210", "2026-08-19")
if "MI50" not in have: rows += load(glob.glob(f"{C}/campaign-2026-08-19/results-mi50/results_mi50/dense_*ht*_r*.csv"), PA, "MI50", "2026-08-19")
d = pd.DataFrame(rows)
s = d.groupby(["gpu", "chunk", "ht", "source"]).agg(n=("rep", "size"), comp=("comp", "median"), dec=("dec", "median"), ratio=("ratio", "median"), mb=("mb", "first")).reset_index()
os.makedirs(a.out, exist_ok=True); s.to_csv(f"{a.out}/htsweep.csv", index=False)
print(s[s.chunk == 65536].sort_values(["gpu", "ht"], ascending=[True, False]).to_string())
