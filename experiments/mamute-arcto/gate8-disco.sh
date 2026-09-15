#!/bin/bash
# Passo 6 (store em disco, mamute >= passo 6): gates no med (89^3, 601 passos, step 1 = 601 niveis, 32 GB por tiro).
#   G1  raw em host  == none (byte-identico): o caminho batched sem codec nao altera nada
#   G2  raw em disco == none: escrita/leitura crua em disco
#   G3  lz4 e snappy em disco == none (bit-exato), VERIFY ligado no lz4
#   Custo: s/shot e as linhas "disk: wrote/read" de cada caso.
# Uso: MAM=<binario> DIR=<diretorio do arquivo de checkpoint> bash gate8-disco.sh
set -e
if type module >/dev/null 2>&1; then module load rocm/7.0.2 2>/dev/null || module load rocm 2>/dev/null || true; fi   # native node; inside the container there is no module
export ROCM_PATH=${ROCM_PATH:-/opt/rocm}
export HIP_VISIBLE_DEVICES=0 ROCR_VISIBLE_DEVICES=0
export HSA_ENABLE_SDMA=0
cd ~/mamute-work
ARCTO_LIBD=${ARCTO_LIBD:-$HOME/sweep_mi300a_568107/work/arcto/build_probe_native/lib}   # the libarcto the binary was built against
export LD_LIBRARY_PATH=$ARCTO_LIBD:$ROCM_PATH/lib:${LD_LIBRARY_PATH:-}
MAM=${MAM:-$PWD/build_s6/src/interfaces/mamute}
DIR=${DIR:-$PWD/ckpt-disk}; mkdir -p "$DIR"
P=${PREFIX:-s8}
echo "binario: $MAM  disco: $DIR ($(df -h "$DIR" | tail -1 | awk '{print $1, $4" livres"}'))"
run_case() { # OUT extra_lines...
  local OUT=$1; shift
  rm -rf "$OUT" && mkdir -p "$OUT"
  cp inputs_med/*.toml inputs_med/*.json "$OUT/" 2>/dev/null || true
  cp -r inputs_med/projects "$OUT/projects"
  local L K
  for L in "$@"; do
    K=${L%% *}
    grep -vE "^[[:space:]]*${K}[[:space:]]*=" "$OUT/rtm.toml" > "$OUT/rtm.toml.tmp"
    printf '%s\n' "$L" | cat - "$OUT/rtm.toml.tmp" > "$OUT/rtm.toml"; rm -f "$OUT/rtm.toml.tmp"
  done
  ( cd "$OUT" && "$MAM" rtm rtm.toml > run.log 2>&1 ) || { echo "FALHOU: $OUT"; tail -8 "$OUT/run.log"; return 1; }
  local MEAN; MEAN=$(grep -oE "time=[0-9.]+" "$OUT/run.log" | sed 's/time=//' | python3 -c "import sys; v=[float(x) for x in sys.stdin]; print(f'{sum(v)/len(v):.3f}' if v else 'nan')")
  grep -m1 -E "checkpoint store \[gpu" "$OUT/run.log" | sed -e 's/\x1b\[[0-9;]*m//g' | cut -c40-200 || true
  grep -m1 -E "disk: wrote" "$OUT/run.log" | sed -e 's/\x1b\[[0-9;]*m//g' | cut -c40-220 || true
  echo "TEMPO_MEDIO_SHOT $OUT $MEAN s"
}
IMG=projects/example/data/rtm_image.bin
same() { cmp -s "$1/$IMG" "$2/$IMG" && echo "IGUAL   $1 == $2" || echo "DIFERIU $1 != $2"; }
run_case ${P}_none 'gpu_ckpt_compress = "none"'
echo "===== G1: raw em host ====="
run_case ${P}_raw_host 'gpu_ckpt_compress = "raw"'; same ${P}_none ${P}_raw_host
echo "===== G2: raw em disco ====="
run_case ${P}_raw_disk 'gpu_ckpt_compress = "raw"' 'gpu_ckpt_place = "disk"' "gpu_ckpt_dir = \"$DIR\""; same ${P}_none ${P}_raw_disk
echo "===== G3: lz4 e snappy em disco ====="
MAMUTE_CKPT_VERIFY=1 run_case ${P}_lz4_disk 'gpu_ckpt_compress = "lz4"' 'gpu_ckpt_place = "disk"' "gpu_ckpt_dir = \"$DIR\""; same ${P}_none ${P}_lz4_disk
grep -m1 "VERIFY:" ${P}_lz4_disk/run.log | sed -e 's/\x1b\[[0-9;]*m//g' | cut -c40-160 || true
run_case ${P}_snappy_disk 'gpu_ckpt_compress = "snappy"' 'gpu_ckpt_place = "disk"' "gpu_ckpt_dir = \"$DIR\""; same ${P}_none ${P}_snappy_disk
echo "===== referencia de custo: lz4 em host ====="
run_case ${P}_lz4_host 'gpu_ckpt_compress = "lz4"'; same ${P}_none ${P}_lz4_host
ls -la "$DIR" | tail -3
echo "GATE8 DONE"
