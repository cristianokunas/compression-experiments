# Varredura da tabela de hash por repetição na MI300A (gfx942), 2026-09-14

Fecha a coluna MI300A do E08/E09 com o protocolo da tese (30 repetições cruas, mediana e IQR):
o benchmark do commit `f3e70b7` (`feat/ht-size-override` = 61218f5 + o knob
`ARCTO_LZ4_MAX_HASH_TABLE_SIZE`) não tem saída por repetição, então cada repetição é um
processo (`-w 3 -i 1`), 9 tamanhos de tabela (16384 a 64 entradas) x 2 chunks (64 KiB e 8 KiB)
x 30 processos = 540 CSVs em `runs/ht<N>_c<C>_r<R>.csv` (+ `.err`).

- Nó: `sdumont2nd4010` (job 612492), container `arcto_toolchain_rocm701.sif`, `HIP_VISIBLE_DEVICES=0`,
  `HSA_ENABLE_SDMA` não setado (não interfere: o benchmark mede só o kernel).
- Entrada: `tests/data/tti_rsf_64x64x64_t050.bin` com `-x 512` (527 MB, TTI denso, razão 1.00),
  a mesma entrada do E08 na MI210 (`results-mi210/results_mi210_big`).
- Builds: um por tamanho (`build_f3e70b7`, `_v2` .. `_v9`, `-D ARCTO_LZ4_MAX_HASH_TABLE_SIZE=N`),
  gerados por `scripts/run-htsweep-mi300a.sh` (commit-sweep) e reutilizados por
  `scripts/run-htsweep-perrep.sh` (este diretório).
- Proveniência de execução em `runs/provenance.txt`.

Consumidor: `paper-arcto-optim/pdp2027/plots/prepare_data.py` (`ht_sweep_chunks.csv`, arch
`gfx942`), figura `opt_1-1b_sweep_chunks`. Números no EXPERIMENT-LOG (E08, fecho MI300A).
