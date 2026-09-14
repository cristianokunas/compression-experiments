# SDRBench: baseline pos-hipify vs arvore otimizada

Mediana de 30 repeticoes, chunks de 64 KiB, container ROCm 7.0.1.
Refs: baseline `a2902c6` (baseline/post-hipify-2026-08) vs otimizado `5c60be3` (bench/sdrbench-2026-08).

## RX 7900 XT (gfx1100, wave32)

| campo | codec | ratio base | ratio otim | comp base | comp otim | ganho | decomp base | decomp otim | ganho |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| miranda_density | lz4 | 1.61 | 1.41 | 4.58 | 8.55 | **x1.87** | 25.32 | 21.79 | x0.86 |
| miranda_density | snappy | 1.62 | 1.62 | 4.59 | 4.58 | **x1.00** | 23.75 | 26.20 | x1.10 |
| miranda_density | cascaded | 1.00 | 1.00 | 59.90 | 135.96 | **x2.27** | 204.10 | 221.15 | x1.08 |
| miranda_pressure | lz4 | 1.00 | 1.00 | 7.30 | 32.02 | **x4.39** | 193.56 | 246.35 | x1.27 |
| miranda_pressure | snappy | 0.99 | 0.99 | 26.49 | 26.50 | **x1.00** | 103.98 | 144.45 | x1.39 |
| miranda_pressure | cascaded | 1.00 | 1.00 | 59.19 | 132.44 | **x2.24** | 295.70 | 284.11 | x0.96 |
| miranda_velocityx | lz4 | 1.00 | 1.00 | 7.43 | 31.61 | **x4.26** | 208.17 | 248.30 | x1.19 |
| miranda_velocityx | snappy | 0.99 | 0.99 | 26.60 | 26.60 | **x1.00** | 104.51 | 145.45 | x1.39 |
| miranda_velocityx | cascaded | 1.00 | 1.00 | 59.17 | 132.68 | **x2.24** | 295.54 | 287.08 | x0.97 |
| nyx_baryon_density | lz4 | 1.00 | 1.00 | 7.56 | 35.12 | **x4.65** | 192.18 | 229.88 | x1.20 |
| nyx_baryon_density | snappy | 0.99 | 0.99 | 26.95 | 26.96 | **x1.00** | 88.57 | 123.18 | x1.39 |
| nyx_baryon_density | cascaded | 1.00 | 1.00 | 57.94 | 134.89 | **x2.33** | 288.56 | 280.17 | x0.97 |
| tti_wavefield | lz4 | 1.04 | 1.04 | 7.31 | 36.64 | **x5.01** | 133.76 | 194.69 | x1.46 |
| tti_wavefield | snappy | 1.03 | 1.03 | 26.31 | 26.35 | **x1.00** | 75.89 | 98.95 | x1.30 |
| tti_wavefield | cascaded | 1.03 | 1.03 | 60.63 | 133.98 | **x2.21** | 173.96 | 253.59 | x1.46 |

ZFP (lossy; mesmo kernel nos dois refs, o delta e o caminho de host):

