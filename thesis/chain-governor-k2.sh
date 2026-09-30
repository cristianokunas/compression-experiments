#!/bin/bash
# chain-governor-k2.sh -- espera o driver terminar o que esta rodando no no, mede o diagnostico do governador
# de CPU (D4: powersave x performance, zfp com LZ4 e Cascaded de controle) e refaz o K2 no protocolo novo.
# Uso (no no): nohup bash chain-governor-k2.sh <perfil> &
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; NODEP=${1:?perfil}
sleep 20; while pgrep -f 'run-thesis[.]sh' >/dev/null; do sleep 30; done
DIAG_NAME=D4-zfp-governor GOVS="powersave performance" MODES=auto CONDS=free BENCHES="zfp lz4 cascaded" \
  bash "$HERE/diag-zfp-numa.sh" "$NODEP" 5
bash "$HERE/launch-stages.sh" "$NODEP" "K2 --force"
