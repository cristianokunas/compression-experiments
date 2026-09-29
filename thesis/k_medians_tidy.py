#!/usr/bin/env python3
"""k_medians_tidy.py -- medianas por (no, item, ref, codec, config, dataset) de kernel_perrep.csv (K1/K2) com a
razao de kernel_ratio.csv. Uso: k_medians_tidy.py <dir com kernel_perrep.csv e kernel_ratio.csv> (escreve k_medians.csv la)."""
import sys, pandas as pd
D = sys.argv[1]
k = pd.read_csv(f"{D}/kernel_perrep.csv"); k = k[k.item.isin(["K1", "K2"])].copy(); k["config"] = k["config"].fillna("")
med = k.groupby(["node", "item", "ref", "codec", "config", "dataset"]).agg(n=("rep", "size"), comp=("comp_gbs", "median"), dec=("decomp_gbs", "median"),
      comp_q1=("comp_gbs", lambda x: x.quantile(.25)), comp_q3=("comp_gbs", lambda x: x.quantile(.75)), unc=("unc_bytes", "first")).reset_index()
r = pd.read_csv(f"{D}/kernel_ratio.csv"); r["config"] = r["config"].fillna("")
m = med.merge(r[["node", "item", "ref", "codec", "config", "dataset", "ratio"]], on=["node", "item", "ref", "codec", "config", "dataset"], how="left")
m.to_csv(f"{D}/k_medians.csv", index=False); print(f"k_medians.csv: {len(m)} linhas, nos: {sorted(m.node.unique())}")
