#!/bin/bash
# fetch-sdrbench.sh -- monta o conjunto de campos reais da campanha SDRBench.
#
# Fontes (2026-08-31): o espelho HTTPS do SDRBench no Globus passou a exigir
# login, entao os campos vem das fontes primarias abertas:
#   Hurricane ISABEL  UCAR/VETS (original big-endian; convertido p/ LE aqui)
#   NYX baryon_density  Zenodo 7164063 (bytes identicos ao campo do SDRBench)
#   TTI (opcional, --tti <arquivo>)  nosso wavefield sismico, lossless apenas
#   Miranda  PENDENTE: atras de autenticacao Globus; adicionar quando logado
#
# Uso: ./fetch-sdrbench.sh <data_root> [--tti /caminho/wavefield.bin]
set -u
ROOT=${1:?uso: fetch-sdrbench.sh <data_root> [--tti arquivo]}
TTI=""; [ "${2:-}" = "--tti" ] && TTI="${3:?--tti precisa de arquivo}"
mkdir -p "$ROOT" && cd "$ROOT"

get() { [ -f "$2" ] && { echo "[fetch] $2 ja existe"; return 0; }
  echo "[fetch] baixando $2"
  curl -fL --retry 3 -C - -o "$2.part" "$1" && mv "$2.part" "$2"; }

# --- Hurricane ISABEL (UCAR, big-endian f32 500x500x100; sentinela 1e35) ----
for F in Pf48 Uf48 QVAPORf48; do
  get "https://www.vets.ucar.edu/vg/isabeldata/$F.bin.gz" "$F.bin.gz"
  if [ ! -f "hurricane_${F%f48}.f32" ]; then
    echo "[fetch] $F: gunzip + byteswap big-endian -> little-endian"
    gunzip -kc "$F.bin.gz" > "$F.be" && python3 - "$F.be" "hurricane_${F%f48}.f32" <<'PYEOF'
import sys, array
a = array.array('f')
with open(sys.argv[1],'rb') as fh: a.frombytes(fh.read())
a.byteswap()
a.tofile(open(sys.argv[2],'wb'))
PYEOF
    rm -f "$F.be"
  fi
done

# --- NYX baryon_density (Zenodo, LE f32 512^3) ------------------------------
get "https://zenodo.org/api/records/7164063/files/baryon_density.f32.dat/content" nyx_baryon_density.f32

# --- TTI local (opcional) ---------------------------------------------------
if [ -n "$TTI" ]; then
  [ -f tti_wavefield.f32 ] || cp "$TTI" tti_wavefield.f32
fi

# --- manifesto: sha256 + faixa (ignorando a sentinela 1e35 do ISABEL) -------
MF="$ROOT/MANIFEST.tsv"
echo -e "name\tpath\tdims\tdtype\tsha256\tmin\tmax" > "$MF"
row() { # name file dims
  [ -f "$2" ] || { echo "[fetch] AVISO: $2 ausente" >&2; return; }
  read -r MN MX SHA <<<"$(python3 - "$2" <<'PYEOF'
import sys, hashlib, array
data = open(sys.argv[1],'rb').read()
a = array.array('f'); a.frombytes(data)
vals = [x for x in a if abs(x) < 1e34]
print(min(vals), max(vals), hashlib.sha256(data).hexdigest())
PYEOF
)"
  echo -e "$1\t$ROOT/$2\t$3\tf32\t$SHA\t$MN\t$MX" >> "$MF"
}
row hurricane_P      hurricane_P.f32      "500,500,100"
row hurricane_U      hurricane_U.f32      "500,500,100"
row hurricane_QVAPOR hurricane_QVAPOR.f32 "500,500,100"
row nyx_baryon_density nyx_baryon_density.f32 "512,512,512"
[ -f tti_wavefield.f32 ] && row tti_wavefield tti_wavefield.f32 "0,0,0"
echo "[fetch] manifesto:"; column -t "$MF"
