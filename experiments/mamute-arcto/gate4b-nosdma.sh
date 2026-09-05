#!/bin/bash
# Rodada 2, item 1 (MI300A): a mesma matriz do gate4, com HSA_ENABLE_SDMA=0
# (copias por kernel blit em vez do engine SDMA). Deriva do gate4-matriz.sh
# em tempo de execucao para nao duplicar o script: prefixo de saida m4s_ e a
# variavel exportada logo apos a escolha do device. Reusa os inputs_* gerados.
set -e
cd ~/mamute-work
sed -e 's/\bm4_/m4s_/g' \
    -e 's/^export HIP_VISIBLE_DEVICES=0 ROCR_VISIBLE_DEVICES=0$/&\nexport HSA_ENABLE_SDMA=0/' \
    gate4-matriz.sh > gate4b-nosdma.gen.sh
grep -q '^export HSA_ENABLE_SDMA=0$' gate4b-nosdma.gen.sh || { echo "sed nao inseriu HSA_ENABLE_SDMA"; exit 1; }
grep -q 'm4s_${CASE}_none' gate4b-nosdma.gen.sh || { echo "sed nao renomeou o prefixo"; exit 1; }
grep -q '\bm4_' gate4b-nosdma.gen.sh && { echo "sobrou prefixo m4_ (colidiria com a rodada 1)"; exit 1; }
bash gate4b-nosdma.gen.sh
echo "GATE4B DONE"
