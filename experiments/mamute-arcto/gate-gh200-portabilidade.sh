#!/bin/bash
# Portabilidade: o branch compila e roda em NVIDIA (GH200) com ARCTO=OFF, backend CUDA.
set -e
cd ~/mamute-work
( module load cuda 2>/dev/null || module load cuda/13.2 2>/dev/null || module load nvhpc 2>/dev/null || true ) 2>/dev/null
export CUDA_HOME=${CUDA_HOME:-/usr/local/cuda}
export PATH=$CUDA_HOME/bin:$PATH
echo "nvcc: $(nvcc --version 2>/dev/null | tail -1)"; echo "gpu: $(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -1)"
git -C repo checkout -q --detach 2>/dev/null || true
git -C repo checkout -q step3
echo "tip: $(git -C repo rev-parse --short HEAD)"
cmake -S repo -B build_gh200 -D GPUAPI=CUDA -D CMAKE_CUDA_ARCHITECTURES=90 \
  -D CMAKE_BUILD_TYPE=RelWithDebInfo -D MPI=OFF -D FFTW=OFF -D CI_TEST=ON \
  -D NATIVE=OFF -D SCRIPTS=OFF -D ARCTO=OFF > build_gh200.cfg.log 2>&1 \
  || { tail -15 build_gh200.cfg.log; exit 1; }
cmake --build build_gh200 -j "$(nproc)" > build_gh200.bld.log 2>&1 \
  || { grep -m3 -B2 "error" build_gh200.bld.log | head -20; exit 1; }
echo "== build CUDA ok =="
rm -rf out_gh200 && mkdir out_gh200 && cp inputs/*.toml inputs/*.json out_gh200/ 2>/dev/null || true
cp -r inputs/projects out_gh200/projects
grep -vE '^[[:space:]]*gpu_api[[:space:]]*=' out_gh200/rtm.toml > out_gh200/t && printf 'gpu_api = "cuda"\n' | cat - out_gh200/t > out_gh200/rtm.toml && rm out_gh200/t
( cd out_gh200 && ../build_gh200/src/interfaces/mamute rtm rtm.toml > run.log 2>&1 ) || { tail -8 out_gh200/run.log; exit 1; }
grep -m1 "recovery" out_gh200/run.log
grep -m1 "GPU checkpoint store" out_gh200/run.log
python3 - <<'PYEOF'
import array, math
ra = open('m4_quick_none/projects/example/data/rtm_image.bin','rb').read()
rb = open('out_gh200/projects/example/data/rtm_image.bin','rb').read()
assert len(ra) == len(rb), f"tamanhos diferem: {len(ra)} vs {len(rb)}"
code = 'd' if len(ra) % 8 == 0 else 'f'   # QC image is float32 unless PRECISION=DOUBLE wrote it
a = array.array(code); a.frombytes(ra)
b = array.array(code); b.frombytes(rb)
n=len(a); sa=sum(a)/n; sb=sum(b)/n; cov=va=vb=0.0; maxe=0.0
for x,y in zip(a,b):
    maxe=max(maxe,abs(x-y)); cov+=(x-sa)*(y-sb); va+=(x-sa)**2; vb+=(y-sb)**2
print(f"GH200(CUDA) vs MI300A(OMP) imagem: max|err|={maxe:.3e} pearson={cov/math.sqrt(va*vb):.9f}")
PYEOF
# negativo: sem ARCTO, pedir um codec tem que abortar com mensagem clara (nao cair em 'none' em silencio)
rm -rf out_gh200_neg && cp -r out_gh200 out_gh200_neg
grep -vE '^[[:space:]]*gpu_ckpt_compress[[:space:]]*=' out_gh200_neg/rtm.toml > out_gh200_neg/t \
  && printf 'gpu_ckpt_compress = "lz4"\n' | cat - out_gh200_neg/t > out_gh200_neg/rtm.toml && rm out_gh200_neg/t
if ( cd out_gh200_neg && ../build_gh200/src/interfaces/mamute rtm rtm.toml > run.log 2>&1 ); then
  echo "NEGATIVO FALHOU: lz4 sem ARCTO rodou em vez de abortar"; exit 1
fi
grep -q "requires a build with -D ARCTO=ON" out_gh200_neg/run.log \
  && echo "negativo ok: lz4 sem ARCTO aborta ('requires a build with -D ARCTO=ON')" \
  || { echo "NEGATIVO FALHOU: abortou sem a mensagem esperada"; tail -5 out_gh200_neg/run.log; exit 1; }
echo "GATE-GH200 DONE"
