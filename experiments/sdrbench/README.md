# SDRBench sobre o ARCTO: campos reais, baseline vs arvore otimizada

Avalia os codecs do ARCTO sobre datasets cientificos reais do SDRBench
(https://sdrbench.github.io), nos mesmos protocolos das campanhas de kernel,
para responder: os ganhos medidos nos sinteticos e no TTI se sustentam em
campos reais da classe stencil?

## Campos (rodada 1, fontes abertas)

O espelho HTTPS do SDRBench no Globus passou a exigir login (verificado
2026-08-31 nos dois hosts), entao a rodada 1 usa as fontes primarias abertas
dos mesmos dados:

| campo | dominio | dims | fonte |
|---|---|---|---|
| hurricane_{P,U,QVAPOR} | clima (ISABEL t=48) | 500x500x100 f32 | UCAR/VETS (original big-endian, convertido para LE no fetch) |
| nyx_baryon_density | cosmologia (EXASKY) | 512^3 f32 | Zenodo 7164063, bytes identicos ao campo do SDRBench |
| tti_wavefield (opcional) | sismica, nosso stencil | f32, dims livres | local (`--tti`); lossless apenas, rodada 1 so no lunaris |

Sentinela 1e35 do ISABEL (terra) e excluida do calculo de faixa usado nas
tolerancias do ZFP. Miranda (f64) fica pendente de uma sessao autenticada no
Globus e entra na rodada 2.

## Fluxo

```bash
./fetch-sdrbench.sh /caminho/dados          # baixa, extrai, manifesto c/ sha256+range
./sdrbench-run.sh --sif toolchain.sif --source arcto.bundle \
    --data /caminho/dados --out resultados/  # 2 refs x 9 campos x 4 codecs
```

Refs medidos por padrao: `baseline/post-hipify-2026-08` (main + so a
instrumentacao de benchmark) e `bench/sdrbench-2026-08` (tag no tip do
`opt/aggregate`). Tudo roda dentro da imagem toolchain ROCm 7.0.1
(`--rocm`), com snapshot de no e provenance (commit, describe, sha do
manifesto) gravados junto dos resultados.

ZFP: fixed_rate 16 e fixed_accuracy com tolerancia relativa ao range do
campo (1e-2 e 1e-4), o vocabulario da literatura (SZ/ZFP/MGARD).

## Reprodutibilidade

- a tag `bench/sdrbench-2026-08` fixa o codigo medido; o manifesto fixa os
  bytes de entrada (sha256 por campo);
- resultados por repeticao em `perrep.csv`, sumario em `summary.txt`;
- primeira campanha: lunaris (RX 7900 XT, gfx1100) e larochette-7 (MI210,
  gfx90a), 2026-08.
