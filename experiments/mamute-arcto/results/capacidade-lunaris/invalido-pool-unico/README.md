# Corridas invalidas: store com pool pinado em alocacao unica (antes de mamute@4e7f7b07)

Mantidas como evidencia do bug do E25, nao como resultado. Nesta GPU (RX 7900 XT,
ROCm 7.0.1 no container) copias contra uma alocacao `hipHostMalloc` de 4 GiB ou mais
perdem dados em silencio; o restore v1 nao conferia os status por chunk e devolvia o
nivel anterior deixado no scratch.

- `c5_med_lz4/`: gate5 original, pool de 31.67 GB numa alocacao; 168.7 s/shot; a imagem
  tem 24 NaN e maximo 20x o da MI300A. Nao usar o tempo nem a imagem.
- `c5_diag_quick_lz4/`: caso quick sob rocprofv3 (SDMA=0), pool de 8.96 GB numa alocacao;
  a imagem difere do `none` em todas as celulas (max 2.8e-3 do range). As estatisticas de
  kernel em `../diag/` continuam validas como perfil do caminho v1 (os kernels rodaram; o
  que falhou foi o conteudo copiado), mas o tempo por shot inclui chunks falhando.
