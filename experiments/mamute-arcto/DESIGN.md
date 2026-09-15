# Integração ARCTO no mamute: checkpoints GPU comprimidos (plano aprovado 2026-09-05)

Escopo fixado: **GPU, arquiteturas AMD, os quatro codecs do ARCTO**
(lz4, snappy, cascaded, zfp). Nada de caminho CPU. Portabilidade NVIDIA
mantida funcional (gates de compilação; GH200 disponível no sdumont2nd3013
para o teste portátil). Branch `feat/arcto-gpu-ckpt` no fork
`gitlab.com/cristianokunas/mamute` sobre `dev`.

## Ancoragem

- Ponto de inserção: pool plano `d_ckpt[i]` (`ns x ngpu_halo[i]`) dos
  adjoints GPU (`AdjointRTMGPU` primeiro; FWI/BM herdam o store). Escrita
  pós-step por memcpy device-device; leitura no backward por aritmética de
  ponteiro. Caminho validado bit a bit contra a CPU (MSE 0.0 em double).
- Backend AMD do mamute é OMP-offload (`omp_target_alloc`,
  `is_device_ptr`); ARCTO é HIP. Interop é o risco nº 1 e se mede antes de
  codificar.
- Direcionamento da banca (notes_banca3, Schnorr 07/07/2026):
  (1) erro avaliado pelo impacto no backward, ou seja, na IMAGEM MIGRADA;
  (2) assincronismo por streams para esconder staging; (3) posicionar a
  compressão contra as alternativas (chk/Revolve, eb, bordas aleatórias),
  todas presentes no mamute. A claim forte: compressão compra o adjunto
  EXATO pelo custo de memória do caminho aproximado.
- PDP (draft em papers/2026_paper_draft): tool + método + kernel gains +
  SDRBench; o end-to-end do RTM entra se couber nas 8 páginas (imagem sem
  diferença na tolerância X + tabela capacidade x custo).

## Passos

0. **Probe de interop** (sdumont2nd4014, MI300A): (P1) ponteiro
   `omp_target_alloc` nas APIs HIP/ARCTO; (P2) ponteiro `hipMalloc` em
   kernel `omp target is_device_ptr`; (P3) `hipMemcpyAsync` device->host
   pinado sobreposto a compute OMP; (P4) link amdclang++ OMP-offload +
   `libarcto.so` (hipcc) com lld. Plano B se P1 falhar: o pool é nosso,
   aloca com hipMalloc e P2 é o que precisa valer.
1. **`CkptStore` + `none`**: toda a I/O de checkpoint atravessa a
   interface; portão = imagem RTM byte-idêntica ao atual.
2. **Lossless (lz4 -> snappy -> cascaded)**: um commit por codec; store
   assíncrono com double-buffer (nível ti sobreposto ao step ti+1), stream
   comprimido em host pinado, device com 1-2 níveis de scratch; portão =
   imagem bit-exata + dot-product verde; log de razão e custo exposto.
3. **ZFP**: tolerância absoluta obrigatória; métrica primária = imagem
   migrada; instrumentar max|err| dos níveis como diagnóstico.
4. **Matriz**: fidelidade (tolerâncias 1e-2..1e-6, imagem + dot-product),
   capacidade (maior ns/grade vs OOM; 128 GB unificados na MI300A), custo
   por step (exposto vs escondido; MI210 com PCIe vs APU sem), e o eixo
   das alternativas (comprimido vs time-reversal vs chk) no recorte mínimo
   para o PDP, cheio para a tese.

Config: `gpu_ckpt_compress = none|lz4|snappy|cascaded|zfp`,
`gpu_ckpt_chunk_kb` (default 64), `gpu_ckpt_zfp_tolerance` (obrigatória no
zfp). Disciplina: um commit por passo com predição, sem push sem
autorização, sem coautor, clang-format-18.

## Rodada 2 do passo 4: o custo (plano, com os números do E24/E25)

