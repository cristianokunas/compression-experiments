#!/bin/bash
# gate-g0.sh -- portao de ambiente (PLANO-REEXECUCAO-TESE.md §14, Fase 0): tudo que a varredura
# precisa tem de funcionar neste no ANTES da primeira medida. Nao mede nada; produz uma lista
# "PASS / FAIL / SKIP" por passo em <out>/report.txt, com o detalhe em <out>/*.log.
#
#   1 no        runtime (singularity/apptainer), imagem, /dev/kfd, gfx detectado
#   2 disco     SCRATCH gravavel e com espaco (>= 100 GB livres)
#   3 rocm      a imagem e a 7.0.1 (a mesma em todos os nos)
#   4 arcto     clone do bundle no pino rc, build com testes e benchmarks, ctest
#   5 guarda    um benchmark curto roda (a pilha HIP nao esta travada)
#   6 pmc       rocprofv3 --pmc SQ_WAVES GRBM_COUNT sobre esse benchmark: SQ != 0 (GRBM informativo)
#   7 mamute    clone no pino, build no container com OMP-offload e ARCTO=ON
#   8 fletcher  clone no pino, builds HIP scalar e float2 contra o ARCTO rc, uma execucao curta
#   9 rtm       caso quick: none, lz4 em host, lz4 em disco local, zfp 1e-6 em host;
#               lz4 == none em bytes, zfp reporta max|err| e pearson da imagem
#  10 sdrbench  1 repeticao por codec (lz4, snappy, cascaded, zfp 1e-6) num campo, per-rep escrito
#
# Uso: gate-g0.sh --node <perfil> --out <dir>   (chamado pelo run-thesis.sh, estagio G0)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; CE="$(cd "$HERE/.." && pwd)"
NODEP="" OUT=""
while [ $# -gt 0 ]; do case "$1" in
  --node) NODEP="$2"; shift 2 ;; --out) OUT="$2"; shift 2 ;;
  *) echo "argumento desconhecido: $1" >&2; exit 2 ;; esac; done
[ -n "$NODEP" ] && [ -n "$OUT" ] || { echo "uso: --node <perfil> --out <dir>" >&2; exit 2; }
# shellcheck disable=SC1090,SC1091
source "$HERE/pins.env"; source "$HERE/nodes/$NODEP.env"; node_prelude
BUNDLES="$RESULTS_ROOT/bundles"
ARCTO_BUNDLE=${ARCTO_BUNDLE:-$BUNDLES/arcto-thesis.bundle}
MAMUTE_BUNDLE=${MAMUTE_BUNDLE:-$BUNDLES/mamute-thesis.bundle}
FLETCHER_BUNDLE=${FLETCHER_BUNDLE:-$BUNDLES/fletcher-thesis.bundle}
G="$SCRATCH/g0"; mkdir -p "$OUT" "$G"; REPORT="$OUT/report.txt"; : > "$REPORT"
NP=$(nproc); [ "$NP" -gt 32 ] && NP=32
RUNTIME_BIN=$(command -v singularity || command -v apptainer || true)
inSIF() { "$RUNTIME_BIN" exec --rocm -B "$HOME" -B "$SCRATCH" -B "$RESULTS_ROOT" ${SDRBENCH_DATA:+-B "$SDRBENCH_DATA"} "$SIF" bash -c "$1"; }
say() { echo "$*" | tee -a "$REPORT"; }
pass() { say "PASS $1: $2"; }
fail() { say "FAIL $1: $2"; }
skip() { say "SKIP $1: $2"; }
T0=$(date +%s); tick() { echo "  ($(( $(date +%s) - T0 ))s)"; }
{ echo "date=$(date -Is)"; echo "host=$(hostname)"; echo "node=$NODE gfx=$GFX sif=$SIF"; echo "scratch=$SCRATCH results=$RESULTS_ROOT"
  echo "pins: arcto=$ARCTO_RC_TAG mamute=$MAMUTE_PIN fletcher=$FLETCHER_PIN"; } > "$OUT/provenance.txt"

