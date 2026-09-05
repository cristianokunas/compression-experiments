#!/bin/bash
# Passo 4, eixo de capacidade (lunaris, RX 7900 XT 20 GB): o residente estoura, o comprimido cabe.
set -u
W=/ssd/cakunas/mamute-work; SIF=/ssd/cakunas/images/arcto_toolchain_rocm701.sif
ARCTO_SRC=/ssd/cakunas/sdrbench/run_gfx1100/work/arcto
ARCTO_LIBD=$ARCTO_SRC/build_5c60be3/lib
export HIP_VISIBLE_DEVICES=0 ROCR_VISIBLE_DEVICES=0
export SINGULARITYENV_LD_LIBRARY_PATH=$ARCTO_LIBD:/opt/rocm/lib
export SINGULARITYENV_HIP_VISIBLE_DEVICES=0 SINGULARITYENV_ROCR_VISIBLE_DEVICES=0
mkdir -p "$W" && cd "$W"
inSIF() { singularity exec --rocm -B /ssd/cakunas "$SIF" bash -c "$1"; }
mam()   { singularity exec --rocm -B /ssd/cakunas "$SIF" "$W/build/src/interfaces/mamute" "$@"; }

[ -d repo/.git ] || git clone -q "$W/mamute.bundle" repo
git -C repo checkout -q --detach 2>/dev/null || true
git -C repo fetch -q "$W/mamute.bundle" "+feat/arcto-gpu-ckpt:refs/heads/tip" 2>/dev/null || true
git -C repo checkout -q tip
echo "tip: $(git -C repo rev-parse --short HEAD)"
if [ ! -x build/src/interfaces/mamute ]; then
  inSIF "cd $W && cmake -S repo -B build -D CMAKE_C_COMPILER=/opt/rocm/bin/amdclang -D CMAKE_CXX_COMPILER=/opt/rocm/bin/amdclang++ -D CMAKE_PREFIX_PATH=/opt/rocm -D GPUAPI=OMP \
    -D CMAKE_HIP_ARCHITECTURES=gfx1100 -D CMAKE_BUILD_TYPE=RelWithDebInfo \
    -D MPI=OFF -D FFTW=OFF -D CI_TEST=ON -D NATIVE=OFF -D SCRIPTS=OFF \
    -D ARCTO=ON -D ARCTO_DIR=$ARCTO_SRC -D ARCTO_LIB_DIR=$ARCTO_LIBD > build.cfg.log 2>&1 \
    && cmake --build build -j \$(nproc) > build.bld.log 2>&1" \
    || { tail -8 build.cfg.log; grep -m3 -B2 'error' build.bld.log | head -20; exit 1; }
fi
echo "== build gfx1100 ok =="

