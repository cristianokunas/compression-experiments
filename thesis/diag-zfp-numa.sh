#!/bin/bash
# diag-zfp-numa.sh -- diagnostico D1: o zfp e bimodal por processo na MI300X (K2 de 29/09: abs1e-6 no TTI
# cai em ~29 ou ~54 GB/s no mesmo codigo). Dois fatores candidatos, cruzados aqui:
#   clock  o no fica em "Performance Level: auto" e o sclk ocioso cai a 131 MHz; o benchmark do zfp tem
#          pausas de host entre repeticoes. A regra ja existia no fletcher-bench (METHODOLOGY.md §4,
#          orchestrate/run_vianden_e2e.sh): `sudo rocm-smi -d 0 --setperfdeterminism 2100`
#          (--setperflevel nao e suportado neste no). Modos: auto | det.
#   numa   2 nos NUMA com numa_balancing ligado, e o zfp inclui o lado host (stream sai para ponteiro
#          de host). Condicoes: free (como o K2) | near (numactl no no da GPU) | far (no outro no).
# Mede o MESMO binario do K2 (build do RC em SCRATCH/sdrbench-work), PROCS processos x REPS repeticoes
# por celula, com LZ4 e Cascaded (so kernel) como controle. Nao altera o K2; grava em <no>/D1-zfp-numa/
# e devolve o no ao modo auto no fim.
# Uso (no no): diag-zfp-numa.sh <perfil> [PROCS]
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NODEP=${1:?perfil}; PROCS=${2:-3}
# shellcheck disable=SC1090,SC1091
source "$HERE/pins.env"; source "$HERE/nodes/$NODEP.env"; node_prelude
OUT="$RESULTS_ROOT/$NODE/${DIAG_NAME:-D1-zfp-numa}"; mkdir -p "$OUT"   # DIAG_NAME, CONDS e SCLK vem do ambiente
W="$SCRATCH/sdrbench-work/arcto"
RUNTIME_BIN=$(command -v singularity || command -v apptainer)
inSIF() { "$RUNTIME_BIN" exec --rocm -B "$HOME" -B "$SCRATCH" -B "$RESULTS_ROOT" -B "$SDRBENCH_DATA" "$SIF" bash -c "$1"; }
# no recem-deployado nao ha o build do K2: clona do bundle e constroi com a mesma receita do sdrbench-run
if [ ! -d "$W/.git" ]; then mkdir -p "$(dirname "$W")"; git clone -q "${ARCTO_BUNDLE:-$RESULTS_ROOT/bundles/arcto-thesis.bundle}" "$W" 2>/dev/null; fi
git -C "$W" checkout -q "$ARCTO_RC_TAG" || { echo "checkout falhou: $ARCTO_RC_TAG" >&2; exit 1; }
[ -e "$W/third_party/zfp/CMakeLists.txt" ] || git -C "$W" submodule update --init third_party/zfp
TAG=$(git -C "$W" rev-parse --short "$ARCTO_RC_TAG^{commit}"); B="build_$TAG"   # tag anotada: ^{commit}
if [ ! -x "$W/$B/bin/benchmark_zfp_single" ]; then
  inSIF "cd $W && cmake -S . -B $B -D CMAKE_PREFIX_PATH=/opt/rocm -D CMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -D CMAKE_HIP_ARCHITECTURES=$GFX -D CMAKE_BUILD_TYPE=Release -D BUILD_BENCHMARKS=ON -D BUILD_TESTS=OFF $WAVE32_FLAG \
    > $B.configure.log 2>&1 && cmake --build $B -j $(nproc) --target benchmark_lz4_chunked \
    --target benchmark_cascaded_chunked --target benchmark_zfp_single > $B.build.log 2>&1" \
    || { echo "BUILD FAIL $ARCTO_RC_TAG" >&2; tail -8 "$W/$B.build.log" >&2; exit 1; }