A rodada 1 fechou fidelidade, alternativas, portabilidade e capacidade. O
que sobrou é o custo da v1 (síncrona por nível), e ele tem causas diferentes
nas duas classes de GPU:

- **APU (MI300A)**: os kernels andam a 175 GB/s; o custo tinha duas
  partes, medidas na matriz repetida com `HSA_ENABLE_SDMA=0` (E25): a cópia
  D2D por nível pelo engine SDMA (~0.6 s/shot no med, some com o knob; o
  time-reversal, que não copia nível, não muda) e a sincronização por nível
  (fica: lz4 ainda custa 1.16 s/shot sobre um baseline de 0.41). O zfp não
  responde ao knob: 4.3 ms por operação, tudo dentro do wrapper.
- **GPU discreta (RX 7900 XT, e por extensão MI210 via PCIe)**: o custo é o
  codec no regime denso (lz4 descomprime a 4 GB/s na razão 1.33) mais o
  PCIe; tudo serializado. O step da RTM é 8x menor que o trabalho do store
  por nível, então overlap esconde pouco. O piso do lz4 é ~8x o baseline:
  habilitador de capacidade, não de velocidade.

Itens, em ordem de retorno por esforço, cada um com o número que o motiva:

1. `HSA_ENABLE_SDMA=0` no ambiente de execução (gates e docs). **Medido na
   matriz inteira da MI300A** (`gate4b-nosdma.sh`): baseline residente
   2.2-2.4x, lz4 1.5-2.1x, zfp e time-reversal inalterados, fidelidade
   idêntica. No lunaris 3.2x no quick lz4. Knob de runtime, não mecanismo
   fechado; o P6 do probe descarta a cópia isolada como causa na dGPU.
2. Caminho zfp persistente: hoje cada nível abre stream, cabeçalho e índice
   no wrapper e o backend HIP do zfp aloca, copia e sincroniza por chamada
   (4.3 ms por operação na MI300A, 4.5x o lz4, insensível ao SDMA). Buffers
   de device e de índice alocados uma vez no store, chamada assíncrona na
   stream do store. É o item de maior retorno na APU. Na dGPU o zfp segue
   sendo o codec natural (3.9x menos bytes, descompressão independente do
   conteúdo); o c5_med_zfp diz quanto custa hoje.
3. Compactação do slot antes do D2H: hoje move `slot_bytes` (pior caso),
   1.33x a mais no lz4 e ~4x no zfp batched. Kernel de pack por prefix-sum
   dos tamanhos, D2H só do total comprimido.
4. Take-out por kernel OMP `is_device_ptr` em vez de `hipMemcpyAsync` D2D a
   partir do ponteiro `omp_target_alloc`: 0.62 -> 0.10 ms por 32 MB.
5. Prefetch assíncrono do nível ti-1 durante o step do backward, zfp
   assíncrono (hoje síncrono nas duas direções). Vale mais em grade de
   produção (steps de dezenas de ms) do que nos casos quick/med.

Armadilha registrada: D2H direto de ponteiro `omp_target_alloc` para host
pinado anda a 20 MB/s na dGPU (1553 ms por 32 MB). O store não usa esse
caminho; nunca passar a usar.

## Restrições de projeto que a GPU discreta impôs (E25, mamute@4e7f7b07)

- **Pool pinado sempre em pedaços de ≤ 1 GiB** (`GpuCkptPinnedPool`, usado
  pelo batched e pelo zfp). Numa RX 7900 XT com ROCm 7.0.1 uma alocação
  `hipHostMalloc` de 4 GiB ou mais perde cópias em silêncio; pedaços de 1 GiB
  copiam íntegros. A APU não mostra o problema, então validar só na MI300A
  não prova nada sobre isso.
- **O restore nunca devolve nível que o codec não reconstruiu**: status e
  tamanho por chunk lidos a cada nível, exceção no primeiro falho. O custo
  (uns KB de D2H por nível) é nada perto do que evita: uma imagem "quase
  certa" montada com o nível anterior deixado no scratch.
