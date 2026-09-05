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

- **APU (MI300A)**: os kernels andam a 175 GB/s; o custo é a sincronização
  por nível e os round-trips. Prefetch assíncrono resolve a maior parte.
- **GPU discreta (RX 7900 XT, e por extensão MI210 via PCIe)**: o custo é o
  codec no regime denso (lz4 descomprime a 4 GB/s na razão 1.33) mais o
  PCIe; tudo serializado. O step da RTM é 8x menor que o trabalho do store
  por nível, então overlap esconde pouco. O piso do lz4 é ~8x o baseline:
  habilitador de capacidade, não de velocidade.

Itens, em ordem de retorno por esforço, cada um com o número que o motiva:

1. `HSA_ENABLE_SDMA=0` no ambiente de execução (gates e docs): 3.2x no
   lunaris, 1.55x na MI300A, imagem bit-exata. Knob de runtime, não
   mecanismo fechado; o P6 do probe descarta a cópia isolada como causa.
2. zfp como codec de referência para a dGPU: move 3.9x menos bytes e a
   descompressão não depende do conteúdo. O c5_med_zfp diz quanto.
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
