#!/bin/bash
# run-thesis.sh -- driver da reexecucao completa da tese (PLANO-REEXECUCAO-TESE.md §13 e §14).
#
# Um driver, um perfil por no (nodes/<no>.env), um estagio por item da matriz (K1..K8, F1..F5,
# R1..R6, mais G0 = portao de ambiente). Regras que o plano fixa e este script cumpre:
#   - builds e checkpoints em disco local (SCRATCH, NVMe/SSD do no); resultados na home
#     (RESULTS_ROOT/<no>/<estagio>/), gravados ao fim de cada item, nunca so no /tmp;
#   - pinos num lugar so (pins.env); o codigo chega por bundle, nunca por push;
#   - cada estagio deixa provenance.txt e um marcador .done; nao roda de novo sem --force;
#   - a mesma ordem em todos os nos: G0, K1..K8, F1..F5, R1..R6.
#
# Uso:
#   ./run-thesis.sh --node mi300a --stages "K1 K2"        # estagios escolhidos
#   ./run-thesis.sh --node lunaris --block K              # bloco inteiro
#   ./run-thesis.sh --node lunaris --all [--dry-run] [--force] [--reps N]
#   Bundles (default RESULTS_ROOT/bundles/): ARCTO_BUNDLE, MAMUTE_BUNDLE, FLETCHER_BUNDLE.
#
# Estado (Fase 1, 21/09): G0, K1..K7, F1..F5 (via fletcher-bench), R1..R5 (via rtm-run.sh) executaveis;
# K3 via k3-run.sh; R6 e esqueleto (rc=3).
set -u
set -o pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CE="$(cd "$HERE/.." && pwd)"
NODEP="" STAGES="" DRY=false FORCE=false REPS_OVERRIDE=""
while [ $# -gt 0 ]; do case "$1" in
  --node) NODEP="$2"; shift 2 ;;
  --stages) STAGES="$2"; shift 2 ;;
  --block) case "$2" in
      K) STAGES="K1 K2 K3 K4 K5 K6 K7 K8" ;; F) STAGES="F1 F2 F3 F4 F5" ;;
      R) STAGES="R1 R2 R3 R4 R5 R6" ;; G) STAGES="G0" ;;
      *) echo "bloco desconhecido: $2" >&2; exit 2 ;; esac; shift 2 ;;
  --all) STAGES="G0 K1 K2 K3 K4 K5 K6 K7 K8 F1 F2 F3 F4 F5 R1 R2 R3 R4 R5 R6"; shift ;;
  --dry-run) DRY=true; shift ;;
  --force) FORCE=true; shift ;;
  --reps) REPS_OVERRIDE="$2"; shift 2 ;;
  -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
  *) echo "argumento desconhecido: $1" >&2; exit 2 ;;
esac; done
[ -n "$NODEP" ] && [ -n "$STAGES" ] || { echo "obrigatorios: --node e (--stages | --block | --all)" >&2; exit 2; }
[ -f "$HERE/nodes/$NODEP.env" ] || { echo "perfil nao existe: $HERE/nodes/$NODEP.env" >&2; exit 2; }
# shellcheck disable=SC1090,SC1091
source "$HERE/pins.env"; source "$HERE/nodes/$NODEP.env"; node_prelude
[ -n "$REPS_OVERRIDE" ] && REPS="$REPS_OVERRIDE"
BUNDLES="$RESULTS_ROOT/bundles"
ARCTO_BUNDLE=${ARCTO_BUNDLE:-$BUNDLES/arcto-thesis.bundle}
MAMUTE_BUNDLE=${MAMUTE_BUNDLE:-$BUNDLES/mamute-thesis.bundle}
FLETCHER_BUNDLE=${FLETCHER_BUNDLE:-$BUNDLES/fletcher-thesis.bundle}
SDRBENCH_RUN="$CE/experiments/sdrbench/sdrbench-run.sh"
COMMIT_SWEEP="$CE/singularity/commit-sweep.sh"
export REPS WARMUP ZFP_BOUNDS

