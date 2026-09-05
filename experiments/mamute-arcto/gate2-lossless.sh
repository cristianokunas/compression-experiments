#!/bin/bash
# Portao do passo 2: gpu_ckpt_compress none vs lz4, bit-exato + provas de caminho.
set -e
module load rocm/7.0.2 2>/dev/null || module load rocm
export ROCM_PATH=${ROCM_PATH:-/opt/rocm-7.0.2}
export HIP_VISIBLE_DEVICES=0 ROCR_VISIBLE_DEVICES=0
cd ~/mamute-work
ARCTO_SRC=$HOME/sweep_mi300a_568107/work/arcto
ARCTO_LIBD=$ARCTO_SRC/build_probe_native/lib
export LD_LIBRARY_PATH=$ARCTO_LIBD:$ROCM_PATH/lib:${LD_LIBRARY_PATH:-}

git -C repo fetch -q ~/mamute.bundle "feat/arcto-gpu-ckpt:refs/heads/step2" 2>/dev/null || git -C repo fetch -q ~/mamute.bundle "+feat/arcto-gpu-ckpt:refs/heads/step2"
git -C repo checkout -q step2
echo "tip: $(git -C repo rev-parse --short HEAD)"
cmake -S repo -B build_br -D CMAKE_CXX_COMPILER=amdclang++ -D GPUAPI=OMP \
  -D CMAKE_HIP_ARCHITECTURES=gfx942 -D CMAKE_BUILD_TYPE=RelWithDebInfo \
  -D MPI=OFF -D FFTW=OFF -D CI_TEST=ON -D NATIVE=OFF -D SCRIPTS=OFF \
  -D ARCTO=ON -D ARCTO_DIR="$ARCTO_SRC" -D ARCTO_LIB_DIR="$ARCTO_LIBD" \
  > build_br.cfg2.log 2>&1 || { tail -12 build_br.cfg2.log; exit 1; }
cmake --build build_br -j "$(nproc)" > build_br.bld2.log 2>&1 || { grep -m3 -B2 "error:" build_br.bld2.log | head -20; exit 1; }
echo "== build ok =="

run_rtm() { # outdir codec
  rm -rf "$2" && mkdir -p "$2"
  cp inputs/*.toml inputs/*.json "$2/" 2>/dev/null || true
  cp -r inputs/projects "$2/projects"
  sed -i "1i gpu_ckpt_compress = \"$3\"" "$2/rtm.toml"
  ( cd "$2" && "$PWD/../build_br/src/interfaces/mamute" rtm rtm.toml > run.log 2>&1 )
}
echo "== run none =="
run_rtm build_br out_none none || { tail -10 out_none/run.log; exit 1; }
find out_none -name "*.bin" | sed 's|^out_none/||' | sort > dev_bins.txt

ALLPASS=1
for CODEC in lz4 snappy cascaded; do
  echo "== run $CODEC =="
  run_rtm build_br "out_$CODEC" "$CODEC" || { tail -10 "out_$CODEC/run.log"; exit 1; }
  grep -m1 "GPU checkpoint store: $CODEC" "out_$CODEC/run.log"
  grep -m1 "$CODEC checkpoint store \[gpu" "out_$CODEC/run.log"
  grep -m1 "shot ratio" "out_$CODEC/run.log" || echo "(sem ratio)"
  FAILED=0; COMPARED=0
  while read -r f; do
    case "$f" in projects/example/data/velocity_model.bin) continue ;; esac
    if [ -f "out_$CODEC/$f" ]; then
      COMPARED=$((COMPARED+1))
      cmp -s "out_none/$f" "out_$CODEC/$f" || { echo "DIFF($CODEC): $f"; FAILED=1; }
    fi
  done < dev_bins.txt
  if [ "$COMPARED" -gt 0 ] && [ "$FAILED" -eq 0 ]; then
    echo "CODEC $CODEC: $COMPARED binarios byte-identicos"
  else
    echo "CODEC $CODEC: FALHOU (comparados=$COMPARED)"; ALLPASS=0
  fi
done
[ "$ALLPASS" = 1 ] && echo "GATE2 PASS: lz4+snappy+cascaded bit-exatos vs none" || echo "GATE2 FAIL"
