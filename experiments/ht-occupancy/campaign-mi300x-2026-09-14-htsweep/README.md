# Varredura da tabela de hash por repetição na MI300X (vianden-1, Grid'5000), 2026-09-15

Mesmo protocolo da MI300A (`campaign-mi300a-2026-09-14-htsweep`): commit `f3e70b7`, nove tamanhos
(16384 a 64) x dois chunks (64 KiB, 8 KiB) x 30 processos (`-w 3 -i 1 -x 512`), entrada
`tti_rsf_64x64x64_t050.bin` x512 (527 MB, razão 1.00), container 7.0.1 sobre kadeploy
(Ubuntu 24.04, ROCm 7.0.1 no host). Segunda janela da reserva: a primeira perdeu a varredura com o
`/tmp` do nó; aqui os 540 CSVs foram escritos direto na home (`runs/`, `provenance.txt`), com as 30
repetições de cada configuração dentro de um só `singularity exec` (`scripts/run-2.sh`). `ratio-gate/`
tem o portão de bytes exatos por tamanho (commit-sweep). Consumidor: `pdp2027/plots/prepare_data.py`
(`ht_sweep_chunks.csv`, chave `mi300x`). Números no EXPERIMENT-LOG, E08 fecho MI300X.