log() { echo "[$(date +%H:%M:%S) $NODE] $*"; }
run() { if $DRY; then echo "  (dry) $*"; else "$@"; fi; }
inSIF() { "$RUNTIME_BIN" exec --rocm -B "$HOME" -B "$SCRATCH" -B "$RESULTS_ROOT" "$SIF" bash -c "$1"; }
todo() { log "TODO ($1): $2"; return 3; }
# Governador de CPU (protocolo desde 30/09/2026, diagnostico D4 na MI300X): os nos do G5K vem em powersave
# (intel_pstate, nucleos ociosos a 800 MHz) e o tempo do zfp inclui copia feita pela CPU, que cai em patamares
# por processo (54, 33 e 29 GB/s). Com performance o zfp fica em 54.5 GB/s (IQR 0.8 %); LZ4 e Cascaded nao mudam.
# CPU_GOVERNOR no perfil do no e aplicado com sudo antes dos estagios; sem a variavel, o no fica como esta.
cpu_governor_now() { sort /sys/devices/system/cpu/cpufreq/policy*/scaling_governor 2>/dev/null | uniq -c | awk '{printf "%s(x%s) ", $2, $1}'; }
if [ -n "${CPU_GOVERNOR:-}" ] && ! $DRY; then
  for GF in /sys/devices/system/cpu/cpufreq/policy*/scaling_governor; do echo "$CPU_GOVERNOR" | sudo -n tee "$GF" >/dev/null 2>&1; done
  case "$(cpu_governor_now)" in "$CPU_GOVERNOR(x"*") "|"$CPU_GOVERNOR(x"*) log "governador de CPU: $(cpu_governor_now)" ;;
    *) echo "governador de CPU pedido ($CPU_GOVERNOR) nao aplicado: $(cpu_governor_now)" >&2; exit 1 ;; esac
fi

RUNTIME_BIN=$(command -v singularity || command -v apptainer || true)
if ! $DRY; then
  [ -n "$RUNTIME_BIN" ] || { echo "sem singularity/apptainer" >&2; exit 1; }
  [ -f "$SIF" ] || { echo "imagem ausente: $SIF" >&2; exit 1; }
  mkdir -p "$SCRATCH" "$RESULTS_ROOT/$NODE" "$BUNDLES"
fi

