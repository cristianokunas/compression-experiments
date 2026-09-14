#!/bin/bash
# Passo 5 (stride, mamute 80617d2a): G1 quick com step 1 (byte-identico ao 4e7f7b07, m4f_quick_*);
# G2 med com step 8: build novo (guarda 1/8 dos niveis) == build velho (guardava todos, lia 1/8),
# byte-identico em none, lz4 e zfp 1e-6; verificacao MAMUTE_CKPT_VERIFY no lz4 novo.
set -e
module load rocm/7.0.2 2>/dev/null || module load rocm
export ROCM_PATH=${ROCM_PATH:-/opt/rocm-7.0.2}
export HIP_VISIBLE_DEVICES=0 ROCR_VISIBLE_DEVICES=0
export HSA_ENABLE_SDMA=0
cd ~/mamute-work
ARCTO_SRC=$HOME/sweep_mi300a_568107/work/arcto
ARCTO_LIBD=$ARCTO_SRC/build_probe_native/lib
export LD_LIBRARY_PATH=$ARCTO_LIBD:$ROCM_PATH/lib:${LD_LIBRARY_PATH:-}
if [ ! -x build_s5/src/interfaces/mamute ]; then
  git -C repo rev-parse -q --verify refs/heads/stride >/dev/null 2>&1 || git -C repo fetch -q ../mamute-stride.bundle feat/arcto-gpu-ckpt:stride
  [ -d repo_s5 ] || git -C repo worktree add -q ../repo_s5 stride
  echo "tip s5: $(git -C repo_s5 log --oneline -1)"
  cmake -S repo_s5 -B build_s5 -D GPUAPI=OMP -D ARCTO=ON -D ARCTO_DIR=$ARCTO_SRC -D ARCTO_LIB_DIR=$ARCTO_LIBD -D CMAKE_CXX_COMPILER=amdclang++ \
    -D CMAKE_HIP_ARCHITECTURES=gfx942 -D CMAKE_BUILD_TYPE=RelWithDebInfo -D CI_TEST=ON -D TEST=OFF -D MPI=OFF -D FFTW=OFF \
    -D PRECISION=DOUBLE -D SCRIPTS=OFF -D FETCHCONTENT_SOURCE_DIR_TOML11=/petrobr/parceirosbr/home/cristiano.kunas/mamute-work/repo/.deps/toml11-src > build_s5.cfg.log 2>&1 || { tail -20 build_s5.cfg.log; exit 1; }
  cmake --build build_s5 -j "$(nproc)" > build_s5.bld.log 2>&1 || { grep -m5 -B2 -A2 "error" build_s5.bld.log | head -40; exit 1; }
fi
echo "build_s5 ok"
OLD=$PWD/build_br/src/interfaces/mamute; NEW=$PWD/build_s5/src/interfaces/mamute
run_case() { # MAM IN OUT STEP extra_lines...
  local MAM=$1 IN=$2 OUT=$3 STEP=$4; shift 4
  rm -rf "$OUT" && mkdir -p "$OUT"
  cp "$IN"/*.toml "$IN"/*.json "$OUT/" 2>/dev/null || true
  cp -r "$IN/projects" "$OUT/projects"
  local L K
  for L in "$@"; do
    K=${L%% *}
    grep -vE "^[[:space:]]*${K}[[:space:]]*=" "$OUT/rtm.toml" > "$OUT/rtm.toml.tmp"
    printf "%s\n" "$L" | cat - "$OUT/rtm.toml.tmp" > "$OUT/rtm.toml"; rm -f "$OUT/rtm.toml.tmp"
  done
  [ "$STEP" != 1 ] && printf "step = %s\n" "$STEP" >> "$OUT/rtm.toml"   # [imaging] is the last table
  ( cd "$OUT" && "$MAM" rtm rtm.toml > run.log 2>&1 ) || { echo "FALHOU: $OUT"; tail -6 "$OUT/run.log"; return 1; }
  local MEAN
  MEAN=$(grep -oE "time=[0-9.]+" "$OUT/run.log" | sed "s/time=//" | python3 -c "import sys; v=[float(x) for x in sys.stdin]; print(f\"{sum(v)/len(v):.3f}\" if v else \"nan\")")
  grep -m1 -E "checkpoint store: keeping|checkpoint store \[gpu" "$OUT/run.log" | cut -c1-120 || true
  echo "TEMPO_MEDIO_SHOT $OUT $MEAN s"
}
IMG=projects/example/data/rtm_image.bin
same() { cmp -s "$1/$IMG" "$2/$IMG" && echo "IGUAL   $1 == $2" || echo "DIFERIU $1 != $2"; }
echo "===== G1: quick, step 1, novo contra m4f_quick_* (4e7f7b07) ====="
run_case $NEW inputs s7n_quick_none 1 "gpu_ckpt_compress = \"none\""; same m4f_quick_none s7n_quick_none
run_case $NEW inputs s7n_quick_lz4  1 "gpu_ckpt_compress = \"lz4\"";  same m4f_quick_lz4  s7n_quick_lz4
run_case $NEW inputs s7n_quick_zfp1e-6 1 "gpu_ckpt_compress = \"zfp\"" "gpu_ckpt_zfp_tolerance = \"1e-6\""; same m4f_quick_zfp1e-6 s7n_quick_zfp1e-6
echo "===== G2: med, step 8, novo (1/8 dos niveis) contra velho (todos os niveis) ====="
for C in none lz4; do
  run_case $OLD inputs_med s7o_med_$C 8 "gpu_ckpt_compress = \"$C\""
  MAMUTE_CKPT_VERIFY=1 run_case $NEW inputs_med s7n_med_$C 8 "gpu_ckpt_compress = \"$C\""
  same s7o_med_$C s7n_med_$C
done
run_case $OLD inputs_med s7o_med_zfp1e-6 8 "gpu_ckpt_compress = \"zfp\"" "gpu_ckpt_zfp_tolerance = \"1e-6\""
run_case $NEW inputs_med s7n_med_zfp1e-6 8 "gpu_ckpt_compress = \"zfp\"" "gpu_ckpt_zfp_tolerance = \"1e-6\""
same s7o_med_zfp1e-6 s7n_med_zfp1e-6
same s7n_med_none s7n_med_lz4
grep -c "VERIFY" s7n_med_lz4/run.log || true
echo "GATE7 DONE"