| campo | config | ratio | PSNR (dB) | comp base | comp otim | decomp base | decomp otim |
|---|---|---:|---:|---:|---:|---:|---:|
| miranda_density | zfp-acc1e-2 | 15.62 | 78.60 | 34.12 | 35.44 | 55.59 | 54.13 |
| miranda_pressure | zfp-acc1e-2 | 21.43 | 79.49 | 35.82 | 37.76 | 58.26 | 57.31 |
| miranda_velocityx | zfp-acc1e-2 | 17.22 | 77.90 | 34.74 | 36.02 | 48.50 | 53.42 |
| nyx_baryon_density | zfp-acc1e-2 | 5.58 | 72.50 | 29.78 | 29.81 | 46.29 | 46.14 |
| tti_frame64 | zfp-acc1e-2 | 16.94 | 76.04 | 1.19 | 1.61 | 2.31 | 2.23 |
| miranda_density | zfp-acc1e-4 | 9.30 | 117.98 | 28.81 | 31.18 | 49.34 | 50.27 |
| miranda_pressure | zfp-acc1e-4 | 10.84 | 117.77 | 30.69 | 31.68 | 53.33 | 51.45 |
| miranda_velocityx | zfp-acc1e-4 | 8.20 | 116.26 | 28.47 | 29.14 | 46.43 | 47.27 |
| nyx_baryon_density | zfp-acc1e-4 | 2.73 | 108.59 | 20.17 | 20.29 | 27.80 | 27.80 |
| tti_frame64 | zfp-acc1e-4 | 5.43 | 112.76 | 1.14 | 1.55 | 2.13 | 2.10 |
| miranda_density | zfp-rate16 | 2.00 | 157.65 | 19.20 | 19.78 | 20.76 | 20.95 |
| miranda_pressure | zfp-rate16 | 2.00 | 160.06 | 18.64 | 19.24 | 20.00 | 19.83 |
| miranda_velocityx | zfp-rate16 | 2.00 | 165.91 | 18.68 | 19.17 | 20.17 | 20.25 |
| nyx_baryon_density | zfp-rate16 | 2.00 | 136.19 | 22.06 | 22.36 | 21.49 | 21.49 |
| tti_frame64 | zfp-rate16 | 2.00 | 145.86 | 1.40 | 2.08 | 2.04 | 1.97 |

## MI210 (gfx90a, wave64)

| campo | codec | ratio base | ratio otim | comp base | comp otim | ganho | decomp base | decomp otim | ganho |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| miranda_density | lz4 | 1.61 | 1.36 | 1.17 | 4.55 | **x3.88** | 12.28 | 10.00 | x0.81 |
| miranda_density | snappy | 1.62 | 1.62 | 2.76 | 2.76 | **x1.00** | 16.56 | 17.98 | x1.09 |
| miranda_density | cascaded | 1.00 | 1.00 | 32.89 | 114.68 | **x3.49** | 170.77 | 260.77 | x1.53 |
| miranda_pressure | lz4 | 1.00 | 1.00 | 2.23 | 67.40 | **x30.21** | 110.84 | 179.45 | x1.62 |
| miranda_pressure | snappy | 0.99 | 0.99 | 25.31 | 25.22 | **x1.00** | 111.98 | 128.88 | x1.15 |
| miranda_pressure | cascaded | 1.00 | 1.00 | 32.43 | 112.54 | **x3.47** | 199.84 | 268.58 | x1.34 |
| miranda_velocityx | lz4 | 1.00 | 1.00 | 2.27 | 70.77 | **x31.23** | 107.70 | 191.36 | x1.78 |
| miranda_velocityx | snappy | 0.99 | 0.99 | 25.47 | 25.34 | **x0.99** | 113.51 | 131.69 | x1.16 |
| miranda_velocityx | cascaded | 1.00 | 1.00 | 32.40 | 112.57 | **x3.47** | 200.63 | 265.44 | x1.32 |
| nyx_baryon_density | lz4 | 1.00 | 1.00 | 2.32 | 79.87 | **x34.41** | 124.32 | 218.49 | x1.76 |
| nyx_baryon_density | snappy | 0.99 | 0.99 | 26.45 | 26.35 | **x1.00** | 119.21 | 138.60 | x1.16 |
| nyx_baryon_density | cascaded | 1.00 | 1.00 | 33.42 | 116.04 | **x3.47** | 238.47 | 325.08 | x1.36 |
| tti_wavefield | lz4 | 1.04 | 1.04 | 2.38 | 64.96 | **x27.32** | 101.73 | 167.30 | x1.64 |
| tti_wavefield | snappy | 1.03 | 1.03 | 25.37 | 25.30 | **x1.00** | 99.59 | 114.32 | x1.15 |
| tti_wavefield | cascaded | 1.03 | 1.03 | 35.18 | 110.12 | **x3.13** | 225.31 | 334.81 | x1.49 |

ZFP (lossy; mesmo kernel nos dois refs, o delta e o caminho de host):

