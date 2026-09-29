#!/bin/bash
# collect.sh -- colhe os resultados fechados de um no para thesis/results/<perfil>/<item>/ (sem work/),
# como manda a regra da campanha (resultado entra na branch logo depois de cada item).
# Uso: collect.sh <perfil> <item> [<item> ...]      perfis: lunaris mi300a larochette-mi210 vianden-mi300x neowise-mi50
set -e
HERE=$(cd "$(dirname "$0")" && pwd); NODEP=$1; shift
case "$NODEP" in
  lunaris)          SRC="lunaris.gppd:/ssd/cakunas/thesis-2026-10/lunaris" ;;
  mi300a)           SRC="sdumont:thesis-2026-10/mi300a" ;;
  larochette-mi210) SRC="luxembourg.g5k:thesis-2026-10/larochette-mi210" ;;
  vianden-mi300x)   SRC="luxembourg.g5k:thesis-2026-10/vianden-mi300x" ;;
  neowise-mi50)     SRC="lyon.g5k:thesis-2026-10/neowise-mi50" ;;
  *) echo "perfil desconhecido: $NODEP" >&2; exit 2 ;;
esac
for IT in "$@"; do
  DST="$HERE/results/$NODEP/$IT"; mkdir -p "$DST"
  rsync -az --exclude 'work/' -e "ssh -o BatchMode=yes -o ConnectTimeout=25" "$SRC/$IT/" "$DST/"
  if [ -f "$DST/.done" ]; then echo "$NODEP/$IT: colhido ($(cat "$DST/.done"), $(du -sh "$DST" | cut -f1))"; else echo "$NODEP/$IT: colhido, SEM .done (estagio nao fechou?)" >&2; fi
done
