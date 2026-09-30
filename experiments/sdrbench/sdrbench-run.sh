#!/bin/bash
# sdrbench-run.sh -- mede os codecs do ARCTO sobre campos reais do SDRBench,
# comparando dois refs (baseline pos-hipify vs arvore otimizada), tudo dentro
# da imagem toolchain (ROCm 7.0.1).
#
# Uso:
#   ./sdrbench-run.sh --sif IMG --source BUNDLE --data ROOT --out DIR \
#       [--refs "refA refB"] [--reps N] [--only REGEX]
#       [--work DIR]   (clone+builds em disco local; default --out/work)
#   env: ZFP_BOUNDS="1e-6 1e-7 1e-8 1e-9"  ZFP_BOUND_MODE=abs|rel  ZFP_RATE16=1
#        SDR_SKIP_LOSSLESS=1 (so zfp, estagio K2)  SDR_SKIP_ZFP=1 (so lossless, estagio K1)
#
# Por campo do MANIFEST.tsv:
#   lz4/snappy/cascaded chunked (-p 65536, 30 reps, per-rep CSV, ratio no CSV)
#   zfp_single (so f32; f64 usa a copia .as_f32): fixed_rate 16 e
#   fixed_accuracy com tolerancia relativa ao range (1e-2 e 1e-4)
set -u
set -o pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SIF="" SRC="" DATA="" OUTDIR="" WORK="" REPS=30 ONLY="."
REFS="baseline/post-hipify-2026-08 bench/sdrbench-2026-08"
while [ $# -gt 0 ]; do case "$1" in
  --sif) SIF="$2"; shift 2 ;;
  --source) SRC="$2"; shift 2 ;;
  --data) DATA="$2"; shift 2 ;;
  --out) OUTDIR="$2"; shift 2 ;;
  --refs) REFS="$2"; shift 2 ;;
  --reps) REPS="$2"; shift 2 ;;
  --only) ONLY="$2"; shift 2 ;;
  --work) WORK="$2"; shift 2 ;;
  *) echo "arg desconhecido: $1" >&2; exit 2 ;;
esac; done
[ -n "$SIF" ] && [ -n "$SRC" ] && [ -n "$DATA" ] && [ -n "$OUTDIR" ] || { echo "obrigatorios: --sif --source --data --out" >&2; exit 2; }
SIF=$(readlink -f "$SIF"); DATA=$(readlink -f "$DATA"); SRC=$(readlink -f "$SRC")
MF="$DATA/MANIFEST.tsv"; [ -f "$MF" ] || { echo "sem $MF (rode fetch-sdrbench.sh)" >&2; exit 1; }

eval "$("$HERE/../../singularity/check-node.sh" --sif "$SIF" 2>/dev/null | grep -E '^(RUNTIME_BIN|GPU_DEV|GFX_ARCH|WAVE32_FLAG|NPROC)=')" || true
[ "${GPU_DEV:-no}" = yes ] || { echo "sem /dev/kfd" >&2; exit 1; }
[ -n "${GFX_ARCH:-}" ] || { echo "gfx nao detectado" >&2; exit 1; }
export HIP_VISIBLE_DEVICES=${HIP_VISIBLE_DEVICES:-0}
mkdir -p "$OUTDIR"; OUTDIR=$(readlink -f "$OUTDIR")
# --work: clone e builds num disco local (NVMe); default dentro de --out
[ -n "$WORK" ] || WORK="$OUTDIR/work"; mkdir -p "$WORK"; WORK=$(readlink -f "$WORK")
inSIF() { "$RUNTIME_BIN" exec --rocm -B "$HOME" -B "$OUTDIR" -B "$DATA" -B "$WORK" "$SIF" bash -c "$1"; }

[ -d "$WORK/arcto/.git" ] || git clone -q "$SRC" "$WORK/arcto"
cd "$WORK/arcto"

"$HERE/../../singularity/snapshot-node.sh" --out "$OUTDIR/node-snapshot" --sif "$SIF" --results-dir "$OUTDIR" >&2 || true
{ echo "date=$(date -Is)"; echo "host=$(hostname)"; echo "gfx=$GFX_ARCH"; echo "sif=$SIF"
  echo "rocm=$(inSIF 'cat /opt/rocm/.info/version')"; echo "refs=$REFS"; echo "reps=$REPS"
  echo "manifest_sha=$(sha256sum "$MF" | cut -d' ' -f1)"
  echo "HIP_VISIBLE_DEVICES=$HIP_VISIBLE_DEVICES"
  echo "cpu_governor=$(sort /sys/devices/system/cpu/cpufreq/policy*/scaling_governor 2>/dev/null | uniq -c | awk '{printf "%s(x%s) ", $2, $1}')"; } > "$OUTDIR/provenance.txt"

