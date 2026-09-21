#!/usr/bin/env python3
"""k3-gen.py -- entradas sinteticas com semente para o K3 (escalonamento por tamanho).

Gera zeros, binary (0/1 em bytes, p = 0.5) e random (bytes uniformes) nos tamanhos pedidos, com
numpy.random.default_rng(seed): o mesmo arquivo em qualquer no (a licao do /dev/urandom). O TTI
nao e sintetico: e o campo real (tti_wavefield.f32 da SDRBench, 719 MB) e os quadros de 1 MB
do arcto; para 4 GB usa-se o benchmark com -x sobre o TTI de 719 MB (chunks de 64 KiB nao veem
alem de 1 MB, entao a duplicacao nao inventa compressibilidade).
Uso: k3-gen.py <dir> [--sizes-mb 10 100 1024 4096] [--seed 20261001] [--kinds zeros binary random]
"""
import argparse, os
import numpy as np
ap = argparse.ArgumentParser(); ap.add_argument("dir"); ap.add_argument("--sizes-mb", nargs="+", type=int, default=[10, 100, 1024, 4096])
ap.add_argument("--seed", type=int, default=20261001); ap.add_argument("--kinds", nargs="+", default=["zeros", "binary", "random"])
a = ap.parse_args(); os.makedirs(a.dir, exist_ok=True)
man = open(os.path.join(a.dir, "MANIFEST-k3.tsv"), "w"); man.write("name\tkind\tsize_mb\tseed\tpath\n")
for kind in a.kinds:
    for mb in a.sizes_mb:
        p = os.path.join(a.dir, f"k3_{kind}_{mb}mb.bin")
        if not os.path.exists(p) or os.path.getsize(p) != mb << 20:
            rng = np.random.default_rng(a.seed + mb)
            with open(p, "wb") as f:
                for _ in range(mb):  # 1 MiB por vez, memoria constante
                    if kind == "zeros": blk = np.zeros(1 << 20, dtype=np.uint8)
                    elif kind == "binary": blk = rng.integers(0, 2, 1 << 20, dtype=np.uint8)
                    else: blk = rng.integers(0, 256, 1 << 20, dtype=np.uint8)
                    f.write(blk.tobytes())
        man.write(f"k3_{kind}_{mb}mb\t{kind}\t{mb}\t{a.seed + mb}\t{p}\n"); print(p)
man.close()
