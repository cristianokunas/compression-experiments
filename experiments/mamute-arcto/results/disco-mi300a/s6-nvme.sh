#!/bin/bash
# gate8 repetido com o arquivo de checkpoint no NVMe local do no (raiz ext4, Micron 7450), prefixo s8n
export ROCM_PATH=/opt/rocm
A=$HOME/sdrbench-out-mi300a/work/arcto
cd ~/mamute-work; mkdir -p /tmp/cristiano.kunas
echo "S6N inicio $(date +%H:%M) $(hostname) fs=$(df -T /tmp | tail -1 | awk "{print \$1, \$2}")"
MAM=$PWD/build_s6c/src/interfaces/mamute ARCTO_LIBD=$A/build_5c60be3/lib DIR=/tmp/cristiano.kunas/ckpt-disk PREFIX=s8n bash gate8-disco.sh
rm -rf /tmp/cristiano.kunas/ckpt-disk
echo "S6N CHAIN DONE $(date +%H:%M)"
