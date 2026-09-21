# Plano de reexecução completa para a tese (2026-09-20, aguardando aprovação)

Decisão do usuário (20/09): pensar na tese como um todo, fechar o que há de implementação e
**reexecutar tudo, em todas as GPUs, no protocolo de medição da tese** (aquecimento descartado,
30 repetições cruas, mediana e IQR, violino com boxplot interno e dispersão quando fizer
sentido, outliers marcados e não removidos), começando a varredura do zero e montando os
gráficos parciais conforme cada GPU termina cada item. Ambientes: SDumont (MI300A, alocada),
lunaris (RX 7900 XT, alocada), Grid'5000 (MI210, MI50, MI300X, por reserva com kadeploy).
Armazenamento: **disco local (NVMe/SSD) para tudo que mede desempenho**; home/NFS/Lustre só
para guardar resultados. ZFP: **a faixa de trabalho da tese é 1e-6 a 1e-9** (fixed-accuracy,
bound absoluto por amostra); bounds mais frouxos (1e-2, 1e-4) só como referência de onde o
lossy deixa de servir, e só onde custarem nada.

Este arquivo é o mapa do que será executado. Nada aqui roda antes do "ok".

## 0. Resumo executivo

| bloco | itens | tempo de nó (soma das 5 GPUs) | código antes |
|---|---|---|---|
| I. fechar implementação | 9 itens (§1) | 0 | ~8 dias |
| K. kernel (ARCTO isolado) | K1 a K8 (§3) | ~14 h | I.3, I.4, I.9 |
| F. aplicação Fletcher | F1 a F5 (§4) | ~8 h | I.5, I.9 |
| R. aplicação RTM (mamute) | R1 a R6 (§5) | ~28 h | I.1, I.2, I.6, I.7, I.9 |
| W. FWI com o store | W1 (§6) | ~3 h | I.8 |
| Q. imagem e métricas | Q1 (§7) | 0 (local) | I.6 |
| P. portabilidade NVIDIA | P1, P2 (§8), opcional | ~3 h | |

Ordem por GPU: K primeiro (só depende do ARCTO), depois F, depois R; W e P no fim. Cada item
termina com colheita para o workspace e figura parcial (§10).

## 1. Fechar a implementação (antes de medir)

| # | item | onde | por quê | estimativa |
|---|---|---|---|---|
| I.1 | **zfp persistente e assíncrono no store** (buffers de device e índice alocados uma vez, chamada na stream do store, sem hipMalloc/hipFree por nível): rodada 2, item 2 do DESIGN | mamute `GpuCkptStoreZfp` + wrapper `arcto/zfp.h` | é o maior custo residual do store na APU (5.6 s/shot no med, 4.5x o lz4) e do caminho em disco; medir antes de fechar isso é medir duas vezes | 2 dias |
| I.2 | **instrumentação do store**: bytes comprimidos por nível, max\|err\| por nível (zfp), pico de memória de device por tiro (`hipMemGetInfo`), eventos por fase (take-out, codec, D2H, E/S) com somatório por tiro | mamute, os três stores | dá razão por passo (N9), bound pedido × alcançado (N13), breakdown por fase (N3) e pegada real (N6) sem rodada extra | 0.5 dia |
| I.3 | **saída por repetição no benchmark zfp** (`ARCTO_PER_REP_CSV`, como no chunked) e `--shape` do TTI inteiro (448×448×896) no MANIFEST | arcto `benchmark_zfp_single.cu`; `sdrbench-run.sh`; MANIFEST dims | hoje o ZFP não tem per-rep e o TTI só foi medido como quadro de 64³ | 0.5 dia |
| I.4 | **SDRBench com ZFP no protocolo**: `fixed_accuracy` 1e-6, 1e-7, 1e-8, 1e-9 (+ `fixed_rate` 16; 1e-2 e 1e-4 só se sobrar), nos 5 campos, dois refs, 30 reps | `sdrbench-run.sh` | o lossy é o codec que compensa (E30); faltava na matriz | junto com I.3 |
| I.5 | **Fletcher com o ARCTO otimizado**: `.env` por nó (MI300A, MI210, MI50 não têm), build contra o pino no container, saída no disco local, `zfp_param` em 1e-6, 1e-7, 1e-8 e 1e-9 (junho rodou com 1e-13) | `fletcher-bench/config/nodes/*.env`, `run.sh` | a campanha de junho é do port | 0.5 dia |
| I.6 | **métricas de imagem** (`image_metrics.py`): max\|err\|/range, RMSE/RMS, PSNR, SSIM 2D, ângulo entre imagens, razão espectral kx–kz, autocorrelação do erro, erro por profundidade; tipo pela contagem cúbica (errata E28) | `mamute-arcto/` + `pdp2027/plots` | cinco métricas que a literatura usa e não temos; substitui o `metrics` dos gates | 0.5 dia |
| I.7 | **gate do produto escalar do adjunto** com o forward restaurado do store (`dot_product.py` do mamute) | mamute `scripts/test`, gate novo | métrica inédita e a mais forte para "adjunto exato sob compressão" | 0.5 dia |
| I.8 | **store no `AdjointFWIGPU`** (herda `GpuCkptStore`; PENDENTES 11) | mamute | sem FWI não há curva de convergência, o idioma da literatura de adjunto; decisão sua se entra agora | 2 dias |
| I.10 | **validação da pinagem dos degraus S0..S4** (os mesmos SHAs nas cinco GPUs; compilam, bytes exatos, medianas reproduzem E17/E18): §2.1 | `commit-sweep.sh` | três GPUs têm a linhagem de commits diferentes; o K5 refaz com a lista única | 0.2 dia |
| I.9 | **drivers de campanha por GPU** (K, F, R em sequência, cada item escreve na home, builds no NVMe) e **pipeline de figura parcial** (`prepare_data.py` lendo `perrep.csv` e logs; `make_figures_protocol.R` com violino+boxplot, dispersão e ECDF) | `compression-experiments/singularity`, `pdp2027/plots` | lição da vianden (resultados no `/tmp` sumiram); e "gráficos parciais conforme cada GPU termina" | 1 dia |

Pinos ao fechar: ARCTO tag `bench/thesis-2026-10` (5c60be3 + I.3), mamute tag
`paper/thesis-store-2026-10` (a54c25b1 + I.1 + I.2 + I.7; I.8 fica para a tese), fletcher-modern contra o
mesmo ARCTO, container 7.0.1 em todos os nós (mamute já compila no container). O `ARTIFACT.md`
do repo de resultados aponta os três.

## 2. Convenções da reexecução

- **Repetições**: kernel, 30 processos ou 30 repetições no mesmo processo com aquecimento
  (o `perrep.csv` registra qual); Fletcher, WARMUP 2 + 30; RTM, 3 execuções do processo × 20
  tiros nos casos quick e med (IQR entre execuções e entre tiros), 1 × 36 nos casos grandes.
