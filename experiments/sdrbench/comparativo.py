#!/usr/bin/env python3
"""Comparativo baseline vs otimizado da campanha SDRBench.
Uso: comparativo.py <dir_resultado>=<rotulo_gpu> [...]  > COMPARATIVO.md"""
import csv, glob, os, sys, statistics as st, collections

BASE, OPT = "a2902c6", "5c60be3"

def load(d):
    rows = list(csv.DictReader(open(os.path.join(d, "perrep.csv"))))
    g = collections.defaultdict(lambda: {"c": [], "d": []})
    for r in rows:
        g[r["Tag"]]["c"].append(float(r["CompThroughputGBs"]))
        g[r["Tag"]]["d"].append(float(r["DecompThroughputGBs"]))
    med = {t: (st.median(v["c"]), st.median(v["d"])) for t, v in g.items()}
    def ratio(sha, codec, name):
        try:
            r = list(csv.reader(open(os.path.join(d, f"{sha}_{codec}_{name}.csv"))))
            h = [c.strip() for c in r[0]]
            return r[1][h.index("Compression ratio")].strip()
        except Exception:
            return "?"
    return med, ratio

print("# SDRBench: baseline pos-hipify vs arvore otimizada\n")
print("Mediana de 30 repeticoes, chunks de 64 KiB, container ROCm 7.0.1.")
print(f"Refs: baseline `{BASE}` (baseline/post-hipify-2026-08) vs otimizado `{OPT}` (bench/sdrbench-2026-08).\n")
for spec in sys.argv[1:]:
    d, gpu = spec.split("=")
    med, ratio = load(d)
    fields = sorted({t.split("_", 2)[2] for t in med})
    codecs = ["lz4", "snappy", "cascaded"]
    print(f"## {gpu}\n")
    print("| campo | codec | ratio base | ratio otim | comp base | comp otim | ganho | decomp base | decomp otim | ganho |")
    print("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|")
    for f in fields:
        for c in codecs:
            tb, to = f"{BASE}_{c}_{f}", f"{OPT}_{c}_{f}"
            if tb not in med or to not in med: continue
            (cb, db), (co, do_) = med[tb], med[to]
            print(f"| {f} | {c} | {ratio(BASE, c, f)} | {ratio(OPT, c, f)} | {cb:.2f} | {co:.2f} | **x{co/cb:.2f}** | {db:.2f} | {do_:.2f} | x{do_/db:.2f} |")
    zs = sorted(glob.glob(os.path.join(d, f"{OPT}_zfp-*_*.csv")))
    if zs:
        print(f"\nZFP (lossy; mesmo kernel nos dois refs, o delta e o caminho de host):\n")
        print("| campo | config | ratio | PSNR (dB) | comp base | comp otim | decomp base | decomp otim |")
        print("|---|---|---:|---:|---:|---:|---:|---:|")
        def vals(path):
            try:
                r = list(csv.reader(open(path))); h = [c.strip() for c in r[0]]
                return lambda n: r[1][h.index(n)].strip() if n in h else "?"
            except Exception:
                return lambda n: "?"
        for z in zs:
            base = os.path.basename(z)[:-4]
            _, cfg, name = base.split("_", 2)
            vo = vals(z); vb = vals(os.path.join(d, f"{BASE}_{cfg}_{name}.csv"))
            ct = "Compression throughput (uncompressed) in GB/s"
            dt = "Decompression throughput (uncompressed) in GB/s"
            print(f"| {name} | {cfg} | {vo('Compression ratio')} | {vo('PSNR (dB)')} | {vb(ct)} | {vo(ct)} | {vb(dt)} | {vo(dt)} |")
    print()