# 1 no --------------------------------------------------------------------------------------------
eval "$("$CE/singularity/check-node.sh" --sif "$SIF" 2>"$OUT/check-node.log" | grep -E '^(RUNTIME_BIN|GPU_DEV|GFX_ARCH)=')" || true
if [ -n "${RUNTIME_BIN:-}" ] && [ -f "$SIF" ] && [ "${GPU_DEV:-no}" = yes ] && [ "${GFX_ARCH:-}" = "$GFX" ]; then
  pass no "$RUNTIME_BIN, imagem, /dev/kfd, gfx=$GFX_ARCH"
else fail no "runtime=${RUNTIME_BIN:-nenhum} sif=$([ -f "$SIF" ] && echo ok || echo ausente) kfd=${GPU_DEV:-?} gfx=${GFX_ARCH:-?} (perfil diz $GFX)"; exit 1; fi

# 2 disco -----------------------------------------------------------------------------------------
FREE=$(df -BG --output=avail "$SCRATCH" | tail -1 | tr -dc 0-9)
if touch "$SCRATCH/.w" 2>/dev/null && [ "${FREE:-0}" -ge 100 ]; then pass disco "$SCRATCH ($(df -T "$SCRATCH" | tail -1 | awk '{print $1, $2}')), ${FREE} GB livres"
else fail disco "$SCRATCH: gravavel=$([ -f "$SCRATCH/.w" ] && echo sim || echo nao), ${FREE:-?} GB livres (minimo 100)"; fi
rm -f "$SCRATCH/.w"

# 3 rocm ------------------------------------------------------------------------------------------
RV=$(inSIF 'cat /opt/rocm/.info/version' 2>/dev/null | tr -d '[:space:]')
[ "$RV" = 7.0.1 ] && pass rocm "imagem com ROCm $RV (host: $(cat /opt/rocm/.info/version 2>/dev/null || echo n/a))" || fail rocm "imagem com ROCm '${RV:-?}' (esperado 7.0.1)"

# 4 arcto -----------------------------------------------------------------------------------------
A="$G/arcto"; AB="$A/build_rc"
[ -d "$A/.git" ] || git clone -q "$ARCTO_BUNDLE" "$A" 2>>"$OUT/arcto.log"
git -C "$A" fetch -q "$ARCTO_BUNDLE" "refs/tags/*:refs/tags/*" 2>/dev/null || true
git -C "$A" checkout -q "$ARCTO_RC_TAG" 2>>"$OUT/arcto.log" && [ -e "$A/third_party/zfp/CMakeLists.txt" ] || git -C "$A" submodule update --init third_party/zfp >>"$OUT/arcto.log" 2>&1
ASHA=$(git -C "$A" rev-parse --short HEAD)
if [ ! -x "$AB/bin/benchmark_zfp_single" ]; then
  rm -rf "$AB"
  inSIF "cd $A && cmake -S . -B $AB -D CMAKE_PREFIX_PATH=/opt/rocm -D CMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -D CMAKE_HIP_ARCHITECTURES=$GFX -D CMAKE_BUILD_TYPE=Release -D BUILD_BENCHMARKS=ON -D BUILD_TESTS=ON $WAVE32_FLAG \
    > $OUT/arcto.configure.log 2>&1 && cmake --build $AB -j $NP > $OUT/arcto.build.log 2>&1"
fi
if [ -x "$AB/bin/benchmark_zfp_single" ] && [ -x "$AB/bin/benchmark_lz4_chunked" ]; then
  inSIF "cd $AB && LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib ctest --timeout 600" > "$OUT/arcto.ctest.log" 2>&1
  CT=$(grep -oE '[0-9]+% tests passed, [0-9]+ tests failed out of [0-9]+' "$OUT/arcto.ctest.log" | head -1)
  CF=$(grep -E '\(Failed\)|\*\*\*Failed' "$OUT/arcto.ctest.log" | grep -oE '[A-Za-z0-9_]+_test' | sort -u | tr '\n' ' ')
  if [ -z "$CF" ] || [ "$CF" = "BitPackGPU_test " ]; then pass arcto "$ARCTO_RC_TAG ($ASHA) compila; ctest: ${CT:-?} (falhas: ${CF:-nenhuma}; BitPackGPU e a falha antiga conhecida)"
  else fail arcto "$ARCTO_RC_TAG ($ASHA) compila, mas ctest: ${CT:-?}; falhas: $CF"; fi