- **Codecs**: lz4, snappy, cascaded, zfp. **Bounds zfp** (o mesmo knob em tudo: `fixed_accuracy`,
  bound absoluto por amostra do ARCTO/ZFP): **1e-6, 1e-7, 1e-8, 1e-9** no kernel, no Fletcher e
  no RTM; 1e-4 entra só no RTM quick/med como o ponto em que o lossy fica pior que o
  time-reversal (E26/E28), e 1e-2 só no kernel se sobrar tempo (comparação com a literatura
  de compressores GPU, que mede em bounds frouxos). Nota de proveniência: a proposta não fixa
  número ("tolerância da literatura sísmica", Barbosa 2023 usa 1e-6 e 1e-4); o Fletcher de
  junho rodou com `ZFP_ACC=1e-13` (quase lossless); a SDRBench de agosto (E19) usou 1e-2 e
  1e-4 por imitar cuSZ/FZ-GPU. Os três ficam substituídos pela faixa acima.
- **Chunks**: 64 KiB em tudo; 8 KiB só na varredura da tabela.
- **Refs**: port a2902c6 e otimizado `bench/thesis-2026-10` onde couber comparação.
- **Disco local**: lunaris `/ssd`; SDumont `/tmp` do nó (NVMe Micron 7450, raiz ext4);
  Grid'5000 `/tmp` (NVMe). Resultados sempre copiados para a home no fim de cada item.
- **Sync de fs entre repetições** nos itens com escrita (Fletcher, RTM em disco), como o
  protocolo pede.
- **Snapshot do nó** por campanha (`snapshot-node.sh`) e `provenance.txt` por item.

### 2.0 Isolamento da campanha (pedido de 21/09)

Tudo que roda ou rodou para o artigo fica em branch e commits isolados, para que o repositório
de artefato (scripts, formas de rodar, resultados fechados, pino) seja extraído depois sem
arqueologia. Em `compression-experiments` é a branch `campaign/thesis-2026-10`: driver e perfis
(`thesis/`), pinos (`thesis/pins.env`, `thesis/ARTIFACT.md`), listas de commits, este plano, e os
resultados colhidos dos nós **ao fim de cada item** em `thesis/results/<nó>/<item>/` (sem `work/`,
sem bundles, sem logs de build). No arcto, `bench/thesis-2026-10` com as tags
`bench/thesis-2026-10-rc1` e `ladder-thesis-*`; no mamute, `feat/arcto-gpu-ckpt`; no
fletcher-modern, `feature/hybrid-compressor`. A análise e as figuras do artigo ficam em
`paper-arcto-optim/pdp2027` e apontam para esta branch por commit. Nada de resultado fica só num nó.

### 2.1 Pinagem dos degraus S0 a S4 da linhagem (validar antes de medir)

Os degraus da `fig_lineage` e do `opt_1-5c_mi300a_regimes` são estes commits (os "overlays"
que só acrescentam a saída por repetição sobre o estado real do código); a validação pedida é
que **as novas medidas usem exatamente estes SHAs nas cinco GPUs**, e que antes de servirem de
referência eles compilem, passem o portão de bytes exatos e reproduzam E17/E18 dentro do IQR:

| degrau | o que acrescenta (categoria) | commit medido | conteúdo real |
|---|---|---|---|
| S0 | port herdado pós-hipify | 1cea1b3 | d973229 |
| S1 | + teto da tabela pelo L1 e tabela em LDS (C1, O1+O2) | 4d49ad2 | 6fe6d30 |
| S2 | + twin-scan sem warpMatchAny (C2, E04) | 39768fb | 42ff107 |
| S3 | + tabela de reivindicação em LDS (C2, E07) | 46eac67 | d29a717 |
| S4 | + `__restrict__` e pino de 64 VGPR, gate wave64 (C3, E02+E05, curado) | 35a6442 | 74ebdd7 |
| tip | linhagem sem o gate | 062800d | 2c1d3d6 |
| agregado | tip + rodadas de snappy, cascaded, lz4 decomp e zfp host (C2) | 5c60be3 | tag `bench/sdrbench-2026-08` |

Conferido por patch-id em 20/09: o tip 5c60be3 contém todas as peças de S1 a S4; as reaplicações
das mesmas peças em ramos diferentes são o mesmo patch. Dois pontos a acertar na reexecução:
(a) no RX 7900 XT, MI210 e MI50 a linhagem publicada veio das rodadas de curadoria (E17), com
SHAs diferentes; o K5 roda a tabela acima nas cinco GPUs, então isso se resolve sozinho;
(b) o ponto extra 210e52a ("+E05" nas MI300A/X, fora dos degraus) carrega o pino de VGPR junto
com o `__restrict__`, logo não é "E05 sozinho"; fica fora da linhagem, sem prejuízo dos degraus.
**I.10** é só isso: `commit-sweep.sh` com a lista S0..S4 + tip + agregado, primeiro nas duas
GPUs alocadas (reproduzir as medianas de E17/E18), depois nas outras três.

## 3. Bloco K: kernel (ARCTO isolado), por GPU

| item | conteúdo | reps | tempo/GPU | GPUs |
|---|---|---|---|---|
| K1 | SDRBench lossless: 5 campos × lz4/snappy/cascaded × 2 refs (já fechado nas 5; **refaz** para ter tudo no mesmo pino e no mesmo disco) | 30 | 15 min | 5 |
| K2 | SDRBench ZFP: 5 campos × acc 1e-6/1e-7/1e-8/1e-9 (+ rate16; + 1e-2 e 1e-4 se sobrar) × 2 refs. **"TTI inteiro"** = o mesmo arquivo de 719 MB que os lossless usam, passado ao benchmark zfp com a forma 3D real (448×448×896); em agosto o zfp só viu um quadro de 64³ desse campo (`tti_frame64`), onde o custo por chamada domina, então a vazão do zfp no TTI não era comparável à dos lossless | 30 | 30 min | 5 |
| K3 | escalonamento por tamanho (ICCSA): TTI, binary, random, zeros × 10/100/1024/4096 MB × 4 codecs, otimizado (e port onde o tempo deixar) | 30 | 60 min | 5 |
| K4 | varredura da tabela: f3e70b7 + knob, 9 tamanhos × 2 chunks, t050 × 512 | 30 | 45 min | 5 |
| K5 | linhagem S0..S4 + tip + agregado (os 7 SHAs de §2.1) com portão de bytes; nas duas GPUs alocadas primeiro, como validação da pinagem | 30 | 15 min | 5 |
| K6 | regime pequeno (dup 16) na linhagem | 10 | 10 min | 5 |
| K7 | contadores nos 4 estados (TCP, TCC, SQ, GRBM; + SQ_INSTS para roofline) | 1 | 10 min | MI300A, MI300X, MI210, MI50 (kadeploy); RX só SQ |
| K8 | razão × tabela em bytes exatos (sai do portão do K4) | | 0 | 5 |

