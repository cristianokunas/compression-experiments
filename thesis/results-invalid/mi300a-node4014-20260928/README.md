# MI300A, no sdumont2nd4014, job 655474 (28/09/2026): no ~3x mais lento, resultados fora do protocolo

K5 (linhagem, 30 rep.) e K2 (zfp, refeito com --force) rodaram neste no e vieram uniformemente
~3x abaixo dos mesmos itens medidos em 21/09 no sdumont2nd4010 (K5 S0 4.44 contra 13.44 GB/s no
gate I10b; K2 rc1 zfp 1e-6 TTI 8.0 contra 12.4 GB/s; port zfp 3.7). `rocm-smi --showmaxpower`
neste no responde "Max Graphics Package Power (W): 0.0" (no 4010 nao foi registrado). Perf level
auto, sclk valid range 500 a 2100 MHz, sem outros processos KFD. Ate a causa ser entendida, estes
dados nao entram em figura nem tabela; a matriz da MI300A (K5, K2 port, K7) deve ser refeita num job
noutro no (`-w sdumont2nd4010` ou `--exclude=sdumont2nd4014`). O K2 de 21/09 (no 4010) foi
restaurado em `thesis/results/mi300a/K2` (o perrep.csv de hoje tinha 60 linhas por config do rc1:
30 antigas + 30 de hoje, porque o benchmark faz append; o driver agora rotaciona o arquivo no --force).
O K7 (contadores) deste no e util para as frações (L1->L2), nao para ciclos absolutos.
