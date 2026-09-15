#!/bin/bash
# SDumont, no sem ROCm 7 nativo: build do passo 6 e gate8 INTEIROS dentro do container 7.0.1.
# Uso: srun --jobid=<id> --gpus=1 singularity exec --rocm -B $HOME <sif> bash s6-chain-c.sh
export ROCM_PATH=/opt/rocm
A=$HOME/sdrbench-out-mi300a/work/arcto          # arcto 5c60be3 compilado no container (E19)
cd ~/mamute-work
echo "S6C inicio $(date +%H:%M) $(hostname) rocm=$(cat /opt/rocm/.info/version)"
cat > /tmp/omp_probe.cpp <<'EOP'
#include <cstdio>
int main(){ int n=1<<20; double *a=new double[n]; for(int i=0;i<n;i++) a[i]=i;
#pragma omp target teams distribute parallel for map(tofrom:a[0:n])
for(int i=0;i<n;i++) a[i]*=2;
printf("omp offload ok %g\n", a[n-1]); return 0; }
EOP
amdclang++ -O2 -fopenmp --offload-arch=gfx942 /tmp/omp_probe.cpp -o /tmp/omp_probe && /tmp/omp_probe || { echo "S6C OMP OFFLOAD FALHOU no container"; exit 1; }
if [ ! -x build_s6c/src/interfaces/mamute ]; then
  cmake -S repo_s6 -B build_s6c -D GPUAPI=OMP -D ARCTO=ON -D ARCTO_DIR=$A -D ARCTO_LIB_DIR=$A/build_5c60be3/lib -D CMAKE_C_COMPILER=amdclang -D CMAKE_CXX_COMPILER=amdclang++ -D CMAKE_HIP_ARCHITECTURES=gfx942 -D CMAKE_BUILD_TYPE=RelWithDebInfo -D CI_TEST=ON -D TEST=OFF -D MPI=OFF -D FFTW=OFF -D PRECISION=DOUBLE -D SCRIPTS=OFF -D FETCHCONTENT_SOURCE_DIR_TOML11=$PWD/repo/.deps/toml11-src > build_s6c.cfg.log 2>&1 || { echo "S6C CONFIGURE FALHOU"; grep -B2 -A8 "CMake Error" build_s6c.cfg.log | head -30; exit 1; }
  cmake --build build_s6c -j 48 > build_s6c.bld.log 2>&1 || { echo "S6C BUILD FALHOU"; grep -m10 -E "error|Error" -A4 build_s6c.bld.log | sed -e "s/\x1b\[[0-9;]*m//g" | head -80; exit 1; }
fi
echo "S6C BUILD OK $(date +%H:%M)"
# referencia residente com o MESMO binario (o gate roda none primeiro), arcto 5c60be3 do container
MAM=$PWD/build_s6c/src/interfaces/mamute ARCTO_LIBD=$A/build_5c60be3/lib DIR=$PWD/ckpt-disk PREFIX=s8c bash gate8-disco.sh
echo "S6C CHAIN DONE $(date +%H:%M)"