Soma por GPU ≈ 3 h; 5 GPUs ≈ 14 h.

## 4. Bloco F: Fletcher (forward + snapshots em disco local), por GPU

| item | conteúdo | reps | tempo/GPU |
|---|---|---|---|
| F1 | 01-compute: kernel e bloco ótimos (naive, 2d, 2d_shared × scalar/float2 × 3 grades) | 30 | 15 min |
| F2 | 02-io-codecs: none/lz4/snappy/cascaded/zfp × overlap 0/1 × 2 grades, escrita no NVMe | 30 | 30 min |
| F3 | 03-waterfall: scalar-raw → float2 → overlap → lz4 → zfp, 3 grades | 30 | 25 min |
| F4 | 04-io-scale: frames × codec, coluna `io` separada | 30 | 15 min |
| F5 | 06-zfp-quality (1e-6 a 1e-9, bytes exatos) e 08-viz (max\|A−B\| do campo reconstruído) | 1 | 5 min |

Soma por GPU ≈ 1h30; 5 GPUs ≈ 8 h. (07-large-case e 09-hashtable ficam de fora: o large-case
é best-of-3 e o hashtable foi substituído pelo K4.)

## 5. Bloco R: RTM (mamute), por GPU

Casos: quick 31³ × 501 (20 tiros), med 89³ × 601 (20), big 89³ × 1501 step 1 (36 tiros, 81 GB
residentes, o *capacity case*), imaging 200³ × 3001 step 8 (36 tiros, 81 GB, o *imaging case*,
fonte na superfície, mute 10). Placements: device (none), host (raw, lz4, snappy, cascaded,
zfp), disco local (raw, lz4, zfp), mais ckptr e tr.

| item | conteúdo | reps | tempo | GPUs |
|---|---|---|---|---|
| R1 | quick e med, host: none, raw, lz4, snappy, cascaded, zfp 1e-4 (referência de quebra), 1e-6, 1e-7, 1e-8, 1e-9, ckptr, tr | 3 × 20 tiros | 3 h (MI300A), 2 h (RX: med sem none) | MI300A, RX, MI210, MI300X, MI50 |
| R2 | med em disco local: raw, lz4, zfp 1e-6, zfp 1e-9 (+ snappy) | 3 × 20 | 2 h | MI300A, RX, MI210, MI300X |
| R3 | big (capacity case): none onde cabe (MI300A, MI300X); lz4 e zfp 1e-6 em host onde o host aguenta (RX GTT 135 GB, MI210); lz4 e zfp em disco em todos | 1 × 36 | 1 a 2 h | MI300A, MI300X, RX, MI210 |
| R4 | imaging (o caso da figura): none, lz4, zfp 1e-6/1e-9 (1e-4 como referência de quebra), ckptr, tr; imagem normalizada e bruta | 1 × 36 | 1.5 h | MI300A, MI300X |
| R5 | gates de correção com o pino final (stride, disco, VERIFY, produto escalar I.7) em quick/med | 1 | 30 min | MI300A, RX |
| R6 | imagem parcial a cada 6 tiros no imaging (erro vs tiros empilhados) | 1 | dentro do R4 | MI300A |

Soma: MI300A ≈ 9 h, MI300X ≈ 8 h, RX ≈ 5 h, MI210 ≈ 5 h, MI50 ≈ 1.5 h; ≈ 28 h.

## 6. Bloco W: FWI com o store (decidido em 21/09: fica para a tese, fora deste ciclo)

O artigo (opção A) não precisa de FWI; a convergência com o store é material da opção B e da
revista. I.8 sai da Fase 1; W1 roda depois da submissão de 26/10, nas mesmas reservas longas.

| item | conteúdo | tempo | GPUs |
|---|---|---|---|
| W1 | FWI quick (o `test:smoke-fwi` do CI) com none, lz4, zfp 1e-6/1e-9: misfit vs iteração, gradiente (L2, ângulo) vs tolerância | 1.5 h | MI300A, RX |

## 7. Bloco Q: imagem e métricas (local, sem nó)

Q1: para cada imagem colhida (R1, R3, R4, R6), `image_metrics.py` gera a tabela por store
(max|err|/range, RMSE/RMS, PSNR, SSIM, ângulo, Pearson), a razão espectral, a autocorrelação do
erro e o erro por profundidade; os painéis com ganho por profundidade ficam para a figura.

## 8. Bloco P: portabilidade NVIDIA (opcional, sem ARCTO otimizado para CUDA)

| item | conteúdo | tempo | nó |
|---|---|---|---|
| P1 | K1 e K2 com o backend CUDA do ARCTO e o nvCOMP 2.2 nos mesmos campos (comparação portável da proposta) | 2 h | GH200 (SDumont) ou L40S |
| P2 | R1 quick na GH200 (gate de portabilidade, já feito no 4e7f7b07; refazer no pino) | 30 min | GH200 |

## 9. Ordem de execução e janelas

| nó | disponível | sequência | tempo total |
|---|---|---|---|
| lunaris (RX 7900 XT) | alocada | K1..K8 → F1..F5 → R1, R2, R3, R5 | ~11 h |
| SDumont (MI300A) | alocada | K1..K8 → F1..F5 → R1..R6 → W1 | ~15 h |
| Grid'5000 MI300X (vianden) | reserva (5 h × 3) | K → F → R1, R2, R3, R4 | ~13 h |
| Grid'5000 MI210 (larochette) | reserva | K → F → R1, R2, R3 | ~10 h |
| Grid'5000 MI50 (neowise) | reserva | K → F → R1 | ~6 h |
| SDumont GH200 | opcional | P1, P2 | ~3 h |

Cada bloco K/F/R é um driver só (`run-thesis-<gpu>.sh`), com `STAGE` no log, resultados na home
ao fim de cada item, monitor por nó; as duas GPUs alocadas começam assim que I.3, I.4, I.9
estiverem prontos (K não depende do mamute), e o bloco R entra quando I.1, I.2, I.6, I.7
fecharem.

## 10. Figuras parciais (o que sai de cada item, no protocolo)

| item | figura parcial | forma |
|---|---|---|
| K1, K2 | vazão por campo e codec, port × otimizado | violino + boxplot por (GPU, codec), campo como cor; scatter port × otimizado (log-log) |
| K3 | vazão vs tamanho de entrada | linha da mediana com faixa IQR, uma por codec |
| K4 | vazão vs tabela, dois chunks | linha mediana + faixa IQR, joelho previsto marcado |
| K5, K6 | linhagem S0..S4 | linha por GPU com IQR; regime pequeno tracejado |
| K7 | ciclos/byte e requisições/byte por estado | painel-irmão da linhagem |
| F2, F3 | cascata e codecs, `propagate` vs `total` | barras empilhadas (propagação, E/S+codec) com IQR |
| R1, R2 | s/shot por store e placement | violino + boxplot; custo da exatidão (tempo × memória × classe) |
| R3 | capacity case | memory placement (device/host/disco) e s/shot |
| R4, Q1 | imagem | painéis com ganho, diferença, espectro, autocorrelação, tabela de métricas |
| K1+K2+R2 | banda de equilíbrio por elo, mesmo dado para todos os codecs | N1 versão certa |

