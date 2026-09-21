#!/bin/bash
# rtm-run.sh -- bloco R: o RTM do mamute com o store de checkpoint, por caso e por store, N
# repeticoes do processo, no protocolo da campanha (PLANO §5). Cada execucao: diretorio novo,
# rtm.toml com as chaves do store, MAMUTE_CKPT_LOG por execucao, log inteiro guardado, e as
# linhas "Processed shot" viram <out>/shots.csv (uma linha por tiro e repeticao); a imagem da
# primeira repeticao de cada store fica em <out>/<store>/rep1/ para o bloco Q (image_metrics.py).
#
# Casos (insumos: quick = rtm-inputs.sh; os outros = rtm-inputs-big.sh com os parametros abaixo):
#   quick    31^3, 501 niveis, 20 tiros            med      89^3, 601 niveis, 16 tiros (4x4)
#   big      89^3, 1501 niveis, 36 tiros (81 GB)   imaging  200^3, 3001 niveis, step 8, 36 tiros
# Stores: none | raw | lz4 | snappy | cascaded | zfp<tol> (ex.: zfp1e-6) | ckptr | tr
#   (ckptr = residente com borda aleatoria; tr = time-reversal, sem store). --place host|disk.
# Uso: rtm-run.sh --node <perfil> --out <dir> --case <caso> [--stores "none lz4 zfp1e-6"]
#                 [--place host] [--reps 3] [--shots N] [--verify]
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NODEP="" OUT="" CASE="" STORES="none raw lz4 snappy cascaded zfp1e-6 zfp1e-7 zfp1e-8 zfp1e-9" PLACE=host REPS_RUN=3 SHOTS="" VERIFY=0
while [ $# -gt 0 ]; do case "$1" in
  --node) NODEP="$2"; shift 2 ;; --out) OUT="$2"; shift 2 ;; --case) CASE="$2"; shift 2 ;;
  --stores) STORES="$2"; shift 2 ;; --place) PLACE="$2"; shift 2 ;; --reps) REPS_RUN="$2"; shift 2 ;;
  --shots) SHOTS="$2"; shift 2 ;; --verify) VERIFY=1; shift ;;
  *) echo "argumento desconhecido: $1" >&2; exit 2 ;; esac; done
[ -n "$NODEP" ] && [ -n "$OUT" ] && [ -n "$CASE" ] || { echo "uso: --node --out --case" >&2; exit 2; }
# shellcheck disable=SC1090,SC1091
source "$HERE/pins.env"; source "$HERE/nodes/$NODEP.env"; node_prelude
G="$SCRATCH/g0"; M="$G/mamute"; MAM="$M/build_rc/src/interfaces/mamute"; AB="$G/arcto/build_rc"
RUNTIME_BIN=$(command -v singularity || command -v apptainer)
inSIF() { "$RUNTIME_BIN" exec --rocm -B "$HOME" -B "$SCRATCH" -B "$RESULTS_ROOT" "$SIF" bash -c "$1"; }
mkdir -p "$OUT" "$RTM_DISK"
# ---- insumos do caso (uma vez por no, no disco local)
IN="$SCRATCH/rtm-inputs-$CASE"
case "$CASE" in
  quick)   inSIF "export LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib; bash $HERE/rtm-inputs.sh $M $MAM $IN" ;;
  med)     inSIF "export LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib NX=89 T=0.3 DT=0.0005 NSRC=16 STEP=1; bash $HERE/rtm-inputs-big.sh $M $MAM $IN" ;;   # 16 = 4x4: a malha de fontes e quadrada
  big)     inSIF "export LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib NX=89 T=1.2 DT=0.0008 NSRC=36 STEP=1; bash $HERE/rtm-inputs-big.sh $M $MAM $IN" ;;
  imaging) inSIF "export LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib NX=200 T=2.4 DT=0.0008 NSRC=36 STEP=8 MUTE=10 SRCZ=1; bash $HERE/rtm-inputs-big.sh $M $MAM $IN" ;;
  *) echo "caso desconhecido: $CASE" >&2; exit 2 ;;
esac > "$OUT/inputs.log" 2>&1 || { tail -5 "$OUT/inputs.log"; exit 1; }
{ echo "date=$(date -Is)"; echo "host=$(hostname) node=$NODE gfx=$GFX"; echo "case=$CASE stores=$STORES place=$PLACE reps=$REPS_RUN shots=${SHOTS:-all} verify=$VERIFY"
  echo "mamute=$(git -C "$M" rev-parse --short HEAD) arcto=$(git -C "$G/arcto" describe --tags --always)"; echo "sif=$SIF disk=$RTM_DISK"
  cat "$IN/PARAMS" 2>/dev/null; } > "$OUT/provenance.txt"
