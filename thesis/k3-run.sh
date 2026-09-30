#!/bin/bash
# k3-run.sh -- K3: escalonamento por tamanho (10 MB a 4 GB) x 4 codecs, 30 repeticoes per-rep,
# no pino rc (e no port quando pedido). Sinteticos por semente (k3-gen.py) e o TTI real.
# Uso: k3-run.sh --node <perfil> --out <dir> [--refs "$ARCTO_RC_TAG"] [--reps 30] [--sizes-mb "10 100 1024 4096"]
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; CE="$(cd "$HERE/.." && pwd)"
NODEP="" OUT="" REFS="" REPS_ARG="" SIZES="10 100 1024 4096"
while [ $# -gt 0 ]; do case "$1" in
  --node) NODEP="$2"; shift 2 ;; --out) OUT="$2"; shift 2 ;; --refs) REFS="$2"; shift 2 ;;
  --reps) REPS_ARG="$2"; shift 2 ;; --sizes-mb) SIZES="$2"; shift 2 ;;
  *) echo "argumento desconhecido: $1" >&2; exit 2 ;; esac; done
BOUNDS_ENV="${ZFP_BOUNDS:-}"   # a lista da linha de comando vence a de pins.env
# shellcheck disable=SC1090,SC1091
source "$HERE/pins.env"; source "$HERE/nodes/$NODEP.env"; node_prelude
[ -n "$BOUNDS_ENV" ] && ZFP_BOUNDS="$BOUNDS_ENV"
[ -n "$REPS_ARG" ] && REPS="$REPS_ARG"; [ -n "$REFS" ] || REFS="$ARCTO_RC_TAG"
BUNDLE="${ARCTO_BUNDLE:-$RESULTS_ROOT/bundles/arcto-thesis.bundle}"
RUNTIME_BIN=$(command -v singularity || command -v apptainer)
eval "$("$CE/singularity/check-node.sh" --sif "$SIF" 2>/dev/null | grep -E '^(GFX_ARCH|WAVE32_FLAG|NPROC)=')" || true
W="$SCRATCH/k3-work"; DATA="$SCRATCH/k3-data"; mkdir -p "$OUT" "$W" "$DATA"
inSIF() { "$RUNTIME_BIN" exec --rocm -B "$HOME" -B "$SCRATCH" -B "$RESULTS_ROOT" ${SDRBENCH_DATA:+-B "$SDRBENCH_DATA"} "$SIF" bash -c "$1"; }
python3 "$HERE/k3-gen.py" "$DATA" --sizes-mb $SIZES > "$OUT/gen.log" 2>&1 || { tail -3 "$OUT/gen.log"; exit 1; }
[ -d "$W/arcto/.git" ] || git clone -q "$BUNDLE" "$W/arcto"
{ echo "date=$(date -Is)"; echo "host=$(hostname) node=$NODE gfx=$GFX"; echo "refs=$REFS reps=$REPS sizes_mb=$SIZES"; echo "sif=$SIF"; echo "cpu_governor=$(sort /sys/devices/system/cpu/cpufreq/policy*/scaling_governor 2>/dev/null | uniq -c | awk '{printf "%s(x%s) ", $2, $1}')"; } > "$OUT/provenance.txt"
for REF in $REFS; do
  git -C "$W/arcto" checkout -q "$REF" || { echo "checkout falhou: $REF"; exit 1; }
  [ -e "$W/arcto/third_party/zfp/CMakeLists.txt" ] || git -C "$W/arcto" submodule update --init third_party/zfp
  TAG=$(git -C "$W/arcto" rev-parse --short HEAD); B="$W/arcto/build_$TAG"
  [ -x "$B/bin/benchmark_lz4_chunked" ] || inSIF "cd $W/arcto && cmake -S . -B $B -D CMAKE_PREFIX_PATH=/opt/rocm -D CMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -D CMAKE_HIP_ARCHITECTURES=$GFX -D CMAKE_BUILD_TYPE=Release -D BUILD_BENCHMARKS=ON -D BUILD_TESTS=OFF ${WAVE32_FLAG:-} > $B.configure.log 2>&1 \
    && cmake --build $B -j ${NPROC:-32} --target benchmark_lz4_chunked --target benchmark_snappy_chunked --target benchmark_cascaded_chunked --target benchmark_zfp_single > $B.build.log 2>&1" || { echo "BUILD FAIL $REF"; exit 1; }
  # sinteticos: os tres codecs lossless por chunk e o zfp 1D (fixed_accuracy 1e-6 relativo ao range; abs nao faz sentido em bytes)
  tail -n +2 "$DATA/MANIFEST-k3.tsv" | while IFS=$'\t' read -r NAME KIND MB SEED PATH_; do
    for CODEC in lz4 snappy cascaded; do
      inSIF "cd $W/arcto && LD_LIBRARY_PATH=$B/lib:/opt/rocm/lib ARCTO_PER_REP_CSV=$OUT/perrep.csv ARCTO_PER_REP_TAG=${TAG}_${CODEC}_${NAME} \
        $B/bin/benchmark_${CODEC}_chunked -f '$PATH_' -p 65536 -w $WARMUP -i $REPS -c true -g 0" > "$OUT/${TAG}_${CODEC}_${NAME}.csv" 2> "$OUT/${TAG}_${CODEC}_${NAME}.err"
      echo "  [$TAG] $CODEC $NAME rc=$?"
    done
  done
  # TTI real: o campo inteiro da SDRBench (719 MB, 3D) e o quadro de 64^3 duplicado ate ~4 GB
  TTI="$SDRBENCH_DATA/tti_wavefield.f32"
  if [ -f "$TTI" ]; then
    for CODEC in lz4 snappy cascaded; do
      for X in 1 6; do   # 719 MB e ~4.3 GB
        inSIF "cd $W/arcto && LD_LIBRARY_PATH=$B/lib:/opt/rocm/lib ARCTO_PER_REP_CSV=$OUT/perrep.csv ARCTO_PER_REP_TAG=${TAG}_${CODEC}_tti_x${X} \
          $B/bin/benchmark_${CODEC}_chunked -f '$TTI' -p 65536 -x $X -w $WARMUP -i $REPS -c true -g 0" > "$OUT/${TAG}_${CODEC}_tti_x${X}.csv" 2> "$OUT/${TAG}_${CODEC}_tti_x${X}.err"
        echo "  [$TAG] $CODEC tti x$X rc=$?"
      done
    done
    for TOL in ${ZFP_BOUNDS:-1e-6 1e-9}; do
      inSIF "cd $W/arcto && LD_LIBRARY_PATH=$B/lib:/opt/rocm/lib ARCTO_PER_REP_CSV=$OUT/perrep.csv ARCTO_PER_REP_TAG=${TAG}_zfp-abs${TOL}_tti \
        $B/bin/benchmark_zfp_single -f '$TTI' -3 448,448,896 -m fixed_accuracy -r $TOL -w $WARMUP -i $REPS -c" > "$OUT/${TAG}_zfp-abs${TOL}_tti.csv" 2> "$OUT/${TAG}_zfp-abs${TOL}_tti.err"
      echo "  [$TAG] zfp $TOL tti rc=$?"
    done
  fi
done
echo "== fim: $OUT"