## 11. Decisões que preciso de você antes de começar

1. Bounds zfp: **1e-6, 1e-7, 1e-8, 1e-9** em kernel, Fletcher e RTM (decidido em 21/09: os quatro pontos); 1e-4 só no RTM quick/med como referência de "onde quebra".
2. I.8 (FWI com o store): **fica para a tese** (decidido em 21/09). Sai da Fase 1.
3. I.1 (zfp assíncrono) fecha antes do bloco R? Recomendo sim; K e F não dependem dele.
4. K3 (tamanhos sintéticos do ICCSA) nas 5 GPUs, ou só onde o tempo sobrar?
5. RTM: 3 execuções × 20 tiros em quick/med está bom como "repetição do processo"?
6. Bloco P (NVIDIA) entra?
7. Ordem: começar por K nas duas GPUs alocadas assim que I.3/I.4/I.9 estiverem prontos (2 dias), enquanto I.1/I.2 seguem em paralelo?

## 12. Trabalho futuro declarado na tese e no artigo: portabilidade (anotado em 21/09)

Decisão do usuário: o artigo do PDP não entrega tudo, de propósito, para deixar material para a
extensão de revista; e o trabalho futuro citado com ênfase é a **portabilidade**:

- **NVIDIA funcional**: o backend CUDA do ARCTO existe (mesmo fonte, memória
  `arcto-portabilidade-cuda`) e o gate do mamute rodou na GH200 (E25), mas não há matriz
  medida no protocolo nem a comparação direta com o nvCOMP além das 6 linhas do L40S.
  Bloco P do plano (P1, P2) vira a primeira frente depois do PDP.
- **Intel**: o laboratório tem uma GPU Intel simples; a meta é "só funcionar", de preferência
  pelo caminho HIP (chipStar, o antigo HIPCL/HIPLZ, que compila HIP sobre OpenCL/Level Zero),
  antes de considerar um port SYCL. Entra como item de tese, não do artigo: sonda de build +
  ctest + um campo da SDRBench, sem otimização.
- Na tese, capítulo de trabalhos futuros e na conclusão; no artigo, parágrafo final de
  "future work" com a portabilidade como direção, e a extensão de revista com o laço inteiro
  (as seis rodadas, a linhagem por categoria, os contadores, as tentativas revertidas).

## 13. A matriz completa: item × GPU, com o que cada nó precisa (21/09)

Legenda: tempo de nó estimado; ✗ = não se aplica (motivo); `A` = o artigo (opção A) precisa
até 12/10; o resto é tese. Nós: MI300A (SDumont, alocada), RX 7900 XT (lunaris, alocada),
MI300X (G5K vianden, kadeploy), MI210 (G5K larochette, kadeploy), MI50 (G5K neowise,
kadeploy), GH200 (SDumont, opcional), L40S (grace2, opcional).

| item | MI300A | RX 7900 XT | MI300X | MI210 | MI50 | GH200 / L40S |
|---|---|---|---|---|---|---|
| K1 SDRBench lossless (5 campos, 3 codecs, 2 refs, 30 reps) | 15 min `A` | 15 min `A` | 15 min `A` | 15 min `A` | 15 min `A` | P1: 30 min (backend CUDA) |
| K2 SDRBench ZFP (5 campos, 1e-6..1e-9 + rate16, 2 refs, 30) | 30 min `A` | 30 min `A` | 30 min `A` | 30 min `A` | 30 min `A` | P1: 30 min |
| K3 tamanhos sintéticos 10 MB a 4 GB, 4 codecs, 30 | 60 min | 60 min | 60 min | 60 min | 60 min | ✗ |
| K4 varredura da tabela 9 × 2 chunks × 30 | 45 min | 45 min | 45 min | 45 min | 45 min | ✗ |
| K5 linhagem S0..S4 + tip + agregado, 30 | 15 min | 15 min | 15 min | 15 min | 15 min | ✗ |
| K6 regime pequeno na linhagem, 10 | 10 min | 10 min | 10 min | 10 min | 10 min | ✗ |
| K7 contadores nos 4 estados | 10 min | ✗ só SQ (fechado) | 10 min | 10 min | 10 min | ✗ |
| K8 razão × tabela em bytes | 0 (sai do K4) | 0 | 0 | 0 | 0 | ✗ |
| **bloco K** | **3 h** | **3 h** | **3 h** | **3 h** | **3 h** | 1 h |
| F1 compute (kernels, blocos, 3 grades) | 15 min | 15 min | 15 min | 15 min | 15 min (472³ a conferir em 16 GB) | ✗ |
| F2 codecs × overlap × 2 grades, NVMe | 30 min | 30 min | 30 min | 30 min | 30 min | ✗ |
| F3 cascata, 3 grades | 25 min | 25 min | 25 min | 25 min | 25 min | ✗ |
| F4 escala com frames (`io`) | 15 min | 15 min | 15 min | 15 min | 15 min | ✗ |
| F5 qualidade zfp + viz | 5 min | 5 min | 5 min | 5 min | 5 min | ✗ |
| **bloco F** | **1h30** | **1h30** | **1h30** | **1h30** | **1h30** | ✗ |
| R1 quick e med em host, todos os stores, 3 × 20 tiros | 3 h `A` | 2 h `A` (med sem residente: OOM em 20 GB) | 3 h | 3 h | 1.5 h (med sem residente: 16 GB) | P2: 30 min (quick, gate) |
| R2 med em disco local (raw, lz4, zfp 1e-6/1e-9, snappy), 3 × 20 | 2 h `A` | 2 h `A` (`/ssd`) | 2 h | 2 h | 1.5 h | ✗ |
| R3 capacity case 81 GB: residente onde cabe; lz4/zfp em host e em disco | 1.5 h (residente cabe) | 1.5 h (host e disco; residente ✗) | 1.5 h (residente cabe, 192 GB) | 1.5 h (host e disco; residente ✗ 64 GB) | 1.5 h (host e disco; residente ✗) | ✗ |
| R4 imaging 200³ (36 tiros, normalizada e bruta) | 1.5 h | ✗ (residente não cabe; opcional só com store) | 1.5 h | opcional 1.5 h (só store) | ✗ | ✗ |
| R5 gates no pino final (stride, disco, VERIFY, produto escalar) | 30 min | 30 min | 15 min (smoke) | 15 min | 15 min | P2 |
| R6 imagem parcial a cada 6 tiros | dentro do R4 | ✗ | ✗ | ✗ | ✗ | ✗ |
| **bloco R** | **9 h** | **6 h** | **8 h** | **7 h** | **4.5 h** | 1 h |
| W1 FWI com o store (se I.8) | 1.5 h | 1.5 h | ✗ | ✗ | ✗ | ✗ |
| Q1 métricas de imagem | local | local | local | local | local | |
| **total por nó** | **~15 h** | **~12 h** | **~12.5 h** | **~11.5 h** | **~9 h** | **~2 h** |

