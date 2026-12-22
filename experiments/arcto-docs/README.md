# Notes and scripts moved out of the `arcto` repository

Moved here on 2026-12-22 from the `main` of `github.com/cristianokunas/arcto` (tree of commit
70ff600). The `arcto` repository keeps only the code and how to build and run it; the material
below is about measurements, hypotheses and reviews, which belongs with the campaign records.

| Directory | What it is |
|---|---|
| `docs/AMD_OPTIMIZATION_MAP.md` | the August 2026 optimization map: hypotheses per codec and layer, with status chips; `docs/tools/` renders it to HTML |
| `docs/OPTIMIZATION_GAINS_2026-08.md`, `docs/OPTIMIZATION_RESULTS_2026-08.md` | gains summary and results by category of the August 2026 campaign |
| `docs/INTEGRATION_AND_CLEANUP_2026-08.md` | the integration, cleanup and portability pass of August 2026 |
| `docs/NVIDIA_COMPARISON_2026-08.md` | preliminary ARCTO vs nvCOMP 2.2 and 5.2 on a GH200 (August 2026); not used in the PDP 2027 paper |
| `docs/HIP_FIRST_PORTABILITY.md` | the HIP-first, NVIDIA-portable rules followed during the campaign |
| `docs/experiments/` | experiment logs of the `opt/*` branches (Cascaded, LZ4 decompression on wave64, Snappy compression and decompression, zfp host path) |
| `docs/reviews/` | static kernel-level reviews of the codecs and of the build and shared infrastructure, written before the optimizations |
| `tools/snappy/` | derivation of the `get_len3_mask_64` lookup table of the Snappy decoder (`src/snappy/decompression_decode_warp_scans.hiph` in arcto), from the initial commit of January 2026 |

The history of these files up to 70ff600 is in the `arcto` repository and in the mirror backup
`arcto-mirror-2026-12-22.zip`.
