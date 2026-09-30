#!/bin/bash
# chain-lossless.sh -- depois que o driver terminar o que esta rodando, refaz os estagios lossless no
# protocolo novo (governador de CPU em performance), na ordem de importancia para o artigo.
# O build do RC feito pelo diagnostico (diag-zfp-numa.sh) nao tem o benchmark do Snappy, e o sdrbench-run
# so constroi quando falta o do LZ4: completa o alvo antes do K1.
# Uso (no no): nohup bash chain-lossless.sh <perfil> &
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; NODEP=${1:?perfil}
# shellcheck disable=SC1090,SC1091
source "$HERE/pins.env"; source "$HERE/nodes/$NODEP.env"; node_prelude
sleep 20; while pgrep -f 'run-thesis[.]sh' >/dev/null || pgrep -f 'diag-zfp-numa[.]sh' >/dev/null; do sleep 30; done
W="$SCRATCH/sdrbench-work/arcto"; RUNTIME_BIN=$(command -v singularity || command -v apptainer)
for B in "$W"/build_*/; do
  [ -x "$B/bin/benchmark_snappy_chunked" ] && continue
  echo "[$(date +%H:%M:%S)] completando alvos em $B"
  "$RUNTIME_BIN" exec --rocm -B "$HOME" -B "$SCRATCH" "$SIF" bash -c "cd $W && cmake --build $B -j $(nproc) \
    --target benchmark_lz4_chunked --target benchmark_snappy_chunked --target benchmark_cascaded_chunked \
    --target benchmark_zfp_single > ${B%/}.build2.log 2>&1" || { echo "BUILD FAIL $B"; exit 1; }
done
bash "$HERE/launch-stages.sh" "$NODEP" "K5 --force" "K1 --force" "K9 --force" "K4 --force"
