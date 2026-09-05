#!/bin/bash
# Gate 5b (lunaris, RX 7900 XT 20 GB, ROCm 7.0.1 no container): capacidade com o store
# corrigido (mamute 4e7f7b07: pool pinado em pedacos de <=1 GiB, restore que rejeita chunk
# falho). Repete o quick com todos os codecs contra none (bit-exato nos lossless, metricas no
# zfp) e o med com lz4 e zfp, o caso em que o residente estoura (E25). HSA_ENABLE_SDMA=0 e
# MAMUTE_CKPT_VERIFY=8: o hook confere byte a byte um em cada oito niveis restaurados.
set -e
W=/ssd/cakunas/mamute-work; SIF=/ssd/cakunas/images/arcto_toolchain_rocm701.sif
ARCTO_LIBD=/ssd/cakunas/sdrbench/run_gfx1100/work/arcto/build_5c60be3/lib
export SINGULARITYENV_LD_LIBRARY_PATH=$ARCTO_LIBD:/opt/rocm/lib
export SINGULARITYENV_ROCR_VISIBLE_DEVICES=${GPU:-0}
export SINGULARITYENV_HSA_ENABLE_SDMA=0 SINGULARITYENV_MAMUTE_CKPT_VERIFY=8
cd "$W"
echo "tip: $(git -C repo rev-parse --short HEAD)  gpu(ROCR)=${GPU:-0}  HSA_ENABLE_SDMA=0  MAMUTE_CKPT_VERIFY=8"
mam() { singularity exec --rocm -B /ssd/cakunas "$SIF" "$W/build/src/interfaces/mamute" "$@"; }

run_case() { # inputs outdir extra_lines...
  local IN=$1 OUT=$2; shift 2
  rm -rf "$OUT" && mkdir -p "$OUT"
  cp "$IN"/*.toml "$IN"/*.json "$OUT/" 2>/dev/null || true
  cp -r "$IN/projects" "$OUT/projects"
  rm -f "$OUT/projects/example/data/rtm_image.bin"   # nunca herdar imagem
  local L K
  for L in 'gpu_api = "omp"' "$@"; do
    K=${L%% *}
    grep -vE "^[[:space:]]*${K}[[:space:]]*=" "$OUT/rtm.toml" > "$OUT/rtm.toml.tmp"
    printf '%s\n' "$L" | cat - "$OUT/rtm.toml.tmp" > "$OUT/rtm.toml"
    rm -f "$OUT/rtm.toml.tmp"
  done
  local S rc=0
  S=$(date +%s)
  ( cd "$OUT" && mam rtm rtm.toml > run.log 2>&1 ) || rc=$?
  grep -m1 "checkpoint store \[gpu" "$OUT/run.log" | cut -c60- || true
  grep -m1 "shot ratio" "$OUT/run.log" | cut -c60- || true
  grep -m1 "VERIFY:" "$OUT/run.log" | cut -c60- || true
  if [ $rc -ne 0 ]; then
    echo "RESULT $OUT FALHOU(rc=$rc) wall=$(( $(date +%s) - S ))s"; tail -3 "$OUT/run.log"; return 1
  fi
  local MEAN
  MEAN=$(grep -oE "time=[0-9.]+" "$OUT/run.log" | sed 's/time=//' | \
    python3 -c "import sys; v=[float(x) for x in sys.stdin]; print(f'{sum(v)/len(v):.3f}' if v else 'nan')")
  echo "RESULT $OUT OK tempo_shot=${MEAN}s wall=$(( $(date +%s) - S ))s"
}

cmp_img() {
  if cmp -s "$1/projects/example/data/rtm_image.bin" "$2/projects/example/data/rtm_image.bin"; then
    echo "$2: imagem BIT-EXATA vs $1"
  else
    echo "$2: imagem DIFERE vs $1"; return 1
  fi
}

metrics() { # ref dir
  python3 - "$1/projects/example/data/rtm_image.bin" "$2/projects/example/data/rtm_image.bin" <<'PYEOF'
import array, math, sys
def load(p):
    b = open(p, 'rb').read(); code = 'd' if len(b) % 8 == 0 else 'f'
    a = array.array(code); a.frombytes(b); return a
a = load(sys.argv[1]); b = load(sys.argv[2])
n = len(a); sa = sum(a)/n; sb = sum(b)/n; cov = va = vb = 0.0; maxe = 0.0; se = 0.0
rng = max(a) - min(a)
for x, y in zip(a, b):
    d = abs(x-y); maxe = max(maxe, d); se += d*d; cov += (x-sa)*(y-sb); va += (x-sa)**2; vb += (y-sb)**2
print(f"  rtm_image.bin: max|err|={maxe:.3e} ({maxe/rng:.2e} do range) rmse={math.sqrt(se/n):.3e} pearson={cov/math.sqrt(va*vb):.9f}")
PYEOF
}

echo "===== quick (inputs_quick): todos os codecs contra none ====="
run_case inputs_quick c6_quick_none 'gpu_ckpt_compress = "none"'
for C in lz4 snappy cascaded; do
  run_case inputs_quick "c6_quick_$C" "gpu_ckpt_compress = \"$C\""
  cmp_img c6_quick_none "c6_quick_$C"
done
run_case inputs_quick c6_quick_zfp1e-4 'gpu_ckpt_compress = "zfp"' 'gpu_ckpt_zfp_tolerance = "1e-4"'
metrics c6_quick_none c6_quick_zfp1e-4

echo "===== med (inputs_med): o residente estoura (E25); o comprimido tem que completar ====="
run_case inputs_med c6_med_lz4 'gpu_ckpt_compress = "lz4"'
run_case inputs_med c6_med_zfp1e-4 'gpu_ckpt_compress = "zfp"' 'gpu_ckpt_zfp_tolerance = "1e-4"' || true
echo "GATE5B DONE"
