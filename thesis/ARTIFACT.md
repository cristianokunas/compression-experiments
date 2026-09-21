# Artefato da reexecução da tese (campanha `campaign/thesis-2026-10`)

Esta branch isola tudo que roda e tudo que rodou na reexecução completa descrita em
`experiments/PLANO-REEXECUCAO-TESE.md`: scripts, perfis de nó, pinos, listas de commits e os
resultados fechados de cada item, colhidos dos nós ao fim de cada etapa. Ela é a fonte do
repositório de artefato do artigo (scripts + formas de rodar + resultados), a ser extraído
depois; nada aqui depende de estado que só exista num nó.

## Pinos (Fase 0, 21/09/2026; congelam na Fase 2)

| componente | pino | onde |
|---|---|---|
| ARCTO | `39a5ee4` = tag `bench/thesis-2026-10-rc1` (= `5c60be3` + per-rep no benchmark zfp) | ramo `bench/thesis-2026-10`; bundle `arcto-thesis.bundle` |
| ARCTO, referência "antes" | tag `baseline/post-hipify-2026-08` (`a2902c6`) | idem |
| ARCTO, linhagem S0..S4, tip, agregado | `8c9d684 61a3e6c 998ea9a 5658ba5 a1c1328 33b3909 5c60be3` = tags `ladder-thesis-{S0..S4,tip}` + `bench/sdrbench-2026-08` | `thesis/commits-lineage.txt` |
| ARCTO, varredura da tabela | `f3e70b7` (`feat/ht-size-override`) + `-D ARCTO_LZ4_MAX_HASH_TABLE_SIZE=N` | `thesis/commits-hashtable.txt` |
| mamute (store de checkpoint) | `bc4f6ec9` (`feat/arcto-gpu-ckpt` = a54c25b1 + packChunks D2D + store no AdjointBMGPU + GpuCkptStats); baseline sem store `896aaf07` | bundle `mamute-thesis.bundle` |
| fletcher-modern | `b7d6e7a` (`feature/hybrid-compressor`) | bundle `fletcher-thesis.bundle` |
| fletcher-bench | branch `campaign/thesis-2026-10` (perfis por nó com caminhos sobrescritíveis) | bundle `fletcher-bench.bundle` |
| insumos do produto escalar | `test/dot-product` do mamute gerado localmente (scripts/data, scipy) | `bundles/dotp-inputs.tar`, cópia em `thesis/results/dotp-inputs.tar` |
| container | `arcto_toolchain_rocm701.sif` (= `arcto_toolchain.sif` nas homes do G5K), ROCm 7.0.1, receita `singularity/toolchain.def` | cada nó |
| dados SDRBench | `experiments/sdrbench/fetch-sdrbench.sh` + TTI próprio; MANIFEST com sha256 por campo (TTI 448×448×896 f32) | `SDRBENCH_DATA` de cada perfil |

Os pinos ficam em `thesis/pins.env`, lidos pelo driver; os bundles são gerados de `arcto-thesis`,
`mamute` e `fletcher-modern` com `git bundle create` (refs listadas no PLANO) e chegam aos nós por
rsync, nunca por push.

## Como rodar

1. Perfil do nó em `thesis/nodes/<perfil>.env` (SIF, disco local `SCRATCH`, `RESULTS_ROOT` na home,
   dados, limites de memória, contadores). Nós: `mi300a`, `lunaris`, `vianden-mi300x`,
   `larochette-mi210`, `neowise-mi50`.
2. `rsync` de `thesis/`, `singularity/` e `experiments/sdrbench/sdrbench-run.sh` para `~/ce` do
   sítio, e dos bundles para `$RESULTS_ROOT/bundles/`.
3. Portão de ambiente: `bash ~/ce/thesis/run-thesis.sh --node <perfil> --stages G0`
   (no SDumont, dentro da alocação: `srun --jobid=<job> --overlap -N1 -n1 -c 48 --gpus=1 bash ...`).
4. Itens da matriz, na mesma ordem em todos os nós: `--block K`, `--block F`, `--block R`
   (ou `--stages "K1 K2"`). Cada estágio grava `provenance.txt`, `stage.log` e `.done` em
   `$RESULTS_ROOT/<perfil>/<estágio>/`; `--force` refaz.
5. Ao fim de cada item, colher `$RESULTS_ROOT/<perfil>/` (sem `work/` e `bundles/`) para
   `thesis/results/<perfil>/` nesta branch e commitar.

## Scripts (o que roda)

| script | papel |
|---|---|
| `run-thesis.sh` | driver: `--node <perfil> --stages ... | --block K/F/R | --all`; um estágio por item da matriz, `.done` e `provenance.txt` por estágio |
| `gate-g0.sh` | portão de ambiente (10 passos) |
| `exp-ring.sh` | I.2a: instrumentação do anel de disco no quick |
| `gate-dotp.sh`, `dotp-eval.py` | I.7 / R5: produto escalar de Claerbout com o store (bm + lsm na GPU) |
| `rtm-run.sh`, `rtm-inputs.sh`, `rtm-inputs-big.sh` | bloco R: RTM por caso (quick, med, big, imaging) × store × placement × repetições |
| `k3-run.sh`, `k3-gen.py` | K3: escalonamento por tamanho, sintéticos por semente e TTI real |
| `image_metrics.py` | bloco Q: métricas entre duas imagens migradas |
| `commits-lineage.txt`, `commits-hashtable.txt` | K5/K6 e K4 (via `singularity/commit-sweep.sh`) |
| `experiments/sdrbench/sdrbench-run.sh` | K1/K2 (via o driver) |

## Resultados fechados

| item | conteúdo | nós |
|---|---|---|
| `results/<nó>/G0/` | `report.txt` (10 passos PASS/FAIL), `provenance.txt`, `arcto.ctest.log`, `guard.csv`, `pmc/` (rocprofv3), `rtm.{none,lz4h,lz4d,zfp6}.log`, `sdrbench/` (1 rep por codec, `perrep.csv`), `node-snapshot/` | 5 |
| `results/<nó>/I10-gate/` | pinagem com os overlays antigos (`1cea1b3..062800d`): `summary.txt`, `perrep.csv`, `ratio_<sha>_<arquivo>.csv`, `<sha>_perf.csv`, `provenance.txt` | 4 (MI50 só o I10b) |
| `results/<nó>/I10b-gate/` | pinagem com os overlays refeitos (`ladder-thesis-*`): mesmos arquivos; a regra de aceite (bytes de S1..agregado idênticos por arquitetura) está no PLANO §14 | 5 |
| `results/<nó>/logs/` | saída do driver e dos sweeps | 5 |

Os logs de build e configure foram removidos (reproduzíveis a partir do pino); o `ctest.log` fica.
