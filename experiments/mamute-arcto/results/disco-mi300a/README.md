# Gate do passo 6 (store em disco), MI300A sdumont2nd4008, 2026-09-14/15

`gate8-disco.sh` rodado inteiro dentro do container 7.0.1 (`s6-chain-c.sh`: o nó 4008 só tem ROCm
6.3.3 nativo), mamute 7458158b em `build_s6c` (amdclang/amdclang++ do container, arcto 5c60be3
compilado no container em E19), med (89³, 601 níveis, 53.69 MB por nível, 32.3 GB por tiro,
20 tiros), `HSA_ENABLE_SDMA=0`, arquivo de checkpoint no home (Lustre `/petrobr`). Por caso só
`run.log` e `rtm.toml`; vereditos (`cmp`) em `s6c.log`. Números no EXPERIMENT-LOG, E29.

## Gate9 (passo 6b, E30) e gate8 no NVMe

`s8n_*`: o gate8 repetido com o arquivo no NVMe local (`s6-nvme.sh`). `s9_*`: gate9 (`gate9-zfp-disco.sh`,
`s6b-chain.sh`, mamute a54c25b1, `build_s6b`): raw e lz4 em disco (regressão do anel), zfp 1e-6 em host e
em disco (byte-idênticos entre si), zfp 1e-4 e 1e-9 em disco; arquivo no NVMe. Números no E30.