### O que cada nó precisa de alocação

| nó | estado | alocação necessária | ordem sugerida |
|---|---|---|---|
| SDumont MI300A | alocada | ~15 h: uma alocação de 24 h ou duas de 9 h (o walltime que temos visto). Disco: `/tmp` do nó (NVMe) | K (esta semana, assim que I.3/I.4/I.9), F, depois R quando I.1/I.2/I.6/I.7 fecharem, W por último |
| lunaris RX 7900 XT | alocada | ~12 h contínuas (a alocação atual serve); disco `/ssd` | idem |
| G5K vianden MI300X | reserva com kadeploy | ~12.5 h em três reservas de 5 h (limite prático visto); resultados na home a cada item | reserva 1: K inteiro (3 h) + F (1.5 h); reserva 2: R1, R2; reserva 3: R3, R4 |
| G5K larochette MI210 | reserva com kadeploy | ~11.5 h em duas ou três reservas de 5 h | reserva 1: K + F; reserva 2: R1, R2; reserva 3: R3 (+R4 opcional) |
| G5K neowise MI50 | reserva com kadeploy | ~9 h em duas reservas de 5 h | reserva 1: K + F; reserva 2: R1, R2, R3 |
| SDumont GH200 (ou grace2 L40S) | opcional | ~2 h | P1, P2 depois do PDP |

Para o artigo (opção A) até 12/10, o mínimo é: K1 e K2 nas cinco GPUs (45 min por GPU: no G5K,
uma reserva curta de ~1h30 por sítio, com kadeploy), e R1 e R2 na MI300A e no RX (5 h e 4 h).
Tudo o mais é tese e roda depois, nas mesmas reservas longas.

Pré-requisitos de código por bloco: K precisa de I.3, I.4, I.9 e I.10; F de I.5 e I.9; R de I.1,
I.2, I.6, I.7 e I.9; W de I.8.

## 14. Sequência de trabalho: tudo implementado e funcionando em todas as GPUs antes da primeira medida (21/09)

Regra fixada pelo usuário: nenhuma medida antes de todas as implementações estarem prontas e
validadas em todas as GPUs; depois, varredura completa a partir do zero, na mesma ordem em
todos os nós. As alocações atuais (lunaris 12 h, MI300A 24 h, MI300X a partir das 14h de
21/09, hora local) servem para **build e portão de funcionamento**, não para medir.

### Fase 0 (21/09): código curto e portão de ambiente nos três nós disponíveis

| # | o quê | onde | resultado esperado |
|---|---|---|---|
| I.3 | `ARCTO_PER_REP_CSV` no `benchmark_zfp_single`; `--shape` lido do MANIFEST (TTI 448×448×896) | arcto (local) | commit no ramo `opt/aggregate`, tag provisória `bench/thesis-2026-10-rc1` |
| I.4 | `sdrbench-run.sh` com zfp 1e-6, 1e-7, 1e-8, 1e-9 (+ rate16) e per-rep; MANIFEST com dims | compression-experiments (local) | dry-run local do parser |
| I.9a | esqueleto do driver `thesis/run-thesis.sh --node <perfil> --stages ...` (um driver, um perfil por nó em `thesis/nodes/`, um estágio por item K/F/R, resultados na home, builds no NVMe) | compression-experiments (local) | sintaxe e dry-run |
| G0 | **portão de ambiente** em cada nó: container 7.0.1, disco local com espaço, contadores (rocprofv3 num kernel de teste), build do ARCTO rc1 no container, ctest, build do mamute (a54c25b1) no container com OMP-offload, build do Fletcher HIP contra o ARCTO rc1, um caso quick do RTM (none, lz4, zfp 1e-6) e uma repetição da SDRBench por codec | lunaris, MI300A, **MI300X (janela das 14h)** | lista "funciona / não funciona" por nó; na MI300X é a primeira vez que o mamute compila e roda, então é o nó que mais precisa do portão |

#### Estado da Fase 0 (21/09, 13h)

