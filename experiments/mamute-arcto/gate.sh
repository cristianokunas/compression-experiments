#!/bin/bash
# Portao do passo 1 na MI300A: baseline (dev+fix AMD) vs store, imagem bit-exata.
set -e
module load rocm/7.0.2 2>/dev/null || module load rocm
export ROCM_PATH=${ROCM_PATH:-/opt/rocm-7.0.2}
export HIP_VISIBLE_DEVICES=0
export ROCR_VISIBLE_DEVICES=0
cd ~/mamute-work
[ -d repo/.git ] || git clone -q ~/mamute.bundle repo
MAMUTE_REL=src/interfaces/mamute

build_ref() { # ref builddir
  git -C repo checkout -q "$1"
  cmake -S repo -B "$2" -D CMAKE_CXX_COMPILER=amdclang++ -D GPUAPI=OMP \
    -D CMAKE_HIP_ARCHITECTURES=gfx942 -D CMAKE_BUILD_TYPE=RelWithDebInfo \
    -D MPI=OFF -D FFTW=OFF -D CI_TEST=ON -D NATIVE=OFF -D SCRIPTS=OFF \
    > "$2.cfg.log" 2>&1
  cmake --build "$2" -j "$(nproc)" > "$2.bld.log" 2>&1
}

echo "== build baseline =="
build_ref 896aaf07 build_dev || { tail -20 build_dev.bld.log; exit 1; }
echo "== build store =="
build_ref fd090918 build_br || { tail -20 build_br.bld.log; exit 1; }

echo "== preparo dos insumos (uma vez, binario baseline) =="
if [ ! -f inputs/.done ]; then
  rm -rf inputs && mkdir -p inputs/projects/example/data
  cp repo/projects/quick-start/rtm/*.toml repo/projects/quick-start/rtm/*.json inputs/ 2>/dev/null || true
  # GPU nao suporta a borda default (cpml); damping e dissipativa, o que
  # forca o caminho checkpointed (use_ckpt), exatamente o que o portao testa.
  sed -i -e '1i border_type = "damping"' -e '1i gpu_api = "omp"' inputs/*.toml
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
  ( cd inputs && "$PWD/../build_dev/$MAMUTE_REL" modeling modeling.toml > modeling.log 2>&1 ) \
    || { tail -12 inputs/modeling.log; exit 1; }
  touch inputs/.done
fi

run_rtm() { # builddir outdir
  rm -rf "$2" && mkdir -p "$2"
  cp inputs/*.toml inputs/*.json "$2/" 2>/dev/null || true
  cp -r inputs/projects "$2/projects"
  ( cd "$2" && "$PWD/../$1/$MAMUTE_REL" rtm rtm.toml > run.log 2>&1 )
}

echo "== run baseline =="
run_rtm build_dev out_dev || { tail -12 out_dev/run.log; exit 1; }
echo "== run store =="
run_rtm build_br out_br || { tail -12 out_br/run.log; exit 1; }

echo "== comparacao =="
mapfile -t IMGS < <(cd out_dev && find . projects -name "*image*" -o -name "*partials*" -type d 2>/dev/null | head; find out_dev -name "*.bin" -newer inputs/.done 2>/dev/null | sed 's|out_dev/||' | head -8)
find out_dev -name "*.bin" | sed 's|^out_dev/||' | sort > dev_bins.txt
FAILED=0; COMPARED=0
while read -r f; do
  case "$f" in projects/example/data/*) continue ;; esac
  if [ -f "out_br/$f" ]; then
    COMPARED=$((COMPARED+1))
    cmp -s "out_dev/$f" "out_br/$f" || { echo "DIFF: $f"; FAILED=1; }
  fi
done < dev_bins.txt
grep -m1 -iE "checkpoint|time.reversal|ckpt" out_br/run.log || true
if [ "$COMPARED" -gt 0 ] && [ "$FAILED" -eq 0 ]; then
  echo "GATE PASS: $COMPARED binarios byte-identicos"
else
  echo "GATE FAIL: comparados=$COMPARED diffs=$FAILED"
fi
