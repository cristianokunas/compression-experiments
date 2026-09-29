#!/usr/bin/env python3
"""k7_tidy.py -- contadores do K7 por (no, estado): soma sobre todas as execucoes do kernel de compressao do LZ4.
Le results/<no>/K7/<estado>/<grupo>/pmc_counter_collection.csv (rocprofv3) e escreve pmc.csv no diretorio dado.
Uso: k7_tidy.py <dir de saida> [results]. Contador ausente no no (ex.: TCP_* na MI50) fica vazio, nao zero."""
import csv, glob, os, sys, collections
OUT = sys.argv[1]; ROOT = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "results")
STAGES = {"8c9d684": "S0", "61a3e6c": "S1", "5658ba5": "S3", "a1c1328": "S4"}
COUNTERS = ["TCP_TOTAL_CACHE_ACCESSES_sum", "TCP_TCC_READ_REQ_sum", "TCC_HIT_sum", "TCC_MISS_sum", "GRBM_GUI_ACTIVE", "SQ_BUSY_CYCLES",
            "SQ_WAVES", "SQ_INSTS_VALU", "SQ_INSTS_LDS", "SQ_INSTS_VMEM_RD", "SQ_INSTS_VMEM_WR"]
rows = []
for node in sorted(os.listdir(ROOT)):
    for sha, stage in STAGES.items():
        acc = collections.defaultdict(float); seen = set()
        for f in glob.glob(f"{ROOT}/{node}/K7/{sha}/*/pmc_counter_collection.csv"):
            for r in csv.DictReader(open(f)):
                if "lz4CompressBatchKernel" not in r["Kernel_Name"]: continue
                acc[r["Counter_Name"]] += float(r["Counter_Value"]); seen.add(r["Counter_Name"])
        if not seen: continue
        rows.append([node, stage, sha] + [f"{acc[c]:.6g}" if c in seen else "" for c in COUNTERS])
with open(f"{OUT}/pmc.csv", "w", newline="") as fh:
    w = csv.writer(fh); w.writerow(["node", "stage", "sha"] + COUNTERS); w.writerows(rows)
print(f"pmc.csv: {len(rows)} linhas, nos: {sorted({r[0] for r in rows})}")
