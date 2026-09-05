#!/bin/bash
# Passo 0 no no MI300A: constroi libarcto nativa (gfx942, rocm do modulo),
# compila o probe com amdclang++ OMP-offload e executa.
set -e
module load rocm/7.0.2 2>/dev/null || module load rocm
export ROCM_PATH=${ROCM_PATH:-/opt/rocm-7.0.2}
export HIP_VISIBLE_DEVICES=0

ARCTO=~/sweep_mi300a_568107/work/arcto
B=$ARCTO/build_probe_native
if [ ! -f "$B/lib/libarcto.so" ]; then
  git -C "$ARCTO" checkout -q bench/sdrbench-2026-08
  cmake -S "$ARCTO" -B "$B" -D CMAKE_PREFIX_PATH="$ROCM_PATH" \
    -D CMAKE_POLICY_VERSION_MINIMUM=3.5 -D CMAKE_HIP_ARCHITECTURES=gfx942 \
    -D CMAKE_BUILD_TYPE=Release -D BUILD_BENCHMARKS=OFF -D BUILD_TESTS=OFF \
    > "$B.cfg.log" 2>&1
  cmake --build "$B" -j "$(nproc)" --target arcto > "$B.bld.log" 2>&1
fi
echo "libarcto: $(ls -la "$B"/lib/libarcto.so | awk '{print $5}') bytes"

cd ~/mamute-arcto-probe
amdclang++ -O2 -std=c++17 -fopenmp --offload-arch=gfx942 -D__HIP_PLATFORM_AMD__ \
  probe_interop.cpp -o probe_interop \
  -I"$ARCTO/include" -L"$B/lib" -larcto \
  -L"$ROCM_PATH/lib" -lamdhip64 -Wl,-rpath,"$B/lib"
echo "== compilou; executando =="
./probe_interop
