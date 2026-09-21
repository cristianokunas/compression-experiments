#!/bin/bash
# rtm-inputs-big.sh -- insumos dos casos med, big e imaging do RTM (o gen_big do gate6-imagem.sh,
# parametrizado): modelo de tres camadas com interface inclinada e lente, fontes numa malha
# quadrada perto da superficie, receptores em toda a superficie, Ricker, e o modeling que gera os
# dobs. Parametros por ambiente: NX DX T DT FPEAK NSRC MUTE ILLUM FILTER STEP SRCZ RCVZ.
#   med:     NX=89  T=0.3  DT=0.0005 NSRC=16 STEP=1        (601 niveis; NSRC tem de ser quadrado perfeito)
#   big:     NX=89  T=1.2  DT=0.0008 NSRC=36 STEP=1        (1501 niveis, 81 GB residentes: capacity case)
#   imaging: NX=200 T=2.4  DT=0.0008 NSRC=36 STEP=8 MUTE=10 SRCZ=1 (3001 niveis: imaging case)
# Uso: rtm-inputs-big.sh <repo mamute> <binario mamute> <dir de saida>
set -e
REPO=$1 MAM=$2 D=$3
NX=${NX:-89}; DX=${DX:-12.5}; T=${T:-0.3}; DT=${DT:-0.0005}; FPEAK=${FPEAK:-12}; MUTE=${MUTE:-10}   # 12 Hz: o mamute impoe dx <= vmin/(10 fpeak), a 15 Hz o limite seria 10 m (E26)
NSRC=${NSRC:-20}; ILLUM=${ILLUM:-both}; FILTER=${FILTER:-laplace}; STEP=${STEP:-1}
SRCZ=${SRCZ:-1}; RCVZ=${RCVZ:-1.5}; export SRCZ RCVZ
[ -f "$D/.done" ] && { echo "insumos ja prontos em $D"; exit 0; }
rm -rf "$D" && mkdir -p "$D/projects/example/data" "$D/projects/example/coords"
cp "$REPO"/projects/quick-start/rtm/*.toml "$REPO"/projects/quick-start/rtm/*.json "$D/" 2>/dev/null || true
for f in "$D"/*.toml; do
  python3 - "$f" "$NX" "$DX" "$T" "$DT" "$FPEAK" "$NSRC" "$MUTE" "$ILLUM" "$FILTER" "$STEP" <<'PYEOF'
import sys, re
p, NX, DX, T, DT, F0, NSRC, MUTE, ILLUM, FILTER, STEP = sys.argv[1:]
s = open(p).read()
s = re.sub(r'\n\[imaging\][^\[]*', '\n', s, flags=re.S)
s = re.sub(r'^\s*(nx|ny|nz|T|dx|dy|dz|dt|fpeak|n_src|border_type|gpu_api|zeroes_nplanes|filter_type)\s*=.*$', '', s, flags=re.M)
head = (f'nx = {NX}\nny = {NX}\nnz = {NX}\nT = {T}\ndx = {DX}\ndy = {DX}\ndz = {DX}\ndt = {DT}\nfpeak = {F0}\nn_src = {NSRC}\n'
        'border_type = "damping"\ngpu_api = "omp"\n')
tail = ''
if p.endswith('rtm.toml'):
    head += f'filter_type = "{FILTER}"\n'
    tail = f'\n[imaging]\nillumination = "{ILLUM}"\nzeroes_nplanes = {MUTE}\n'
    if STEP != '1':
        tail += ('step = "auto"\n' if STEP == 'auto' else f'step = {STEP}\n')
open(p, 'w').write(head + s + tail)
PYEOF
done
  python3 - "$D" "$NX" "$DX" "$T" "$DT" "$FPEAK" "$NSRC" <<'PYEOF'
import sys, array, math
import os
D, NX, DX, T, DT, F0, NSRC = sys.argv[1], int(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4]), float(sys.argv[5]), float(sys.argv[6]), int(sys.argv[7])
ns = int(round(T / DT)) + 1
dom = (NX - 1) * DX
# velocity: layer 1 (1500) to 30 % depth; layer 2 (2200) down to a dipping interface that goes
# from 55 % (x = 0) to 70 % (x = L); layer 3 (3000) below; a lens (2600) centred in layer 2.
vel = array.array('f')
for i in range(NX):
    xf = i / (NX - 1)
    zdip = 0.55 + 0.15 * xf
    for j in range(NX):
        yf = j / (NX - 1)
        for k in range(NX):
            zf = k / (NX - 1)
            v = 1500.0 if zf < 0.30 else (2200.0 if zf < zdip else 3000.0)
            if 0.35 < zf < 0.45 and (xf - 0.5) ** 2 + (yf - 0.5) ** 2 < 0.15 ** 2:
                v = 2600.0
            vel.append(v)
vel.tofile(open(f'{D}/projects/example/data/velocity_model.bin', 'wb'))
side = int(round(math.sqrt(NSRC)))
sx = [dom * (0.15 + 0.70 * a / max(1, side - 1)) for a in range(side)]
srcs = [(x, y, float(os.environ.get("SRCZ", "1")) * DX) for x in sx for y in sx][:NSRC]
sc = array.array('f')
for x, y, z in srcs: sc.extend((x, y, z))
sc.tofile(open(f'{D}/projects/example/coords/src_coord.bin', 'wb'))
step = 3 * DX
rv = [v for v in [0.10 * dom + step * a for a in range(int(0.82 * dom / step) + 1)] if v <= 0.92 * dom]
rcvs = [(x, y, float(os.environ.get("RCVZ", "1.5")) * DX) for x in rv for y in rv]
rc = array.array('f')
for x, y, z in rcvs: rc.extend((x, y, z))
rc.tofile(open(f'{D}/projects/example/coords/rcv_coord.bin', 'wb'))
for i in range(len(srcs)):
    rc.tofile(open(f'{D}/projects/example/coords/rcv_coord_{i}.bin', 'wb'))
w = array.array('f')
for i in range(ns):
    x = math.pi * F0 * (i * DT - 1.0 / F0); xx = x * x
    w.append(math.exp(-xx) * (1.0 - 2.0 * xx))
w.tofile(open(f'{D}/projects/example/data/source.bin', 'wb'))
lvl = (NX + 100) ** 3 * 8 / 1e9
print(f'case {D}: nx={NX} dx={DX} m (dominio {dom:.0f} m) ns={ns} dt={DT} f0={F0} srcs={len(srcs)} rcvs={len(rcvs)} nivel={lvl*1e3:.1f} MB residente={lvl*ns:.1f} GB')
PYEOF
( cd "$D" && "$MAM" modeling modeling.toml > modeling.log 2>&1 ) || { tail -8 "$D/modeling.log"; exit 1; }
{ echo "NX=$NX DX=$DX T=$T DT=$DT FPEAK=$FPEAK NSRC=$NSRC MUTE=$MUTE ILLUM=$ILLUM FILTER=$FILTER STEP=$STEP SRCZ=$SRCZ RCVZ=$RCVZ"; } > "$D/PARAMS"
touch "$D/.done"; echo "insumos prontos em $D ($(cat "$D/PARAMS"))"
