# Pendências (registradas em 2026-09-09, sem acesso aos nós)

Atualização 2026-09-14: a matriz completa do que temos e do que falta por arquitetura, com o
que alocar em cada nó, está em `paper-arcto-optim/pdp2027/COMPLETUDE.md`.

Ordem: o que destrava o artigo PDP2027 primeiro, depois o que fecha a tese.

## A. Artigo PDP2027 (prazo: resumo 19/10/2026, artigo 26/10/2026, 8 páginas IEEE, duplo-cego)

1. Reescrever o draft (`papers/2026_paper_draft`): a introdução e as contribuições ainda contam a
   história antiga (staging pinado + fórmula de chunk c*, "13x end-to-end"); o c* foi refutado e
   removido (E08/E09: o gargalo era a tabela de hash, não o chunk). A narrativa nova está em
   `paper-arcto-optim/pdp2027/PLANO-PDP2027.md` (categorias, figuras, o que fica e o que vai
   para revista). Seções 05 (metodologia/otimizações) e 06 (avaliação) não existem ainda.
2. Anonimização duplo-cego: nunca nomear cluster ou sítio (lunaris, SDumont, Grid'5000); hardware
   descrito genericamente. Conferir o texto de background/related já escrito.
3. Pin do artefato: tag `paper/pdp-2027` no `arcto` (commit da linhagem curada + tip usado no
   mamute, hoje `bench/sdrbench-2026-08` = 5c60be3) e `ARTIFACT.md` em `paper-arcto-optim`
   apontando tool@commit e results@commit. Snapshot anonimizado para submissão; repo privado até
   o aceite; DOI por tag/Zenodo depois.
4. Refazer o perfil rocprofv3 do store no lunaris com o store corrigido (o perfil em
   `mamute-arcto/results/capacidade-lunaris/diag/` é do pool quebrado): dá a figura de
   decomposição do custo na dGPU com números válidos.
5. Coluna MI300A do SDRBench (não medida) e coluna MI300X (vianden-1) da linhagem curada
   (job `arcto-vianden` 311447 ficou na fila; conferir se rodou). Sem elas, a matriz SDRBench
   fica em 3 GPUs (gfx1100, gfx90a, gfx906) e a linhagem em 4 (com gfx942).

## B. Mamute (branch `feat/arcto-gpu-ckpt`, tip 4e7f7b07, sem push)

6. Push do branch (só com autorização explícita).
7. `clang-format-18` nos quatro arquivos do store (não havia clang-format em lugar nenhum
   acessível; estão no estilo à mão).
8. CPU contra GPU `none` no lunaris difere 18% do range na imagem final (`c5_ref_quick_cpu`
   vs `c5_quick_none`). O gate 1 comparou GPU `dev` contra GPU do branch, nunca CPU contra
   GPU. Conferir no arquivo certo (`partials/rtm_image_before_posprocess_0.bin`, build
   CI_TEST) e com as mesmas opções de wave_manager/borda antes de qualquer afirmação.
9. Teste de produto interno do adjunto (dot-product, `scripts/test/dot_product.py`) com
   compressão ligada: a banca disse que é mais forte que MSE da imagem. Ainda não rodado.
10. Rodada 2 do custo (plano em `mamute-arcto/DESIGN.md`): (1) `HSA_ENABLE_SDMA=0` nos gates
    e docs; (2) caminho zfp persistente (buffers alocados uma vez, chamada assíncrona), o item
    de maior retorno na APU (zfp custa 4.5x o lz4 lá, insensível ao SDMA); (3) compactação do
    slot antes do D2H; (4) take-out por kernel OMP; (5) prefetch assíncrono do nível ti-1.
11. Adoção do store em FWI e BM (`AdjointFWIGPU`, `AdjointBMGPU`) depois do RTM.
12. Matriz `test:smoke-rtm` do CI com compressão ligada (os oráculos `mse.py`,
    `pearson_correlation.py` já existem).
13. Suporte a mais de 1 GPU no store (hoje o RTM GPU é single-GPU; o store já é por device).
14. **Stride (passo 5) e store em disco (passo 6): feitos e medidos** (mamute 80617d2a e
    7458158b; E27, E28, E29). Caso de imagem 200³ rodado nas duas variantes (m8, m9); para o
    artigo, o m8 com ganho de exibição por profundidade. Próximo código: **passo 6b, zfp em
    disco** (o placement em disco só compensa com razão alta), e medir o disco num NVMe local.
    Nota: o nó sdumont2nd4008 só tem ROCm 6.3.3 nativo; mamute compila e roda no container
    7.0.1 (`s6-chain-c.sh`), que passa a ser o caminho padrão.

## C. ARCTO

14. Decidir onde o branch `opt/curated` se funde (main?) e o renumeramento v1..vN da tese pela
    re-medição da linhagem curada (E17), não por edição de histórico.
15. Descompressão LZ4 no regime denso da dGPU: 4 GB/s (razão 1.33) contra 31 GB/s no campo
    sintético (perfil E25). Alvo de otimização novo, do lado do decoder.
16. Snappy não ganhou nada (x1.00 em todas as células do SDRBench): as otimizações são do LZ4
    e do cascaded. Ou se otimiza, ou se explica no texto.
17. Wrapper ZFP (`src/lowlevel/ZFPBatch.cpp`): abre stream, cabeçalho e índice por chamada e o
    backend HIP aloca/copia/sincroniza por chamada. Caminho persistente (item 10.2 acima).
18. Rodada nontemporal (`experiments/opt-nontemporal/PLANO.md`), estacionada.
19. `HostBatchAdaptive.cpp` codifica `W_kernel_sat` como waves x chunk ótimo (modelo c*, variável
    errada): rever antes de entrar na tese.

## D. Tese

20. Reescrever §sec:method-chunk (05) e §sec:prelim-chunk (06): a narrativa do chunk 64 KiB
    ("até 1.6x ao sair do default") virou tabela-vs-L1 (E08/E09).
21. Slides no template específico (pedido em 2026-09-05, ainda sem o template).

## E. Nós e ambiente

22. SDumont: as alocações de 05/09 expiraram; MI300A precisa de novo `salloc -p ict-mi300a
    --account avalgpu --exclusive -t ...`; GH200 (ict-gh200) idem. Binários e repos ficaram em
    `~/mamute-work` (build_br em 4e7f7b07) e `~/sweep_mi300a_568107`.
23. lunaris: `/ssd/cakunas/mamute-work` com `build/` em 4e7f7b07, `c6_*` (válidos) e `c5_*`
    (parte inválida, ver README em results). Duas GPUs; só `ROCR_VISIBLE_DEVICES`. Desde 14/09
    o ssh ao nó exige job ativo (`pam_slurm_adopt`): alocar pelo login `gppd`. Contadores:
    **fechado como limitação do nó** em 14/09 à noite, depois de o admin atualizar
    `amdgpu-dkms` para 6.16.13 e o firmware (30.30.3) e reiniciar: SQ coleta, GRBM/GL2C/TA
    seguem zero em host e container (detalhe em `pdp2027/COMPLETUDE.md` §6). Não pedir mais
    nada ao admin; cache por contadores só na MI300A e no G5K com kadeploy.
24. G5K: MI50 (neowise) e MI210 (larochette) exigem nova reserva; fluxo OAR não interativo
    validado (E17); imagem `arcto_toolchain_rocm701.sif` roda nos três sítios.
