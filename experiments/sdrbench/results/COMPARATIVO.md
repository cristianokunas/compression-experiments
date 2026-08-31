# SDRBench: baseline pos-hipify vs arvore otimizada

Mediana de 30 repeticoes, chunks de 64 KiB, container ROCm 7.0.1.
Refs: baseline `a2902c6` (baseline/post-hipify-2026-08) vs otimizado `5c60be3` (bench/sdrbench-2026-08).

## RX 7900 XT (gfx1100, wave32)

| campo | codec | ratio | comp base | comp otim | ganho | decomp base | decomp otim | ganho |
|---|---|---|---:|---:|---:|---:|---:|---:|
| nyx_baryon_density | lz4 | 1.00 | 7.56 | 35.12 | **x4.65** | 192.18 | 229.88 | x1.20 |
| nyx_baryon_density | snappy | 0.99 | 26.95 | 26.96 | **x1.00** | 88.57 | 123.18 | x1.39 |
| nyx_baryon_density | cascaded | 1.00 | 57.94 | 134.89 | **x2.33** | 288.56 | 280.17 | x0.97 |
| tti_wavefield | lz4 | 1.04 | 7.31 | 36.64 | **x5.01** | 133.76 | 194.69 | x1.46 |
| tti_wavefield | snappy | 1.03 | 26.31 | 26.35 | **x1.00** | 75.89 | 98.95 | x1.30 |
| tti_wavefield | cascaded | 1.03 | 60.63 | 133.98 | **x2.21** | 173.96 | 253.59 | x1.46 |

ZFP (lossy; mesmo kernel nos dois refs, o delta e o caminho de host):

| campo | config | ratio | PSNR (dB) | comp base | comp otim | decomp base | decomp otim |
|---|---|---:|---:|---:|---:|---:|---:|
| nyx_baryon_density | zfp-acc1e-2 | 5.58 | 72.50 | 29.78 | 29.81 | 46.29 | 46.14 |
| tti_frame64 | zfp-acc1e-2 | 16.94 | 76.04 | 1.19 | 1.61 | 2.31 | 2.23 |
| nyx_baryon_density | zfp-acc1e-4 | 2.73 | 108.59 | 20.17 | 20.29 | 27.80 | 27.80 |
| tti_frame64 | zfp-acc1e-4 | 5.43 | 112.76 | 1.14 | 1.55 | 2.13 | 2.10 |
| nyx_baryon_density | zfp-rate16 | 2.00 | 136.19 | 22.06 | 22.36 | 21.49 | 21.49 |
| tti_frame64 | zfp-rate16 | 2.00 | 145.86 | 1.40 | 2.08 | 2.04 | 1.97 |

## MI210 (gfx90a, wave64)

| campo | codec | ratio | comp base | comp otim | ganho | decomp base | decomp otim | ganho |
|---|---|---|---:|---:|---:|---:|---:|---:|
| nyx_baryon_density | lz4 | 1.00 | 2.32 | 79.87 | **x34.41** | 124.32 | 218.49 | x1.76 |
| nyx_baryon_density | snappy | 0.99 | 26.45 | 26.35 | **x1.00** | 119.21 | 138.60 | x1.16 |
| nyx_baryon_density | cascaded | 1.00 | 33.42 | 116.04 | **x3.47** | 238.47 | 325.08 | x1.36 |
| tti_wavefield | lz4 | 1.04 | 2.38 | 64.96 | **x27.32** | 101.73 | 167.30 | x1.64 |
| tti_wavefield | snappy | 1.03 | 25.37 | 25.30 | **x1.00** | 99.59 | 114.32 | x1.15 |
| tti_wavefield | cascaded | 1.03 | 35.18 | 110.12 | **x3.13** | 225.31 | 334.81 | x1.49 |

ZFP (lossy; mesmo kernel nos dois refs, o delta e o caminho de host):

| campo | config | ratio | PSNR (dB) | comp base | comp otim | decomp base | decomp otim |
|---|---|---:|---:|---:|---:|---:|---:|
| nyx_baryon_density | zfp-acc1e-2 | 5.58 | 72.50 | 31.47 | 31.31 | 55.42 | 54.40 |
| tti_frame64 | zfp-acc1e-2 | 16.94 | 76.04 | 2.91 | 3.30 | 4.82 | 4.84 |
| nyx_baryon_density | zfp-acc1e-4 | 2.73 | 108.59 | 23.55 | 22.98 | 34.33 | 34.36 |
| tti_frame64 | zfp-acc1e-4 | 5.43 | 112.76 | 2.50 | 2.78 | 3.81 | 3.73 |
| nyx_baryon_density | zfp-rate16 | 2.00 | 136.19 | 30.15 | 29.06 | 27.54 | 27.46 |
| tti_frame64 | zfp-rate16 | 2.00 | 145.86 | 2.95 | 3.42 | 3.31 | 3.32 |