gen_case() { # dir nx T
  local D=$1 NX=$2 T=$3
  [ -f "$D/.done" ] && return 0
  rm -rf "$D" && mkdir -p "$D/projects/example/data" "$D/projects/example/coords"
  cp repo/projects/quick-start/rtm/*.toml repo/projects/quick-start/rtm/*.json "$D/" 2>/dev/null || true
  sed -i -e '1i border_type = "damping"' -e '1i gpu_api = "omp"' \
         -e "s/^nx = .*/nx = $NX/" -e "s/^ny = .*/ny = $NX/" -e "s/^nz = .*/nz = $NX/" \
         -e "s/^T = .*/T = $T/" "$D"/*.toml
  python3 - "$D" "$NX" "$T" <<'PYEOF'
import sys, array, math
D, NX, T = sys.argv[1], int(sys.argv[2]), float(sys.argv[3])
dt = 0.0005; ns = int(round(T/dt)) + 1
vel = array.array('f')
for i in range(NX):
    for j in range(NX):
        for k in range(NX):
            vel.append(1500.0 if k < NX//3 else (2500.0 if k < 2*NX//3 else 3200.0))
vel.tofile(open(f'{D}/projects/example/data/velocity_model.bin', 'wb'))
dom = (NX-1)*5.0
def grid(vals): return [float(v) for v in vals]
sx = grid(range(int(dom*0.15), int(dom*0.90), max(1,int(dom*0.18))))[:5]
sy = grid(range(int(dom*0.25), int(dom*0.80), max(1,int(dom*0.12))))[:6]
srcs = [(x, y, 10.0) for x in sx for y in sy]
sc = array.array('f')
for x,y,z in srcs: sc.extend((x,y,z))
sc.tofile(open(f'{D}/projects/example/coords/src_coord.bin','wb'))
step = max(5, int(dom*0.045))
rv = grid(range(int(dom*0.1), int(dom*0.92), step))
rcvs = [(x, y, 15.0) for x in rv for y in rv]
rc = array.array('f')
for x,y,z in rcvs: rc.extend((x,y,z))
rc.tofile(open(f'{D}/projects/example/coords/rcv_coord.bin','wb'))
for i in range(len(srcs)):
    rc.tofile(open(f'{D}/projects/example/coords/rcv_coord_{i}.bin','wb'))
w = array.array('f')
for i in range(ns):
    x = math.pi*30.0*(i*dt - 1.0/30.0); xx = x*x
    w.append(math.exp(-xx)*(1.0-2.0*xx))
w.tofile(open(f'{D}/projects/example/data/source.bin','wb'))
print(f'case {D}: nx={NX} ns={ns} srcs={len(srcs)} rcvs={len(rcvs)}')
PYEOF
  ( cd "$D" && mam modeling modeling.toml > modeling.log 2>&1 ) || { tail -8 "$D/modeling.log"; exit 1; }
  touch "$D/.done"
}

run_case() { # inputs outdir extra_lines...   (amostra VRAM a cada 2 s; nao aborta o gate em falha)
  local IN=$1 OUT=$2; shift 2
  rm -rf "$OUT" && mkdir -p "$OUT"
  cp "$IN"/*.toml "$IN"/*.json "$OUT/" 2>/dev/null || true
  cp -r "$IN/projects" "$OUT/projects"
  local L K
  for L in "$@"; do
    K=${L%% *}
    grep -vE "^[[:space:]]*${K}[[:space:]]*=" "$OUT/rtm.toml" > "$OUT/rtm.toml.tmp"
    printf '%s\n' "$L" | cat - "$OUT/rtm.toml.tmp" > "$OUT/rtm.toml"; rm -f "$OUT/rtm.toml.tmp"
  done
  # rocm-smi reporta "GPU Memory Allocated (VRAM%)" em percentual nesta versao; guardamos o maximo
  ( while true; do rocm-smi --showmemuse 2>/dev/null | grep -m1 "GPU\[0\].*VRAM%" ; sleep 2; done ) > "$OUT/vram.log" 2>/dev/null &
  local SAMP=$!
  local RC=0
  ( cd "$OUT" && mam rtm rtm.toml > run.log 2>&1 ) || RC=$?
  kill $SAMP 2>/dev/null; wait $SAMP 2>/dev/null
  local PEAK
  PEAK=$(grep -oE "[0-9]+[[:space:]]*$" "$OUT/vram.log" 2>/dev/null | grep -oE "[0-9]+" | sort -n | tail -1)
  [ -n "$PEAK" ] && PEAK="${PEAK}%VRAM"
  local MEAN
  MEAN=$(grep -oE "time=[0-9.]+" "$OUT/run.log" | sed 's/time=//' | python3 -c "import sys; v=[float(x) for x in sys.stdin]; print(f'{sum(v)/len(v):.3f}' if v else 'nan')")
  grep -m1 "shot ratio" "$OUT/run.log" || true
  if [ "$RC" -eq 0 ]; then echo "RESULT $OUT OK tempo_shot=${MEAN}s vram_peak=${PEAK:-?}"
  else echo "RESULT $OUT FALHOU(rc=$RC) vram_peak=${PEAK:-?}"; grep -m2 -iE "out of memory|alloc|hipError|omp_target|Error" "$OUT/run.log" | head -2; fi
}

gen_case inputs_quick 31 0.25
echo "===== sanidade: quick none (RDNA3 OMP) ====="
run_case inputs_quick c5_quick_none 'gpu_ckpt_compress = "none"'
gen_case inputs_med 89 0.3
echo "===== capacidade: med (32.5 GB residente vs 20 GB de device) ====="
run_case inputs_med c5_med_none 'gpu_ckpt_compress = "none"'
run_case inputs_med c5_med_lz4  'gpu_ckpt_compress = "lz4"'
run_case inputs_med c5_med_zfp  'gpu_ckpt_compress = "zfp"' 'gpu_ckpt_zfp_tolerance = "1e-4"'
echo "GATE5 DONE"
