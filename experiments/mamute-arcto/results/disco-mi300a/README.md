# Gate do passo 6 (store em disco), MI300A sdumont2nd4008, 2026-09-14/15

`gate8-disco.sh` rodado inteiro dentro do container 7.0.1 (`s6-chain-c.sh`: o nó 4008 só tem ROCm
6.3.3 nativo), mamute 7458158b em `build_s6c` (amdclang/amdclang++ do container, arcto 5c60be3
compilado no container em E19), med (89³, 601 níveis, 53.69 MB por nível, 32.3 GB por tiro,
20 tiros), `HSA_ENABLE_SDMA=0`, arquivo de checkpoint no home (Lustre `/petrobr`). Por caso só
`run.log` e `rtm.toml`; vereditos (`cmp`) em `s6c.log`. Números no EXPERIMENT-LOG, E29.
