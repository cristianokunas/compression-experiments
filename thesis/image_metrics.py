#!/usr/bin/env python3
"""image_metrics.py -- metricas entre duas imagens migradas (I.6 do PLANO-REEXECUCAO-TESE).

Uso: image_metrics.py REF TEST [--shape NX,NY,NZ] [--dtype f32|f64] [--json OUT] [--depth-csv OUT]

Le dois cubos binarios (mesma forma). O tipo e detectado pela contagem cubica quando --shape nao
e dado (errata E28: um cubo N^3 float32 tambem e divisivel por 8). Metricas (ref = sem compressao):
  max_abs_err, max_abs_err_over_range, rmse, rmse_over_rms_ref, psnr_db, pearson, angle_deg
  (angulo entre os cubos como vetores), ssim (media 2D nos planos xz, janela 7x7 uniforme),
  spectral_ratio (energia do erro / energia da ref por banda radial no plano kx-kz central),
  err_autocorr_{x,y,z} (autocorrelacao normalizada do erro no lag 1: erro branco ~0, estruturado ~1),
  err_by_depth (RMS do erro por plano z, sobre RMS da ref no mesmo plano; --depth-csv).
Sem scipy: so numpy.
"""
import argparse
import json
import math
import sys

import numpy as np


def load(path, shape=None, dtype=None):
    raw = np.fromfile(path, dtype=np.uint8)
    n = raw.size
    if dtype is None:
        cube = lambda m: round(m ** (1.0 / 3)) ** 3 == m  # noqa: E731
        if shape is not None:
            vol = int(np.prod(shape))
            dtype = "f32" if n == 4 * vol else "f64"
        else:
            dtype = "f32" if cube(n // 4) else "f64"
    a = raw.view(np.float32 if dtype == "f32" else np.float64).astype(np.float64)
    if shape is None:
        s = round(a.size ** (1.0 / 3))
        if s ** 3 != a.size:
            sys.exit(f"{path}: {a.size} amostras nao formam um cubo; passe --shape")
        shape = (s, s, s)
    return a.reshape(shape), dtype


def ssim_planes(a, b, win=7):
    # SSIM 2D por plano xz (indice y fixo), janela uniforme win x win via somas acumuladas
    c1, c2 = (0.01 * (a.max() - a.min())) ** 2, (0.03 * (a.max() - a.min())) ** 2

    def box(x):
        c = np.cumsum(np.cumsum(np.pad(x, ((1, 0), (1, 0))), axis=0), axis=1)
        s = c[win:, win:] - c[:-win, win:] - c[win:, :-win] + c[:-win, :-win]
        return s / (win * win)

    vals = []
    for j in range(a.shape[1]):
        p, q = a[:, j, :], b[:, j, :]
        if p.shape[0] < win or p.shape[1] < win:
            continue
        mp, mq = box(p), box(q)
        vp, vq, cov = box(p * p) - mp * mp, box(q * q) - mq * mq, box(p * q) - mp * mq
        s = ((2 * mp * mq + c1) * (2 * cov + c2)) / ((mp * mp + mq * mq + c1) * (vp + vq + c2))
        vals.append(float(s.mean()))
    return float(np.mean(vals)) if vals else float("nan")


def spectral_ratio(ref, err, bands=4):
    j = ref.shape[1] // 2
    fr, fe = np.fft.fftshift(np.fft.fft2(ref[:, j, :])), np.fft.fftshift(np.fft.fft2(err[:, j, :]))
    nx, nz = fr.shape
    kx, kz = np.meshgrid(np.arange(nx) - nx // 2, np.arange(nz) - nz // 2, indexing="ij")
    r = np.sqrt((kx / (nx / 2)) ** 2 + (kz / (nz / 2)) ** 2)
    out = {}
    edges = np.linspace(0, 1, bands + 1)
    for i in range(bands):
        m = (r >= edges[i]) & (r < edges[i + 1])
        pr, pe = float(np.sum(np.abs(fr[m]) ** 2)), float(np.sum(np.abs(fe[m]) ** 2))
        out[f"band{i}"] = pe / pr if pr > 0 else float("nan")
    return out


def autocorr1(e, axis):
    e0 = e - e.mean()
    num = np.sum(np.take(e0, range(1, e0.shape[axis]), axis=axis) * np.take(e0, range(0, e0.shape[axis] - 1), axis=axis))
    den = np.sum(e0 * e0)
    return float(num / den) if den > 0 else float("nan")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ref"); ap.add_argument("test")
    ap.add_argument("--shape"); ap.add_argument("--dtype", choices=["f32", "f64"])
    ap.add_argument("--json"); ap.add_argument("--depth-csv"); ap.add_argument("--tag", default="")
    a = ap.parse_args()
    shape = tuple(int(v) for v in a.shape.split(",")) if a.shape else None
    ref, dt = load(a.ref, shape, a.dtype)
    tst, _ = load(a.test, ref.shape, dt)
    err = tst - ref
    rng = float(ref.max() - ref.min())
    rms_ref = float(np.sqrt(np.mean(ref * ref)))
    rmse = float(np.sqrt(np.mean(err * err)))
    maxe = float(np.max(np.abs(err)))
    dot = float(np.sum(ref * tst)); nr, nt = float(np.linalg.norm(ref)), float(np.linalg.norm(tst))
    cosang = dot / (nr * nt) if nr > 0 and nt > 0 else float("nan")
    m = {
        "tag": a.tag, "dtype": dt, "shape": list(ref.shape),
        "max_abs_err": maxe, "max_abs_err_over_range": maxe / rng if rng > 0 else float("nan"),
        "rmse": rmse, "rmse_over_rms_ref": rmse / rms_ref if rms_ref > 0 else float("nan"),
        "psnr_db": 20 * math.log10(rng / rmse) if rmse > 0 and rng > 0 else float("inf"),
        "pearson": float(np.corrcoef(ref.ravel(), tst.ravel())[0, 1]) if rms_ref > 0 else float("nan"),
        "angle_deg": 0.0 if maxe == 0.0 else (math.degrees(math.acos(max(-1.0, min(1.0, cosang)))) if not math.isnan(cosang) else float("nan")),
        "ssim": ssim_planes(ref, tst),
        "spectral_ratio": spectral_ratio(ref, err),
        "err_autocorr_x": autocorr1(err, 0), "err_autocorr_y": autocorr1(err, 1), "err_autocorr_z": autocorr1(err, 2),
        "identical": bool(maxe == 0.0),
    }
    if a.depth_csv:
        with open(a.depth_csv, "w") as f:
            f.write("tag,iz,rms_err,rms_ref,ratio\n")
            for iz in range(ref.shape[2]):
                re_, rr = float(np.sqrt(np.mean(err[:, :, iz] ** 2))), float(np.sqrt(np.mean(ref[:, :, iz] ** 2)))
                f.write(f"{a.tag},{iz},{re_:.6e},{rr:.6e},{(re_ / rr) if rr > 0 else float('nan'):.6e}\n")
    if a.json:
        with open(a.json, "w") as f:
            json.dump(m, f, indent=1)
    print(" ".join(f"{k}={v:.4e}" if isinstance(v, float) else f"{k}={v}" for k, v in m.items() if k != "spectral_ratio"),
          " ".join(f"spec_{k}={v:.3e}" for k, v in m["spectral_ratio"].items()))


if __name__ == "__main__":
    main()
