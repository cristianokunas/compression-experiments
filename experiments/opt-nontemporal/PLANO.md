# Rodada de otimização: acesso não-temporal (bypass de cache) nos kernels ARCTO

Caso trazido por colega do grupo, com o exemplo do Laplaciano na parte 3 da
série de diferenças finitas dos blogs ROCm da AMD (seção "nontemporal memory
access"). Status: **opção planejada, não iniciada**. Ordem acordada
(2026-08-31): primeiro fechar o benchmark de dado real (SDRBench), depois a
aplicação (mamute RTM/FWI), e então esta rodada.

## O mecanismo e o que o post mediu

`__builtin_nontemporal_load(T*)` e `__builtin_nontemporal_store(T, T*)` são
intrínsecos do Clang para GPUs AMD que marcam o acesso como sem reuso
temporal: o hardware sinaliza ao controlador de cache para não reter a linha
(bits nt/slc nas instruções de memória). No Laplaciano da AMD, trocar UMA
linha (o store do resultado `f`, escrito uma única vez, enquanto `u` é
relido até 6 vezes) rendeu na MI250X: speedup 1.19x, FETCH_SIZE de 2.014
para 1.429 GB, eficiência de fetch de 53.3 para 75.2 %. Ressalvas do post:
intrínsecos não portáveis (só AMD), validar por tamanho de problema e
arquitetura.

## Por que isso casa com a nossa tese de residência

Toda a linha E09/E12/E17 mostrou que o gargalo do LZ4 é residência: o que
tem reuso (tabela de hash, janela) precisa morar perto. O acesso
não-temporal é o **terceiro botão da mesma alavanca**: em vez de encolher o
que tem reuso (tabela pequena) ou movê-lo (LDS), ele tira da cache o que
**não tem reuso nenhum**, deixando L1/L2 inteiros para quem precisa. É a
"alternativa de não usar o L2" para o tráfego de streaming.

## Inventário de sítios: onde aplica e onde é armadilha

A análise de reuso é o coração do plano, e ela NÃO é uniforme nos codecs:

**Write-once verdadeiro (candidatos a nontemporal store):**
- stream comprimido de SAÍDA da compressão, todos os codecs (escrito e
  nunca relido pelo kernel): LZ4 `compressStream` (escrita de literais e
  tokens em `compData`), Snappy `compression.hiph` (emissão), Cascaded
  (saída do BitPack), ZFP (stream de bits final);
- saída da DESCOMPRESSÃO do Cascaded e do ZFP (o dado reconstruído não é
  relido pelo kernel; conferir no Cascaded o estágio de expansão RLE).

**Read-once verdadeiro (candidatos a nontemporal load):**
- stream comprimido de ENTRADA da descompressão, todos os codecs (parsing
  sequencial, cada byte lido uma vez).

**Armadilhas (NÃO aplicar, e registrar por quê):**
- saída da descompressão LZ4/Snappy: é o PRÓPRIO dicionário; back-references
  releem até 64 KB do que acabou de ser escrito. Nontemporal aqui derruba a
  janela da cache e deve regredir forte;
- entrada da compressão LZ4/Snappy: relida pela verificação de match
  (isValidHash lê `decompData` em offsets da janela);
- qualquer estrutura com reuso: tabela de hash, claim table, scratch LDS.

## Itens da rodada (um commit por item, disciplina OPTIMIZATION-LOOP.md)

| ID | sítio | hipótese/predição |
|---|---|---|
| NT-C1 | LZ4 comp: stores do stream de saída | regime denso (ratio~1, saída da ordem da entrada) ganha; zeros neutro (saída minúscula). Mecanismo esperado: WRITE traffic sai do L2, hit-rate da tabela sobe (medir TCC/TCP) |
| NT-D1 | LZ4 decomp: loads do stream de entrada | ganho pequeno e positivo no denso; interage com o prefetch existente, medir separado |
| NT-S1 | Snappy comp: stores de emissão | como NT-C1 |
| NT-S2 | Snappy decomp: loads do stream de entrada | como NT-D1 |
| NT-K1 | Cascaded: stores da saída (comp e decomp) | comp denso ganha; decomp zeros (expansão RLE grande) é o caso de maior volume de escrita write-once do enxame |
| NT-Z1 | ZFP: stores do stream de bits | menor prioridade; kernel já é compute-bound nos nossos casos |
| NT-V1 | contadores | antes/depois de cada kept: FETCH_SIZE/WRITE_SIZE e hit-rate (rocprofv3; SDumont coleta sem sudo) |

## Portão e portabilidade

- Bytes idênticos por construção (política de cache não muda semântica);
  ainda assim, portão de bytes exatos e round-trip em cada item, como sempre.
- Três GPUs por veredicto (gfx1100 wave32, gfx90a wave64, gfx942 se houver
  janela); a predição de arquitetura é que CDNA (L2 menor por CU, sem
  Infinity Cache) ganha mais que RDNA3.
- Gate `#if defined(__HIP_PLATFORM_AMD__)`: NVIDIA mantém o caminho herdado
  (o análogo CUDA `__stcs/__stwt` fica explicitamente fora do escopo desta
  rodada, anotado como item futuro de portabilidade).
- Wrapper único (ex.: `arcto_stream_store()/arcto_stream_load()` em
  `device_functions.hiph`) para os sítios, em vez de espalhar intrínsecos:
  um ponto de desligamento, e o diff de cada item fica legível.

## Custo estimado

5 itens de código + 1 de contadores; com o commit-sweep e builds em cache,
uma janela de ~1 dia de nó cobre as três GPUs. Entrada natural: branch
`opt/nontemporal-2026-xx` sobre o tip integrado da época.
