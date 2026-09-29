#!/bin/bash
# launch-stages.sh -- dispara grupos de estagios do run-thesis.sh em sequencia, em background, com o
# log em RESULTS_ROOT (sobrevive ao ssh). Cada grupo e uma string de estagios; um "--force" no fim
# do grupo refaz estagios ja marcados .done.
# Uso: launch-stages.sh <perfil> "K5 K4 K7" "K2 --force"
set -e
HERE=$(cd "$(dirname "$0")" && pwd); NODEP=$1; shift
[ -f "$HERE/nodes/$NODEP.env" ] || { echo "perfil nao existe: $NODEP" >&2; exit 2; }
# shellcheck disable=SC1090,SC1091
source "$HERE/pins.env"; source "$HERE/nodes/$NODEP.env"
mkdir -p "$RESULTS_ROOT"
LOG="$RESULTS_ROOT/$NODE-$(date +%Y%m%d-%H%M)-$(echo "$@" | tr -cs 'A-Za-z0-9' '_' | cut -c1-40).log"
nohup bash -c '
  HERE=$1; NODEP=$2; shift 2
  for G in "$@"; do
    F=""; case "$G" in *--force) F=--force; G=${G% --force} ;; esac
    echo "[$(date -Is)] grupo: $G $F"
    bash "$HERE/run-thesis.sh" --node "$NODEP" --stages "$G" $F || echo "[$(date -Is)] grupo terminou com rc=$?"
  done
  echo "[$(date -Is)] launch-stages: fim"' _ "$HERE" "$NODEP" "$@" > "$LOG" 2>&1 < /dev/null &
echo "pid=$! log=$LOG"