- **`MAMUTE_CKPT_VERIFY=<stride>`** fica como diagnóstico permanente: copia
  host do nível no take-out, comparação byte a byte no restore. É o primeiro
  teste a rodar em qualquer plataforma nova, antes de qualquer número.
- Toda comparação entre nós exige inputs byte-idênticos (o `gate4` usa o
  `inputs` pré-existente no quick e o `gate5` gera outro; só o med é
  comparável entre lunaris e MI300A). Com inputs iguais, a cadeia inteira é
  determinística entre gfx1100, gfx942 e GH200/CUDA: imagens bit-idênticas
  com residente, lz4 e zfp.

## Passo 5 (implementado e medido em 14/09, mamute 80617d2a; E27): guardar só os níveis que a imagem lê

**O problema é memória, não tempo nem disco.** Nenhum store GPU escreve em disco: o
residente fica no device, o batched e o zfp ficam em host pinado, e na MI300A device e host
são os mesmos 128 GB. Um nível custa `(nx + 2b)³ × 8 B` com b = 50 células de borda damping
(89³ → 54 MB; 200³ → 216 MB). O forward guarda `ns = T/dt` níveis, então 200³ com T = 2.4 s e
dt = 0.8 ms (3000 níveis) pede 650 GB residentes. Uma alocação de mais de 24 h não muda isso.

**A folga já existe no código.** O backward só lê `ckpt_store->level(i, ti)` quando
`ic_this_step` (`AdjointRTMGPU.cpp:210-214`), isto é, a cada `step_ic` passos
(`[imaging] step`; `"auto"` = floor(1/(12·fpeak·dt)) = 8 no caso do E26). Mas o forward
guarda todos os níveis (`:157-159`). Com step 8, sete de cada oito níveis nunca são lidos:
guardá-los é desperdício puro, e é o que impede o caso legível de caber.

**Mudança, confinada a `AdjointRTMGPU.cpp`:**

1. `n_levels = (step_ic <= 1) ? ns_ : (ns_ - 1) / step_ic + 1`; `ckpt_store->init(n_levels, ...)`.
   Cuidado de ordem: `step_ic` é instalado DEPOIS da construção, por
   `withAccumulationStep()` (`AdjointRTM.cpp:147`), e hoje o store nasce em
   `initDeviceState()` dentro do construtor (`:34`), quando `step_ic` ainda é 1. O store passa a
   ser criado preguiçosamente no primeiro `forward()`, quando todas as opções já foram
   instaladas (mesmo padrão dos outros recursos opcionais).
2. Forward: `if (use_ckpt && ic_this_step) ckpt_store->store(i, ti / step_ic, d_next[i])`.
3. Backward: `ckpt_store->level(i, ti / step_ic)` (já está sob `ic_this_step`).

O store não muda: ele indexa slots, e `MAMUTE_CKPT_VERIFY` verifica slots. Nenhuma chave nova
de configuração: o stride É o `[imaging] step`, o mesmo que governa o que a imagem soma. Com
step = 1 nada muda, e todos os números do E24, E25 e E26 continuam válidos.

**Gates (um commit, com predição):**

- G1, regime inalterado: quick com step = 1, imagens byte-idênticas às de 4e7f7b07 em none,
  lz4 e zfp 1e-6.
- G2, regime novo: med com step = 8. (a) GPU checkpoint `none` contra CPU com o mesmo step,
  MSE 0.0 em double (o mesmo oráculo do gate 1); (b) lz4 bit-exato contra none;
  (c) `MAMUTE_CKPT_VERIFY=1` ligado na rodada inteira; (d) o log do store imprime `n_levels`
  e a memória cai 8x.
- G3, capacidade: o caso grande abaixo aloca e roda na MI300A em none, lz4 e zfp.

