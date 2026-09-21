#!/usr/bin/env python3
"""dotp-eval.py -- avalia o gate I.7: para cada caso em <out>/<caso>/, o erro relativo do produto
escalar |<dcalc,d2> - <m1,grad>| / max(|a|,|b|) (como scripts/test/dot_product.py do mamute) e a
diferenca do gradiente contra o caso none (bytes iguais para lossless; max|err| para zfp).
Uso: dotp-eval.py <out> <dotp-inputs-dir> [--csv OUT]   (inputs: data/m1.bin, data/d2_0.bin)"""
import argparse, os, sys
import numpy as np
ap = argparse.ArgumentParser(); ap.add_argument("out"); ap.add_argument("inputs"); ap.add_argument("--csv"); ap.add_argument("--tag", default="")
a = ap.parse_args()
f32 = lambda p: np.fromfile(p, dtype=np.float32).astype(np.float64)  # noqa: E731
m1, d2 = f32(f"{a.inputs}/data/m1.bin"), f32(f"{a.inputs}/data/d2_0.bin")
ref = f32(f"{a.out}/none/gradient_before_posprocess_0.bin") if os.path.exists(f"{a.out}/none/gradient_before_posprocess_0.bin") else None
rows = []
for c in sorted(os.listdir(a.out)):
    gp = f"{a.out}/{c}/gradient_before_posprocess_0.bin"
    if not os.path.isfile(gp):
        continue
    g, dc = f32(gp), f32(f"{a.out}/{c}/dcalc_0.bin")
    A, B = float(np.dot(dc, d2)), float(np.dot(m1, g)); rel = abs(A - B) / max(abs(A), abs(B), 1e-300)
    same = "" if ref is None else ("identical" if np.array_equal(g, ref) else f"{np.max(np.abs(g - ref)) / (ref.max() - ref.min()):.2e} of range")
    rows.append((a.tag, c, A, B, rel, same)); print(f"{c:18s} a={A:.6e} b={B:.6e} rel_err={rel:.3e} {'PASS' if rel <= 1e-6 else 'FAIL'} (1e-6)  grad vs none: {same}")
if a.csv:
    new = not os.path.exists(a.csv)
    with open(a.csv, "a") as f:
        if new: f.write("tag,case,a_data,b_model,rel_err,grad_vs_none\n")
        for r in rows: f.write(",".join(str(x) for x in r) + "\n")