| campo | config | ratio | PSNR (dB) | comp base | comp otim | decomp base | decomp otim |
|---|---|---:|---:|---:|---:|---:|---:|
| miranda_density | zfp-acc1e-2 | 15.62 | 78.60 | 41.31 | 42.12 | 83.91 | 84.36 |
| miranda_pressure | zfp-acc1e-2 | 21.43 | 79.49 | 45.41 | 46.21 | 97.43 | 95.87 |
| miranda_velocityx | zfp-acc1e-2 | 17.22 | 77.90 | 42.36 | 42.83 | 88.00 | 87.69 |
| nyx_baryon_density | zfp-acc1e-2 | 5.58 | 72.50 | 31.47 | 31.31 | 55.42 | 54.40 |
| tti_frame64 | zfp-acc1e-2 | 16.94 | 76.04 | 2.91 | 3.30 | 4.82 | 4.84 |
| miranda_density | zfp-acc1e-4 | 9.30 | 117.98 | 36.10 | 36.35 | 66.52 | 65.60 |
| miranda_pressure | zfp-acc1e-4 | 10.84 | 117.77 | 36.49 | 38.61 | 72.19 | 73.48 |
| miranda_velocityx | zfp-acc1e-4 | 8.20 | 116.26 | 32.12 | 34.62 | 61.71 | 65.52 |
| nyx_baryon_density | zfp-acc1e-4 | 2.73 | 108.59 | 23.55 | 22.98 | 34.33 | 34.36 |
| tti_frame64 | zfp-acc1e-4 | 5.43 | 112.76 | 2.50 | 2.78 | 3.81 | 3.73 |
| miranda_density | zfp-rate16 | 2.00 | 157.65 | 29.36 | 30.56 | 28.84 | 29.08 |
| miranda_pressure | zfp-rate16 | 2.00 | 160.06 | 24.48 | 24.65 | 25.73 | 25.69 |
| miranda_velocityx | zfp-rate16 | 2.00 | 165.91 | 24.57 | 23.69 | 26.01 | 25.56 |
| nyx_baryon_density | zfp-rate16 | 2.00 | 136.19 | 30.15 | 29.06 | 27.54 | 27.46 |
| tti_frame64 | zfp-rate16 | 2.00 | 145.86 | 2.95 | 3.42 | 3.31 | 3.32 |

## MI50 (gfx906, wave64)

| campo | codec | ratio base | ratio otim | comp base | comp otim | ganho | decomp base | decomp otim | ganho |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| miranda_density | lz4 | 1.61 | 1.36 | 0.65 | 0.85 | **x1.31** | 6.20 | 3.39 | x0.55 |
| miranda_density | snappy | 1.62 | 1.62 | 1.71 | 1.71 | **x1.00** | 6.85 | 8.57 | x1.25 |
| miranda_density | cascaded | 1.00 | 1.00 | 18.42 | 45.29 | **x2.46** | 96.12 | 92.36 | x0.96 |
| miranda_pressure | lz4 | 1.00 | 1.00 | 2.20 | 26.48 | **x12.03** | 81.70 | 120.72 | x1.48 |
| miranda_pressure | snappy | 0.99 | 0.99 | 15.08 | 14.99 | **x0.99** | 44.41 | 57.10 | x1.29 |
| miranda_pressure | cascaded | 1.00 | 1.00 | 18.25 | 44.38 | **x2.43** | 150.48 | 163.05 | x1.08 |
| miranda_velocityx | lz4 | 1.00 | 1.00 | 2.32 | 28.97 | **x12.51** | 77.85 | 106.73 | x1.37 |
| miranda_velocityx | snappy | 0.99 | 0.99 | 15.11 | 15.02 | **x0.99** | 44.58 | 58.22 | x1.31 |
| miranda_velocityx | cascaded | 1.00 | 1.00 | 18.23 | 44.37 | **x2.43** | 145.18 | 160.04 | x1.10 |
| nyx_baryon_density | lz4 | 1.00 | 1.00 | 2.43 | 31.38 | **x12.91** | 89.65 | 117.47 | x1.31 |
| nyx_baryon_density | snappy | 0.99 | 0.99 | 15.85 | 15.73 | **x0.99** | 48.00 | 60.82 | x1.27 |
| nyx_baryon_density | cascaded | 1.00 | 1.00 | 19.02 | 46.86 | **x2.46** | 160.03 | 173.13 | x1.08 |
| tti_wavefield | lz4 | 1.04 | 1.04 | 2.43 | 26.34 | **x10.83** | 70.24 | 95.15 | x1.35 |
| tti_wavefield | snappy | 1.03 | 1.03 | 15.35 | 15.28 | **x1.00** | 40.62 | 53.39 | x1.31 |
| tti_wavefield | cascaded | 1.03 | 1.03 | 20.12 | 45.69 | **x2.27** | 112.76 | 123.83 | x1.10 |