for REF in $REFS; do
  git checkout -q "$REF" || { echo "checkout falhou: $REF" >&2; exit 1; }
  [ -e third_party/zfp/CMakeLists.txt ] || git submodule update --init third_party/zfp
  TAG=$(git rev-parse --short HEAD); B="build_$TAG"
  echo "== ref $REF ($TAG, $(git describe --tags --always)) =="
  if [ ! -x "$B/bin/benchmark_lz4_chunked" ]; then
    inSIF "cd $WORK/arcto && cmake -S . -B $B \
      -D CMAKE_PREFIX_PATH=/opt/rocm -D CMAKE_POLICY_VERSION_MINIMUM=3.5 \
      -D CMAKE_HIP_ARCHITECTURES=$GFX_ARCH -D CMAKE_BUILD_TYPE=Release \
      -D BUILD_BENCHMARKS=ON -D BUILD_TESTS=OFF $WAVE32_FLAG \
      > $B.configure.log 2>&1 && \
      cmake --build $B -j $NPROC --target benchmark_lz4_chunked \
        --target benchmark_snappy_chunked --target benchmark_cascaded_chunked \
        --target benchmark_zfp_single > $B.build.log 2>&1" \
      || { echo "BUILD FAIL $REF"; tail -8 "$B.build.log"; exit 1; }
  fi
  { echo "commit=$(git rev-parse HEAD)"; echo "describe=$(git describe --tags --always)"; } > "$B/ATTEMPT"

  tail -n +2 "$MF" | while IFS=$'\t' read -r NAME PATH_ DIMS DTYPE SHA MN MX; do
    echo "$NAME" | grep -qE "$ONLY" || continue
    for CODEC in lz4 snappy cascaded; do
      [ "${SDR_SKIP_LOSSLESS:-0}" = 1 ] && break
      inSIF "cd $WORK/arcto && LD_LIBRARY_PATH=$B/lib:/opt/rocm/lib \
        ARCTO_PER_REP_CSV=$OUTDIR/perrep.csv ARCTO_PER_REP_TAG=${TAG}_${CODEC}_${NAME} \
        $B/bin/benchmark_${CODEC}_chunked -f '$PATH_' -p 65536 -w 3 -i $REPS -c true -g 0" \
        > "$OUTDIR/${TAG}_${CODEC}_${NAME}.csv" 2> "$OUTDIR/${TAG}_${CODEC}_${NAME}.err"
      echo "  [$TAG] $CODEC $NAME rc=$?"
    done
    ZF="$PATH_"; [ "$DTYPE" = f64 ] && ZF="$PATH_.as_f32"
    [ "${SDR_SKIP_ZFP:-0}" = 1 ] && continue
    if [ -f "$ZF" ] && [ "$DIMS" != "0,0,0" ]; then
      # ZFP configs: ZFP_BOUNDS lists fixed_accuracy tolerances (thesis range 1e-6..1e-9);
      # ZFP_BOUND_MODE=abs uses them as absolute per-sample bounds (the RTM store's contract),
      # rel scales them by the field range (max-min) (the SDRBench/Z-checker convention).
      # ZFP_RATE16=1 adds the fixed_rate 16 reference. Repetitions and per-rep output as the
      # lossless codecs (-w 3 -i $REPS, ARCTO_PER_REP_CSV), which needs the zfp benchmark of
      # bench/thesis-2026-10 or later; older benchmarks just ignore the env.
      CFGS=()
      for TOL in ${ZFP_BOUNDS:-1e-6 1e-7 1e-8 1e-9}; do
        if [ "${ZFP_BOUND_MODE:-abs}" = rel ]; then
          CFGS+=("fixed_accuracy $(python3 -c "print(($MX-($MN))*$TOL)") rel$TOL")
        else
          CFGS+=("fixed_accuracy $TOL abs$TOL")
        fi
      done
      [ "${ZFP_RATE16:-1}" = 1 ] && CFGS+=("fixed_rate 16 rate16")
      for CFG in "${CFGS[@]}"; do
        set -- $CFG
        inSIF "cd $WORK/arcto && LD_LIBRARY_PATH=$B/lib:/opt/rocm/lib \
          ARCTO_PER_REP_CSV=$OUTDIR/perrep.csv ARCTO_PER_REP_TAG=${TAG}_zfp-$3_${NAME} \
          $B/bin/benchmark_zfp_single -f '$ZF' -3 $DIMS -m $1 -r $2 -w 3 -i $REPS -c" \
          > "$OUTDIR/${TAG}_zfp-$3_${NAME}.csv" 2> "$OUTDIR/${TAG}_zfp-$3_${NAME}.err"
        echo "  [$TAG] zfp-$3 $NAME rc=$?"
      done
    else
      echo "  [$TAG] zfp $NAME PULADO (sem .as_f32 ou dims 0,0,0 no MANIFEST)"
    fi
  done
done

[ -s "$OUTDIR/perrep.csv" ] || { echo "ERRO: nenhum resultado" >&2; exit 1; }
python3 "$HERE/summarize.py" "$OUTDIR" > "$OUTDIR/summary.txt" || true
echo "===== SDRBENCH DONE ====="
echo "resultados: $OUTDIR (summary.txt)"
