#!/bin/bash
# Passo 4, rodada 1 (MI300A): matriz fidelidade x custo x alternativas.
set -e
module load rocm/7.0.2 2>/dev/null || module load rocm
export ROCM_PATH=${ROCM_PATH:-/opt/rocm-7.0.2}
export HIP_VISIBLE_DEVICES=0 ROCR_VISIBLE_DEVICES=0
export HSA_ENABLE_SDMA=0
cd ~/mamute-work
ARCTO_SRC=$HOME/sweep_mi300a_568107/work/arcto
ARCTO_LIBD=$ARCTO_SRC/build_probe_native/lib
export LD_LIBRARY_PATH=$ARCTO_LIBD:$ROCM_PATH/lib:${LD_LIBRARY_PATH:-}
MAM=$PWD/build_br/src/interfaces/mamute

# --- fixture parametrizada (modelo em camadas + coords + ricker) -----------
gen_case() { # dir nx T
  local D=$1 NX=$2 T=$3
  [ -f "$D/.done" ] && return 0
  rm -rf "$D" && mkdir -p "$D/projects/example/data" "$D/projects/example/coords"
  cp repo/projects/quick-start/rtm/*.toml repo/projects/quick-start/rtm/*.json "$D/" 2>/dev/null || true
  sed -i -e '1i border_type = "damping"' -e '1i gpu_api = "omp"' \
         -e "s/^nx = .*/nx = $NX/" -e "s/^ny = .*/ny = $NX/" -e "s/^nz = .*/nz = $NX/" \
         -e "s/^T = .*/T = $T/" "$D"/*.toml
  python3 - "$D" "$NX" "$T" <<'PYEOF'
import sys, array, math
D, NX, T = sys.argv[1], int(sys.argv[2]), float(sys.argv[3])
dt = 0.0005; ns = int(round(T/dt)) + 1
vel = array.array('f')
for i in range(NX):
    for j in range(NX):
        for k in range(NX):
            vel.append(1500.0 if k < NX//3 else (2500.0 if k < 2*NX//3 else 3200.0))
vel.tofile(open(f'{D}/projects/example/data/velocity_model.bin', 'wb'))
dom = (NX-1)*5.0
def grid(vals): return [float(v) for v in vals]
sx = grid(range(int(dom*0.15), int(dom*0.90), max(1,int(dom*0.18))))[:5]
sy = grid(range(int(dom*0.25), int(dom*0.80), max(1,int(dom*0.12))))[:6]
srcs = [(x, y, 10.0) for x in sx for y in sy]
sc = array.array('f')
for x,y,z in srcs: sc.extend((x,y,z))
sc.tofile(open(f'{D}/projects/example/coords/src_coord.bin','wb'))
step = max(5, int(dom*0.045))
rv = grid(range(int(dom*0.1), int(dom*0.92), step))
rcvs = [(x, y, 15.0) for x in rv for y in rv]
rc = array.array('f')
for x,y,z in rcvs: rc.extend((x,y,z))
rc.tofile(open(f'{D}/projects/example/coords/rcv_coord.bin','wb'))
for i in range(len(srcs)):
    rc.tofile(open(f'{D}/projects/example/coords/rcv_coord_{i}.bin','wb'))
w = array.array('f')
for i in range(ns):
    x = math.pi*30.0*(i*dt - 1.0/30.0); xx = x*x
    w.append(math.exp(-xx)*(1.0-2.0*xx))
w.tofile(open(f'{D}/projects/example/data/source.bin','wb'))
print(f'case {D}: nx={NX} ns={ns} srcs={len(srcs)} rcvs={len(rcvs)}')
PYEOF
  ( cd "$D" && "$MAM" modeling modeling.toml > modeling.log 2>&1 ) || { tail -8 "$D/modeling.log"; exit 1; }
  touch "$D/.done"
}

run_case() { # inputs outdir extra_lines...
  local IN=$1 OUT=$2; shift 2
  rm -rf "$OUT" && mkdir -p "$OUT"
  cp "$IN"/*.toml "$IN"/*.json "$OUT/" 2>/dev/null || true
  cp -r "$IN/projects" "$OUT/projects"
  local L K
  for L in "$@"; do
    K=${L%% *}
    # remove qualquer linha da mesma chave (tolera espaco/CR), depois prepende
    grep -vE "^[[:space:]]*${K}[[:space:]]*=" "$OUT/rtm.toml" > "$OUT/rtm.toml.tmp"
    printf '%s\n' "$L" | cat - "$OUT/rtm.toml.tmp" > "$OUT/rtm.toml"
    rm -f "$OUT/rtm.toml.tmp"
  done
  ( cd "$OUT" && "$MAM" rtm rtm.toml > run.log 2>&1 ) || { echo "FALHOU: $OUT"; tail -6 "$OUT/run.log"; return 1; }
  local SHOTS MEAN
  MEAN=$(grep -oE "time=[0-9.]+" "$OUT/run.log" | sed 's/time=//' | \
    python3 -c "import sys; v=[float(x) for x in sys.stdin]; print(f'{sum(v)/len(v):.3f}' if v else 'nan')")
  grep -m1 "shot ratio" "$OUT/run.log" || true
  echo "TEMPO_MEDIO_SHOT $OUT $MEAN s"
}

metrics() { # ref out
  python3 - "$1" "$2" <<'PYEOF'
import sys, array, math, glob, os
ref_d, out_d = sys.argv[1], sys.argv[2]
for ref in sorted(glob.glob(f'{ref_d}/**/*image*.bin', recursive=True)):
    cand = ref.replace(ref_d + '/', out_d + '/')
    if not os.path.exists(cand): continue
    ra, rb = open(ref,'rb').read(), open(cand,'rb').read()
    code = 'd' if len(ra) % 8 == 0 else 'f'
    a = array.array(code); a.frombytes(ra)
    b = array.array(code); b.frombytes(rb)
    n=len(a); maxe=0.0; se=0.0
    sa=sum(a)/n; sb=sum(b)/n; cov=va=vb=0.0
    for x,y in zip(a,b):
        d=x-y
        if abs(d)>maxe: maxe=abs(d)
        se+=d*d; cov+=(x-sa)*(y-sb); va+=(x-sa)**2; vb+=(y-sb)**2
    rng=max(a)-min(a)
    pear=cov/math.sqrt(va*vb) if va>0 and vb>0 else float('nan')
    rel=maxe/rng if rng>0 else float('nan')
    print(f"  {os.path.basename(ref)}: max|err|={maxe:.3e} ({rel:.2e} do range) rmse={math.sqrt(se/n):.3e} pearson={pear:.9f}")
PYEOF
}

for CASE in quick med; do
  if [ "$CASE" = quick ]; then IN=inputs; else IN=inputs_med; gen_case inputs_med 89 0.3; fi
  echo "===== CASO $CASE ====="
  run_case "$IN" "m4s_${CASE}_none" 'gpu_ckpt_compress = "none"'
  run_case "$IN" "m4s_${CASE}_lz4"  'gpu_ckpt_compress = "lz4"'
  cmp -s "m4s_${CASE}_none/projects/example/data/rtm_image.bin" "m4s_${CASE}_lz4/projects/example/data/rtm_image.bin" \
    && echo "lz4: imagem bit-exata" || echo "lz4: DIFERIU (INESPERADO)"
  for TOL in 1e-3 1e-4 1e-5 1e-6; do
    run_case "$IN" "m4s_${CASE}_zfp$TOL" 'gpu_ckpt_compress = "zfp"' "gpu_ckpt_zfp_tolerance = \"$TOL\""
    metrics "m4s_${CASE}_none" "m4s_${CASE}_zfp$TOL"
  done
  echo "--- alternativas (borda random, mesma fisica nos dois caminhos) ---"
  run_case "$IN" "m4s_${CASE}_ckptr" 'gpu_ckpt_compress = "none"' 'wave_manager = "memory"' 'border_type = "random"'
  run_case "$IN" "m4s_${CASE}_tr" 'border_type = "random"'
  grep -m1 "recovery" "m4s_${CASE}_tr/run.log"
  echo "TR vs checkpoint exato (mesma borda random):"
  metrics "m4s_${CASE}_ckptr" "m4s_${CASE}_tr"
done
echo "GATE4 DONE"