| # | estado | onde |
|---|---|---|
| I.3 | feito: per-rep no `benchmark_zfp_single` (mesmas 11 colunas do chunked) | arcto `39a5ee4` = tag `bench/thesis-2026-10-rc1`, ramo `bench/thesis-2026-10` (worktree `arcto-thesis`) |
| I.4 | feito: zfp `abs` 1e-6..1e-9 + rate16, 30 reps, per-rep; `--work` (builds em disco local); filtros `SDR_SKIP_LOSSLESS`/`SDR_SKIP_ZFP` para K1/K2; MANIFEST do TTI com 448×448×896 | compression-experiments `bec6b8d`, `0776150` |
| I.9a | feito: `thesis/run-thesis.sh`, `thesis/nodes/*.env` (5 nós), `thesis/pins.env`, `commits-lineage.txt` (S0..S4 + tip + agregado), `commits-hashtable.txt` (K4), `gate-g0.sh`, `rtm-inputs.sh`. K1, K2, K4, K5, K6, K7 executáveis; K3, F\*, R\* são esqueletos que imprimem a matriz e o que falta (rc=3) | compression-experiments `0776150`..`c8f86cb` |
| G0 MI300A | **10/10 PASS** (531 s): container 7.0.1, NVMe 3.3 TB, ARCTO rc1 ctest 17/17, guarda, PMC (SQ e GRBM), mamute a54c25b1 no container, Fletcher scalar+float2, RTM quick none = lz4 host = lz4 disco em bytes e zfp 1e-6 com max\|err\| 1.75e-7 (5.2e-6 do range, pearson 1.0), SDRBench 1 rep por codec com per-rep | `~/thesis-2026-10/mi300a/G0/report.txt` |
| G0 lunaris | **10/10 PASS** (4062 s, dos quais ~65 min no lz4 em disco do RTM quick); mesmos passos da MI300A, PMC só SQ (limitação do nó, GRBM=0); zfp 1e-6 dá a mesma imagem nas duas GPUs (max\|err\| 1,751e-7, razão 1,334). **Achado**: no quick, lz4 em disco leva **194 s por tiro** contra 0,5 s do residente e ~9 s do lz4 em host; a escrita mede 10 s por tiro (0,7 GB/s no `/ssd`) e a leitura 2 s, então ~180 s por tiro (0,36 s por nível, 501 níveis) estão fora das syscalls, com a GPU ociosa. Na MI300A o mesmo caso fecha em ~1 min. O candidato é a espera `hipEventSynchronize` que a *thread* escritora faz por nível (`GpuCkptDiskRing.h:105`) numa thread que não é a dona do stream, em gfx1100; sem instrumentação não dá para cravar. Vira o item I.2a da Fase 1; até lá o R2 no RX (med em disco, 2 h) é inviável | `/ssd/cakunas/thesis-2026-10/lunaris/G0/report.txt` |
| I.10 (modo portão) | **7/7 SHAs compilam e passam o portão de bytes no lunaris e na MI300A** (1 rep, sem medida). Matriz de bytes: S0 dá os mesmos bytes no RX, na MI300A e na MI300X de setembro em 5 dos 6 arquivos (`tti_mid` difere em 116 bytes entre wave32 e wave64); de S1 ao tip os bytes são idênticos dentro de cada arquitetura, e S0→S1 custa no máximo 0,05 % (o custo documentado da tabela menor). **Achado 1**: o agregado 5c60be3 não compilava no gfx1100 dentro do `commit-sweep` porque o sweep passava `USE_WARPSIZE_32` como flag de compilador e não como opção do CMake (a partir do 5c60be3 o CMake deriva `-mwavefrontsize64` da opção). Corrigido em `83eaf11`; antes do 5c60be3 o desvio era inofensivo (todo uso de `ENABLE_HIP_OPT_WARPSIZE64` exigia também `USE_WARPSIZE_64`). **Achado 2**: os bytes do agregado são exatamente 1,1207x os da linhagem em todos os arquivos, nas duas GPUs (razões idênticas: 245,45 / 1,00 / 3,26): é a correção do benchmark em a2902c6 (`-x` produzia chunks vazios: 1040 páginas de 58,5 KB em média contra 1040 de 64 KiB), não o codec. Logo os overlays S0..tip (1cea1b3..062800d) carregam o benchmark **anterior** à correção e medem vazão sobre ~2 % menos bytes, com chunks vazios; o agregado mede com o benchmark corrigido. Vazões de 1 rep (só para sanidade, não para citar): RX 7,65 → 16,33 → 34,90 → 33,32 → 35,04 → 31,03 → 35,94 GB/s (4,7x); MI300A 13,13 → 17,90 → 29,28 → 146,70 → 174,35 → 173,47 → 178,39 GB/s (13,6x) | `<results>/<nó>/I10-gate/summary.txt` |
| G0 MI300X (vianden-1) | **10/10 PASS** (1571 s), primeira vez que o mamute compila e roda ali: NVMe 2,7 TB, ROCm 7.0.1 no host e na imagem, PMC vivo, RTM quick com bytes e imagem zfp idênticos aos da MI300A (max\|err\| 1,751e-7, razão 1,33221) | `luxembourg:~/thesis-2026-10/vianden-mi300x/G0/report.txt` |
| G0 MI210 (larochette-1) | **10/10 PASS** (1615 s); mesma imagem zfp e mesma razão | `luxembourg:~/thesis-2026-10/larochette-mi210/G0/report.txt` |
| I.10 MI300X | **7/7**, bytes idênticos aos da MI300A em todos os arquivos e degraus (wave64 reproduz entre CDNA2/3), agregado escalado 1,1207x como nas outras; 1 rep: 13,35 → 20,27 → 31,65 → 224,17 → 261,37 → 260,49 → 255,67 GB/s (19,2x), coerente com E18 | `luxembourg:~/thesis-2026-10/vianden-mi300x/I10-gate/summary.txt` |
| I.10 MI210 | **7/7**, bytes idênticos aos das MI300A/X; 1 rep: 2,37 → 5,58 → 8,83 → 58,28 → 80,20 → 80,13 → 80,49 GB/s (34x) | `luxembourg:~/thesis-2026-10/larochette-mi210/I10-gate/summary.txt` |
| G0 MI50 (neowise-1) | **10/10 PASS** (5931 s, dos quais ~90 min no lz4 em disco a 270 s por tiro); mesma imagem zfp e mesma razão das outras wave64 | `lyon:~/thesis-2026-10/neowise-mi50/G0/report.txt` |
| I.10b lunaris | **7/7 e a regra de aceite fecha**: com os overlays refeitos, S1, S2, S3, S4, tip e agregado dão bytes **idênticos** (20922785 / 68425760 / 277680 / 68425565 / 277680 / 68425760), S0 difere só pelo custo da tabela (S0→S1 no máximo 0,05 %), e cada degrau é exatamente 1,1207x o overlay antigo (18669562 × 68157440/60817408 = 20922785). `UncompressedBytes` passa a 537919488 = 8208 × 64 KiB em todos os pontos. 1 rep: 7,48 → 16,60 → 35,44 → 32,91 → 34,14 → 32,34 → 35,49 GB/s (4,7x). **MI300A 7/7, mesma regra fecha** (S2..agregado idênticos: 20931365 / 68425760 / 277680 / 68425695 / 277680 / 68425760; S1 difere 65 bytes no `tti_mid`, como no overlay antigo; 1 rep 13,44 → 18,25 → 29,97 → 150,22 → 177,94 → 178,83 → 179,03 GB/s, 13,3x). **MI210 7/7**, matriz de bytes idêntica à da MI300A (1 rep 2,3 → 5,68 → 9,00 → 46,36 → 80,43 → 80,43 → 80,73 GB/s, 34x). **MI300X 7/7**, mesma matriz de bytes das CDNA (1 rep 13,39 → 20,66 → 32,41 → 228,47 → 262,15 → 263,63 → 237,55 GB/s; o agregado a 0,90x do tip nesta única repetição, e a 0,98x na rodada anterior: só o K5 com 30 reps decide se é ruído). **MI50 7/7**, mesma matriz (1 rep 2,39 → 2,94 → 4,83 → 28,40 → 32,73 → 32,92 → 32,95 GB/s, 13,8x). **Fase 0 fechada nas cinco GPUs em 21/09**: G0 10/10 em todas, linhagem repinada e validada em todas | `/ssd/cakunas/thesis-2026-10/lunaris/I10b-gate/summary.txt` |

O G0 deu, de graça, a tabela do custo do store no quick (segundos por tiro, 501 níveis de 18,2 MB,
tiro 19), que fecha o achado do anel de disco como **geral, não do RX**:

| GPU | residente | lz4 host | lz4 disco | zfp 1e-6 host |
|---|---|---|---|---|
| MI300A | 0,18 | 1,03 | 13,9 | 1,15 |
| MI300X | 0,37 | 1,51 | 58,4 | 1,42 |
| MI210 | 0,44 | 2,21 | 65,5 | 1,56 |
| RX 7900 XT | 0,48 | 2,11 | 196 | 2,34 |
| MI50 | 0,62 | 3,25 | 271 | 3,53 |

