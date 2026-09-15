#!/bin/bash
# vianden-1, segunda janela (2026-09-15): PMCs nos estados representativos e varredura da tabela por
# repeticao. Builds em /tmp (NVMe); TODO RESULTADO escrito direto na home (NFS), nada fica no no.
H=~/vianden-2026-09-14; T=/tmp/vianden-2; mkdir -p $T $H/results; cd $H
SIF=~/arcto_toolchain.sif; B=$H/arcto-vianden.bundle
export HIP_VISIBLE_DEVICES=0
echo "== inicio $(date -Is) $(hostname) =="
# 1. builds dos estados para PMC (commit-sweep, reps 1, so para compilar e passar o portao)
bash commit-sweep.sh --sif $SIF --source $B --commits commits-pmc.txt --out $T/pmc-builds --reps 1 --chunk 65536 --input tests/data/tti_rsf_64x64x64_t050.bin --dup 64 > $H/results/pmc-builds.log 2>&1
echo "STAGE pmc-builds rc=$? $(date +%H:%M)"
LW=$T/pmc-builds/work/arcto; P=$H/results/pmc-gfx942; mkdir -p $P
{ echo "date=$(date -Is)"; echo "host=$(hostname) MI300X gfx942 kadeploy ubuntu2404 rocm 7.0.1 host, container 7.0.1"; echo "input=tests/data/tti_rsf_64x64x64_t050.bin dup=64, chunk 65536, -w 1 -i 1 (como E18)"; echo "rocprofv3 do container, HIP_VISIBLE_DEVICES=0"; } > $P/provenance.txt
for TAG in 1cea1b3 4d49ad2 46eac67 35a6442; do
  BD=$LW/build_$TAG; [ -x $BD/bin/benchmark_lz4_chunked ] || { echo "SEM BUILD pmc $TAG"; continue; }
  for G in "TCP_TOTAL_CACHE_ACCESSES_sum TCP_TCC_READ_REQ_sum" "TCC_HIT TCC_MISS" "SQ_WAVES SQ_BUSY_CYCLES" "GRBM_COUNT GRBM_GUI_ACTIVE"; do
    D=$P/$TAG/$(echo $G | cut -d' ' -f1); rm -rf $D; mkdir -p $D
    singularity exec --rocm -B $HOME,/tmp $SIF bash -c "cd $LW && LD_LIBRARY_PATH=$BD/lib:/opt/rocm/lib rocprofv3 --pmc $G -d $D -o t --output-format csv -- $BD/bin/benchmark_lz4_chunked -f tests/data/tti_rsf_64x64x64_t050.bin -p 65536 -x 64 -w 1 -i 1 -c true -g 0" > $D.log 2>&1
    echo "PMC $TAG [$G] rc=$? csv=$(find $D -name '*counter_collection.csv' 2>/dev/null | wc -l)"
  done
done
echo "STAGE pmc $(date +%H:%M)"
# 2. varredura: 9 builds (dois passes do commit-sweep so para compilar), depois 30 processos por config,
#    os 30 dentro de UM singularity exec por config (a entrada do container custava 4 s por processo)
for C in 65536 8192; do
  bash commit-sweep.sh --sif $SIF --source $B --commits commits-htsweep.txt --out $T/htsweep --reps 1 --chunk $C --input tests/data/tti_rsf_64x64x64_t050.bin --dup 512 > $H/results/htsweep-build-$C.log 2>&1
  echo "STAGE htsweep-builds chunk=$C rc=$? $(date +%H:%M)"
done
W=$T/htsweep/work/arcto; R=$H/results/htsweep-gfx942/runs; mkdir -p $R
{ echo "date=$(date -Is)"; echo "host=$(hostname) MI300X"; echo "commit=f3e70b7 (feat/ht-size-override)"; echo "input=tests/data/tti_rsf_64x64x64_t050.bin dup=512 (527 MB dense TTI)"; echo "reps=30 (one process each, -w 3 -i 1), chunks 65536 8192, sizes 16384..64"; echo "sif=$SIF (ROCm 7.0.1), host ROCm 7.0.1, kadeploy ubuntu2404"; } > $R/provenance.txt
i=0
for N in 16384 8192 4096 2048 1024 512 256 128 64; do
  i=$((i+1)); BD=build_f3e70b7; [ $i -gt 1 ] && BD=build_f3e70b7_v$i
  [ -x $W/$BD/bin/benchmark_lz4_chunked ] || { echo "SEM BUILD $BD"; continue; }
  for C in 65536 8192; do
    singularity exec --rocm -B $HOME,/tmp $SIF bash -c "cd $W && export LD_LIBRARY_PATH=$W/$BD/lib:/opt/rocm/lib; for RR in \$(seq 1 30); do F=$R/ht${N}_c${C}_r\$RR.csv; $W/$BD/bin/benchmark_lz4_chunked -f tests/data/tti_rsf_64x64x64_t050.bin -p $C -x 512 -w 3 -i 1 -c true -g 0 > \$F 2> \$F.err || echo FAIL ht=$N c=$C r=\$RR; done"
    echo "DONE ht=$N chunk=$C ($(ls $R/ht${N}_c${C}_r*.csv | wc -l) runs)"
  done
done
echo "STAGE htsweep-perrep $(date +%H:%M)"
echo "== fim $(date -Is) =="
echo "VIANDEN2 ALL DONE"
