#!/bin/bash
# exp-ring.sh -- I.2a: onde o anel de disco gasta o tempo (instrumentacao em GpuCkptDiskRing.h).
# Reconstroi o mamute do G0 (com o header novo ja copiado) dentro do container e roda o quick com
# N tiros em tres casos: lz4 em host (referencia), lz4 em disco (default) e lz4 em disco com
# MAMUTE_CKPT_RING_SYNC=owner (espera do evento na thread dona). Saida: <out>/<caso>.log e resumo.
# Uso: exp-ring.sh --node <perfil> --out <dir> [--shots N] [--cases "lz4h lz4d lz4d_owner"]
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NODEP="" OUT="" SHOTS=2 CASES="lz4h lz4d lz4d_owner"
while [ $# -gt 0 ]; do case "$1" in
  --node) NODEP="$2"; shift 2 ;; --out) OUT="$2"; shift 2 ;; --shots) SHOTS="$2"; shift 2 ;;
  --cases) CASES="$2"; shift 2 ;; *) echo "argumento desconhecido: $1" >&2; exit 2 ;; esac; done
# shellcheck disable=SC1090,SC1091
source "$HERE/pins.env"; source "$HERE/nodes/$NODEP.env"; node_prelude
G="$SCRATCH/g0"; M="$G/mamute"; MB="$M/build_rc"; MAM="$MB/src/interfaces/mamute"; A="$G/arcto"; AB="$A/build_rc"
IN="$G/rtm-inputs-quick"; mkdir -p "$OUT" "$RTM_DISK"
RUNTIME_BIN=$(command -v singularity || command -v apptainer)
inSIF() { "$RUNTIME_BIN" exec --rocm -B "$HOME" -B "$SCRATCH" -B "$RESULTS_ROOT" "$SIF" bash -c "$1"; }
{ echo "date=$(date -Is)"; echo "host=$(hostname) node=$NODE gfx=$GFX"; echo "shots=$SHOTS cases=$CASES"
  echo "ring_header_sha=$(sha256sum "$M/src/core/common/wavefield/GpuCkptDiskRing.h" | cut -c1-12)"; } > "$OUT/provenance.txt"
echo "== rebuild mamute (incremental)"; inSIF "cmake --build $MB -j 32 > $OUT/rebuild.log 2>&1" || { tail -5 "$OUT/rebuild.log"; exit 1; }
run_case() { # nome env linhas-toml...
  local C=$1 ENV=$2; shift 2; local O="$G/ring-$C"; rm -rf "$O"; mkdir -p "$O"
  cp "$IN"/*.toml "$IN"/*.json "$O/" 2>/dev/null || true; cp -r "$IN/projects" "$O/projects"
  local L K; for L in "n_src = $SHOTS" "$@"; do K=${L%% *}; grep -vE "^[[:space:]]*${K}[[:space:]]*=" "$O/rtm.toml" > "$O/rtm.toml.tmp"; printf '%s\n' "$L" | cat - "$O/rtm.toml.tmp" > "$O/rtm.toml"; rm -f "$O/rtm.toml.tmp"; done
  inSIF "export LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib; $ENV cd $O && $MAM rtm rtm.toml" > "$O/run.log" 2>&1; local rc=$?
  cp "$O/run.log" "$OUT/$C.log"
  echo "-- $C rc=$rc"; sed -e 's/\x1b\[[0-9;]*m//g' "$O/run.log" | grep -oE "(Processed shot [0-9]+.*time=[0-9.]+s|disk: wrote.*GB/s\)|ring: .*acquires\))" | tail -4 | cut -c1-200
}
DK=('gpu_ckpt_place = "disk"' "gpu_ckpt_dir = \"$RTM_DISK\"")
for C in $CASES; do case "$C" in
  lz4h) run_case lz4h "" 'gpu_ckpt_compress = "lz4"' ;;
  lz4d) run_case lz4d "" 'gpu_ckpt_compress = "lz4"' "${DK[@]}" ;;
  lz4d_owner) run_case lz4d_owner "MAMUTE_CKPT_RING_SYNC=owner" 'gpu_ckpt_compress = "lz4"' "${DK[@]}" ;;
  rawd) run_case rawd "" 'gpu_ckpt_compress = "raw"' "${DK[@]}" ;;
  zfpd) run_case zfpd "" 'gpu_ckpt_compress = "zfp"' 'gpu_ckpt_zfp_tolerance = "1e-6"' "${DK[@]}" ;;
esac; done
echo "== fim: $OUT"
