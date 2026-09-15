# PMCs nos estados representativos, MI300X (vianden-1, Grid'5000), 2026-09-15 (janela 2)

`rocprofv3 --pmc` do container 7.0.1 sobre `benchmark_lz4_chunked` (`tti_rsf_64x64x64_t050.bin`
x64, chunk 64 KiB, `-w 1 -i 1`, como no E18), um diretório por estado e grupo de contadores:
`<commit>/<primeiro contador do grupo>/t_counter_collection.csv`. Estados: 1cea1b3 (herdado),
4d49ad2 (tabela + LDS, O1+O2), 46eac67 (+ tabela de reivindicação em LDS, E07), 35a6442 (curado).
Grupos: TCP (TCP_TOTAL_CACHE_ACCESSES_sum, TCP_TCC_READ_REQ_sum), TCC (HIT, MISS), SQ (WAVES,
BUSY_CYCLES), GRBM (COUNT, GUI_ACTIVE). Nó reimageado por kadeploy (Ubuntu 24.04, ROCm 7.0.1 no
host, sudo): contadores funcionam sem ajuste. Consumidor: `pdp2027/plots/prepare_data.py`
(`pmc_mi300x.csv`, soma sobre os dispatches do kernel de compressão). Números no EXPERIMENT-LOG,
E18 fecho MI300X (PMC).
