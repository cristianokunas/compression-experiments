#!/usr/bin/env python3
"""prepare_protocol.py -- junta os resultados brutos da campanha (thesis/results/<no>/<item>/) em
CSVs tidy para as figuras do protocolo (I.9b): uma linha por repeticao, nunca medias.

Saidas em <out> (default paper-arcto-optim/pdp2027/data/protocol/):
  kernel_perrep.csv   node,item,ref,codec,config,dataset,rep,chunk,dup,unc_bytes,comp_gbs,decomp_gbs,comp_ms,decomp_ms
                      (de todo perrep.csv: K1/K2 sdrbench, K3, K4, K5/K6 linhagem; ref e o SHA curto do Tag)
  rtm_shots.csv       node,item,case,store,place,rep,shot,time_s,mem_mb,shot_ratio   (rtm-run: shots.csv)
  rtm_ckpt_shots.csv  node,item,case,store,place,rep,shot,raw_bytes,comp_bytes,store_s,level_s,dev_used_bytes,dev_used_peak_bytes
  rtm_ckpt_levels.csv node,item,case,store,place,rep,shot,gpu,level,raw_bytes,comp_bytes
  dotp.csv            node,item,case,a_data,b_model,rel_err,grad_vs_none   (gate-dotp via dotp-eval --csv)
  gates.csv           node,step,status,detail   (G0 report.txt)
Uso: prepare_protocol.py [--results thesis/results] [--out DIR]
"""
import argparse, csv, glob, os, re
HERE = os.path.dirname(os.path.abspath(__file__))
ap = argparse.ArgumentParser()
ap.add_argument("--results", default=os.path.join(HERE, "results"))
ap.add_argument("--out", default=os.path.normpath(os.path.join(HERE, "../../paper-arcto-optim/pdp2027/data/protocol")))
a = ap.parse_args(); os.makedirs(a.out, exist_ok=True)
R = a.results
def w(name, header, rows):
    with open(os.path.join(a.out, name), "w", newline="") as f:
        cw = csv.writer(f); cw.writerow(header); cw.writerows(rows)
    print(f"{name}: {len(rows)} linhas")
def parse_tag(tag):
    # <sha>_<codec>_<dataset> | <sha>_zfp-<cfg>_<dataset> | <sha> (linhagem) | <sha>_vN (variante)
    m = re.match(r"^([0-9a-f]{7,})(?:_(.*))?$", tag)
    if not m: return tag, "", "", ""
    sha, rest = m.group(1), m.group(2) or ""
    if rest == "" or re.match(r"^v\d+$", rest): return sha, "lz4", rest, "lineage"
    parts = rest.split("_", 1); codec = parts[0]; ds = parts[1] if len(parts) > 1 else ""
    cfg = ""
    if codec.startswith("zfp-"): cfg = codec[4:]; codec = "zfp"
    return sha, codec, cfg, ds
# ---- kernel per-rep
rows = []
for p in sorted(glob.glob(f"{R}/*/*/perrep.csv") + glob.glob(f"{R}/*/*/*/perrep.csv")):
    rel = os.path.relpath(p, R).split(os.sep); node, item = rel[0], rel[1]
    for r in csv.DictReader(open(p)):
        sha, codec, cfg, ds = parse_tag(r["Tag"])
        rows.append([node, item, sha, codec, cfg, ds, r["Rep"], r["ChunkSize"], r["Duplicates"], r["UncompressedBytes"],
                     r["CompThroughputGBs"], r["DecompThroughputGBs"], r["CompTimeMs"], r["DecompTimeMs"]])
w("kernel_perrep.csv", "node,item,ref,codec,config,dataset,rep,chunk,dup,unc_bytes,comp_gbs,decomp_gbs,comp_ms,decomp_ms".split(","), rows)
# ---- rtm shots + ckpt
shots, cks, ckl = [], [], []
for p in sorted(glob.glob(f"{R}/*/*/**/shots.csv", recursive=True)):
    rel = os.path.relpath(p, R).split(os.sep); node, item = rel[0], rel[1]
    for r in csv.DictReader(open(p)):
        shots.append([node, item, r["case"], r["store"], r["place"], r["rep"], r["shot"], r["time_s"], r["mem_mb"], r["shot_ratio"]])
    base = os.path.dirname(p)
    for q in sorted(glob.glob(f"{base}/*/ckpt-rep*.csv")):
        store = os.path.basename(os.path.dirname(q)); rep = re.search(r"ckpt-rep(\d+)", q).group(1)
        case, place = "", ""
        try:
            for line in open(os.path.join(base, "provenance.txt")):
                if line.startswith("case="):
                    mc, mp = re.search(r"case=(\S+)", line), re.search(r"place=(\S+)", line)
                    case, place = (mc.group(1) if mc else ""), (mp.group(1) if mp else "")
        except OSError: pass
        for r in csv.DictReader(open(q)):
            if r["kind"] == "shot":
                cks.append([node, item, case, store, place, rep, r["shot"], r["raw_bytes"], r["comp_bytes"], r["store_s"], r["level_s"], r["dev_used_bytes"], r["dev_used_peak_bytes"]])
            else:
                ckl.append([node, item, case, store, place, rep, r["shot"], r["gpu"], r["level"], r["raw_bytes"], r["comp_bytes"]])
w("rtm_shots.csv", "node,item,case,store,place,rep,shot,time_s,mem_mb,shot_ratio".split(","), shots)
w("rtm_ckpt_shots.csv", "node,item,case,store,place,rep,shot,raw_bytes,comp_bytes,store_s,level_s,dev_used_bytes,dev_used_peak_bytes".split(","), cks)
w("rtm_ckpt_levels.csv", "node,item,case,store,place,rep,shot,gpu,level,raw_bytes,comp_bytes".split(","), ckl)
# ---- dot product (dotp-sweep.csv na raiz de results, ou por item)
dp = []
for p in sorted(glob.glob(f"{R}/dotp-sweep.csv") + glob.glob(f"{R}/*/*/dotp*.csv")):
    for r in csv.DictReader(open(p)):
        tag = r.get("tag", ""); node = tag.split("-")[0] if tag else os.path.relpath(p, R).split(os.sep)[0]
        dp.append([node, os.path.basename(os.path.dirname(p)) if "/" in os.path.relpath(p, R) else "I7-sweep", r["case"], r["a_data"], r["b_model"], r["rel_err"], r["grad_vs_none"]])
w("dotp.csv", "node,item,case,a_data,b_model,rel_err,grad_vs_none".split(","), dp)
# ---- gates
g = []
for p in sorted(glob.glob(f"{R}/*/G0/report.txt")):
    node = os.path.relpath(p, R).split(os.sep)[0]
    for line in open(p):
        m = re.match(r"^(PASS|FAIL|SKIP) (\w+): (.*)$", line.strip())
        if m: g.append([node, m.group(2), m.group(1), m.group(3)])
w("gates.csv", ["node", "step", "status", "detail"], g)