ZFP (lossy; mesmo kernel nos dois refs, o delta e o caminho de host):

| campo | config | ratio | PSNR (dB) | comp base | comp otim | decomp base | decomp otim |
|---|---|---:|---:|---:|---:|---:|---:|
| miranda_density | zfp-acc1e-2 | 15.62 | 78.60 | 17.62 | 17.07 | 34.72 | 34.64 |
| miranda_pressure | zfp-acc1e-2 | 21.43 | 79.49 | 18.99 | 17.93 | 39.71 | 39.84 |
| miranda_velocityx | zfp-acc1e-2 | 17.22 | 77.90 | 18.72 | 17.45 | 36.60 | 36.39 |
| nyx_baryon_density | zfp-acc1e-2 | 5.58 | 72.50 | 12.08 | 12.19 | 17.27 | 17.29 |
| miranda_density | zfp-acc1e-4 | 9.30 | 117.98 | 15.06 | 14.63 | 27.44 | 27.25 |
| miranda_pressure | zfp-acc1e-4 | 10.84 | 117.77 | 15.79 | 15.06 | 30.57 | 30.58 |
| miranda_velocityx | zfp-acc1e-4 | 8.20 | 116.26 | 14.46 | 14.02 | 26.89 | 25.96 |
| nyx_baryon_density | zfp-acc1e-4 | 2.73 | 108.59 | 8.89 | 8.89 | 11.16 | 11.15 |
| miranda_density | zfp-rate16 | 2.00 | 157.65 | 10.44 | 10.64 | 10.05 | 10.09 |
| miranda_pressure | zfp-rate16 | 2.00 | 160.06 | 9.26 | 9.35 | 8.82 | 8.83 |
| miranda_velocityx | zfp-rate16 | 2.00 | 165.91 | 9.60 | 9.63 | 9.09 | 9.05 |
| nyx_baryon_density | zfp-rate16 | 2.00 | 136.19 | 9.97 | 10.02 | 8.39 | 8.43 |

## MI300A (gfx942, wave64)

