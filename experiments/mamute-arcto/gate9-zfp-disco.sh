#!/bin/bash
# Passo 6b (zfp em disco, anel compartilhado): gates no med. Roda dentro do container (sem module).
#   G1  raw e lz4 em disco == none (regressao do refactor do anel)
#   G2  zfp 1e-6 em disco == zfp 1e-6 em host (byte-identico: mesmo codec, so muda o lugar)
#   G3  zfp 1e-4 e 1e-9 em disco: erros contra none, e a linha "disk: wrote" (bytes = 1/razao)
# Uso: MAM=<binario> ARCTO_LIBD=<lib> DIR=<dir do arquivo> PREFIX=<p> bash gate9-zfp-disco.sh
set -e
if type module >/dev/null 2>&1; then module load rocm/7.0.2 2>/dev/null || module load rocm 2>/dev/null || true; fi
export ROCM_PATH=${ROCM_PATH:-/opt/rocm}
export HIP_VISIBLE_DEVICES=0 ROCR_VISIBLE_DEVICES=0
export HSA_ENABLE_SDMA=0
cd ~/mamute-work
ARCTO_LIBD=${ARCTO_LIBD:-$HOME/sdrbench-out-mi300a/work/arcto/build_5c60be3/lib}
export LD_LIBRARY_PATH=$ARCTO_LIBD:$ROCM_PATH/lib:${LD_LIBRARY_PATH:-}
MAM=${MAM:-$PWD/build_s6b/src/interfaces/mamute}
DIR=${DIR:-/tmp/cristiano.kunas/ckpt-disk}; mkdir -p "$DIR"
P=${PREFIX:-s9}
echo "binario: $MAM  disco: $DIR ($(df -hT "$DIR" | tail -1 | awk '{print $1, $2, $5" livres"}'))"
run_case() { # OUT extra_lines...
  local OUT=$1; shift
  rm -rf "$OUT" && mkdir -p "$OUT"
  cp inputs_med/*.toml inputs_med/*.json "$OUT/" 2>/dev/null || true
  cp -r inputs_med/projects "$OUT/projects"
  local L K
  for L in "$@"; do
    K=${L%% *}
    grep -vE "^[[:space:]]*${K}[[:space:]]*=" "$OUT/rtm.toml" > "$OUT/rtm.toml.tmp"
    printf '%s\n' "$L" | cat - "$OUT/rtm.toml.tmp" > "$OUT/rtm.toml"; rm -f "$OUT/rtm.toml.tmp"
  done
  ( cd "$OUT" && "$MAM" rtm rtm.toml > run.log 2>&1 ) || { echo "FALHOU: $OUT"; tail -8 "$OUT/run.log"; return 1; }
  local MEAN; MEAN=$(grep -oE "time=[0-9.]+" "$OUT/run.log" | sed 's/time=//' | python3 -c "import sys; v=[float(x) for x in sys.stdin]; print(f'{sum(v)/len(v):.3f}' if v else 'nan')")
  grep -m1 -E "shot ratio" "$OUT/run.log" | sed -e 's/\x1b\[[0-9;]*m//g' | cut -c40-160 || true
  grep -m1 -E "disk: wrote" "$OUT/run.log" | sed -e 's/\x1b\[[0-9;]*m//g' | cut -c40-220 || true
  echo "TEMPO_MEDIO_SHOT $OUT $MEAN s"
}
metrics() { python3 - "$1" "$2" <<'PYEOF'
import sys, array, math
def load(p):
    b = open(p, 'rb').read(); cube = lambda n: round(n ** (1.0 / 3)) ** 3 == n
    code = 'f' if cube(len(b) // 4) else 'd'; a = array.array(code); a.frombytes(b); return a
a = load(sys.argv[1] + '/projects/example/data/rtm_image.bin'); b = load(sys.argv[2] + '/projects/example/data/rtm_image.bin')
n = len(a); maxe = max(abs(x - y) for x, y in zip(a, b)); rng = max(a) - min(a)
sa = sum(a) / n; sb = sum(b) / n; cov = va = vb = 0.0
for x, y in zip(a, b): cov += (x - sa) * (y - sb); va += (x - sa) ** 2; vb += (y - sb) ** 2
print(f"  max|err|={maxe:.3e} ({maxe / rng:.2e} do range) pearson={cov / math.sqrt(va * vb):.9f}")
PYEOF
}
IMG=projects/example/data/rtm_image.bin
same() { cmp -s "$1/$IMG" "$2/$IMG" && echo "IGUAL   $1 == $2" || echo "DIFERIU $1 != $2"; }
DK=('gpu_ckpt_place = "disk"' "gpu_ckpt_dir = \"$DIR\"")
run_case ${P}_none 'gpu_ckpt_compress = "none"'
echo "===== G1: raw e lz4 em disco (regressao do anel) ====="
run_case ${P}_raw_disk 'gpu_ckpt_compress = "raw"' "${DK[@]}"; same ${P}_none ${P}_raw_disk
run_case ${P}_lz4_disk 'gpu_ckpt_compress = "lz4"' "${DK[@]}"; same ${P}_none ${P}_lz4_disk
echo "===== G2: zfp 1e-6 em host e em disco ====="
run_case ${P}_zfp1e-6_host 'gpu_ckpt_compress = "zfp"' 'gpu_ckpt_zfp_tolerance = "1e-6"'; metrics ${P}_none ${P}_zfp1e-6_host
run_case ${P}_zfp1e-6_disk 'gpu_ckpt_compress = "zfp"' 'gpu_ckpt_zfp_tolerance = "1e-6"' "${DK[@]}"; metrics ${P}_none ${P}_zfp1e-6_disk
same ${P}_zfp1e-6_host ${P}_zfp1e-6_disk
echo "===== G3: zfp 1e-4 e 1e-9 em disco ====="
for TOL in 1e-4 1e-9; do
  run_case ${P}_zfp${TOL}_disk 'gpu_ckpt_compress = "zfp"' "gpu_ckpt_zfp_tolerance = \"$TOL\"" "${DK[@]}"; metrics ${P}_none ${P}_zfp${TOL}_disk
done
echo "GATE9 DONE"
