#!/bin/bash
# Passo 6b no container: build_s6b (mamute a54c25b1), espera o gate8-NVMe (s6n) acabar, roda gate9 no NVMe.
export ROCM_PATH=/opt/rocm
A=$HOME/sdrbench-out-mi300a/work/arcto
cd ~/mamute-work
echo "S6B inicio $(date +%H:%M) $(hostname)"
if [ ! -x build_s6b/src/interfaces/mamute ]; then
  cmake -S repo_s6b -B build_s6b -D GPUAPI=OMP -D ARCTO=ON -D ARCTO_DIR=$A -D ARCTO_LIB_DIR=$A/build_5c60be3/lib -D CMAKE_C_COMPILER=amdclang -D CMAKE_CXX_COMPILER=amdclang++ -D CMAKE_HIP_ARCHITECTURES=gfx942 -D CMAKE_BUILD_TYPE=RelWithDebInfo -D CI_TEST=ON -D TEST=OFF -D MPI=OFF -D FFTW=OFF -D PRECISION=DOUBLE -D SCRIPTS=OFF -D FETCHCONTENT_SOURCE_DIR_TOML11=$PWD/repo/.deps/toml11-src > build_s6b.cfg.log 2>&1 || { echo "S6B CONFIGURE FALHOU"; grep -B2 -A8 "CMake Error" build_s6b.cfg.log | head -30; exit 1; }
  cmake --build build_s6b -j 48 > build_s6b.bld.log 2>&1 || { echo "S6B BUILD FALHOU"; grep -m10 -E "error|Error" -A4 build_s6b.bld.log | sed -e "s/\x1b\[[0-9;]*m//g" | head -80; exit 1; }
fi
echo "S6B BUILD OK $(date +%H:%M)"
while ! grep -qE "S6N CHAIN DONE|FALHOU" s6n.log 2>/dev/null; do sleep 30; done
echo "S6B gate9 inicio $(date +%H:%M)"
MAM=$PWD/build_s6b/src/interfaces/mamute ARCTO_LIBD=$A/build_5c60be3/lib DIR=/tmp/cristiano.kunas/ckpt-disk PREFIX=s9 bash gate9-zfp-disco.sh
rm -rf /tmp/cristiano.kunas/ckpt-disk
echo "S6B CHAIN DONE $(date +%H:%M)"
