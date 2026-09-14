module load rocm/7.0.2 2>/dev/null || module load rocm
export HIP_VISIBLE_DEVICES=0
cd ~/ce/singularity
for C in 65536 8192; do
  ./commit-sweep.sh --sif ~/arcto_toolchain_rocm701.sif --source ./ht.bundle --commits ./commits-htsweep.txt \
    --out ~/htsweep-mi300a --reps 30 --chunk $C --input tests/data/tti_rsf_64x64x64_t050.bin --dup 512
  echo "===== CHUNK $C DONE rc=$? ====="
done
echo "===== HTSWEEP DONE ====="