| campo | codec | ratio base | ratio otim | comp base | comp otim | ganho | decomp base | decomp otim | ganho |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| miranda_density | lz4 | 1.61 | 1.36 | 3.37 | 16.31 | **x4.83** | 28.51 | 23.42 | x0.82 |
| miranda_density | snappy | 1.62 | 1.62 | 7.49 | 7.62 | **x1.02** | 41.78 | 45.31 | x1.08 |
| miranda_density | cascaded | 1.00 | 1.00 | 85.56 | 343.04 | **x4.01** | 456.54 | 709.68 | x1.55 |
| miranda_pressure | lz4 | 1.00 | 1.00 | 11.75 | 158.29 | **x13.47** | 393.87 | 781.08 | x1.98 |
| miranda_pressure | snappy | 0.99 | 0.99 | 70.16 | 70.46 | **x1.00** | 263.51 | 327.63 | x1.24 |
| miranda_pressure | cascaded | 1.00 | 1.00 | 84.42 | 339.36 | **x4.02** | 651.51 | 1025.60 | x1.57 |
| miranda_velocityx | lz4 | 1.00 | 1.00 | 11.80 | 158.26 | **x13.42** | 548.35 | 792.87 | x1.45 |
| miranda_velocityx | snappy | 0.99 | 0.99 | 70.54 | 70.92 | **x1.01** | 266.25 | 331.79 | x1.25 |
| miranda_velocityx | cascaded | 1.00 | 1.00 | 84.26 | 338.00 | **x4.01** | 453.88 | 1030.16 | x2.27 |
| nyx_baryon_density | lz4 | 1.00 | 1.00 | 13.41 | 178.14 | **x13.28** | 484.00 | 737.57 | x1.52 |
| nyx_baryon_density | snappy | 0.99 | 0.99 | 73.17 | 73.15 | **x1.00** | 272.21 | 308.93 | x1.13 |
| nyx_baryon_density | cascaded | 1.00 | 1.00 | 94.61 | 363.17 | **x3.84** | 545.39 | 691.82 | x1.27 |
| tti_wavefield | lz4 | 1.04 | 1.04 | 12.31 | 171.26 | **x13.91** | 288.41 | 402.73 | x1.40 |
| tti_wavefield | snappy | 1.03 | 1.03 | 69.20 | 69.73 | **x1.01** | 234.92 | 269.71 | x1.15 |
| tti_wavefield | cascaded | 1.03 | 1.03 | 98.59 | 339.19 | **x3.44** | 429.42 | 618.55 | x1.44 |

ZFP (lossy; mesmo kernel nos dois refs, o delta e o caminho de host):

| campo | config | ratio | PSNR (dB) | comp base | comp otim | decomp base | decomp otim |
|---|---|---:|---:|---:|---:|---:|---:|
| miranda_density | zfp-acc1e-2 | 15.62 | 78.60 | 17.00 | 17.70 | 125.20 | 128.97 |
| miranda_pressure | zfp-acc1e-2 | 21.43 | 79.49 | 17.81 | 18.10 | 146.47 | 147.86 |
| miranda_velocityx | zfp-acc1e-2 | 17.22 | 77.90 | 17.67 | 17.67 | 145.85 | 145.23 |
| nyx_baryon_density | zfp-acc1e-2 | 5.58 | 72.50 | 16.61 | 15.77 | 77.66 | 75.45 |
| miranda_density | zfp-acc1e-4 | 9.30 | 117.98 | 17.29 | 17.66 | 95.71 | 96.27 |
| miranda_pressure | zfp-acc1e-4 | 10.84 | 117.77 | 17.08 | 16.97 | 105.56 | 104.27 |
| miranda_velocityx | zfp-acc1e-4 | 8.20 | 116.26 | 17.20 | 17.40 | 91.63 | 89.07 |
| nyx_baryon_density | zfp-acc1e-4 | 2.73 | 108.59 | 15.28 | 15.40 | 44.11 | 44.19 |
| miranda_density | zfp-rate16 | 2.00 | 157.65 | 30.31 | 31.38 | 29.65 | 30.58 |
| miranda_pressure | zfp-rate16 | 2.00 | 160.06 | 29.28 | 30.07 | 30.17 | 31.87 |
| miranda_velocityx | zfp-rate16 | 2.00 | 165.91 | 29.67 | 29.80 | 30.08 | 28.53 |
| nyx_baryon_density | zfp-rate16 | 2.00 | 136.19 | 30.23 | 33.07 | 32.01 | 35.26 |

## MI300X (gfx942, wave64)