else fail arcto "build do $ARCTO_RC_TAG falhou (veja arcto.build.log)"; tail -5 "$OUT/arcto.build.log" 2>/dev/null; fi
tick

# 5 guarda ----------------------------------------------------------------------------------------
if [ -x "$AB/bin/benchmark_lz4_chunked" ]; then
  inSIF "cd $A && LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib $AB/bin/benchmark_lz4_chunked -f tests/data/tti_rsf_64x64x64_t050.bin -p 65536 -x 64 -w 1 -i 2 -c true -g 0" > "$OUT/guard.csv" 2>"$OUT/guard.err"
  [ $? -eq 0 ] && [ -s "$OUT/guard.csv" ] && pass guarda "benchmark curto rodou (pilha HIP viva)" || fail guarda "benchmark curto falhou: $(tail -2 "$OUT/guard.err" | tr '\n' ' ')"
else skip guarda "sem binario"; fi

# 6 pmc -------------------------------------------------------------------------------------------
if [ "$PMC" = no ]; then skip pmc "perfil diz sem contadores"
elif [ -x "$AB/bin/benchmark_lz4_chunked" ]; then
  P="$OUT/pmc"; rm -rf "$P"; mkdir -p "$P"
  inSIF "cd $A && LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib rocprofv3 --pmc SQ_WAVES GRBM_COUNT --output-format csv -d $P -o pmc -- \
    $AB/bin/benchmark_lz4_chunked -f tests/data/tti_rsf_64x64x64_t050.bin -p 65536 -x 64 -w 1 -i 1 -c true -g 0" > "$OUT/pmc.log" 2>&1
  CSV=$(find "$P" -name '*counter_collection.csv' | head -1)
  if [ -n "$CSV" ]; then
    SQ=$(python3 -c "
import csv,sys; s={}
for r in csv.DictReader(open('$CSV')): s[r['Counter_Name']]=s.get(r['Counter_Name'],0)+float(r['Counter_Value'])
print(' '.join(f'{k}={v:.0f}' for k,v in sorted(s.items())))" 2>/dev/null)
    case "$SQ" in *SQ_WAVES=[1-9]*) pass pmc "$SQ (perfil PMC=$PMC)";; *) fail pmc "contadores zerados ou ausentes: '$SQ'";; esac
  else fail pmc "rocprofv3 nao produziu counter_collection.csv: $(tail -2 "$OUT/pmc.log" | tr '\n' ' ')"; fi
else skip pmc "sem binario"; fi

# 7 mamute ----------------------------------------------------------------------------------------
M="$G/mamute"; MB="$M/build_rc"; MAM="$MB/src/interfaces/mamute"
[ -d "$M/.git" ] || git clone -q "$MAMUTE_BUNDLE" "$M" 2>>"$OUT/mamute.log"
git -C "$M" checkout -q "$MAMUTE_PIN" 2>>"$OUT/mamute.log"
if [ ! -x "$MAM" ]; then
  rm -rf "$MB"
  inSIF "cd $M && cmake -S . -B $MB -D CMAKE_C_COMPILER=amdclang -D CMAKE_CXX_COMPILER=amdclang++ -D GPUAPI=OMP -D CMAKE_HIP_ARCHITECTURES=$GFX \
    -D CMAKE_BUILD_TYPE=RelWithDebInfo -D MPI=OFF -D FFTW=OFF -D CI_TEST=ON -D QC_TEST=ON -D NATIVE=OFF -D SCRIPTS=OFF \
    -D ARCTO=ON -D ARCTO_DIR=$A -D ARCTO_LIB_DIR=$AB/lib > $OUT/mamute.configure.log 2>&1 && cmake --build $MB -j $NP > $OUT/mamute.build.log 2>&1"
fi
[ -x "$MAM" ] && pass mamute "$MAMUTE_PIN compila no container (OMP-offload $GFX, ARCTO=ON)" || { fail mamute "build falhou (mamute.configure.log / mamute.build.log)"; grep -m3 -E 'error' "$OUT/mamute.build.log" "$OUT/mamute.configure.log" 2>/dev/null; }
tick