**Caso grande que o passo 5 destrava (para a imagem legível):** interior 200³ (300³ com
halo, 216 MB por nível), dx 12.5 m (2.5 km de lado, ~14 comprimentos de onda a 12 Hz, contra
8 no 89³), Ricker 12 Hz, T 2.4 s (ida e volta até 2.5 km a ~2.2 km/s = 2.3 s), dt 0.8 ms,
step auto = 8 → 375 níveis guardados × 216 MB = **81 GB residentes**, exatamente o envelope
que o E26 já provou na APU. 36 tiros (6×6) como no E26; 64 (8×8) se sobrar tempo. Estimativa
por shot a partir do E26 (×4.0 em células, ×2 em passos propagados, ×0.25 em níveis
guardados): residente ~8 s, lz4 ~11 s, zfp 1e-6 ~21 s; a matriz inteira (none, lz4, zfp 1e-4,
1e-6, 1e-9, TR) com 36 tiros fica abaixo de 1 h. Não precisa de alocação longa.

**Nota para a tese, não para o PDP**: na APU o store comprimido hoje NÃO reduz a pegada. O pool
de host tem `n_levels × slot_bytes` com `slot_bytes = n_chunks × max_out` (pior caso do codec,
`GpuCkptStoreBatched.h:195,220`; zfp idem em `GpuCkptStoreZfp.cpp:72`), ou seja, é do tamanho
do residente ou maior. O ganho de capacidade medido (E25) é o da GPU discreta: mover os níveis
do device (20 GB) para o host (135 GB de GTT). Para a pegada escalar com a razão de compressão
é preciso um pool compacto (arena append-only pelos tamanhos reais, com reserva de
transbordo), extensão do item 3 da rodada 2. Fica registrado; não entra no artigo.

## Passo 6 (implementado em 14/09, mamute 7458158b; gates fechados em 15/09, E29): store em disco

**Por quê.** O caminho CPU do mamute já escreve checkpoints em disco (`ManageWavefieldMD`:
os primeiros níveis em RAM pelo orçamento `memory`, o resto anexado cru em
`wf_history_<pid>.bin` por tiro, seek no backward), mas o caminho GPU descarta esse
gerenciador e nenhum store GPU toca o disco. Sem disco, o teto é a memória do nó (device na
residente, host pinado no batched/zfp; na APU as duas são os mesmos 128 GB). O store em disco
fecha a hierarquia device, host, disco, e a compressão paga diferente em cada nível: na dGPU
compra capacidade (E25), no disco compra tempo, porque reduz bytes no elo mais lento (o
Fletcher mediu 56 -> 28 s). E o mamute faz o ciclo inteiro, escreve no forward, lê no
backward, forma a imagem; o Fletcher para na escrita. Checkpoint comprimido em disco para
adjunto existe na literatura (Boehm et al. 2016, Geophysics; Kukreja et al. 2019, Devito):
o nosso é a compressão na GPU AMD, o custo medido nos três níveis e a imagem como métrica.
Vender como a medição que faltava, não como ideia nova.

**Desenho.** `GpuCkptStoreDisk<Ops>` (e a variante zfp), reaproveitando a pipeline do batched:

1. Forward: comprime no device (kernel batched), **compacta** os chunks pelo prefix-sum dos
   tamanhos (item 3 da rodada 2, obrigatório aqui: gravar `slot_bytes` de pior caso anularia a
   redução de E/S), D2H só dos bytes reais para um anel de N slots pinados (N = 2 a 4, em
   pedaços <= 1 GiB), e uma thread escritora faz `pwrite` do slot num arquivo por tiro
   (`ckpt_<ishot>.bin`), com índice em memória (offset, bytes, tamanhos por chunk, status).
   O nível ti+1 comprime enquanto o ti escreve; o forward só bloqueia se o anel encher.