(Tabela medida ANTES da correção do I.2a; depois dela o lz4 em disco custa 7,0 s na MI300X e 8,0 s no RX.)
O disco custava 13x o host na APU e 40x a 90x nas discretas; a escrita (6,67 GB por tiro) explica
no máximo 10 s. O excesso por nível (0,1 s nas MI300X/MI210, 0,37 s no RX, 0,52 s na MI50) tem
a cara de um caminho a 25 a 100 MB/s, não de PCIe nem de NVMe. **I.2a sobe de prioridade**: o R2
(med em disco) é inviável em todas as GPUs até isso fechar, e a conclusão de E29/E30 ("no disco a
razão decide") vale só relativamente entre codecs, não em absoluto.
| G0 MI300X, MI210, MI50 | material pronto nas homes (`~/ce`, `~/thesis-2026-10/bundles`, imagem `~/arcto_toolchain.sif` e `~/sdrbench/data` já existiam): luxembourg serve vianden e larochette, lyon serve neowise. Reservas em kadeploy, aguardando o deploy; comando: `bash ~/ce/thesis/run-thesis.sh --node <vianden-mi300x|larochette-mi210|neowise-mi50> --stages G0` | |

Dois erros do portão corrigidos no próprio dia (ambos no script, não nos nós): o mamute no
container precisa de `CMAKE_C_COMPILER=amdclang` (o `cc` da imagem não tem OpenMP), e um build
que não chegou ao binário recomeça do zero (um `CMakeCache` de configure falhado contaminava a
tentativa seguinte). Lição que vale para o G0 nos nós do G5K: rodar o comando de dentro da reserva
(`srun --overlap` no SDumont), porque `/tmp` do frontend não é o `/tmp` do nó.

### Fase 1 (22 a 27/09): implementação que falta, sem medir

| # | o quê | dias |
|---|---|---|
| I.1 | zfp persistente e assíncrono no store | 2 |
| I.2 | instrumentação do store: **feito 21/09** (mamute, `GpuCkptStats` nos dois stores; `MAMUTE_CKPT_LOG=<csv>` dá uma linha por nível restaurado, bytes brutos e comprimidos, e uma por tiro com tempo em `store()` e `level()`, memória de device amostrada a cada 32 níveis do forward e no fim do tiro, com pico; quick no RX: lz4 host 1,19 s + 0,53 s por tiro, zfp 1e-6 host 1,50 + 0,14 s, lz4 disco 1,86 + 5,40 s). Não fez: max\|err\| por nível do zfp (exige o original no restore; fica pelo `MAMUTE_CKPT_VERIFY`) e fases finas por evento (a divisão forward/backward basta para N3). Amostra em `thesis/results/lunaris/I2-stats/ckpt.csv` | 0.5 |
| I.6 | `image_metrics.py`: **feito 21/09** (`thesis/image_metrics.py`: max\|err\|, RMSE, PSNR, pearson, ângulo, SSIM 2D, razão espectral por banda, autocorrelação do erro, erro por profundidade; tipo pela contagem cúbica) | 0.5 |
| I.7 | gate do produto escalar do adjunto: **fechado 21/09, com um achado**. Store no `AdjointBMGPU` (janela rolante de três níveis; mamute `d02cf0c8`): com o store desligado o gradiente na GPU é **bit-exato** com o da CPU nas duas GPUs (RX wave32 e MI300X wave64); lz4, snappy e cascaded dão gradiente idêntico ao residente e erro relativo 1,656e-7 (o piso do float32, igual ao CI); zfp com bound absoluto: 1e-6 → 1,6e-2, 1e-7 → 2,7e-4, 1e-8 → 5,5e-4, 1e-9 → 4,1e-5, 1e-10 → 1,27e-6, **1e-11 → 1,7e-7 (passa)**, 1e-12 → 1,9e-7; razões 3,19 / 3,26 / 2,57 (lz4 / snappy / cascaded) e 3,33 → 2,55 (zfp 1e-6 → 1e-12), resultados idênticos nas duas GPUs. Leitura: a condição de imagem decide o bound tolerável; o RTM (correlação de lag zero) tolera 1e-6 com erro 1,75e-7 na imagem, o adjunto de Born aplica d²/dt² ao campo restaurado (dt = 1e-3, ganho 1e6 sobre o erro por nível) e precisa de 1e-11, onde o zfp ainda comprime mais que o cascaded. Entra no bloco R (R5) e vira figura da tese (bound × erro do adjunto, por condição de imagem); para o artigo, uma linha. Runner `thesis/gate-dotp.sh` + `thesis/dotp-eval.py`; resultados em `thesis/results/<nó>/I7-sweep/` e `thesis/results/dotp-sweep.csv`. Pendente: o bound relativo à amplitude do campo (I.2 registra max\|u\| por nível) para a regra ficar adimensional. Texto anterior: em validação 21/09. A imagem do RTM antes do pós-processamento **não** é o adjunto de Born (erro relativo 0,9995 contra 1,66e-7 do gradiente do LSM no mesmo par de vetores, correlação 0,87), então o store foi levado ao `AdjointBMGPU` (janela rolante de três níveis, uma restauração por passo; mamute, não commitado até fechar). Runner `thesis/gate-dotp.sh` + `thesis/dotp-eval.py`; insumos gerados localmente (`scripts/data`, precisa de scipy) e enviados em tarball; o mamute precisa de `QC_TEST=ON` (G0 corrigido) | 0.5 |
| I.5 | Fletcher: **perfis feitos 21/09** (`fletcher-bench` branch `campaign/thesis-2026-10`: `mi300a`, `larochette`, `neowise` novos; `vianden-1` e `lunaris` com caminhos, chunks e kernel sobrescritíveis; chunks 64 KiB por padrão); falta ligar o estágio F do driver aos builds do nó (bundle do fletcher-bench, `FLETCHER_ROOT` etc.) e o laço de `ZFP_ACC` 1e-6..1e-9 | 0.5 |
| I.2a | **causa encontrada em 21/09 (Fase 1)**: não era o anel. Instrumentado (`exp-ring.sh`): as esperas do anel somam ~0 (evento 0,005 s, slot 0 s na MI300X; 0,55 s no RX), e o `rocprofv3 --hip-trace` mostra API HIP 1,7 s + kernels 1 s num tiro de 109 s. O `perf` no processo dá 73 % das amostras na versão **de host** de `packChunks` (`GpuCkptStoreBatched.h:217`, região `omp target teams distribute ... is_device_ptr`) e 20 % em espera do libomp: a TU do store é compilada sem offload (só chama ARCTO/HIP), então a região caía no fallback de host, com threads de CPU lendo memória de device pelo PCIe a dezenas de MB/s. Explica a escala (APU 28 ms por nível, discretas 0,1 a 0,5 s). Correção: `packChunks` vira cópias `hipMemcpyAsync` device-to-device na stream do store, com tamanhos e offsets que o host já tem; `d_offsets` removido. **Validado** (`I2a-fix`, quick com 2 tiros, tiro 2): lz4 em disco **57 → 7,0 s** na MI300X e **196 → 8,0 s** no RX (host: 1,5 s e 2,1 s); raw em disco 8,7 e 10,0 s; zfp 1e-6 em disco 3,1 e 4,5 s. Imagens byte-idênticas entre lz4 host, lz4 disco e raw disco nos dois nós; zfp em disco a 3,4e-8 da lossless (4,2e-6 do range). O que sobra é I/O: escrita a ~4 GB/s (1,7 s) e leitura (2,2 s) por tiro, com o anel de 4 slots bloqueando ~450 vezes por tiro (o escritor é o limite); o critério "dentro de 2x do host" não fecha (3,5x a 4,5x), mas o custo agora é a largura de banda do NVMe, não código. Commit mamute `68a184aa` (ainda a54c25b1 + este; o pino final vem na Fase 2). Texto original: instrumentar o `GpuCkptDiskRing` (tempo na espera do evento vs `pwrite` vs espera por slot livre), reproduzir no quick, e testar as duas hipóteses baratas: esperar o evento na thread dona (antes do `submit`) em vez de na escritora, e conferir as flags do `hipHostMalloc` do anel no RDNA3. Critério: lz4 em disco no quick dentro de 2x do lz4 em host no RX, como já é na MI300A | 0.5 |
| I.10 | pinagem: feito em modo portão no lunaris e na MI300A (ver Fase 0); repete nos três nós do G5K | 0.1 |
| I.10b | **aprovado e feito em 21/09** (ver Fase 0): overlays refeitos como overlay antigo + a2902c6 (a única mudança de semântica de medida entre o benchmark antigo e o do rc1; o resto do diff é a unificação de fonte HIP/CUDA e o harness nvCOMP). Tags `ladder-thesis-{S0..S4,tip}` = 8c9d684 61a3e6c 998ea9a 5658ba5 a1c1328 33b3909; `commits-lineage.txt` atualizado; bundle nos quatro sítios. Texto original da decisão: refazer os overlays da linhagem como "estado de código X + `benchmarks/` do rc1", para que os 7 pontos do K5/K6 usem o mesmo benchmark (hoje S0..tip medem com o benchmark anterior à correção a2902c6 e o agregado com o corrigido; os bytes do codec não mudam, a contagem de bytes e a vazão mudam ~2 %). Gera 6 SHAs novos que substituem 1cea1b3..062800d em `thesis/commits-lineage.txt`; o portão de bytes do I.10 confere que o codec ficou igual (bytes escalam exatamente 1,1207x). Sem isso o K5 compara pontos com harness diferentes | 0.3 |
| I.9b | runners: **feitos e testados no lunaris 21/09**: `k3-run.sh` + `k3-gen.py` (K3, sintéticos por semente e TTI real; 85 linhas per-rep no teste), `rtm-run.sh` + `rtm-inputs-big.sh` (bloco R: caso × store × placement × repetições; `shots.csv` por tiro, `ckpt.csv` por execução, imagem da rep 1; quick e med validados, med = 89³ × 601 níveis × 16 tiros, Ricker 12 Hz), `gate-dotp.sh` (R5); driver com K3, F1..F5 (fletcher-bench por bundle, varredura de `ZFP_ACC`) e R1..R5 ligados. **Pipeline de figura parcial feito 21/09**: `thesis/prepare_protocol.py` (junta `perrep.csv`, `shots.csv`, `ckpt.csv`, `dotp` e os `report.txt` do G0 em CSVs tidy por repetição em `pdp2027/data/protocol/`) e `pdp2027/plots/make_figures_protocol.R` (violino+boxplot+pontos e ECDF por codec/dado/nó, linhagem mediana+IQR, RTM por tiro, fases do store, fronteira do bound no adjunto), branch `campaign/thesis-2026-10` do `paper-arcto-optim`; figuras de teste em `pdp2027/figures/protocol/`. **Falta**: o teste do estágio F num nó (F1 em curso no lunaris) | 1 |
| I.8 | FWI com o store (**decisão pendente**) | 2 |

#### Estado da Fase 1 (21/09, 18h)

Feitos no mesmo dia: I.2a (causa e correção do `packChunks`, validado em duas GPUs), I.2
(`GpuCkptStats`), I.6 (`image_metrics.py`), I.7 (store no `AdjointBMGPU`, gate do produto escalar,
varredura de bounds nas duas GPUs), I.5 (perfis do fletcher-bench; estágio F ligado ao driver),
I.9b (runners K3 e R, `gate-dotp`, pipeline de figuras), I.10 e I.10b. Pino do mamute movido para
`bc4f6ec9`; bundles e `thesis/` nos quatro sítios. **Pendente para a Fase 2**: I.1 (zfp persistente
e assíncrono, 2 dias, o maior custo residual do store na APU), R6 (dump periódico da imagem no
mamute), o teste do estágio F, e a regra do bound relativo à amplitude do campo. Depois disso:
congelar (`bench/thesis-2026-10`, tag do mamute), G0 com os pinos finais nas cinco GPUs, e a
varredura do zero.

### Fase 2 (28/09): congelar e validar em todos os nós

- Tags finais: arcto `bench/thesis-2026-10`, mamute `paper/thesis-store-2026-10`, fletcher-modern
  pinado; `ARTIFACT.md` atualizado; bundles gerados.
- **Portão zero** com os pinos finais em cada nó (os mesmos passos do G0, mais os gates R5:
  stride, disco, VERIFY, produto escalar em quick): só quando os cinco nós passarem (ou os que
  estiverem disponíveis, com os outros passando na primeira reserva) começa a varredura.

### Fase 3 (a partir de 29/09): a varredura do zero, na mesma ordem em todos os nós

Ordem por nó: K1..K8 → F1..F5 → R1..R6 → W1 (se I.8); colheita e figura parcial ao fim de cada
item; nada de "medir um pouco e arrumar". Se um item falhar num nó, o item é consertado e
**refeito em todos os nós**, para manter o balanceamento.

### Implicações para as alocações atuais

- lunaris (12 h) e MI300A (24 h) de hoje: gastam algumas horas na Fase 0 (G0) e no I.10; o
  restante não será usado para medir. A varredura precisa de alocações novas depois de
  28/09 (lunaris ~12 h, MI300A ~15 h).
- MI300X (janela de hoje, 14h local): G0 completo (é o nó com mais incógnitas: mamute no
  container, Fletcher, NVMe, contadores) e o I.10 em modo portão; as reservas de medição
  (3 × 5 h) ficam para depois de 28/09.
- MI210 e MI50: uma reserva curta cada para o G0 antes de 28/09 (~1 h), e as de medição depois.
