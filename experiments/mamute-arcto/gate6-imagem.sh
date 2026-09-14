#!/bin/bash
# Gate 6 (MI300A, nativo): a execucao grande do RTM, dimensionada para IMAGEAR, nao so para
# medir. Modelo de 89^3 interior (189^3 com halo, 53.7 MB por nivel em double) com dx = 12.5 m
# (cubo de 1.1 km), tres camadas com a segunda interface inclinada e uma lente de alta
# velocidade, registro T = 1.2 s a dt = 0.8 ms (1501 niveis, 80 GB residentes: cabe na APU
# como referencia bit-exata e em mais nenhum device), Ricker de 15 Hz, 36 tiros em grade 6x6,
# receptores em toda a superficie, mute dos 10 planos de topo e filtro Laplaciano na imagem.
#
# Uso (no no, dentro da alocacao):  srun --jobid=<id> --gpus=1 bash gate6-imagem.sh
#   CALIB=1  roda so 4 tiros e so referencia + zfp 1e-6 (checar imagem e tempo antes da matriz)
#   NX, DX, T, DT, FPEAK, NSRC, MUTE sobrepoem os defaults.
set -e
module load rocm/7.0.2 2>/dev/null || module load rocm
export ROCM_PATH=${ROCM_PATH:-/opt/rocm-7.0.2}
export HIP_VISIBLE_DEVICES=${GPU:-0} ROCR_VISIBLE_DEVICES=${GPU:-0}
export HSA_ENABLE_SDMA=0
cd ~/mamute-work
ARCTO_SRC=$HOME/sweep_mi300a_568107/work/arcto
ARCTO_LIBD=$ARCTO_SRC/build_probe_native/lib
export LD_LIBRARY_PATH=$ARCTO_LIBD:$ROCM_PATH/lib:${LD_LIBRARY_PATH:-}
MAM=${MAM:-$PWD/build_br/src/interfaces/mamute}
NX=${NX:-89}; DX=${DX:-12.5}; T=${T:-1.2}; DT=${DT:-0.0008}; FPEAK=${FPEAK:-15}; MUTE=${MUTE:-10}
NSRC=${NSRC:-36}; [ "${CALIB:-0}" = 1 ] && NSRC=4
ILLUM=${ILLUM:-both}; FILTER=${FILTER:-laplace}   # ILLUM=none FILTER=none gives the raw cross-correlation image
SRCZ=${SRCZ:-1}; RCVZ=${RCVZ:-1.5}; export SRCZ RCVZ   # source / receiver depth in cells (x DX)
STEP=${STEP:-1}   # [imaging] step: 1 = every level (E26); "auto" = floor(1/(12 fpeak dt)); needs mamute >= 80617d2a to also shrink the store
IN=inputs_big_nx${NX}_dx${DX}_T${T}_dt${DT}_f${FPEAK}_s${NSRC}_i${ILLUM}_${FILTER}; [ "$STEP" != 1 ] && IN=${IN}_k${STEP}
[ "$SRCZ" != 1 ] && IN=${IN}_sz${SRCZ}; [ "$RCVZ" != 1.5 ] && IN=${IN}_rz${RCVZ}
P=${PREFIX:-m6}; [ "${CALIB:-0}" = 1 ] && P=${P}c
echo "tip: $(git -C repo rev-parse --short HEAD)  binario: $MAM  caso: $IN  prefixo: $P  step: $STEP  mute: $MUTE  srcz: $SRCZ  rcvz: $RCVZ  HSA_ENABLE_SDMA=0"