fi
command -v numactl >/dev/null || { echo "sem numactl no host" >&2; exit 1; }
BUS=$(rocm-smi --showbus 2>/dev/null | awk -v g="GPU[${HIP_VISIBLE_DEVICES:-0}]" '$1==g {print tolower($NF)}')
NEAR=$(cat "/sys/bus/pci/devices/$BUS/numa_node" 2>/dev/null || echo 0); [ "$NEAR" -lt 0 ] && NEAR=0
FAR=$(numactl -H | awk -v n="$NEAR" '/^node [0-9]+ cpus/ && $2!=n {print $2; exit}')
TTI=$(awk -F'\t' '$1=="tti_wavefield" {print $2}' "$SDRBENCH_DATA/MANIFEST.tsv")
DIMS=$(awk -F'\t' '$1=="tti_wavefield" {print $3}' "$SDRBENCH_DATA/MANIFEST.tsv")
{ echo "date=$(date -Is)"; echo "host=$(hostname)"; echo "node=$NODE"; echo "ref=$ARCTO_RC_TAG ($TAG)"
  echo "gpu=${HIP_VISIBLE_DEVICES:-0} bus=$BUS numa_near=$NEAR numa_far=$FAR"
  echo "numa_balancing=$(cat /proc/sys/kernel/numa_balancing)"; echo "procs=$PROCS reps=$REPS"
  numactl -H | sed 's/^/  /'; } > "$OUT/provenance.txt"
rm -f "$OUT/perrep.csv"
# teto da faixa valida de sclk do no (MI300X 2100 MHz, MI210 1700 MHz): fora da faixa o rocm-smi recusa
SCLK=${SCLK:-$(rocm-smi -d "${HIP_VISIBLE_DEVICES:-0}" --showsclkrange 2>/dev/null | sed -n 's/.*Valid sclk range: *[0-9]*Mhz *- *\([0-9]*\)Mhz.*/\1/p' | head -1)}
SCLK=${SCLK:-2100}; echo "sclk_det=$SCLK" >> "$OUT/provenance.txt"
for MODE in auto det; do
  if [ $MODE = det ]; then sudo -n rocm-smi -d "${HIP_VISIBLE_DEVICES:-0}" --setperfdeterminism "$SCLK" 2>&1 | grep -iE "determinism|error|not supported" | head -2
  else sudo -n rocm-smi -d "${HIP_VISIBLE_DEVICES:-0}" --resetperfdeterminism 2>&1 | grep -iE "determinism|error|not supported" | head -2; fi
  sleep 5
  { echo "== modo $MODE"; rocm-smi -d "${HIP_VISIBLE_DEVICES:-0}" --showperflevel 2>&1 | grep "GPU\["; rocm-smi -d "${HIP_VISIBLE_DEVICES:-0}" --showclocks 2>&1 | grep -i "sclk"; } >> "$OUT/provenance.txt"
  for P in $(seq 1 "$PROCS"); do
    for COND in ${CONDS:-free near far}; do
      case $COND in free) PIN="" ;; near) PIN="numactl --cpunodebind=$NEAR --membind=$NEAR" ;;
        far) PIN="numactl --cpunodebind=$FAR --membind=$FAR" ;; esac
      for BENCH in zfp lz4 cascaded; do
        T="${MODE}_${COND}_p${P}_${BENCH}"
        if [ $BENCH = zfp ]; then CMD="$B/bin/benchmark_zfp_single -f '$TTI' -3 $DIMS -m fixed_accuracy -r 1e-6 -w 3 -i $REPS -c"
        else CMD="$B/bin/benchmark_${BENCH}_chunked -f '$TTI' -p 65536 -w 3 -i $REPS -c true -g 0"; fi
        $PIN "$RUNTIME_BIN" exec --rocm -B "$HOME" -B "$SCRATCH" -B "$RESULTS_ROOT" -B "$SDRBENCH_DATA" "$SIF" bash -c \
          "cd $W && LD_LIBRARY_PATH=$B/lib:/opt/rocm/lib ARCTO_PER_REP_CSV=$OUT/perrep.csv ARCTO_PER_REP_TAG=$T $CMD" \
          > "$OUT/$T.csv" 2> "$OUT/$T.err"
        echo "[$(date +%H:%M:%S)] $T rc=$? sclk=$(rocm-smi -d "${HIP_VISIBLE_DEVICES:-0}" --showclocks 2>/dev/null | awk '/sclk/ {print $NF; exit}')"
      done
    done
  done
done
sudo -n rocm-smi -d "${HIP_VISIBLE_DEVICES:-0}" --resetperfdeterminism >/dev/null 2>&1
date -Is > "$OUT/.done"
