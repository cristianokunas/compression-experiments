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
| I.10 | **validação da pinagem por categoria** (escada limpa S0..S10, patch-id, portão de bytes, K5 reproduzindo E17/E18): §2.1 | arcto, `commit-sweep.sh` | um degrau medido (210e52a) misturava duas peças; as figuras por categoria precisam de um patch por degrau | 0.5 dia |
| I.9 | **drivers de campanha por GPU** (K, F, R em sequência, cada item escreve na home, builds no NVMe) e **pipeline de figura parcial** (`prepare_data.py` lendo `perrep.csv` e logs; `make_figures_protocol.R` com violino+boxplot, dispersão e ECDF) | `compression-experiments/singularity`, `pdp2027/plots` | lição da vianden (resultados no `/tmp` sumiram); e "gráficos parciais conforme cada GPU termina" | 1 dia |

Pinos ao fechar: ARCTO tag `bench/thesis-2026-10` (5c60be3 + I.3), mamute tag
`paper/thesis-store-2026-10` (a54c25b1 + I.1 + I.2 + I.7 [+ I.8]), fletcher-modern contra o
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

### 2.1 Pinagem dos commits por categoria de otimização (validar antes de medir)

As figuras de linhagem medem "overlays": commits que só acrescentam a saída por repetição
(`ladder overlay: per-rep ...`) sobre um estado real do código. Mapa lido do git do arcto em
20/09 (patch-id confirma que as peças reaplicadas em ramos diferentes são o mesmo patch, e que
o tip `bench/sdrbench-2026-08` = 5c60be3 contém todas as dez peças):

| categoria (PLANO-PDP2027) | peça | patch (SHA canônico no tip) | overlay medido (E17/E18) | estado real |
|---|---|---|---|---|
| S0 herdado | port pós-hipify | d973229 | 1cea1b3 | d973229 |
| C1 residência da tabela | O1 teto da tabela pelo L1/waves | 29fdccc | 4d49ad2 (O1+O2) | 6fe6d30 |
| C1 | O2 tabela em LDS | 2c1d3d6 | idem | |
| C2 rodada do LZ4 | E04 twin-scan sem warpMatchAny | 2e2b74e | 39768fb | 42ff107 |
| C2 / C1 | E07 tabela de reivindicação em LDS (claim table) | df13f11 | 46eac67 | d29a717 |
| C3 ocupância gateada | E05 pino de 64 VGPR no wave64 | e3293a1 | 210e52a (**ver nota**) | ac3d12d |
| C3 | E02 `__restrict__` (LZ4 e cascaded) | cf40a20 | só dentro do curado | |
| C3 | `launch_bounds` reais (neutro) | a3967f3 | só no curado | |
| C3 | guarda de largura de wavefront em runtime | 9ced960 | só no curado | |
| C2 rodada do LZ4 | vetorização de cópias e LSIC no wave32 | 61218f5 | só no curado | |
| C3 | gate das peças wave64 fora do caminho wave32 (E17) | 74ebdd7 | 35a6442 (curado) | 74ebdd7 |
| tip da linhagem | tudo acima menos o gate | 2c1d3d6 | 062800d | 2c1d3d6 |
| C2 rodadas dos outros codecs | snappy decomp (13 commits SNP-D), cascaded comp/decomp (17 CAS), lz4 decomp (5 LZ4-D), zfp host (ZFP-H1a, zfp pinado) | entre 2c1d3d6 e 5c60be3 | não há linhagem por repetição; só port × agregado na SDRBench | 5c60be3 |

**Nota (achado da validação de 20/09)**: o overlay 210e52a, rotulado "+E05" nas MI300A/X,
contém o patch d707774, que traz o pino de VGPR **junto com o `__restrict__`** nos parâmetros
do kernel de compressão do LZ4 (o patch-id difere do e3293a1, e o diff mostra as cinco linhas
de `__restrict__` dentro dele). Então aquele degrau mediu E05+E02 no LZ4, não E05 sozinho, e a
frase "restrict e pino só pagam juntos" precisa do degrau limpo para ser lida na linhagem.

**I.10, validação da pinagem (antes do bloco K)**: (a) gerar a escada limpa por cherry-pick,
uma peça por degrau na ordem da tabela, cada degrau com o overlay de saída por repetição
(ced8428) por cima, num ramo `ladder/thesis-2026-10` com tags `ladder/S0..S10`; (b) conferir
por patch-id que cada degrau soma exatamente uma peça e que S10 = 5c60be3 menos as rodadas
dos outros codecs; (c) portão de bytes exatos por degrau nas seis fixtures (o commit-sweep já
faz); (d) K5 nas duas GPUs alocadas reproduzindo as medianas de E17/E18 dentro do IQR nos
degraus que existiam (S0, O1+O2, +E04, +E07, curado, tip); só depois disso a escada é
a referência para as outras GPUs. O sweep é o `commit-sweep.sh --commits ladder-thesis.txt`.

## 3. Bloco K: kernel (ARCTO isolado), por GPU

| item | conteúdo | reps | tempo/GPU | GPUs |
|---|---|---|---|---|
| K1 | SDRBench lossless: 5 campos × lz4/snappy/cascaded × 2 refs (já fechado nas 5; **refaz** para ter tudo no mesmo pino e no mesmo disco) | 30 | 15 min | 5 |
| K2 | SDRBench ZFP: 5 campos × acc 1e-6/1e-7/1e-8/1e-9 (+ rate16; + 1e-2 e 1e-4 se sobrar) × 2 refs. **"TTI inteiro"** = o mesmo arquivo de 719 MB que os lossless usam, passado ao benchmark zfp com a forma 3D real (448×448×896); em agosto o zfp só viu um quadro de 64³ desse campo (`tti_frame64`), onde o custo por chamada domina, então a vazão do zfp no TTI não era comparável à dos lossless | 30 | 30 min | 5 |
| K3 | escalonamento por tamanho (ICCSA): TTI, binary, random, zeros × 10/100/1024/4096 MB × 4 codecs, otimizado (e port onde o tempo deixar) | 30 | 60 min | 5 |
| K4 | varredura da tabela: f3e70b7 + knob, 9 tamanhos × 2 chunks, t050 × 512 | 30 | 45 min | 5 |
| K5 | linhagem add-one-in na **escada limpa** de I.10 (S0..S10, uma peça por degrau) com portão de bytes; nas duas GPUs alocadas primeiro, como validação da pinagem | 30 | 25 min | 5 |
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

## 6. Bloco W: FWI com o store (se I.8 entrar)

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

1. Bounds zfp: **1e-6, 1e-7, 1e-8, 1e-9** em kernel, Fletcher e RTM; 1e-4 só no RTM quick/med como referência de "onde quebra". Ok, ou prefere só {1e-6, 1e-9}?
2. I.8 (FWI com o store) entra nesta rodada ou fica para depois? Custa 2 dias de código e 3 h de nó.
3. I.1 (zfp assíncrono) fecha antes do bloco R? Recomendo sim; K e F não dependem dele.
4. K3 (tamanhos sintéticos do ICCSA) nas 5 GPUs, ou só onde o tempo sobrar?
5. RTM: 3 execuções × 20 tiros em quick/med está bom como "repetição do processo"?
6. Bloco P (NVIDIA) entra?
7. Ordem: começar por K nas duas GPUs alocadas assim que I.3/I.4/I.9 estiverem prontos (2 dias), enquanto I.1/I.2 seguem em paralelo?
