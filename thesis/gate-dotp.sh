#!/bin/bash
# gate-dotp.sh -- I.7: teste do produto escalar (Claerbout) com o forward restaurado do store.
# L = Born (mamute bm, GPU), L^T = adjunto de Born (mamute lsm, GPU, um gradiente em m0 = 0),
# com gpu_ckpt_compress = none | lz4 | snappy | cascaded | zfp (bounds em ZFP_BOUNDS) e, para
# os codecs, place = host | disk. Os insumos (test/dot-product do mamute, gerados localmente
# pelos scripts/data/*.py: precisam de scipy) chegam no tarball dotp.tar (dotp/{*.toml,*.json,
# data/,coords/}). Saida: <out>/<caso>/{dcalc_0.bin,gradient_before_posprocess_0.bin} para o
# dot_product.py (rodado onde houver numpy: local ou no no), mais <out>/cases.txt.
# Precisa do mamute compilado com QC_TEST=ON (gradient_before_posprocess). Uso:
#   gate-dotp.sh --node <perfil> --out <dir> --inputs <dotp.tar> [--cases "none lz4 zfp"] [--place host|disk]
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NODEP="" OUT="" TAR="" CASES="none lz4 snappy cascaded zfp" PLACE="host"
while [ $# -gt 0 ]; do case "$1" in
  --node) NODEP="$2"; shift 2 ;; --out) OUT="$2"; shift 2 ;; --inputs) TAR="$2"; shift 2 ;;
  --cases) CASES="$2"; shift 2 ;; --place) PLACE="$2"; shift 2 ;;
  *) echo "argumento desconhecido: $1" >&2; exit 2 ;; esac; done
BOUNDS_ENV="${ZFP_BOUNDS:-}"   # a lista pedida na linha de comando vence a de pins.env
# shellcheck disable=SC1090,SC1091
source "$HERE/pins.env"; source "$HERE/nodes/$NODEP.env"; node_prelude
[ -n "$BOUNDS_ENV" ] && ZFP_BOUNDS="$BOUNDS_ENV"
G="$SCRATCH/g0"; M="$G/mamute"; MAM="$M/build_rc/src/interfaces/mamute"; AB="$G/arcto/build_rc"
RUNTIME_BIN=$(command -v singularity || command -v apptainer)
inSIF() { "$RUNTIME_BIN" exec --rocm -B "$HOME" -B "$SCRATCH" -B "$RESULTS_ROOT" "$SIF" bash -c "$1"; }
mkdir -p "$OUT" "$RTM_DISK"; : > "$OUT/cases.txt"
grep -q 'QC_TEST:BOOL=ON' "$M/build_rc/CMakeCache.txt" || { echo "mamute sem QC_TEST=ON em $M/build_rc" >&2; exit 1; }
W="$SCRATCH/dotp"; rm -rf "$W"; mkdir -p "$W"; tar -C "$W" -xf "$TAR"; IN="$W/dotp"
run_case() { # nome linhas-toml-do-lsm...
  local C=$1; shift; local D="$W/case-$C"; rm -rf "$D"; cp -r "$IN" "$D"
  sed -i "s|proj_dir = .*|proj_dir = \"$D\"|" "$D"/*.toml
  sed -i "1i gpu_api = \"omp\"\nborder_type = \"damping\"" "$D/bm.toml" "$D/lsm.toml"
  local L; for L in "$@"; do printf '%s\n' "$L" | cat - "$D/lsm.toml" > "$D/lsm.toml.new" && mv "$D/lsm.toml.new" "$D/lsm.toml"; done
  inSIF "export LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib; cd $D && $MAM bm bm.toml > bm.log 2>&1 && $MAM lsm lsm.toml > lsm.log 2>&1"; local rc=$?
  mkdir -p "$OUT/$C"; cp "$D/data/dcalc_0.bin" "$D/partials/gradient_before_posprocess_0.bin" "$D/lsm.log" "$OUT/$C/" 2>/dev/null
  echo "$C rc=$rc $(sed -e 's/\x1b\[[0-9;]*m//g' "$D/lsm.log" | grep -oE 'shot ratio [0-9.]+' | head -1)" | tee -a "$OUT/cases.txt"
}
DK=(); [ "$PLACE" = disk ] && DK=('gpu_ckpt_place = "disk"' "gpu_ckpt_dir = \"$RTM_DISK\"")
for C in $CASES; do case "$C" in
  none) run_case none ;;
  lz4|snappy|cascaded) run_case "$C-$PLACE" "gpu_ckpt_compress = \"$C\"" "${DK[@]}" ;;
  zfp) for T in ${ZFP_BOUNDS:-1e-6 1e-7 1e-8 1e-9}; do run_case "zfp$T-$PLACE" 'gpu_ckpt_compress = "zfp"' "gpu_ckpt_zfp_tolerance = \"$T\"" "${DK[@]}"; done ;;
esac; done
echo "== fim: $OUT (avaliar com dotp-eval.py)"