STAGE_DIR=""
stage_begin() { # nome
  STAGE_DIR="$RESULTS_ROOT/$NODE/$1"
  if [ -f "$STAGE_DIR/.done" ] && ! $FORCE; then log "$1 ja feito ($(cat "$STAGE_DIR/.done")); --force para refazer"; return 1; fi
  log "== $1 comeca =="; $DRY || mkdir -p "$STAGE_DIR"
  if $FORCE && ! $DRY; then   # os benchmarks fazem append no perrep.csv: rotacionar o antigo em vez de misturar corridas
    local OLD; for OLD in "$STAGE_DIR"/perrep.csv "$STAGE_DIR"/*/perrep.csv; do
      [ -f "$OLD" ] && { mv "$OLD" "${OLD%.csv}.prev-$(date +%Y%m%d-%H%M).csv"; log "$1: perrep.csv anterior rotacionado ($OLD)"; }
    done; rm -f "$STAGE_DIR/.done"
  fi
  $DRY || { echo "date=$(date -Is)"; echo "host=$(hostname)"; echo "node=$NODE gfx=$GFX"; echo "sif=$SIF"
    echo "stage=$1"; echo "reps=$REPS warmup=$WARMUP"; echo "arcto_rc=$ARCTO_RC_TAG mamute=$MAMUTE_PIN fletcher=$FLETCHER_PIN"
    echo "driver=$(git -C "$CE" rev-parse --short HEAD 2>/dev/null || echo unknown)"
    echo "HIP_VISIBLE_DEVICES=$HIP_VISIBLE_DEVICES"; echo "cpu_governor=$(cpu_governor_now)"; } > "$STAGE_DIR/provenance.txt"
  return 0
}
stage_end() { # nome rc
  if [ "$2" -eq 0 ]; then $DRY || date -Is > "$STAGE_DIR/.done"; log "== $1 ok =="; else log "== $1 FALHOU rc=$2 =="; fi
}

# ---------------------------------------------------------------- G0: portao de ambiente
stage_G0() { run bash "$HERE/gate-g0.sh" --node "$NODEP" --out "$STAGE_DIR"; }

# ---------------------------------------------------------------- K: kernel (ARCTO isolado)
sdrbench_manifest() { # dims reais do TTI no MANIFEST do no (o de agosto trazia 0,0,0)
  local MF="$SDRBENCH_DATA/MANIFEST.tsv"
  $DRY || sed -i 's/^\(tti_wavefield\t[^\t]*\t\)0,0,0\t/\1448,448,896\t/' "$MF"
}
stage_K1() { # SDRBench lossless: 5 campos x lz4/snappy/cascaded x 2 refs
  sdrbench_manifest
  SDR_SKIP_ZFP=1 run bash "$SDRBENCH_RUN" --sif "$SIF" --source "$ARCTO_BUNDLE" --data "$SDRBENCH_DATA" \
    --out "$STAGE_DIR" --work "$SCRATCH/sdrbench-work" --refs "$ARCTO_PORT_TAG $ARCTO_RC_TAG" --reps "$REPS"
}
stage_K2() { # SDRBench zfp: 5 campos x acc 1e-6..1e-9 (+rate16) x 2 refs; TTI com a forma 3D real
  sdrbench_manifest
  SDR_SKIP_LOSSLESS=1 ZFP_BOUNDS="$ZFP_BOUNDS" ZFP_BOUND_MODE=abs run bash "$SDRBENCH_RUN" --sif "$SIF" \
    --source "$ARCTO_BUNDLE" --data "$SDRBENCH_DATA" --out "$STAGE_DIR" --work "$SCRATCH/sdrbench-work" \
    --refs "$ARCTO_PORT_TAG $ARCTO_RC_TAG" --reps "$REPS"
}
stage_K3() { run bash "$HERE/k3-run.sh" --node "$NODEP" --out "$STAGE_DIR" --refs "$ARCTO_RC_TAG" --reps "$REPS"; }
stage_K4() { # varredura da tabela: f3e70b7 + knob, 9 tamanhos x 2 chunks, t050 x512; o benchmark
  # desse commit nao tem per-rep, entao cada repeticao e um processo (como no htsweep de 14/09)
  local C W B i N R rc=0
  for C in 65536 8192; do
    W="$SCRATCH/K4-work-c$C/arcto"   # builds no disco local (a home NFS/Lustre e 5 a 7x mais lenta)
    run bash "$COMMIT_SWEEP" --sif "$SIF" --source "$ARCTO_BUNDLE" --commits "$HERE/commits-hashtable.txt" \
      --out "$STAGE_DIR/chunk$C" --work "$SCRATCH/K4-work-c$C" --reps 1 --chunk "$C" --dup 512 --input tests/data/tti_rsf_64x64x64_t050.bin || true
    i=0
    for N in 16384 8192 4096 2048 1024 512 256 128 64; do
      i=$((i+1)); B=build_f3e70b7; [ $i -gt 1 ] && B=build_f3e70b7_v$i
      $DRY && { echo "  (dry) 30x $B chunk $C -> $STAGE_DIR/runs/ht${N}_c${C}_r*.csv"; continue; }
      [ -x "$W/$B/bin/benchmark_lz4_chunked" ] || { log "K4: sem $B"; rc=1; continue; }
      mkdir -p "$STAGE_DIR/runs"
      for R in $(seq 1 "$REPS"); do
        inSIF "cd $W && LD_LIBRARY_PATH=$W/$B/lib:/opt/rocm/lib $W/$B/bin/benchmark_lz4_chunked \
          -f tests/data/tti_rsf_64x64x64_t050.bin -p $C -x 512 -w $WARMUP -i 1 -c true -g 0" \
          > "$STAGE_DIR/runs/ht${N}_c${C}_r${R}.csv" 2> "$STAGE_DIR/runs/ht${N}_c${C}_r${R}.err" || { rc=1; log "K4 falhou ht=$N c=$C r=$R"; }
      done
      log "K4 ht=$N chunk=$C: $(ls "$STAGE_DIR/runs/ht${N}_c${C}"_r*.csv | wc -l) runs"
    done
  done
  return $rc
}
stage_K5() { # linhagem S0..S4 + tip + agregado, portao de bytes + 30 reps (tambem e o I.10)
  run bash "$COMMIT_SWEEP" --sif "$SIF" --source "$ARCTO_BUNDLE" --commits "$HERE/commits-lineage.txt" \
    --out "$STAGE_DIR" --work "$SCRATCH/K5-work" --reps "$REPS" --chunk 65536 --dup 512 --input tests/data/tti_rsf_64x64x64_t050.bin
}
stage_K6() { # regime pequeno (dup 16) na linhagem, 10 reps
  run bash "$COMMIT_SWEEP" --sif "$SIF" --source "$ARCTO_BUNDLE" --commits "$HERE/commits-lineage.txt" \
    --out "$STAGE_DIR" --work "$SCRATCH/K5-work" --reps 10 --chunk 65536 --dup 16 --input tests/data/tti_rsf_64x64x64_t050.bin
}
stage_K7() { # contadores nos 4 estados S0, S1, S3, S4 (E18): TCP, TCC, SQ, GRBM (+ SQ_INSTS para roofline)
  [ "$PMC" = no ] && { log "K7: sem contadores neste no"; return 0; }
  local W="$SCRATCH/K5-work/arcto" S G B rc=0
  [ -d "$W" ] || W="$RESULTS_ROOT/$NODE/K5/work/arcto"; [ -d "$W" ] || W="$STAGE_DIR/work/arcto"
  local GROUPS_ALL="TCP_TOTAL_CACHE_ACCESSES_sum,TCP_TCC_READ_REQ_sum TCC_HIT_sum,TCC_MISS_sum SQ_WAVES,SQ_BUSY_CYCLES GRBM_COUNT,GRBM_GUI_ACTIVE SQ_INSTS_VALU,SQ_INSTS_LDS,SQ_INSTS_VMEM_RD,SQ_INSTS_VMEM_WR"
  [ "$PMC" = sq ] && GROUPS_ALL="SQ_WAVES,SQ_BUSY_CYCLES SQ_INSTS_VALU,SQ_INSTS_LDS,SQ_INSTS_VMEM_RD,SQ_INSTS_VMEM_WR"
  for S in 8c9d684 61a3e6c 5658ba5 a1c1328; do   # S0, S1, S3, S4 da linhagem (tags ladder-thesis-*), os builds do K5
    B="$W/build_$S"
    for G in $GROUPS_ALL; do
      $DRY && { echo "  (dry) rocprofv3 --pmc ${G//,/ } $S"; continue; }
      [ -x "$B/bin/benchmark_lz4_chunked" ] || { log "K7: sem build $S (rode K5 antes)"; rc=1; break; }
      mkdir -p "$STAGE_DIR/$S/${G%%,*}"
      inSIF "cd $W && LD_LIBRARY_PATH=$B/lib:/opt/rocm/lib rocprofv3 --pmc ${G//,/ } --kernel-trace \
        --output-format csv -d $STAGE_DIR/$S/${G%%,*} -o pmc -- $B/bin/benchmark_lz4_chunked \
        -f tests/data/tti_rsf_64x64x64_t050.bin -x 64 -p 65536 -w 1 -i 1 -c true -g 0" \
        > "$STAGE_DIR/$S/${G%%,*}.log" 2>&1 || { rc=1; log "K7 falhou $S ${G%%,*}"; }
    done
  done
  return $rc
}
stage_K9() { # linhagem do Cascaded: ramo opt/cascaded-2026-08 (base 777135f, 17 commits de codigo) + agregado, 30 reps, TTI denso
  run bash "$COMMIT_SWEEP" --sif "$SIF" --source "$ARCTO_BUNDLE" --commits "$HERE/commits-cascaded.txt" \
    --bench benchmark_cascaded_chunked --out "$STAGE_DIR" --work "$SCRATCH/K9-work" --reps "$REPS" --chunk 65536 --dup 512 \
    --input tests/data/tti_rsf_64x64x64_t050.bin
}
stage_K8() { log "K8: razao x tabela em bytes sai dos ratio_*.csv do K4 (nada a rodar)"; return 0; }

# ---------------------------------------------------------------- F: Fletcher (forward + snapshots)
# fletcher-bench chega por bundle (FLETCHER_BENCH_BUNDLE) e roda contra os builds do G0 no disco
# local: os perfis de no do fletcher-bench (branch campaign/thesis-2026-10) leem estes caminhos do
# ambiente. Cada experimento roda com WARMUP=2 e REPEAT=$REPS; o zfp e varrido em ZFP_BOUNDS.
FLETCHER_BENCH_BUNDLE=${FLETCHER_BENCH_BUNDLE:-$BUNDLES/fletcher-bench.bundle}
fletcher_env() {
  local FB="$SCRATCH/fletcher-bench"
  [ -d "$FB/.git" ] || git clone -q -b campaign/thesis-2026-10 "$FLETCHER_BENCH_BUNDLE" "$FB" 2>/dev/null || return 1   # o bundle nao traz HEAD
  [ -x "$SCRATCH/g0/fletcher-modern/build_hip_f2/fletcher_HIP" ] || return 1
  export FLETCHER_ROOT="$SCRATCH/g0/fletcher-modern" ARCTO_DIR="$SCRATCH/g0/arcto" ARCTO_LIBDIR="$SCRATCH/g0/arcto/build_rc/lib" WDIR="$SCRATCH/benchwork"
  export WARMUP=2 REPEAT="$REPS"
  echo "$FB"
}
fletcher_exp() { # NN-nome [ZFP_ACC]
  local FB E="$1" ACC="${2:-}"
  FB=$(fletcher_env) || { todo "I.5" "fletcher-bench (bundle $FLETCHER_BENCH_BUNDLE) e os binarios HIP do G0 em $SCRATCH/g0/fletcher-modern"; return 3; }
  $DRY && { echo "  (dry) $FB/experiments/$E/run.sh $FLETCHER_NODE ZFP_ACC=${ACC:-default}"; return 0; }
  ( cd "$FB" && env ${ACC:+ZFP_ACC=$ACC} bash "experiments/$E/run.sh" "$FLETCHER_NODE" ) || return 1
  mkdir -p "$STAGE_DIR/${ACC:+zfp$ACC}"; cp -r "$FB/results/$FLETCHER_NODE/." "$STAGE_DIR/${ACC:+zfp$ACC}/"
}
stage_F1() { fletcher_exp 01-compute; }
stage_F2() { local A rc=0; for A in $ZFP_BOUNDS; do fletcher_exp 02-io-codecs "$A" || rc=$?; done; return $rc; }
stage_F3() { local A rc=0; for A in $ZFP_BOUNDS; do fletcher_exp 03-waterfall "$A" || rc=$?; done; return $rc; }
stage_F4() { fletcher_exp 04-io-scale "$(echo $ZFP_BOUNDS | cut -d' ' -f1)"; }
stage_F5() { local A rc=0; for A in $ZFP_BOUNDS; do REPEAT=1 fletcher_exp 06-zfp-quality "$A" || rc=$?; done; REPEAT=1 fletcher_exp 08-viz "$(echo $ZFP_BOUNDS | cut -d' ' -f1)" || rc=$?; return $rc; }

# ---------------------------------------------------------------- R: RTM (mamute), via rtm-run.sh
# casos: quick 31^3x501 (20 tiros), med 89^3x601 (20), big 89^3x1501 step 1 (36; 81 GB residentes),
# imaging 200^3x3001 step 8 (36; fonte na superficie, mute 10). 3 repeticoes do processo em quick/med.
RTM_RUN="$HERE/rtm-run.sh"
rtm() { # subdir caso stores place reps [shots]
  local SUB=$1 C=$2 ST=$3 PL=$4 RP=$5 SH=${6:-}
  run bash "$RTM_RUN" --node "$NODEP" --out "$STAGE_DIR/$SUB" --case "$C" --stores "$ST" --place "$PL" --reps "$RP" ${SH:+--shots $SH}
}
LOSSY="zfp1e-4 zfp1e-6 zfp1e-7 zfp1e-8 zfp1e-9"
stage_R1() { local rc=0
  rtm quick-host quick "none raw lz4 snappy cascaded $LOSSY ckptr tr" host 3 || rc=1
  if [ "$GPU_MEM_GB" -ge 64 ]; then rtm med-host med "none raw lz4 snappy cascaded $LOSSY ckptr tr" host 3 || rc=1
  else rtm med-host med "raw lz4 snappy cascaded $LOSSY tr" host 3 || rc=1; fi   # residente nao cabe
  return $rc; }
stage_R2() { rtm med-disk med "raw lz4 snappy zfp1e-6 zfp1e-9" disk 3; }
stage_R3() { local rc=0
  [ "$RESIDENT_BIG" = yes ] && { rtm big-resident big "none" host 1 || rc=1; }
  [ "$HOST_MEM_GB" -ge 100 ] && { rtm big-host big "lz4 zfp1e-6" host 1 || rc=1; }
  rtm big-disk big "lz4 zfp1e-6" disk 1 || rc=1; return $rc; }
stage_R4() { [ "$RESIDENT_IMAGING" = yes ] || { log "R4: imaging so onde o residente cabe (aqui nao)"; return 0; }
  rtm imaging imaging "none lz4 zfp1e-4 zfp1e-6 zfp1e-9 ckptr tr" host 1; }
stage_R5() { # gates de correcao no pino final: bytes (VERIFY) em quick/med e o produto escalar (I.7)
  local rc=0
  run bash "$RTM_RUN" --node "$NODEP" --out "$STAGE_DIR/verify-quick" --case quick --stores "none lz4 snappy cascaded" --place host --reps 1 --verify || rc=1
  run bash "$RTM_RUN" --node "$NODEP" --out "$STAGE_DIR/verify-quick-disk" --case quick --stores "raw lz4 zfp1e-6" --place disk --reps 1 --verify || rc=1
  [ -f "$RESULTS_ROOT/bundles/dotp-inputs.tar" ] && { run bash "$HERE/gate-dotp.sh" --node "$NODEP" --out "$STAGE_DIR/dotp-host" --inputs "$RESULTS_ROOT/bundles/dotp-inputs.tar" --cases "none lz4 snappy cascaded zfp" --place host || rc=1; }
  return $rc; }
stage_R6() { [ "$NODE" = mi300a ] || return 0; todo "R6" "imagem parcial a cada 6 tiros dentro do R4 (precisa de um dump periodico da imagem no mamute)"; }

# ---------------------------------------------------------------- laco principal
FAILED=""
for S in $STAGES; do
  type "stage_$S" >/dev/null 2>&1 || { echo "estagio desconhecido: $S" >&2; exit 2; }
  stage_begin "$S" || continue
  "stage_$S" > >(tee -a "${STAGE_DIR:-/dev/null}/stage.log" 2>/dev/null || cat) 2>&1; rc=$?
  stage_end "$S" "$rc"; [ "$rc" -eq 0 ] || FAILED="$FAILED $S"
done
[ -z "$FAILED" ] && { log "todos os estagios ok: $STAGES"; exit 0; }
log "estagios com falha ou pendentes:$FAILED"; exit 1