2. Backward: leitor faz prefetch do slot ti-1 (`pread` no anel) enquanto o ti é consumido;
   H2D do slot; descompressão no device; a mesma checagem de status por chunk do batched.
   `codec = none` pelo mesmo caminho é a referência crua, bit-exata por construção (o baseline
   raw do Fletcher).
3. Config: `gpu_ckpt_place = device|host|disk` (hoje device = residente, host = batched/zfp),
   `gpu_ckpt_dir` (default: diretório do projeto), `gpu_ckpt_ring` (default 4). Sync de fs entre
   repetições e `MAMUTE_CKPT_VERIFY` valem como nos outros stores.
4. O stride do passo 5 vale para os três lugares: com step 8 a E/S já cai 8x antes do codec.

**Gates.** (G1) med em disco com `none`, imagem byte-idêntica à residente; (G2) lz4 e
snappy bit-exatos, zfp com os mesmos erros do store em host; (G3) o caso que não cabe em
host (lunaris: > 135 GB de GTT) roda em disco. **Medidas**: bytes escritos e lidos por tiro,
s/shot (mediana e IQR sobre os tiros), tempo de escrita e leitura separados do tempo de
codec, no lunaris (NVMe local `/ssd`) e na MI300A (Lustre `/petrobr`, comportamento diferente;
medir os dois e dizer qual fs é). Estimativa: 3 a 5 dias com gates e medição. Entra no PDP só
se estiver medido até 10/10; senão é capítulo da tese.

**Como ficou (7458158b).** Não é uma classe nova: é um *placement* do store batched
(`gpu_ckpt_place = host|disk`, `gpu_ckpt_dir`, `gpu_ckpt_ring`), mais o codec `raw`
(`gpu_ckpt_compress = raw`): o mesmo staging e o mesmo pool ou anel, com os bytes do nível como
estão. Assim a referência crua existe nos dois lugares (spill para host; raw em disco) e cada
codec é lido contra ela. No forward em disco: codec na stream, `hipStreamSynchronize` (os
tamanhos só existem depois do codec), prefixo dos tamanhos no host, kernel OMP-offload de
compactação (`is_device_ptr`, um team por chunk) para `d_compact`, D2H só dos bytes
compactados para um slot livre do anel pinado, e uma thread escritora faz `pwrite` do nível no
seu *extent* do arquivo (um arquivo por GPU e processo, reescrito a cada tiro). No backward:
`pread` para o slot 0 do anel, H2D, ponteiros por chunk a partir do prefixo, descompressão
direto do layout compacto. Antes da primeira leitura: `fdatasync` e `POSIX_FADV_DONTNEED`,
para as leituras medirem o dispositivo e não o page cache. O log por tiro traz bytes e
segundos escritos e lidos. Zfp em disco ainda não (rejeitado na configuração). Gates em
`gate8-disco.sh` (med: raw host, raw disco, lz4 e snappy em disco, todos contra o residente).

**Gate (E29, med, MI300A no container)**: raw em host, raw em disco, lz4 e snappy em disco, todos
byte-idênticos ao residente; VERIFY limpo. No Lustre a 1.5 GB/s o disco domina (raw 45 s de E/S
por tiro, lz4/snappy 36 s, proporcional aos bytes, razão 1.26). Próximo: **passo 6b, zfp em
disco** (razão 3.7x → ~12 s), e medição em NVMe local.

## Passo 6b (implementado e medido em 15/09, mamute a54c25b1; E30): anel compartilhado e zfp em disco

`GpuCkptDiskRing` (anel pinado, thread escritora, extents, leitura, contabilidade) é usado pelo
batched e pelo zfp; `gpu_ckpt_place = disk` vale para todo codec. No NVMe: zfp 1e-6 em disco
byte-idêntico ao zfp em host, 13.4 s/shot contra 34 s do raw em disco (E/S 6.5 s contra 23 s),
lossless não paga o codec com razão 1.26. Próximo na fila do custo: zfp persistente e
assíncrono (item 2 da rodada 2), que também encurta o caminho em disco.
