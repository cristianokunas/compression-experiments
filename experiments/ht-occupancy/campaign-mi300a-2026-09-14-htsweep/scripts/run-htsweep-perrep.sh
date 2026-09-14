# Per-repetition table-size sweep at the inherited code point (f3e70b7 + override): the benchmark
# of that commit has no per-rep output, so each repetition is its own process (-i 1, -w 3).
module load rocm/7.0.2 2>/dev/null || module load rocm
export HIP_VISIBLE_DEVICES=0
W=~/htsweep-mi300a/work/arcto; OUT=~/htsweep-mi300a/runs; mkdir -p $OUT
SIF=~/arcto_toolchain_rocm701.sif
{ echo "date=$(date -Is)"; echo "host=$(hostname)"; echo "commit=f3e70b7 (feat/ht-size-override)"; echo "input=tests/data/tti_rsf_64x64x64_t050.bin dup=512 (527 MB dense TTI)"; echo "reps=30 (one process each, -w 3 -i 1), chunks 65536 8192, sizes 16384..64"; echo "sif=$SIF HSA_ENABLE_SDMA unset"; } > $OUT/provenance.txt
i=0
for N in 16384 8192 4096 2048 1024 512 256 128 64; do
  i=$((i+1)); B=build_f3e70b7; [ $i -gt 1 ] && B=build_f3e70b7_v$i
  for C in 65536 8192; do
    for R in $(seq 1 30); do
      F=$OUT/ht${N}_c${C}_r${R}.csv
      singularity exec --rocm -B $HOME $SIF bash -c "cd $W && LD_LIBRARY_PATH=$W/$B/lib:/opt/rocm/lib $W/$B/bin/benchmark_lz4_chunked -f tests/data/tti_rsf_64x64x64_t050.bin -p $C -x 512 -w 3 -i 1 -c true -g 0" > $F 2> $F.err
      rc=$?; [ $rc -ne 0 ] && echo "FAIL ht=$N c=$C r=$R rc=$rc"
    done
    echo "DONE ht=$N chunk=$C ($(ls $OUT/ht${N}_c${C}_r*.csv | wc -l) runs)"
  done
done
echo "===== HTSWEEP PERREP DONE ====="
