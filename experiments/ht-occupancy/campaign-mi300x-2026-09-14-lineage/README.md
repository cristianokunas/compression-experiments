# Linhagem add-one-in na MI300X (vianden-1, Grid'5000), 2026-09-14

Os sete commits do E18 (`commits-lineage.txt`: 1cea1b3 herdado, 4d49ad2 O1+O2, 39768fb +E04,
46eac67 +claim, 210e52a +E05, 35a6442 curado, 062800d tip) pelo `commit-sweep.sh` no container
7.0.1, GPU 0, 30 reps, chunk 64 KiB, `tti_rsf_64x64x64_t050.bin` x512, portão da escada em bytes
exatos por commit. Nó reimageado por kadeploy (Ubuntu 24.04, ROCm 7.0.1 no host); `node-snapshot/`
e `provenance.txt` aqui. Números no EXPERIMENT-LOG (E18 fecho MI300X); consumidor
`pdp2027/plots/prepare_data.py` (`lineage_addonein.csv`, chave `mi300x`).