| campo | codec | ratio base | ratio otim | comp base | comp otim | ganho | decomp base | decomp otim | ganho |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| miranda_density | lz4 | 1.61 | 1.36 | 3.22 | 17.62 | **x5.48** | 30.52 | 26.79 | x0.88 |
| miranda_density | snappy | 1.62 | 1.62 | 9.97 | 10.08 | **x1.01** | 45.98 | 50.19 | x1.09 |
| miranda_density | cascaded | 1.00 | 1.00 | 119.74 | 389.70 | **x3.25** | 569.64 | 903.30 | x1.59 |
| miranda_pressure | lz4 | 1.00 | 1.00 | 11.74 | 181.88 | **x15.50** | 418.17 | 1007.58 | x2.41 |
| miranda_pressure | snappy | 0.99 | 0.99 | 79.49 | 79.23 | **x1.00** | 359.10 | 405.94 | x1.13 |
| miranda_pressure | cascaded | 1.00 | 1.00 | 117.64 | 373.11 | **x3.17** | 959.46 | 1357.35 | x1.41 |
| miranda_velocityx | lz4 | 1.00 | 1.00 | 11.82 | 180.55 | **x15.27** | 600.11 | 1132.90 | x1.89 |
| miranda_velocityx | snappy | 0.99 | 0.99 | 79.80 | 79.12 | **x0.99** | 360.09 | 412.26 | x1.14 |
| miranda_velocityx | cascaded | 1.00 | 1.00 | 117.71 | 372.45 | **x3.16** | 935.32 | 1361.40 | x1.46 |
| nyx_baryon_density | lz4 | 1.00 | 1.00 | 13.63 | 257.53 | **x18.90** | 773.35 | 1123.38 | x1.45 |
| nyx_baryon_density | snappy | 0.99 | 0.99 | 91.22 | 91.01 | **x1.00** | 377.95 | 436.48 | x1.15 |
| nyx_baryon_density | cascaded | 1.00 | 1.00 | 119.71 | 404.51 | **x3.38** | 957.13 | 1405.90 | x1.47 |
| tti_wavefield | lz4 | 1.04 | 1.04 | 12.26 | 165.72 | **x13.52** | 309.47 | 466.66 | x1.51 |
| tti_wavefield | snappy | 1.03 | 1.03 | 83.96 | 84.28 | **x1.00** | 297.97 | 344.64 | x1.16 |
| tti_wavefield | cascaded | 1.03 | 1.03 | 126.75 | 399.46 | **x3.15** | 616.41 | 958.07 | x1.55 |

ZFP (lossy; mesmo kernel nos dois refs, o delta e o caminho de host):

| campo | config | ratio | PSNR (dB) | comp base | comp otim | decomp base | decomp otim |
|---|---|---:|---:|---:|---:|---:|---:|
| miranda_density | zfp-acc1e-2 | 15.62 | 78.60 | 25.40 | 29.24 | 101.74 | 138.44 |
| miranda_pressure | zfp-acc1e-2 | 21.43 | 79.49 | 50.88 | 32.52 | 218.93 | 172.11 |
| miranda_velocityx | zfp-acc1e-2 | 17.22 | 77.90 | 28.15 | 26.47 | 139.67 | 103.38 |
| nyx_baryon_density | zfp-acc1e-2 | 5.58 | 72.50 | 42.45 | 48.63 | 124.07 | 167.88 |
| miranda_density | zfp-acc1e-4 | 9.30 | 117.98 | 27.32 | 30.69 | 143.82 | 145.71 |
| miranda_pressure | zfp-acc1e-4 | 10.84 | 117.77 | 30.99 | 28.36 | 163.25 | 125.29 |
| miranda_velocityx | zfp-acc1e-4 | 8.20 | 116.26 | 30.33 | 47.47 | 125.44 | 156.64 |
| nyx_baryon_density | zfp-acc1e-4 | 2.73 | 108.59 | 38.88 | 35.57 | 100.09 | 103.19 |
| miranda_density | zfp-rate16 | 2.00 | 157.65 | 52.90 | 58.52 | 65.77 | 65.50 |
| miranda_pressure | zfp-rate16 | 2.00 | 160.06 | 51.45 | 62.07 | 63.68 | 71.14 |
| miranda_velocityx | zfp-rate16 | 2.00 | 165.91 | 50.74 | 40.04 | 63.23 | 52.90 |
| nyx_baryon_density | zfp-rate16 | 2.00 | 136.19 | 61.04 | 67.05 | 78.89 | 82.60 |