# 8 fletcher --------------------------------------------------------------------------------------
F="$G/fletcher-modern"
[ -d "$F/.git" ] || git clone -q "$FLETCHER_BUNDLE" "$F" 2>>"$OUT/fletcher.log"
git -C "$F" checkout -q "$FLETCHER_PIN" 2>>"$OUT/fletcher.log"
for V in hip:OFF hip_f2:ON; do BD="$F/build_${V%%:*}"
  [ -x "$BD/fletcher_HIP" ] || rm -rf "$BD"
  [ -x "$BD/fletcher_HIP" ] || inSIF "cd $F && cmake -S . -B $BD -D BACKEND=HIP -D CMAKE_CXX_COMPILER=hipcc -D AMD_GPU_ARCH=$GFX \
    -D CMAKE_BUILD_TYPE=Release -D WITH_ARCTO=ON -D WITH_FLOAT2=${V##*:} -D ARCTO_DIR=$A -D ARCTO_LIB=$AB/lib/libarcto.so \
    > $OUT/fletcher_${V%%:*}.configure.log 2>&1 && cmake --build $BD -j $NP > $OUT/fletcher_${V%%:*}.build.log 2>&1"
done
if [ -x "$F/build_hip/fletcher_HIP" ] && [ -x "$F/build_hip_f2/fletcher_HIP" ]; then
  W="$G/fletcher-run"; rm -rf "$W"; mkdir -p "$W"
  inSIF "cd $W && LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib $F/build_hip_f2/fletcher_HIP TTI 128 128 128 16 12.5 12.5 12.5 0.001 0.02 32 16 0 2d_shared 1 1 1 lz4 8192" > "$OUT/fletcher.run.log" 2>&1
  [ $? -eq 0 ] && pass fletcher "$FLETCHER_PIN: scalar e float2 compilam contra o ARCTO rc; execucao curta (128^3, lz4) ok" || fail fletcher "compila, mas a execucao curta falhou: $(tail -2 "$OUT/fletcher.run.log" | tr '\n' ' ')"
else fail fletcher "build falhou (fletcher_*.configure.log / build.log)"; fi
tick

