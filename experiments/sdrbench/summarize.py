#!/usr/bin/env python3
"""Sumario da campanha SDRBench: por (ref, codec, campo), mediana da vazao
por repeticao e razao de compressao lida do CSV do benchmark."""
import csv, glob, os, sys, statistics as st, collections

out = sys.argv[1]
rows = list(csv.DictReader(open(os.path.join(out, "perrep.csv"))))
g = collections.defaultdict(lambda: {"c": [], "d": []})
for r in rows:
    g[r["Tag"]]["c"].append(float(r["CompThroughputGBs"]))
    g[r["Tag"]]["d"].append(float(r["DecompThroughputGBs"]))

def cells(path, *names):
    try:
        r = list(csv.reader(open(path)))
        h = [c.strip() for c in r[0]]
        return [r[1][h.index(n)].strip() if n in h else "?" for n in names]
    except Exception:
        return ["?"] * len(names)

tags = sorted(g, key=lambda t: (t.split("_", 2)[2], t.split("_", 2)[1], t.split("_", 2)[0]))
print(f"{'campo':26} {'codec':9} {'ref':9} {'ratio':>7} {'comp GB/s':>10} {'decomp GB/s':>12}")
for t in tags:
    sha, codec, name = t.split("_", 2)
    (rr,) = cells(os.path.join(out, f"{sha}_{codec}_{name}.csv"), "Compression ratio")
    print(f"{name:26} {codec:9} {sha:9} {rr:>7} {st.median(g[t]['c']):10.2f} {st.median(g[t]['d']):12.2f}")

print("\n== zfp (linha unica por config) ==")
for f in sorted(glob.glob(os.path.join(out, "*_zfp-*_*.csv"))):
    base = os.path.basename(f)[:-4]
    rt, ct, dt, mx, ps = cells(f, "Compression ratio",
        "Compression throughput (uncompressed) in GB/s",
        "Decompression throughput (uncompressed) in GB/s",
        "Max abs diff", "PSNR (dB)")
    print(f"  {base:52} ratio {rt:>7}  comp {ct:>7} GB/s  decomp {dt:>7} GB/s  maxerr {mx}  PSNR {ps} dB")
