#!/bin/bash
# Portao do passo 3: zfp com bound absoluto; nao-imagem bit-exata, imagem por metrica.
set -e
module load rocm/7.0.2 2>/dev/null || module load rocm
export ROCM_PATH=${ROCM_PATH:-/opt/rocm-7.0.2}
export HIP_VISIBLE_DEVICES=0 ROCR_VISIBLE_DEVICES=0
cd ~/mamute-work
ARCTO_SRC=$HOME/sweep_mi300a_568107/work/arcto
ARCTO_LIBD=$ARCTO_SRC/build_probe_native/lib
export LD_LIBRARY_PATH=$ARCTO_LIBD:$ROCM_PATH/lib:${LD_LIBRARY_PATH:-}

git -C repo checkout -q --detach 2>/dev/null || true
git -C repo fetch -q ~/mamute.bundle "+feat/arcto-gpu-ckpt:refs/heads/step3"
git -C repo checkout -q step3
echo "tip: $(git -C repo rev-parse --short HEAD)"
cmake -S repo -B build_br -D CMAKE_CXX_COMPILER=amdclang++ -D GPUAPI=OMP \
  -D CMAKE_HIP_ARCHITECTURES=gfx942 -D CMAKE_BUILD_TYPE=RelWithDebInfo \
  -D MPI=OFF -D FFTW=OFF -D CI_TEST=ON -D NATIVE=OFF -D SCRIPTS=OFF \
  -D ARCTO=ON -D ARCTO_DIR="$ARCTO_SRC" -D ARCTO_LIB_DIR="$ARCTO_LIBD" \
  > build_br.cfg3.log 2>&1 || { tail -8 build_br.cfg3.log; exit 1; }   # reconfigure: file(GLOB) nao ve .cpp novo
cmake --build build_br -j "$(nproc)" > build_br.bld3.log 2>&1 || { grep -m3 -B2 "error:" build_br.bld3.log | head -20; exit 1; }
echo "== build ok =="

run_rtm() { # outdir codec extra_line
  rm -rf "$2" && mkdir -p "$2"
  cp inputs/*.toml inputs/*.json "$2/" 2>/dev/null || true
  cp -r inputs/projects "$2/projects"
  sed -i "1i gpu_ckpt_compress = \"$3\"" "$2/rtm.toml"
  [ -n "${4:-}" ] && sed -i "1i $4" "$2/rtm.toml"
  ( cd "$2" && "$PWD/../build_br/src/interfaces/mamute" rtm rtm.toml > run.log 2>&1 )
}

[ -d out_none ] || { echo "== run none =="; run_rtm build_br out_none none; }
find out_none -name "*.bin" | sed 's|^out_none/||' | sort > dev_bins.txt

echo "== negativo: zfp sem tolerancia =="
if run_rtm build_br out_negzfp zfp 2>/dev/null; then
  echo "NEGATIVO FALHOU: rodou sem bound"; exit 1
else
  grep -m1 "requires" out_negzfp/run.log || tail -2 out_negzfp/run.log
fi

for TOL in 1e-2 1e-4 1e-6; do
  echo "== run zfp tol=$TOL =="
  run_rtm build_br "out_zfp_$TOL" zfp "gpu_ckpt_zfp_tolerance = \"$TOL\"" \
    || { tail -8 "out_zfp_$TOL/run.log"; exit 1; }
  grep -m1 "zfp checkpoint store \[gpu" "out_zfp_$TOL/run.log"
  grep -m1 "shot ratio" "out_zfp_$TOL/run.log"
  IDENT=0; DIFFN=0
  while read -r f; do
    case "$f" in projects/example/data/velocity_model.bin) continue ;; esac
    case "$f" in
      *image*) continue ;;
      *) if [ -f "out_zfp_$TOL/$f" ]; then
           cmp -s "out_none/$f" "out_zfp_$TOL/$f" && IDENT=$((IDENT+1)) || { DIFFN=$((DIFFN+1)); echo "DIFF-nao-imagem: $f"; }
         fi ;;
    esac
  done < dev_bins.txt
  echo "nao-imagem: $IDENT identicos, $DIFFN divergentes"
  python3 - "$TOL" <<'PYEOF'
import sys, array, math, glob, os
tol = sys.argv[1]
for ref in sorted(glob.glob('out_none/**/*image*.bin', recursive=True)):
    cand = ref.replace('out_none/', f'out_zfp_{tol}/')
    if not os.path.exists(cand): continue
    raw_a = open(ref,'rb').read(); raw_b = open(cand,'rb').read()
    code = 'd' if len(raw_a) % 8 == 0 else 'f'
    if len(raw_a) % (8 if code=='d' else 4) != 0:
        print(f"  {os.path.basename(ref)}: tamanho atipico ({len(raw_a)} B), pulado"); continue
    a = array.array(code); a.frombytes(raw_a)
    b = array.array(code); b.frombytes(raw_b)
    n = len(a)
    maxe = 0.0; se = 0.0
    sa = sum(a)/n; sb = sum(b)/n
    cov = va = vb = 0.0
    for x, y in zip(a, b):
        d = x - y
        if abs(d) > maxe: maxe = abs(d)
        se += d*d
        cov += (x-sa)*(y-sb); va += (x-sa)**2; vb += (y-sb)**2
    rmse = math.sqrt(se/n)
    pear = cov/math.sqrt(va*vb) if va > 0 and vb > 0 else float('nan')
    rng = max(a) - min(a)
    print(f"  {os.path.basename(ref)}: max|err|={maxe:.3e} rmse={rmse:.3e} "
          f"pearson={pear:.9f} range={rng:.3e}")
PYEOF
done
echo "GATE3 DONE"