# 9 rtm quick -------------------------------------------------------------------------------------
if [ -x "$MAM" ]; then
  export LD_LIBRARY_PATH="$AB/lib:${ROCM_PATH:-/opt/rocm}/lib:${LD_LIBRARY_PATH:-}"
  IN="$G/rtm-inputs-quick"
  inSIF "export LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib; bash $HERE/rtm-inputs.sh $M $MAM $IN" > "$OUT/rtm.inputs.log" 2>&1 || fail rtm "insumos: $(tail -3 "$OUT/rtm.inputs.log" | tr '\n' ' ')"
  rtm_case() { # nome linhas-toml...
    local O="$G/rtm-$1"; shift; rm -rf "$O"; mkdir -p "$O"
    cp "$IN"/*.toml "$IN"/*.json "$O/" 2>/dev/null || true; cp -r "$IN/projects" "$O/projects"
    local L K; for L in "$@"; do K=${L%% *}; grep -vE "^[[:space:]]*${K}[[:space:]]*=" "$O/rtm.toml" > "$O/rtm.toml.tmp"; printf '%s\n' "$L" | cat - "$O/rtm.toml.tmp" > "$O/rtm.toml"; rm -f "$O/rtm.toml.tmp"; done
    inSIF "export LD_LIBRARY_PATH=$AB/lib:/opt/rocm/lib; cd $O && $MAM rtm rtm.toml" > "$O/run.log" 2>&1
  }
  IMG=projects/example/data/rtm_image.bin; mkdir -p "$RTM_DISK"
  rtm_case none 'gpu_ckpt_compress = "none"' && RN=ok || RN=fail
  rtm_case lz4h 'gpu_ckpt_compress = "lz4"' && RL=ok || RL=fail
  rtm_case lz4d 'gpu_ckpt_compress = "lz4"' 'gpu_ckpt_place = "disk"' "gpu_ckpt_dir = \"$RTM_DISK\"" && RD=ok || RD=fail
  rtm_case zfp6 'gpu_ckpt_compress = "zfp"' 'gpu_ckpt_zfp_tolerance = "1e-6"' && RZ=ok || RZ=fail
  for c in none lz4h lz4d zfp6; do cp "$G/rtm-$c/run.log" "$OUT/rtm.$c.log" 2>/dev/null; done
  if [ $RN$RL$RD$RZ = okokokok ] && cmp -s "$G/rtm-none/$IMG" "$G/rtm-lz4h/$IMG" && cmp -s "$G/rtm-none/$IMG" "$G/rtm-lz4d/$IMG"; then
    ZM=$(python3 - "$G/rtm-none/$IMG" "$G/rtm-zfp6/$IMG" <<'PY'
import sys, array, math
def load(p):
    b = open(p, 'rb').read(); cube = lambda n: round(n ** (1.0 / 3)) ** 3 == n
    code = 'f' if cube(len(b) // 4) else 'd'; a = array.array(code); a.frombytes(b); return a
a = load(sys.argv[1]); b = load(sys.argv[2]); n = len(a)
maxe = max(abs(x - y) for x, y in zip(a, b)); rng = max(a) - min(a)
sa = sum(a) / n; sb = sum(b) / n; cov = va = vb = 0.0
for x, y in zip(a, b): cov += (x - sa) * (y - sb); va += (x - sa) ** 2; vb += (y - sb) ** 2
print(f"max|err|={maxe:.3e} ({maxe / rng:.2e} do range) pearson={cov / math.sqrt(va * vb):.9f}")
PY
)
    pass rtm "quick: none, lz4 host, lz4 disco ($RTM_DISK) byte-identicos; zfp 1e-6 host: $ZM; $(grep -m1 -oE 'shot ratio[^|]*' "$G/rtm-lz4h/run.log" | sed 's/\x1b\[[0-9;]*m//g' | head -c 80)"
  else fail rtm "none=$RN lz4host=$RL lz4disco=$RD zfp=$RZ; lz4host==none: $(cmp -s "$G/rtm-none/$IMG" "$G/rtm-lz4h/$IMG" && echo sim || echo nao); lz4disco==none: $(cmp -s "$G/rtm-none/$IMG" "$G/rtm-lz4d/$IMG" && echo sim || echo nao)"; for c in none lz4h lz4d zfp6; do [ -f "$G/rtm-$c/run.log" ] && { echo "--- $c"; tail -3 "$G/rtm-$c/run.log"; }; done; fi
else skip rtm "sem binario do mamute"; fi
tick

# 10 sdrbench 1 rep -------------------------------------------------------------------------------
if [ -f "$SDRBENCH_DATA/MANIFEST.tsv" ]; then
  sed -i 's/^\(tti_wavefield\t[^\t]*\t\)0,0,0\t/\1448,448,896\t/' "$SDRBENCH_DATA/MANIFEST.tsv"
  S="$OUT/sdrbench"; rm -rf "$S"
  ZFP_BOUNDS="1e-6" ZFP_RATE16=0 bash "$CE/experiments/sdrbench/sdrbench-run.sh" --sif "$SIF" --source "$ARCTO_BUNDLE" --data "$SDRBENCH_DATA" \
    --out "$S" --work "$G/sdrbench-work" --refs "$ARCTO_RC_TAG" --reps 1 --only miranda_density > "$OUT/sdrbench.log" 2>&1
  ROWS=$(tail -n +2 "$S/perrep.csv" 2>/dev/null | cut -d, -f1 | sed 's/^[0-9a-f]*_//; s/_miranda_density//' | sort | tr '\n' ' ')
  case "$ROWS" in *cascaded*lz4*snappy*zfp-abs1e-6*) pass sdrbench "1 rep por codec em miranda_density, per-rep escrito: $ROWS";;
    *) fail sdrbench "per-rep incompleto: '${ROWS:-vazio}' ($(tail -2 "$OUT/sdrbench.log" | tr '\n' ' '))";; esac
else skip sdrbench "sem $SDRBENCH_DATA/MANIFEST.tsv (rode fetch-sdrbench.sh)"; fi
tick
echo "----"; say "G0 $NODE: $(grep -c ^PASS "$REPORT") PASS, $(grep -c ^FAIL "$REPORT") FAIL, $(grep -c ^SKIP "$REPORT") SKIP ($(( $(date +%s) - T0 ))s)"
[ "$(grep -c ^FAIL "$REPORT")" -eq 0 ]