[ -f "$OUT/shots.csv" ] || echo "node,case,store,place,rep,shot,time_s,mem_mb,shot_ratio" > "$OUT/shots.csv"
run_one() { # store rep linhas-toml...
  local ST=$1 REP=$2; shift 2; local D="$SCRATCH/rtm-run-$CASE-$ST-$REP"; rm -rf "$D"; mkdir -p "$D"
  cp "$IN"/*.toml "$IN"/*.json "$D/" 2>/dev/null || true; cp -r "$IN/projects" "$D/projects"
  local L K; for L in "$@"; do K=${L%% *}; grep -vE "^[[:space:]]*${K}[[:space:]]*=" "$D/rtm.toml" > "$D/rtm.toml.tmp"; printf '%s\n' "$L" | cat - "$D/rtm.toml.tmp" > "$D/rtm.toml"; rm -f "$D/rtm.toml.tmp"; done
  local ENV="MAMUTE_CKPT_LOG=$OUT/$ST/ckpt-rep$REP.csv"; [ "$VERIFY" = 1 ] && ENV="$ENV MAMUTE_CKPT_VERIFY=1"
  mkdir -p "$OUT/$ST"; rm -f "$OUT/$ST/ckpt-rep$REP.csv"
  local t0; t0=$(date +%s.%N)
  inSIF "export LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib $ENV; cd $D && $MAM rtm rtm.toml" > "$D/run.log" 2>&1; local rc=$?
  local wall; wall=$(python3 -c "print(f'{$(date +%s.%N) - $t0:.3f}')")
  cp "$D/run.log" "$OUT/$ST/run-rep$REP.log"
  local RATIO; RATIO=$(sed -e 's/\x1b\[[0-9;]*m//g' "$D/run.log" | grep -oE 'shot ratio [0-9.]+' | tail -1 | awk '{print $3}')
  sed -e 's/\x1b\[[0-9;]*m//g' "$D/run.log" | grep -oE 'Processed shot [0-9]+, memory=[0-9.]+ [MG]B, time=[0-9.]+s' | \
    awk -v n="$NODE" -v c="$CASE" -v s="$ST" -v p="$PLACE" -v r="$REP" -v q="${RATIO:-}" '{sh=$3; sub(",","",sh); m=$4; sub("memory=","",m); u=$5; sub(",","",u); if(u=="GB") m=m*1024; t=$6; sub("time=","",t); sub("s","",t); print n","c","s","p","r","sh","t","m","q}' >> "$OUT/shots.csv"
  if [ "$REP" = 1 ]; then mkdir -p "$OUT/$ST/rep1"; cp "$D/projects/example/data/rtm_image.bin" "$OUT/$ST/rep1/" 2>/dev/null; cp "$D"/partials/rtm_image_before_posprocess_0.bin "$OUT/$ST/rep1/" 2>/dev/null; fi
  echo "$ST rep$REP rc=$rc wall=${wall}s ratio=${RATIO:-n/a} shots=$(sed -e 's/\x1b\[[0-9;]*m//g' "$D/run.log" | grep -c 'Processed shot')" | tee -a "$OUT/runs.txt"
  rm -rf "$D"
}
DK=(); [ "$PLACE" = disk ] && DK=('gpu_ckpt_place = "disk"' "gpu_ckpt_dir = \"$RTM_DISK\"")
NS=(); [ -n "$SHOTS" ] && NS=("n_src = $SHOTS")
for ST in $STORES; do for REP in $(seq 1 "$REPS_RUN"); do case "$ST" in
  none)  run_one none "$REP" 'gpu_ckpt_compress = "none"' "${NS[@]}" ;;
  raw|lz4|snappy|cascaded) run_one "$ST" "$REP" "gpu_ckpt_compress = \"$ST\"" "${DK[@]}" "${NS[@]}" ;;
  zfp*)  run_one "$ST" "$REP" 'gpu_ckpt_compress = "zfp"' "gpu_ckpt_zfp_tolerance = \"${ST#zfp}\"" "${DK[@]}" "${NS[@]}" ;;
  ckptr) run_one ckptr "$REP" 'gpu_ckpt_compress = "none"' 'wave_manager = "memory"' 'border_type = "random"' "${NS[@]}" ;;
  tr)    run_one tr "$REP" 'border_type = "random"' "${NS[@]}" ;;
  *) echo "store desconhecido: $ST" >&2 ;;
esac; done; done
echo "== fim: $OUT ($(wc -l < "$OUT/shots.csv") linhas em shots.csv)"
