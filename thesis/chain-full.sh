#!/bin/bash
# chain-full.sh -- cadeia completa num no recem-deployado, no protocolo de 30/09 (governador de CPU em
# performance): primeiro o diagnostico do governador (D4: o governador com que o no veio x performance, zfp com
# LZ4 e Cascaded de controle), depois os grupos de estagios na ordem dada.
# Uso (no no): nohup bash chain-full.sh <perfil> "K9" "K2 --force" "K5 --force" ... &
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; NODEP=${1:?perfil}; shift
GOV0=$(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_governor 2>/dev/null || echo powersave)
[ "$GOV0" = performance ] && GOVS="performance" || GOVS="$GOV0 performance"
DIAG_NAME=D4-zfp-governor GOVS="$GOVS" MODES=auto CONDS=free BENCHES="zfp lz4 cascaded" \
  bash "$HERE/diag-zfp-numa.sh" "$NODEP" 5
bash "$HERE/launch-stages.sh" "$NODEP" "$@"
