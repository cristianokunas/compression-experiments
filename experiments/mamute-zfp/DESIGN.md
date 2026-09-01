# Integração ZFP no mamute: checkpoints de wavefield comprimidos

Prioridade 2 da tese. Claim a demonstrar: **compressão lossy com erro
limitado (ZFP) nos checkpoints do wavefield não degrada a imagem migrada**
(RTM primeiro; FWI na sequência pela mesma mecânica). Base de código:
fork `gitlab.com/cristianokunas/mamute`, branch `dev` (f45ea6d7), novo
branch de trabalho `feat/zfp-checkpoint`.

## O que o recon do código fixou (2026-08-31)

- **CPU**: `ManageWavefield` (factory por `wave_manager=disk|memory|chk|eb`)
  salva o nível no pre-swap a partir de `wave.next`; o caminho de memória do
  `ManageWavefieldMD` guarda o **interior denso** (`copyNextNoBorders`,
  `grid.vol` elementos, sem bordas), layout 3D contíguo, exatamente o que o
  ZFP 3D consome. `restore` devolve o buffer denso.
- **GPU**: `wave_manager` é descartado (`ManageWavefield.cpp:28`). Os
  adjoints GPU com `use_ckpt` mantêm TODOS os níveis residentes:
  `d_ckpt[i]` de `ns * ngpu_halo[i]` por GPU; gravação pós-step por
  `GPU::memcpy` device-device stream-ordered; leitura no backward por
  aritmética de ponteiro (`d_ckpt + ti*ngpu_halo`) passada a `imgCondGPU`.
  O caminho checkpointed já é validado **bit a bit** contra a CPU (MSE 0.0
  em double, comentário em `AdjointRTMGPU.cpp`), o que nos dá o baseline
  exato para a régua de fidelidade.
- Precisão default DOUBLE; zfp cobre double nativamente. Oráculos prontos:
  `scripts/test/{mse,pearson_correlation,max_diff,dot_product}.py` e as
  imagens de referência de `test/*/drive/`.

## Fase A (CPU, máquina local): fidelidade primeiro

Novo `ManageWavefieldZfp` (memória, níveis comprimidos):

- `save`: `copyNextNoBorders` para um staging denso, `zfp_compress` 3D
  (dims `grid.n`, tipo por `Precision`, modo accuracy com tolerância
  absoluta do Config) e guarda o stream por `ti` (tamanho variável).
- `restore`: decompress direto no buffer do chamador.
- Seleção: `wave_manager = "zfp"`; tolerância em `wave_manager_zfp_tolerance`
  (absoluta; sem default silencioso: exigida quando o manager é zfp).
  Log de razão alcançada por shot.
- Build: opção CMake `ZFP=ON` (default OFF, dependência opcional, upstream
  não é afetado), `find_package(zfp CONFIG)`; código sob `MAMUTE_ZFP`.
  A lib vem da NOSSA distribuição do zfp (fork amd-hip, pinada em cccbb9d),
  build CPU local.
- Validação local: teste unitário de round-trip do manager (erro máximo
  <= tolerância) e o oráculo real: RTM do quick-start com
  `wave_manager=memory` vs `zfp` em tolerâncias 1e-2..1e-6, MSE/correlação
  de Pearson sobre `partials/rtm_image_before_posprocess_0.bin` e o
  dot-product do adjunto (o teste mais forte).

## Fase B (GPU/ARCTO, lunaris): capacidade

Abstração `CkptStore` nos adjoints GPU (RTM primeiro):
`store(gpu, ti, d_src, stream)` / `level(gpu, ti) -> Precision*`.

- `CkptStoreResident`: comportamento atual (memcpy no pool plano), o
  baseline bit-exato.
- `CkptStoreZfp`: compressão ARCTO ZFP no device com stream comprimido em
  **host pinado** por nível (o protocolo device-in/host-out do
  `arcto/zfp.h` foi desenhado para isto); no backward, decompress para um
  scratch de UM nível por GPU. Consequência de capacidade: a residência de
  device cai de `ns` níveis para 1 + compressão, o teto de memória deixa de
  limitar `ns`; no MI300A (memória unificada) o pool host e device são o
  mesmo, e o ganho é capacidade pura vezes a razão (~15-20x no wavefield a
  1e-2, medido no E19).
- Risco técnico nº 1, provar antes de codificar: interop de ponteiros
  device do backend OMP-offload do mamute com as APIs HIP do ARCTO no
  mesmo processo (mesmo runtime ROCm por baixo; validar com um probe de 20
  linhas no lunaris) e a sincronização stream OMP x HIP (conservador:
  sync por nível na fronteira, custo amortizado por step).

## Fase C: a régua de fidelidade (a matriz da tese)

Tolerância {1e-2, 1e-3, 1e-4, 1e-6} x {RTM quick-start, caso maior} x
{CPU zfp, GPU arcto-zfp}: MSE e Pearson da imagem, max|err| do wavefield
restaurado, dot-product do adjunto, razão e custo de tempo. Referência:
baseline não comprimido (que no GPU checkpointed é bit-exato ao CPU).

## Disciplina

Branch `feat/zfp-checkpoint` no fork; um commit por peça com predição no
corpo; sem push sem autorização; sem trailer de coautor; clang-format-18 e
clang-tidy do CI; `Release` tem -Werror; teste novo exige reconfigure
(file GLOB). `TEST=ON` implica CI_TEST (o alvo `analytical`/`gradient` e os
intermediários de QC existem lá).
