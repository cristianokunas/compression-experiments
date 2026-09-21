#!/bin/bash
# rtm-inputs.sh -- gera os insumos do caso quick do RTM (31^3, 501 passos, 20 tiros), o mesmo
# recorte do gate.sh de 09/2026: modelo de tres camadas, fontes e receptores do quick-start,
# Ricker identica ao scripts/data/generate_source.py, e o modeling que produz os dobs_*.bin.
# Uso: rtm-inputs.sh <repo mamute> <binario mamute> <dir de saida>
set -e
REPO=$1 MAM=$2 OUT=$3
[ -f "$OUT/.done" ] && { echo "insumos ja prontos em $OUT"; exit 0; }
rm -rf "$OUT" && mkdir -p "$OUT/projects/example/data"
cp "$REPO"/projects/quick-start/rtm/*.toml "$REPO"/projects/quick-start/rtm/*.json "$OUT/" 2>/dev/null || true
# GPU nao suporta a borda default (cpml); damping e dissipativa, o que forca o caminho
# checkpointed (use_ckpt), exatamente o que o store substitui.
sed -i -e '1i border_type = "damping"' -e '1i gpu_api = "omp"' "$OUT"/*.toml
cd "$OUT"
python3 - <<'PY'
import array
n = 31
vel = array.array('f')
for i in range(n):
    for j in range(n):
        for k in range(n):   # z contiguo; camadas em profundidade
            vel.append(1500.0 if k < 10 else (2500.0 if k < 21 else 3200.0))
vel.tofile(open('inputs/projects/example/data/velocity_model.bin', 'wb'))
print('modelo:', len(vel), 'amostras')

# coordenadas do src_rcv.json do quick-start, em metros, float32 [x,y,z]
srcs = [(float(x), float(y), 10.0)
        for x in range(30, 131, 25) for y in range(50, 101, 10)]
sc = array.array('f')
for x, y, z in srcs:
    sc.extend((x, y, z))
import os
os.makedirs('inputs/projects/example/coords', exist_ok=True)
sc.tofile(open('inputs/projects/example/coords/src_coord.bin', 'wb'))
rcvs = [(float(x), float(y), 15.0)
        for x in range(30, 131, 5) for y in range(30, 131, 5)]
rc = array.array('f')
for x, y, z in rcvs:
    rc.extend((x, y, z))
rc.tofile(open('inputs/projects/example/coords/rcv_coord.bin', 'wb'))
for i in range(len(srcs)):
    rc.tofile(open(f'inputs/projects/example/coords/rcv_coord_{i}.bin', 'wb'))
print('fontes:', len(srcs), 'receptores:', len(rcvs))

# wavelet Ricker identico ao scripts/data/generate_source.py (fpeak=30,
# amplitude=1, dt=0.0005, ns=501, t = i*dt), float32
import math
ns, dt, fpeak, amp = 501, 0.0005, 30.0, 1.0
w = array.array('f')
for i in range(ns):
    x = math.pi * fpeak * (i * dt - 1.0 / fpeak)
    xx = x * x
    w.append(amp * math.exp(-xx) * (1.0 - 2.0 * xx))
w.tofile(open('inputs/projects/example/data/source.bin', 'wb'))
print('wavelet:', ns, 'amostras')
PY
"$MAM" modeling modeling.toml > modeling.log 2>&1 || { tail -12 modeling.log; exit 1; }
touch .done; echo "insumos quick prontos em $OUT ($(ls projects/example/data/dobs_*.bin | wc -l) tiros)"