gen_big() {
  local D=$1
  [ -f "$D/.done" ] && { echo "inputs ja gerados: $D"; return 0; }
  rm -rf "$D" && mkdir -p "$D/projects/example/data" "$D/projects/example/coords"
  cp repo/projects/quick-start/rtm/*.toml repo/projects/quick-start/rtm/*.json "$D/" 2>/dev/null || true
  for f in "$D"/*.toml; do
    # drop the scalar keys we set, and the whole [imaging] table (rewritten below for rtm.toml)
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
  touch "$D/.done"
}

run_case() { # outdir extra_lines...
  local OUT=$1; shift
  rm -rf "$OUT" && mkdir -p "$OUT"
  cp "$IN"/*.toml "$IN"/*.json "$OUT/" 2>/dev/null || true
  cp -r "$IN/projects" "$OUT/projects"; rm -f "$OUT/projects/example/data/rtm_image.bin"
  local L K
  for L in "$@"; do
    K=${L%% *}
    grep -vE "^[[:space:]]*${K}[[:space:]]*=" "$OUT/rtm.toml" > "$OUT/rtm.toml.tmp"
    printf '%s\n' "$L" | cat - "$OUT/rtm.toml.tmp" > "$OUT/rtm.toml"; rm -f "$OUT/rtm.toml.tmp"
  done
  local S rc=0; S=$(date +%s)
  ( cd "$OUT" && "$MAM" rtm rtm.toml > run.log 2>&1 ) || rc=$?
  grep -m1 "checkpoint store" "$OUT/run.log" | cut -c60- || true
  grep -m1 "shot ratio" "$OUT/run.log" | cut -c60- || true
  [ $rc -ne 0 ] && { echo "RESULT $OUT FALHOU(rc=$rc)"; tail -4 "$OUT/run.log"; return 1; }
  local MEAN; MEAN=$(grep -oE "time=[0-9.]+" "$OUT/run.log" | sed 's/time=//' | python3 -c "import sys; v=[float(x) for x in sys.stdin]; print(f'{sum(v)/len(v):.3f}' if v else 'nan')")
  echo "RESULT $OUT OK tempo_shot=${MEAN}s wall=$(( $(date +%s) - S ))s"
}
metrics() { # ref dir
  python3 - "$1/projects/example/data/rtm_image.bin" "$2/projects/example/data/rtm_image.bin" <<'PYEOF'
import array, math, sys
def load(p):
    # QC images are float32 (n^3 x 4 bytes). Pick the type whose element count is a perfect
    # cube, never by divisibility: 200^3 x 4 = 32 000 000 bytes is divisible by 8 too (E28 erratum).
    b = open(p, 'rb').read(); cube = lambda n: round(n ** (1.0 / 3)) ** 3 == n
    code = 'f' if cube(len(b) // 4) else ('d' if cube(len(b) // 8) else 'f'); a = array.array(code); a.frombytes(b); return a
a = load(sys.argv[1]); b = load(sys.argv[2]); n = len(a)
sa = sum(a)/n; sb = sum(b)/n; cov = va = vb = 0.0; maxe = 0.0; se = 0.0; rng = max(a) - min(a)
for x, y in zip(a, b):
    d = abs(x-y); maxe = max(maxe, d); se += d*d; cov += (x-sa)*(y-sb); va += (x-sa)**2; vb += (y-sb)**2
print(f"  rtm_image.bin: max|err|={maxe:.3e} ({maxe/rng:.2e} do range) rmse={math.sqrt(se/n):.3e} pearson={cov/math.sqrt(va*vb):.9f}")
PYEOF
}

gen_big "$IN"
echo "===== referencia residente ====="
run_case "${P}_none" 'gpu_ckpt_compress = "none"'
if [ "${CALIB:-0}" = 1 ]; then
  run_case "${P}_zfp1e-6" 'gpu_ckpt_compress = "zfp"' 'gpu_ckpt_zfp_tolerance = "1e-6"'; metrics "${P}_none" "${P}_zfp1e-6"
  echo "GATE6 CALIB DONE"; exit 0
fi
run_case "${P}_lz4" 'gpu_ckpt_compress = "lz4"'
cmp -s "${P}_none/projects/example/data/rtm_image.bin" "${P}_lz4/projects/example/data/rtm_image.bin" && echo "lz4: imagem bit-exata" || echo "lz4: IMAGEM DIFERE"
for TOL in 1e-4 1e-6 1e-9; do
  run_case "${P}_zfp$TOL" 'gpu_ckpt_compress = "zfp"' "gpu_ckpt_zfp_tolerance = \"$TOL\""; metrics "${P}_none" "${P}_zfp$TOL"
done
echo "===== alternativas (borda random) ====="
run_case "${P}_ckptr" 'gpu_ckpt_compress = "none"' 'wave_manager = "memory"' 'border_type = "random"'
run_case "${P}_tr" 'border_type = "random"'
echo "TR vs checkpoint exato:"; metrics "${P}_ckptr" "${P}_tr"
echo "GATE6 DONE"
