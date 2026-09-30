#!/bin/bash
# diag-process-modes.sh -- diagnostico D5: o ponto de 16384 entradas do K4 remedido na MI300X (30/09) veio em
# tres niveis entre processos (11.4, 12.2 e 13.2 GB/s), enquanto o K5 mede 30 repeticoes dentro de UM processo
# e sai com IQR de 0.4 %. Pergunta: a vazao do kernel depende do processo (layout das alocacoes no device)?
# Mede PROCS processos independentes, cada um com 3 aquecimentos e 1 iteracao cronometrada (como o K4), para:
#   s0      K5 8c9d684   port, tabela de 16384 entradas em memoria global
#   final   K5 5c60be3   biblioteca otimizada
#   ht16384 K4 f3e70b7   port + knob, 16384 entradas
#   ht64    K4 f3e70b7_v9  port + knob, 64 entradas
# ROUNDS rodadas intercaladas, para separar efeito de ordem. Grava em <no>/D5-process-modes/runs/.
# Uso (no no): diag-process-modes.sh <perfil> [PROCS] [ROUNDS]
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; NODEP=${1:?perfil}; PROCS=${2:-30}; ROUNDS=${3:-2}
# shellcheck disable=SC1090,SC1091
source "$HERE/pins.env"; source "$HERE/nodes/$NODEP.env"; node_prelude
OUT="$RESULTS_ROOT/$NODE/D5-process-modes"; mkdir -p "$OUT/runs"
RUNTIME_BIN=$(command -v singularity || command -v apptainer)
declare -A BIN=( [s0]="$SCRATCH/K5-work/arcto/build_8c9d684" [final]="$SCRATCH/K5-work/arcto/build_5c60be3"
                 [ht16384]="$SCRATCH/K4-work-c65536/arcto/build_f3e70b7" [ht64]="$SCRATCH/K4-work-c65536/arcto/build_f3e70b7_v9" )
{ echo "date=$(date -Is)"; echo "host=$(hostname)"; echo "node=$NODE"; echo "procs=$PROCS rounds=$ROUNDS warmup=$WARMUP"
  echo "cpu_governor=$(sort /sys/devices/system/cpu/cpufreq/policy*/scaling_governor | uniq -c | awk '{printf "%s(x%s) ", $2, $1}')"
  echo "HIP_VISIBLE_DEVICES=${HIP_VISIBLE_DEVICES:-0}"; } > "$OUT/provenance.txt"
for RD in $(seq 1 "$ROUNDS"); do
  for K in s0 ht16384 final ht64; do
    B=${BIN[$K]}; W=$(dirname "$B")
    [ -x "$B/bin/benchmark_lz4_chunked" ] || { echo "sem build $B" >&2; continue; }
    for R in $(seq 1 "$PROCS"); do
      "$RUNTIME_BIN" exec --rocm -B "$HOME" -B "$SCRATCH" -B "$RESULTS_ROOT" "$SIF" bash -c \
        "cd $W && LD_LIBRARY_PATH=$B/lib:/opt/rocm/lib $B/bin/benchmark_lz4_chunked \
         -f tests/data/tti_rsf_64x64x64_t050.bin -p 65536 -x 512 -w $WARMUP -i 1 -c true -g 0" \
        > "$OUT/runs/${K}_rd${RD}_r${R}.csv" 2> "$OUT/runs/${K}_rd${RD}_r${R}.err"
    done
    echo "[$(date +%H:%M:%S)] $K rodada $RD: $PROCS processos"
  done
done
date -Is > "$OUT/.done"
