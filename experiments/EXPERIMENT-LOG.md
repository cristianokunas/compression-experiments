# Experiment log — LZ4 compress path on AMD

Every attempt at optimizing the ARCTO compression kernels, kept or reverted, with
the hypothesis that motivated it and what the measurement actually said.

**Reverted attempts stay in this log.** A loop that records only its successes
cannot tell you which ground has already been walked, and this project has
already paid for that twice: the chunk-packing attempt was implemented, measured
neutral and archived in a tag message, then months later described as still
pending; and the `c*` result was carried as complete long after the variable it
credited had been shown to be confounded.

Protocol, branch and commit rules, and the correctness gate are in
[`OPTIMIZATION-LOOP.md`](OPTIMIZATION-LOOP.md).

## Verdict vocabulary

| Verdict | Meaning |
|---|---|
| `KEPT` | measured a gain, correctness held, merged |
| `REVERTED` | no gain or a regression on the target architecture; change backed out |
| `SUPERSEDED` | the measurement stands but the explanation was wrong, so the result no longer supports what it was cited for |
| `OPEN` | designed, not yet measured |

---

## E01 — `__launch_bounds__` tied to real block sizes

| | |
|---|---|
| Commit | `a3967f3` |
| Verdict | **KEPT** |

**Hypothesis.** Declared launch bounds that do not match the block the kernel is
actually launched with make the compiler reserve registers for a wider block than
exists, costing occupancy for nothing.

**Post-mortem.** Held. Cheap, architecture-neutral.

**Revisit in the loop.** Confirm with `rocprofv3 --kernel-trace` that the VGPR
count per kernel actually dropped, rather than inferring it from the source
change. This was landed before the counter discipline existed, so the mechanism
is assumed rather than measured.

---

## E02 — `__restrict__` on kernel and stream pointer parameters

| | |
|---|---|
| Commit | `cf40a20` |
| Verdict | **KEPT** |

**Hypothesis.** Without `__restrict__` the compiler must assume the input and
output buffers may alias, forcing reloads it could otherwise hoist.

**Revisit in the loop.** Same gap as E01: verify against the generated assembly
that loads were actually hoisted. The ROCm case study treats reading the emitted
`.s` as a first-class check that a source change reached the binary, and neither
E01 nor E02 was validated that way.

---

## E03 — Runtime wavefront-size guard in the batched entry points

| | |
|---|---|
| Commit | `9ced960` |
| Verdict | **KEPT** (correctness, not performance) |

**Hypothesis.** `USE_WARPSIZE_32` is a build-time switch with no runtime check, so
a library built for wave32 and run on a wave64 part fails silently rather than
loudly.

**Revisit in the loop.** Not a performance attempt. Keep as a guard; it protects
every measurement that follows from a whole class of silent wrong answers.

---

## E04 — Drop `warpMatchAny` from the compress hot loop

| | |
|---|---|
| Commit | `2e2b74e` |
| Verdict | **KEPT** |

**Hypothesis.** The emulation of `__match_any` is an O(wavesize) loop in LDS with
two `syncwarp` per hash insertion, and the compress path does not need its full
generality.

**Revisit in the loop.** This is the change the `archive/wave64-n4-neutral` tag
points at as "the real fix" after chunk packing failed (see E06). Its interaction
with E08 is unmeasured: if the clear loop dominates, the gain from removing
`match_any` may be masked, and the two should be measured together as well as
apart.

---

## E05 — Pin compress kernel to the 64-VGPR occupancy step on wave64

| | |
|---|---|
| Commit | `e3293a1` |
| Verdict | **KEPT** (wave64) |

**Hypothesis.** CDNA occupancy moves in discrete VGPR steps; sitting just above a
step boundary costs a whole wave slot per SIMD for a handful of registers.

**Revisit in the loop.** Re-read `OccupancyPercent` before and after on the
current source. Several later changes touched register pressure, so the kernel
may no longer sit where this commit placed it.

---

## E06 — Pack N chunks per block to lift wave count (`N=4`)

| | |
|---|---|
| Commit | `84423b4`, tagged `archive/wave64-n4-neutral` |
| Verdict | **REVERTED** |

**Hypothesis.** Profiling on MI300X measured `OccupancyPercent` at 9.35 % against
roughly 9728 wave slots, with `VALUUtilization` already at 94.54 %. The kernel
launched one wave per block, so the deficit looked like wave count, not wave
efficiency. Predicted effect of `N=4`: occupancy 9.35 % to about 37 %, throughput
4.67 to 18-20 GB/s.

**Measurement.** Neutral on MI300X. `rocprofv3` confirmed the geometry change took
effect and the kernel time was unchanged at about 21.8 ms. Sanity-validated on
gfx1100 with ratio and throughput preserved.

**Post-mortem.** The tag concluded that compress is VALU-bound per CU and that the
wave-starvation hypothesis was refuted. Under E08 the neutral result is expected
for a different reason: initialization work is per chunk, so changing the launch
geometry cannot reduce it. Two accounts predict the same null result here, which
is why this experiment alone does not decide between them.

**Revisit in the loop.** Re-run `N=4` **on top of** a build where the clear loop
has been removed (E08). If the clear loop was masking the occupancy gain, `N=4`
stops being neutral. If it stays neutral, occupancy genuinely is not the lever and
E08's prediction narrows.

---

## E07 — Wave32-only copy vectorization, hybrid repeat, warp LSIC

| | |
|---|---|
| Commits | `df13f11` (LDS claim table, wave64), `61218f5` (wave32 set) |
| Verdict | **KEPT, architecture-gated** |

**Measurement.** LDS 256-bucket claim table replacing the 64-wide all-to-all
intra-warp twin scan: MI300X 4.85 to 11.7 GB/s at 64K. gfx1100 decompression of
zeros about +20 %.

**Post-mortem.** The central lesson of that session: **wave64 and CDNA3 rejected
every vectorized-copy, doubling and warp-LSIC variant in decompression**, from
−5 % to −43 %, to the point that even function indirection over an identical loop
regressed. The wave64 decompress path kept the original loops verbatim.

**Revisit in the loop.** This is the standing reason every attempt must be measured
on both wave widths before being generalized. Treat any single-architecture gain
as provisional until the other width is measured.

---

## E08 — Hash table sizing, decoupled from chunk size

| | |
|---|---|
| Commit | `f3e70b7` (branch `feat/ht-size-override`, the build-time knob) |
| Data | `ht-occupancy/campaign-2026-08-19/` |
| Verdict | **KEPT** as a measured effect; the **explanation is OPEN** |

**Hypothesis.** `LZ4Types.h` computes `HT = min(roundUpPow2(chunk), MAX_HASH_TABLE_SIZE)`,
welding table size to chunk size. Decoupling them should show which of the two the
earlier chunk sweeps were actually measuring.

**Measurement.** At a fixed 64 KiB chunk, shrinking only the table:

| GPU | inherited (16384) | tuned | gain |
|---|---|---|---|
| gfx1100 | 6.88 GB/s | 12.74 GB/s | +85 % |
| gfx90a (MI210) | 2.40 GB/s | 44.28 GB/s | **+1745 %** |

Ratio cost verified in exact bytes across the compressibility ladder: worst case
+0.0075 %, and byte-identical output on the sparse TTI.

**Revisit in the loop.** The effect is solid; the cause is not. See E10.

---

## E09 — Cache-residency explanation for E08

| Attempt | Commit | Verdict |
|---|---|---|
| formula test on rescued cross-arch data | (analysis only) | wrongly called SUPERSEDED on 2026-08-20 |
| re-validation via marginal gains | (analysis only) | **REOPENED — core prediction supported on 3/3 architectures** |
| A4 — probe-footprint discriminator | `34e623e` | **VALIDATED on gfx1100**: line locality confirmed, collision account refuted. **wave64 first run INVALIDATED** — the knobs hijacked the LDS claim-table hash (58-byte deviation caught by the gate) |
| A5 — knobs moved to a table-only slot function | `28891df` | **VALIDATED**: byte-identity restored on wave64; medians unchanged, so the wave64 findings stand |
| A4 clean replay on wave64 | `28891df` builds | **verdict is per-architecture** — see below |

**Hypothesis.** Each wave carries its own table, so the governing quantity is the
aggregate footprint of concurrently resident waves against the per-CU vector
cache, predicting a knee at `table_bytes ≈ L1_bytes / waves_per_CU`.

**First reading (wrong).** The optimum never turned over on gfx1100 or gfx906 —
throughput kept rising to the smallest size tested — and this was read as "no
knee, therefore refuted". That treated the knee as a plateau. The observable a
residency model actually predicts in a multi-level hierarchy is the collapse of
the **marginal gain per halving**, not a hard flat.

**Re-validation (2026-08-20, prompted by the user).** Marginal gain per halving,
chunk 64 KiB, dense TTI:

| GPU | predicted knee | measured inflection |
|---|---|---|
| gfx1100 | 512 | gain **rises** to 1.49x/halving into 1024→512, then collapses to 1.11x and 1.09x. Exact. |
| gfx90a (MI210) | 256 | accelerates into **3.89x** at 512→256. Exact — but 256 is the smallest size the sweep measured. |
| gfx906 (MI50) | ~205 | peaks at 1.40x at 512→256, decays to 1.21x below. Prediction inside the interval. |

The occupancy assumption in the denominator also holds here: these inputs
oversubscribe the wave slots 3.5–4x (10,974 chunks vs 2,688 slots on gfx1100),
unlike the wave-starved 100 MB MI300X case. Self-consistent.

**Current state.** The core quantitative prediction locates the inflection on all
three architectures. What the strict model does not explain, and remains open:

1. the **sub-knee residual**, a real 9–20 % per halving below the knee on gfx1100
   and gfx906;
2. **MI210 below 256 entries was never measured** — "optimum at 256" is partly a
   sweep-range artifact; ht128 and ht64 are missing there;
3. no cache **hit rate** has ever been measured directly (PMC dead on gfx1100
   bare metal; possible on CDNA).

**Attempt A4 result** (`34e623e`, `results_a4/`, 30 reps). The gate passed
perfectly: contig128, spread128 and real ht128 emit **byte-identical output** on
all six ladder files, so the three builds do identical algorithmic work and only
the memory layout of the probes differs. Throughput:

| variant | touched lines/wave | median |
|---|---|---|
| contig128 (allocated 16384) | 4 | **30.75 GB/s** ≈ real ht128 (30.94) |
| spread128 (allocated 16384) | 128 | **14.63 GB/s** |

The collision-age account predicted spread ≈ contig and is **refuted**: a 2.1x
gap with byte-identical work. The line-residency account predicted the 8 KB-line
footprint range and is **confirmed**: 14.63 lands between ht2048 (12.74) and
ht1024 (17.16). And contig ≈ real ht128 shows the **allocated** size is
irrelevant — the **touched** line set is the governing quantity, above and below
the knee. Together with the inflection match on 3/3 architectures, E09 now
stands as: probe cache-line footprint per wave against the per-CU cache governs
LZ4 compress throughput on this data, with the knee at L1/waves and a smooth
line-count effect below it.

The A4 knob stays on the campaign branch; it compiles to the original behavior
exactly when the mask is 0, so it is instrumentation, not a code change to merge.

**Wave64 replay (2026-08-20, MI50 `results_a5_mi50/`, MI210 `results_mi210_loop/`,
container-first on std-env nodes, no kadeploy).** The touched-lines account does
**not** transfer to wave64 as-is. With byte-identical output across all variants:

| GPU | real ht128 | contig128 (4 lines, 32 KiB-aligned tables) | spread128 (128 lines) |
|---|---|---|---|
| gfx1100 (wave32) | 30.94 | 30.75 | 14.63 |
| gfx90a MI210 | 58.79 | 28.52 | 3.26 |
| gfx906 MI50 | 6.94 | **0.82** | 2.47 |

On gfx906 contig is 8.5x slower than the identically-working packed ht128, and
slower than the full table; on gfx90a it costs half. The per-wave touched set
cannot explain this; the **global address layout across concurrent waves** can,
and E12/A6 confirmed it. The mechanism therefore has two separable layers:
**footprint/residency** (the L1/waves knee, dominant on wave32 and for large
tables everywhere) and **channel/bank conflicts from power-of-two-aligned
strides** (GCN/CDNA, dominant when probes concentrate on same-offset lines).

**MI210 below 256, closed.** This lineage's full curve (30 reps, dense TTI
513 MB, chunk 64K): 16384 → 2.43, 512 → 12.04, 256 → 45.96, 128 → 58.79,
64 → **63.92 GB/s** (26x over inherited). The old "optimum at 256" was a
sweep-range artifact, as suspected; marginal gains collapse right after the
predicted knee (3.82x → 1.28x → 1.09x), the same post-knee tail shape as the
other two architectures. Anchors replicate the old campaign (2.43≈2.40,
45.96≈44.28) across lineages and across the container-first flow.

---

## E12 — Allocation-stride channel conflicts (A6)

| Attempt | Commit | Verdict |
|---|---|---|
| A6 — `ARCTO_LZ4_TABLE_PAD_ENTRIES` stride-pad knob | `ca26a31` | **mechanism VALIDATED on gfx906; production-neutral on gfx90a small tables** |

**Hypothesis.** On GCN/CDNA the contig128 anomaly is memory-channel or bank
conflict: per-chunk tables sit at power-of-two-aligned strides, so thousands of
concurrent waves hammer address-congruent lines. Padding the stride by one cache
line (32 entries, 64 B) breaks the congruence without touching the table.

**Measurement (MI50, `results_a6_mi50/`).** Both predictions registered before
the run landed:

| build | without pad | with pad |
|---|---|---|
| contig128 | 0.82 GB/s | **8.20** — a 10x jump, above real ht128 (6.94) |
| ht16384 | 1.77 | 1.78 — nothing, the full-table cost is footprint |

Output bytes unchanged. On MI210, pad over the packed small tables is neutral
(ht64 63.92 → 64.26; ht128 58.79 → 58.01): dense packing already decorrelates
the channels, so the conflict layer does not bite the production layout there.

**gfx1100 preliminary (smoke conditions).** The tooling smoke test doubled as
the wave32 pad probe: ht128 vs ht128+pad32 at 65 MB input, 5 reps, measured
0.93x — a slight regression rather than the predicted neutrality, under
undersubscribed conditions (1040 chunks vs 2688 slots). Needs the standard
protocol (513 MB, 30 reps) before a verdict; recorded in
`results_smoke_gfx1100_pad/`, which also carries the first automatic
node-snapshot.

**Counter confirmation (2026-08-20, neowise-10, sudo-g5k, GPU 1,
`results_pmc_matrix_mi50/`).** The discovery that unlocked it: `sudo-g5k` on a
std-env node collects real PMC values — no kadeploy needed — and the RDNA
counter names were the wrong ones for GCN: on Vega the L2 block is `TCC_*`, not
`GL2C_*` (`--list-avail` stays empty even as root; use known names). The matrix
on six builds, identical work (`SQ_WAVES` = 3,120 in every one):

| build | TCC_HIT | TCC_MISS | miss | kernel t |
|---|---|---|---|---|
| ht128 (packed) | 132.2 M | 11.5 M | 8 % | 297 ms |
| ht16384 | 128.2 M | **462.2 M** | 78 % | 1636 ms |
| contig128 (aligned 32 KiB) | 66.9 M | 32.9 M | 33 % | **3073 ms** |
| spread128 | 196.3 M | 168.9 M | 46 % | 1225 ms |
| contig128+pad | 88.0 M | 12.1 M | 12 % | **245 ms** |
| ht16384+pad | 128.4 M | 462.1 M | 78 % | 1628 ms |

Both layers now have their **direct hardware signature**:

- **Footprint** (E09): misses scale with table size, 11.5 M to 462 M (40x), and
  time follows. The pad leaves the full table's counters untouched, a third
  confirmation that the large-table cost is footprint alone.
- **Conflict** (E12): contig128 has **14x fewer misses than ht16384 yet runs
  1.9x slower** — misses cannot explain it; and one cache line of stride padding
  makes it 12.5x faster at a similar access pattern. Serialization without
  misses is exactly the predicted conflict signature, now measured.

**Pad on production layouts, final:** standard protocol on gfx906 gives
ht128+pad at 0.95x (6.54 vs 6.86 GB/s, `results_pad_mi50_std/`, first real use
of `commit-sweep.sh`), gfx1100 smoke gave 0.93x, MI210 gave 1.00x. Verdict:
**the pad is a mechanism probe, not an optimization** — not adopted.

**Open nuance, quantified but unexplained:** contig+pad reaches the L2 *less*
than packed ht128 (100 M vs 143.7 M accesses) and beats it (245 vs 297 ms;
throughput 8.20 vs 6.94). Candidate: L1 set-aliasing between 256 B-packed
tables. Worth one dedicated attempt if the packed small-table layout becomes
the production default on GCN.

**Replication note:** ht128 measured 6.94 on neowise-9 and 6.86 on neowise-10,
different nodes, same protocol.

**CDNA2 counter matrix (larochette-1, sudo-g5k, `results_pmc_matrix_mi210/`).**
The per-CU L1 evidence E09 was missing, now measured directly on the
architecture where the knee hit exactly. `TCP_TCC_READ_REQ` (L1 misses to L2),
same input, identical `SQ_WAVES`:

| build | L1→L2 reads | TCC_MISS (L2) | profiled kernel t |
|---|---|---|---|
| ht64 | 12.2 M | — | 5.98 ms/disp-set |
| ht128 | 20.1 M | 4.39 M | 193 ms |
| ht256 | 61.3 M | 4.40 M | 196 ms |
| ht512 | 118.3 M | 4.47 M | 202 ms |
| ht16384 | 315.4 M | **389.4 M** | 2515 ms |
| contig128 | 20.1 M | 5.2 M | 199 ms |
| spread128 | 158.2 M | 107.7 M | 1570 ms |

Three readings:

1. **L1 misses scale with table size**, 12 M to 315 M — the footprint layer
   measured at the per-CU cache itself, not inferred from L2.
2. **The knee moves with occupancy, exactly as the denominator says.** This
   matrix ran at `-x 64` (about 10 concurrent waves per CU instead of 32), and
   the model then predicts the knee at 16 KB / 10 ≈ 800 entries — and indeed
   ht512 is still flat here (202 ms, L2 misses unchanged) while the production
   run at full saturation put the cliff between 512 and 256. Same silicon, same
   code, knee position tracking `L1 / concurrent_waves`. An unplanned second
   confirmation with the denominator actually varied.
3. **Conflicts are a contention phenomenon**: contig128 shows no penalty at low
   concurrency (199 ms ≈ ht128) yet costs 2x at production saturation — the
   serialization needs many waves hammering the aligned channels.

## E13 — L1 set-aliasing of packed tables (gfx906)

| Attempt | Commit | Verdict |
|---|---|---|
| A7 — stride sweep on real ht128, pads {0, 32, 8160, 16288} | `ca26a31` builds | **REFUTED, and the production question closed** |

**Measurement** (`results_e13_mi50/`, 30 reps, 513 MB, plus TCC counters per
stride): throughput 6.81 / 6.54 / 6.47 / 6.48 GB/s — packed (pad 0) is best,
every pad slightly negative; and L2 accesses are **flat at ~143.5 M across all
strides**, refuting the aliasing account (packing costs no extra L1 traffic).

Production verdict for gfx906: the plain packed small table stands. The
contig+pad 8.20 GB/s anomaly does **not** transfer to the real path
(ht128 at the identical 32 KiB + 64 B stride gives 6.48) and remains open as a
curiosity confined to the masked-hash instrumentation build; deprioritized, no
production relevance.

---

## E10 — Per-chunk hash-table clear loop as the real cost

| Attempt | Commit | Verdict |
|---|---|---|
| A1 — clear loop removed outright | `b9671c5` | **FAILED THE GATE** on gfx1100: illegal memory access, refined into A2 |
| A2 — A1 plus a stale-entry guard in `isValidHash` | `b48397c` | **REVERTED** on gfx1100 (`422ec6f`): gate passed, gain 1.00x |

**E10 verdict: REFUTED on gfx1100** (2026-08-20, 30 reps, TTI 719 MB, both chunk
sizes, `results_a2_ab/`). With the clear loop gone: ht16384 6.84 GB/s against a
6.87 baseline; ht128 30.08 against 30.94. Ratio byte-identical across the ladder
and round-trip bit-exact, so the removal is *sound* — it just does not pay. And
table size still governs with no clearing on either side (6.84 vs 30.08), so the
monotone cost is not the initialization stores.

**What survives the refutation.** The cost must live on the **read path**, where
it is per position rather than per table entry: the probe load `hashTable[hashPos]`
scatters over a working set proportional to the table, and a larger table retains
older candidates that pass the null and window checks and then force a far
`readWord(data + offset)` that misses. With E10 gone, E09 in read-side form is
the lead hypothesis — and its re-validation (see E09) shows the marginal-gain
inflection landing at the predicted knee on all three architectures.

**Also settled in passing:** the byte-identical output between cleared and
never-cleared builds means stale entries never survive validation on this data.
Clearing is semantically unnecessary; it was never the bottleneck either.

**A3 — the counter measurement (run 2026-08-20, `results_a3_pmc/` and
`results_a3b_pmc/`).** Two facts landed and one wall was hit.

- **The cost is kernel-internal, confirmed twice.** Compress-kernel time per call:
  baseline 23.1 ms at ht128 vs 104.8 ms at ht16384 (4.53x, matching the 4.50x
  throughput ratio); on the A2 no-clear builds, 95.65 ms vs 417.76 ms total
  (4.37x). Not launch overhead, not transfers, and once more not the clear loop.
- **One wave per chunk, confirmed by hardware count.** `SQ_WAVES` = 43,904 over
  4 dispatches = 10,974 chunks x 4, exactly the 719 MB / 64 KiB decomposition.
- **Platform wall: PMC value collection is non-functional on this node.** Every
  block counter — `GL2C_HIT`/`GL2C_MISS` (and `_sum` variants), `SQ_INSTS_VALU`,
  `SQ_WAVE_CYCLES`, `GRBM_GUI_ACTIVE`, `MemUnitBusy`, `VALUInsts` — returns zero
  under `rocprofv3 --pmc` on gfx1100 bare metal at ROCm 7.2.3, across two counter
  sets and both builds. Legacy `rocprof` aborts outright (SIGABRT). Only
  dispatch-derived values (`SQ_WAVES`, kernel time) come through.

**Consequence.** The discriminator between probe locality and failed-candidate
validation cannot run on this node. It moves to the CDNA replay — MI210/MI300X
expose `TCP_*` and demonstrably produced real PMC values in the May campaign
(ROCm 7.0.1, Singularity) — which was the planned next stage anyway, and this is
one more argument for the container re-measurement. Per the stop criteria, the
gfx1100 pass ends here with the verdicts above.

**A1 post-mortem.** The hypothesis that `isValidHash` re-validates everything was
wrong in one specific way. Its window check is total only for entries written
within the current chunk. In the first `OFFSET_SIZE` window, a stale entry at or
ahead of the current position underflows `convertIdx` — the `assert(offset <= pos)`
that would catch it is compiled out in Release — and the wrapped offset slips past
the `MAX_OFFSET` window check (pos 100, stale entry 200: `decomp_idx - offset`
comes out 65436, inside the window) and is dereferenced at a wild address. The
clear loop was not just a performance artifact; it was silently upholding an
invariant the validation depends on.

**A2.** One guard before `convertIdx`: in the first window, reject any entry at or
ahead of the current position. Legitimate entries there always sit strictly
behind it, so nothing valid is lost, and every throughput and ratio prediction
from A1 carries over unchanged.

**Why A1 needs no generation tag.** Reading the code showed the tag is
unnecessary: every reader already goes through `isValidHash`, which rejects a
stale entry via the `NULL_OFFSET` check, the `MAX_OFFSET` window check, and a
byte-level comparison against the actual data at the decoded offset. A leftover
entry can only propose a match that is then verified against the current chunk's
own bytes. The insert path's own comment says races are tolerated for exactly
this reason. So the simplest possible edit — delete the loop — is the experiment.

**Hypothesis.** `LZ4Kernels.hiph:941` opens `compressStream` with

```cpp
for (position_type i = threadIdx.x; i < hash_table_size;
     i += LZ4_COMP_THREADS_PER_CHUNK) {
  hashTable[i] = NULL_OFFSET;
}
SYNCWARP1();
```

One wave clears the whole table, in global memory
(`LZ4CompressionKernels.hip:103`), once per chunk. At the inherited default with a
64 KiB chunk that is 32 KB of global stores for every 64 KiB of input, before a
single byte is compressed. The cost is linear in table size and paid per chunk.

**Why it fits what E06, E08 and E09 measured.** It is monotone in table size with
no knee, which is what gfx1100 and gfx906 show. It is per chunk, so launch
geometry cannot reduce it, which is why E06 was neutral. It is store-bound VALU
work, which is what the E06 tag concluded when it called compress VALU-bound. And
it concentrates on the dense wavefield, where compression itself finds least to do
and a fixed cost dominates.

**The decisive test.** Remove the clear loop while keeping the table large, using
a per-chunk generation tag validated on read. If throughput then matches the
tuned small-table build, the clear loop was the cost and table size was a proxy,
which also means the fix costs no compression ratio at all.

**Revisit in the loop.** This is the next attempt. Measure ratio on every variant:
a generation tag too narrow will alias across chunks and lose matches silently,
which shows up as ratio and not as a crash.

---

## E11 — Move the hash table into LDS

| | |
|---|---|
| Verdict | **OPEN** |

**Hypothesis.** The thesis commits to this redesign. The table is in global memory
today; LDS is the software-managed scratchpad and is far cheaper both to clear and
to probe.

**Interaction to record.** E09's validation is the quantitative motivation this
redesign was missing: A4 showed a 2.1x swing from probe-line layout alone, at
byte-identical output, and the knee sits at L1/waves on all three architectures.
An LDS-resident table takes the probes out of the contended vector cache
entirely — the mechanism E09 measured is exactly the one LDS removes. At the
useful sizes from E08 (256–512 entries, 512 B–1 KB) the old occupancy objection
is gone.

**Feasibility.** At the inherited 16384 entries of `uint16_t` the table is 32 KB
per chunk, which is why occupancy was the standing objection. At the sizes E08
found useful, 256 to 512 entries is 512 B to 1 KB, and the objection dissolves.

**Revisit in the loop.** Requires the occupancy counter before and after, since
LDS allocation is itself an occupancy limiter.

---

## E14 — Small table as the production default (O1)

| Attempt | Commit | Verdict |
|---|---|---|
| O1 — wave-conditional default: 128 (wave32) / 64 (wave64) | `4a1dcfe` | **KEPT on 3/3** (2026-08-20): 29.2 / 64.4 / 8.2 GB/s vs predicted ~30.8 / ~63.9 / ~8.1; worst byte deviation +0.0485 %, inside the E08 band |

Lands E08/E09 as shipped behavior. Predictions: ~30.8 / ~63.9 / ~8.1 GB/s on
gfx1100 / gfx90a / gfx906 for dense 64K-chunk input with no flags; ratio within
+0.0075 % in exact bytes; compress temp shrinks 128-256x.

## E11 — LDS-resident table, attempt A8 (O2)

| Attempt | Commit | Verdict |
|---|---|---|
| A8 — table in LDS at O1 sizes | `4678ea4`, default-on in `f5f089a` | **KEPT on 3/3, both regimes** — the campaign's headline: gfx90a 80.5 GB/s (+25 %), gfx1100 31.9 (+9 %), gfx906 32.6 (**+300 %**), byte-identical output everywhere; also wins at small input (+16 %, +10 %, +47 %) |

Predictions: probes leave the per-CU vector cache (`TCP_TCC_READ_REQ` collapses
toward a tableless baseline on CDNA); throughput at least at parity with the
packed small table, gains concentrated where contention still costs at
saturation. 128-256 B of LDS per wave; the occupancy objection is dead.

## E15 — Runtime-derived table cap (O3)

| Attempt | Commit | Verdict |
|---|---|---|
| O3 — runtime cap = L1/(concurrent waves) | `981e19c`, reverted in `da94739` | **REVERTED as runtime code; KEPT as derivation.** As coded it finds the knee, not the optimum: 0.71x / 0.96x / 0.84x of O1 at saturation, and it loses at small input too, the only regime where it differs. The parity prediction failed — informative failure: the optimum sits two octaves below the knee. `optimum = (L1 / max_waves) / 4`, clamped to [64, MAX], reproduces O1's constants exactly on gfx1100 (512/4 = 128) and gfx90a (256/4 = 64), so the shipped defaults are now *derived*, not tuned |

Refined prediction (sharper than the commit text): **parity** with the fixed O1
default on dense data in both regimes, since a larger allowed table is flat, not
faster, at low concurrency on dense input; the potential *win* is ratio on
match-rich data at small batches, observable in the gate bytes. The value
claimed is the form: the cap computed from two device properties, no sweep.

## E16 — wave32 VGPR-capped occupancy (O4)

| Attempt | Commit | Verdict |
|---|---|---|
| O4a — min-waves 12 (VGPR ≤ 128) | `7495b65` | **REVERTED** (`7950a3d`): 0.94x on gfx1100 at saturation, 0.74x small |
| O4b — min-waves 16 (VGPR ≤ 96) | `7495b65` | **REVERTED**: 0.79x saturated, worse still small — monotone worsening with aggressiveness, the spill signature; two attempts sufficed |

Basis: kernel-symbol table shows 136 arch VGPRs on gfx1100 (residency ~10/16
waves per SIMD) against 64 on MI210 (already at its step) and 32 on MI50.
Prediction: more resident waves on gfx1100 with small added footprint at O1
sizes; spills are the counterweight, checked by the before/after VGPR counts.
Wave64 rows built from this tip serve as tip-replication.

## The round's progression ladder (inherited → O1 → O1+LDS, dense 64K chunk)

| GPU | inherited | O1 | O1+LDS | total |
|---|---|---|---|---|
| gfx1100 (RX 7900 XT) | 6.28 | 29.17 | **31.87** | **5.1x** |
| gfx90a (MI210) | 2.56 | 64.35 | **80.51** | **31.4x** |
| gfx906 (MI50) | 1.82 | 8.17 | **32.63** | **17.9x** |

Small-input regime (17 MB, undersubscribed): totals 1.3x / 2.7x / 2.7x, with LDS
still the top build on all three. Baselines replicate the known family values;
data in `campaign-o-2026-08-20/`, six builds per GPU, exact-bytes gate on all.

## E06 revisit — small-input regime (O5, measurement only)

Same builds, `--dup 16` (~17 MB, undersubscribed) on all three GPUs.
Predictions: the knee shift already seen on MI210 reappears (large tables
tolerable), O3 tracks it automatically, and O4's occupancy lift matters more
here than at saturation.

---

## The full progression ladder v1→v10 (2026-08-20, `campaign-ladder-2026-08-20/`)

Ten versions, one lineage, three GPUs, 30 reps each, dense TTI 513 MB at chunk
64K, inside the 7.0.1 toolchain image. Historical rungs predate the per-rep
instrumentation, so each rung is an **instrumentation overlay**: the library at
exactly the rung's commit plus a cherry-pick of the benchmark patch `03381b5`
(zero lineage commits touch `benchmarks/`, so the overlay is the same diff
everywhere; cross-checked byte-identical against the first, aborted run). The
first run's abort was the empty-results guard working: measurement infra missing
is a failure, not a silent zero.

Marginal gain per rung (x vs previous):

| rung | what | gfx1100 | gfx90a | gfx906 |
|---|---|---|---|---|
| v1 | inherited baseline (GB/s) | 7.48 | 2.33 | 2.39 |
| v2 | E01 launch bounds | 1.002 | 1.005 | 1.000 |
| v3 | E02 `__restrict__` | **0.956** | 0.986 | 1.013 |
| v4 | E03 guard (flat expected) | 1.001 | 1.004 | 1.000 |
| v5 | E04 no warpMatchAny | **0.876** | 1.024 | 1.027 |
| v6 | E05 VGPR pin (wave64) | 0.999 | 0.999 | **0.731** |
| v7 | E07 claim table (wave64) | 1.003 | 1.025 | 1.003 |
| v8 | E07 wave32 decomp set (flat expected) | 1.001 | 0.999 | 1.000 |
| v9 | E14/O1 small-table default | **4.63** | **26.4** | **4.43** |
| v10 | E11/O2 LDS table | **1.09** | **1.25** | **4.01** |
| | **total v10/v1** | **4.25x** | **34.4x** | **13.55x** |

**What the ladder was built to reveal, it revealed.** The expected flats are
flat (v4, v8, and the wave64-gated rungs on gfx1100). And three July keeps turn
out to carry per-architecture regressions no one had measured:

- **E02 `__restrict__`**: −4.4 % on gfx1100, −1.4 % on gfx90a, +1.3 % on gfx906
  — net negative; candidate for revert or investigation.
- **E04 warpMatchAny removal**: +2.4/+2.7 % on wave64, **−12.4 % on gfx1100** —
  candidate for wave-width gating.
- **E05 VGPR pin**: helped its original target (MI300X), neutral on gfx90a,
  **−26.9 % on gfx906** — candidate for gfx942-only gating.

These three gatings are the natural next round; fixing them would lift the
totals to roughly 5.1x / 35x / 18.6x. A second incidental finding: the campaign
branch's knob scaffolding (A4/A5/A6 `tableSlot` indirection) costs ~16 % on
gfx1100 in the global-table regime (o-campaign baseline 6.28 vs clean-lineage
7.48), and nothing at the LDS operating point — the production lineage
(`opt/integration-2026-08`) is knob-free.

MI300X is the missing column; `mi300x-playbook.md` runs this exact bundle.

---

## E17 — Lineage curation: what July is actually worth at the tip

Question raised by the ladder's per-rung regressions: are the July keeps
essential to v9/v10, or dead weight to prune? The rung marginals cannot answer
it, and the first attempt to extrapolate from them was **wrong** — the ladder
entry above projected "gating would lift totals to ~5.1x/35x/18.6x" by adding
marginals across rungs, and the direct measurement refuted that arithmetic.

**Measurements (gfx1100, 30 reps, container, `curation-gfx1100/`):**

| lineage | GB/s | vs v10 |
|---|---|---|
| vMin = main + O1 + O2 (`4d49ad2`, tag `ladder-min`) | 16.07 | 0.51x |
| vMin + E04 (`39768fb`, tag `ladder-min-e04`) | **35.11** | **1.106x** |
| v10 = all of July + O1 + O2 (`062800d`) | 31.75 | 1.0 |

Byte-identical output across all three (pure speed differences).

**Three findings:**

1. **E04's verdict flips with the operating point.** At the old ht16384-global
   point its marginal was −12.4 % on gfx1100; at the ht128-LDS tip it is worth
   **2.18x** (16.07 → 35.11). With the table fast, the `warpMatchAny` per-insert
   overhead that E04 removes becomes the bottleneck. The sharpest
   non-additivity example the loop has produced.
2. **The rest of July costs ~10 % at the wave32 tip** (35.11 vs 31.75): E02's
   regression persists there, plus accumulated small costs. Pruning is not just
   simplification — it gains.
3. **Methodological rule, learned by refutation: essentiality is measured by
   ablation at the tip, never by the rung's own marginal.** Rung marginals are
   properties of their operating point; the curated lineage must be selected by
   leave-one-out (or add-one-in, as here) against the final configuration.

**Curated wave32 candidate:** `main + E04 + O1 + O2` — the new gfx1100 best.
**Queued for the next CDNA/MI300X reservations:** the same two lineages there
(on wave64, E05/E07-claim earned real gains at the old point; whether they
survive at the tip is exactly this experiment again), then the re-measured
curated ladder becomes the thesis figure, with the 2026-08-20 full ladder kept
as the process record. The curation principle (user, 2026-08-21): keep only
what measures useful at the tip, plus correctness guards and genuine code
hygiene; regressions that scaffolded a later win fold into that win's rung.

### E17 (cont.) — add-one-in nas CDNA: a linhagem curada do wave64 (2026-08-21)

Nós batch: larochette-4 (MI210) e neowise-1 (MI50), container, 30 reps,
portão de bytes em todas as rodadas (saída idêntica ao v10 em ambas as archs,
diferenças puramente de velocidade). Dados em
`campaign-ladder-2026-08-20/curation-gfx90a/round{1,2,3}/` e `curation-gfx906/...`.

| linhagem | gfx90a GB/s | gfx906 GB/s |
|---|---|---|
| vMin = main+O1+O2 (`4d49ad2`) | 5.52 | 2.94 |
| +E04 warpMatchAny (`39768fb`) | 8.73 | 4.86 |
| +claim table (`46eac67`) | 58.33 | 28.30 |
| +vgpr pin sobre claim (`210e52a`) | 58.49 | 26.83 |
| +launch_bounds sobre claim (`11ba2f5`) | 58.38 | 28.33 |
| +restrict sobre launch_bounds (`4205441`) | 69.19 | 31.93 |
| v10 referência (`062800d`) | 80.37 | 32.41 |

Veredictos por peça, medidos no tip:

- **Claim table LDS (`df13f11`) é a peça dominante do wave64**: 6.7x na MI210,
  5.8x na MI50. Com a tabela de hash rápida, o twin-scan 64-wide do main é o
  gargalo absoluto; a linhagem sem ela fica em 11-15 % do tip.
- **E04 continua essencial** também no wave64 (1.58x/1.65x antes da claim).
- **VGPR pin (`e3293a1`): fora da linhagem curada.** Neutro na MI210 (+0.3 %),
  −5.2 % na MI50, coerente com o −26.9 % do degrau antigo no gfx906. Candidato
  a gate gfx942-only se a vianden mostrar que lá ele paga.
- **launch_bounds (`a3967f3`): neutro no tip das duas CDNA** (+0.1 %). A
  hipótese de que governaria a ocupância com LDS caiu.
- **__restrict__ (`cf40a20`) é a terceira peça real do wave64**: +18.5 % MI210,
  +12.7 % MI50 — no wave32 do degrau antigo ele media −4.4 %. Segundo caso de
  veredicto que troca de sinal com arquitetura e ponto de operação.
- MI50 fecha em 31.93 vs 32.41 (−1.5 %); MI210 ainda deve 1.16x para o v10.
  Round 4 em andamento testa o wave32-only (`61218f5`, rótulo suspeito), a
  reconstrução integral (sanity do método cherry-pick) e a candidata curada
  `main+E02+E04+claim+O1+O2` nas três GPUs.

### E17 (fim) — o mapa de essencialidade completo e a linhagem curada (2026-08-21)

Rodadas 4-5 fecham todas as células. Sanity da reconstrução por cherry-pick
passou nas três GPUs (C6 = v10 dentro do ruído), então os add-one-in medem as
peças, não artefatos de reconstrução. Dados em
`campaign-ladder-2026-08-20/curation-*/round{4,5}/`, bytes idênticos em tudo.

| linhagem | gfx1100 | gfx90a | gfx906 |
|---|---|---|---|
| C7 = E02+E04+claim+O1+O2 | 31.88 | 69.15 | 31.91 |
| C5 = C4+E08 | 31.92 | 69.19 | 31.88 |
| C6 = reconstrução integral | 31.85 | 79.96 | 33.04 |
| claim sem E02 (`46eac67`) | 32.29 | — | — |
| E02 sem claim (`86df633`) | 34.49 | — | — |
| **C9 = C7+E05 (vgpr)** | — | **79.97** | **32.97** |
| C10 = C7+E03 (guard) | — | 69.18 | 31.92 |
| referências: vMin+E04 / v10 | 35.11 / 31.75 | — / 80.37 | — / 32.41 |

Veredictos finais por peça, no tip:

- **E04 + O1 + O2: o núcleo, essencial nas três.**
- **claim (`df13f11`): essencial wave64 (6.7x/5.8x), custa −8.0 % no wave32** —
  não pelo LDS (o código já tem `#elif defined(USE_WARPSIZE_32)`), mas porque o
  commit também reescreveu a rotação wave32 (contrato earliest-twin com
  `CLZ(BREV(m))`). O gate correto é restaurar a rotação wave32 original.
- **E02 (`__restrict__`): essencial wave64 (+18.5 %/+12.7 %), custa −1.8 % no
  wave32.** Vira macro condicionada à largura de wave.
- **E05 (pino 64 VGPR): essencial wave64, mas só em interação com E02**
  (sozinho +0.3 %/−5.2 %; com restrict presente, +15.6 %/+3.3 %). O restrict
  sobe a pressão de registradores e o pino devolve a ocupância. Segunda
  interação de par documentada pelo loop (a primeira: E04×LDS/tabela pequena).
- **E01 (launch_bounds): neutro em todo o mapa.** Fica como higiene (documenta
  os block sizes reais), não como otimização.
- **E03 (guard de wavefront): zero de desempenho (C10 = C7 exato).** Fica como
  guarda de correção da API.
- **E08 (wave32-only): neutro na compressão em todo o mapa.** Fica pelo ganho
  de descompressão wave32 medido em julho (+20 % zeros no gfx1100) — atenção:
  o sumário do sweep olha compressão; não descartar peça de decomp por ele.

**Linhagem curada de produção** (a implementar como branch curado):
núcleo E04+O1+O2 em todas; E02, E05 e o caminho claim gateados para wave64
(wave32 mantém a rotação original de E04); E01 e E03 mantidos como higiene e
guarda; E08 mantido (já autogateado). Previsto: ~35.1 / ~80.0 / ~33.0 GB/s
contra 31.75 / 80.37 / 32.41 do v10 — +10.6 % no wave32, paridade no wave64,
com três commits a menos de superfície não gateada. A escada re-medida dessa
linhagem é a figura da tese; a escada histórica fica como registro do processo.

### E17 (encerrado) — a linhagem curada validada nas três arquiteturas (2026-08-21)

Tentativa 1 do commit de gating (`arcto` branch `opt/curated`, commit
`74ebdd7`, overlay de medição `35a6442`, tag `ladder-curated-a1`): macro
`ARCTO_KRESTRICT` em `common.h` (restrict só em AMD wave64; wave32 e CUDA
voltam à forma herdada) e caminho wave32 do twin-search restaurado verbatim ao
contrato do E04 (rotação + máscara por lane), wave64/CUDA mantêm
`findEarliestTwin`. Predição do commit: ~35.1 / ~80.0 / ~33.0.

| | curada a1 | v10 | delta |
|---|---|---|---|
| gfx1100 | **35.12** | 31.75 | **+10.6 %** |
| gfx90a | **79.87** | 80.37 | −0.6 % (ruído) |
| gfx906 | **32.94** | 32.41 | +1.6 % |

Predição cravada nas três células na primeira tentativa; bytes idênticos ao
v10 em todas. Dados em `campaign-ladder-2026-08-20/curated-a1/` (a célula
gfx90a veio de **job OAR não interativo** — segundo uso do fluxo batch).

Fluxo batch validado no mesmo dia: job `arcto-valid` (311311) pegou a
larochette-4 no instante da liberação e reproduziu exatamente os 8.73 GB/s da
medição interativa; custo por commit ≈2.5 min (clone+build+30 reps, 48
núcleos). Job `arcto-vianden` (311447) na fila da vianden-1 com payload de 15
linhas ordenado por valor (v1, v10, curada, curadorias, degraus), walltime
1:30, para capturar a primeira janela de MI300X.

O E17 encerra com a resposta completa à pergunta de curadoria: a linhagem de
produção é a integrada + um commit de gating medido célula a célula, e o
renumeramento v1→vN da tese sai da re-medição dessa linhagem, não de edição
do histórico. Pendências herdadas: coluna gfx942 (job na fila), escada
sequencial curada por degrau (v1 → +E04 → +O1 → +O2+gates) para a figura
final, e a decisão sobre onde o branch `opt/curated` se funde.

### E18 — A coluna gfx942 na MI300A do SDumont 2nd (2026-08-21)

Primeira campanha fora do G5K/lunaris: no sdumont2nd4014 (2x MI300A APU,
gfx942, ROCm 7.0.2 nativo do no, modo `--sif none` do commit-sweep, 48 nucleos
Zen4). Payload de 15 linhas ordenado por valor, denso (`--dup 512`, 30 reps) e
regime pequeno (`--dup 16`, 10 reps, builds reaproveitados por hardlink).
Dados em `campaign-mi300a-2026-08-21/` (+ `small/`), snapshot com modos de
particao incluido.

**Denso** (GB/s): v1 13.37 -> v10 174.81 -> **curada 175.14** (+0.2 % sobre
v10). Ganho total herdado -> curada: **13.1x**, o maior das quatro
arquiteturas, e o maior numero absoluto do enxame (2.2x a MI210).
Add-one-in replica o padrao wave64 amplificado: vMin 18.15, +E04 29.67
(1.63x), +claim 147.59 (4.97x), +vgpr 151.63 (1.03x), e o gate
restrict+vgpr da curada soma +15.5 % sobre isso. Degraus antigos v2..v8
somam so 1.18x no ponto herdado; a explosao e O1 (tabela pequena, 9.1x
sobre v8) e O2/LDS (+22.8 %).

**Regime pequeno** (95 MB, fome de waves com 228 CUs): v1 1.06 -> v10 12.33
-> **curada 12.29** (paridade de novo). Claim table ainda mais dominante
(5.3x), e o degrau v7 (claim) ja paga 3.9x mesmo no ponto herdado, o
assinatura do caso de maio: com poucas waves o twin-scan domina antes da
tabela.

**A curadoria E17 esta confirmada nas quatro arquiteturas e nos dois
regimes**: a linhagem curada nunca perde do v10 e ganha +10.6 % no wave32.
Bytes por familia identicos aos das outras wave64 (18677218 etc.); os `!!`
do portao sao os deltas conhecidos entre geracoes.

Nota de userspace: esta coluna e ROCm 7.0.2 nativo; as colunas G5K sao
container 7.0.1. O SDumont tem SingularityPRO 4.3.1, entao a re-medicao com
a MESMA imagem fecha a comparabilidade e quantifica o efeito de userspace
(imagem em transito; vira sbatch quando aterrissar).

**E18 contadores (fecha o item aberto de E09/E12).** `perf_event_paranoid=0`
no SDumont: PMC coleta sem sudo, sem kadeploy. Matriz rocprofv3 no kernel de
compressao (denso, dup 64, soma sobre dispatches; `campaign-mi300a-2026-08-21/pmc/`):

| build | TCP_TCC_READ_REQ | TCP_TOTAL_CACHE_ACCESSES | razao |
|---|---|---|---|
| v1 (ht16384 global) | 3.9e8 | 7.5e8 | 0.52 |
| v9 (tabela pequena) | 9.9e6 | 3.3e8 | 0.030 |
| v10 (LDS) | 5.9e6 | 2.0e8 | 0.029 |
| curada | 5.9e6 | 2.0e8 | = v10 |

**40x menos leituras L1->L2 ao dimensionar a tabela**: a confirmacao direta
por contadores da mecanica de residencia, na quarta arquitetura. Metade dos
acessos do kernel herdado iam ao L2; no ponto final, 3 %. A curada e
byte-a-byte identica ao v10 tambem nos contadores, como previsto (mesmo
caminho de kernel no wave64).

**E18 fecho: userspace nao e variavel.** Job batch 568107 (primeiro sbatch
autonomo no SDumont, submetido automaticamente quando a imagem aterrissou)
re-mediu v1/v10/curada na MESMA imagem 7.0.1 das colunas G5K:

| build | nativo 7.0.2 | container 7.0.1 |
|---|---|---|
| v1 | 13.37 | 13.32 |
| v10 | 174.81 | 175.22 |
| curada | 175.14 | 175.53 |

Deltas <= 0.4 %, dentro do ruido, bytes por familia identicos. Consequencias:
(1) as colunas nativas do SDumont sao diretamente comparaveis as colunas em
container do G5K; (2) a mesma imagem roda nos dois sitios, o ambiente de
medicao e portavel; (3) o fluxo batch Slurm esta validado ponta a ponta
(fila -> build no container -> medicao -> resultado na home) sem presenca.
Dados em `campaign-mi300a-2026-08-21/container-701/`.

---

## E19 — SDRBench: os ganhos se sustentam em campos cientificos reais (2026-08-31)

Primeira campanha sobre dados reais da comunidade de compressao cientifica,
harness em `experiments/sdrbench/`. Dois refs por no, tudo em container
7.0.1: `baseline/post-hipify-2026-08` (a2902c6) vs `bench/sdrbench-2026-08`
(5c60be3, tip do opt/aggregate; verificado por ancestralidade que contem os
10 commits da nossa linhagem LZ4, com as mudancas pos-curadoria tocando so
descompressao). Campos: NYX baryon_density 512^3 f32 (Zenodo, bytes
identicos ao SDRBench) e o wavefield TTI 686 MB; manifesto com sha256 e
faixa por campo. Nota de fonte: o espelho Globus do SDRBench passou a exigir
login e a UCAR aposentou os links diretos do ISABEL (migracao GDEX), entao
Hurricane/Miranda ficam para uma rodada com login Globus.

**Ganhos otimizado/baseline em campo real (mediana de 30 reps):**

| campo | codec | gfx1100 comp | gfx1100 decomp | gfx90a comp | gfx90a decomp |
|---|---|---|---|---|---|
| NYX | lz4 | x4.65 | x1.20 | **x34.4** | x1.76 |
| NYX | cascaded | x2.33 | x0.97 | x3.47 | x1.38 |
| NYX | snappy | x1.00 | x1.39 | x1.00 | x1.16 |
| TTI | lz4 | x5.01 | x1.46 | **x27.3** | x1.64 |
| TTI | cascaded | x2.21 | x1.46 | x3.13 | x1.49 |
| TTI | snappy | x1.00 | x1.30 | x1.00 | x1.15 |

Os fatores replicam os das campanhas sinteticas/TTI nos mesmos regimes: a
transferencia para dado real e direta.

**O resultado que fecha a narrativa da tese:** nos campos reais densos a
razao lossless e ~1.00-1.04 (byte-level nao paga, como o ICCSA ja mostrava
no regime denso), enquanto o **ZFP com erro limitado entrega 5.58x a erro
relativo 1e-2 (PSNR 72.5 dB, ~30 GB/s) e 2.73x a 1e-4 (PSNR 108.6 dB)** no
NYX, identico bit a bit entre os dois refs e entre as duas GPUs. E o
argumento medido, agora em dado publico comparavel com a literatura, para o
caminho lossy do RTM/FWI no mamute.

Comparativo completo: `experiments/sdrbench/results/COMPARATIVO.md`.
Pendencias: coluna MI300A (aguarda VPN/
alocacao), Hurricane+Miranda via login Globus, e o parser de wave32 do
runner corrigido (a opcao CMake e a interface certa; o define via FLAGS
tropeça no assert de largura unica do aggregate).

### E19 (fecho) — matriz completa: 3 GPUs x 5 campos x 4 codecs (2026-08-31)

Miranda (SDRBENCH oficial, f64, obtido via login Globus do usuario; sha256
dos campos identicos entre os downloads independentes de lunaris e lyon)
somado a NYX/TTI, e a coluna gfx906 (neowise-8) medida por inteiro.
`results/COMPARATIVO.md` e a tabela canonica. Sintese:

- **LZ4 comp nos campos densos (ratio~1): x4.3-5.0 (gfx1100), x27-34
  (gfx90a), x11-13 (gfx906)** — replica exata das campanhas de kernel.
- **Cascaded comp: x2.2-2.5 / x3.1-3.5 / x2.3-2.5**; Snappy comp neutro,
  decomp x1.1-1.5 em toda a matriz.
- **miranda_density e o unico campo lossless-compressivel (LZ4 1.36,
  Snappy 1.62)** e expoe em dado real o trade documentado da vetorizacao de
  copias na decomp LZ4: x0.86/x0.81/x0.55. E o caso "words" da matriz real;
  o flag de build para desligar existe e o comparativo anota.
- **ZFP no Miranda e o destaque de razao: 15.6-21.4x a erro rel 1e-2
  (PSNR 78-80 dB) e 8.2-10.8x a 1e-4 (PSNR ~117 dB)**, com vazao de ate
  46/96 GB/s (comp/decomp MI210). Turbulencia suave comprime como o
  wavefield: o argumento lossy da tese em dado publico e em dupla precisao
  de origem (campos f64, o regime do mamute).

Post-mortem de processo: a corrida de instancias do runner na larochette-7
(3 lancadores redundantes armados por mim) custou uma re-execucao do
Miranda; regra registrada: UM vigia com efeito colateral por alvo, nunca
dois. Deteccao funcionou (log parado + dois benchmarks concorrentes na
mesma GPU), limpeza cirurgica do perrep preservou as 360 linhas boas.

---

## E20 — Passo 0 da integracao mamute: interop OMP-offload x HIP (2026-09-05)

Probe em `experiments/mamute-arcto/probe/` rodado no sdumont2nd4014 (MI300A,
rocm/7.0.2 nativo, libarcto gfx942 do tip `bench/sdrbench-2026-08`):

- **P1 PASS**: ponteiro `omp_target_alloc` aceito por hipMemcpy E pelo ARCTO
  (LZ4 batched comprime DE um ponteiro OMP e descomprime PARA outro,
  round-trip bit-exato). O CkptStore pode consumir os ponteiros que o mamute
  ja tem; o plano B (hipMalloc no pool) fica dispensado.
- **P2 PASS**: ponteiro hipMalloc em kernel `omp target is_device_ptr`
  (a direcao inversa tambem vale).
- **P3 PASS**: hipMemcpyAsync device->host pinado sobreposto a compute OMP:
  copia 0.61 ms + kernel 1.09 ms executam juntos em 1.03 ms, overlap real,
  o staging assincrono que a banca pediu e viavel como desenhado.
- **P4 PASS**: link amdclang++ -fopenmp --offload-arch=gfx942 + libarcto
  (hipcc) com lld, sem conflito de tabela de offload.

Consequencia: o passo 1 (CkptStore + baseline none bit-exato) prossegue sem
mudanca de desenho. Incidental: LZ4 otimizado deu 13.2x no campo suave
sintetico do probe.

## E21 — Passo 1 mamute: CkptStore com baseline bit-exato na MI300A (2026-09-05)

Branch `feat/arcto-gpu-ckpt` (mamute fork): `896aaf07` build(omp-gpu) AMD
offload + `313df217` store + `fd090918` log de politica. Portao no
sdumont2nd4014, RTM quick-start completo (modeling + 20 shots), amdclang++
OMP-offload gfx942, tres provas:

1. **Caminho provado**: "RTM GPU forward-field recovery: checkpoint store"
   no run.log (linha de politica agora permanente no codigo).
2. **Bit-exato**: 32 binarios de saida (imagem, parciais QC, seismogramas)
   byte-identicos entre o pool direto (baseline) e o CkptStore.
3. **Negativo**: `gpu_ckpt_compress="xxx"` aborta com o erro da factory,
   provando que a config e consultada no caminho real.

Descobertas que valem processo e codigo:
- **O build OMP-GPU do mamute so existia para nvptx**; o commit build(omp-gpu)
  habilita amdgcn pela CMAKE_HIP_ARCHITECTURES preservando o caminho NVIDIA
  intacto (contrato portatil; GH200 no sdumont2nd3013 para validar depois).
- **`gpu_api` tem default "none"**: um portao anterior "passou" comparando
  duas execucoes de CPU. A licao virou regra: portao sem prova de caminho
  executado nao e portao; a linha de politica no log e o teste negativo sao
  agora parte do procedimento.
- Fixture reprodutivel do quick-start (modelo em camadas f32, coordenadas do
  src_rcv.json, Ricker identico ao gerador oficial) em
  `experiments/mamute-arcto/` junto do gate.sh.

Proximo: passo 2, o CkptStoreLz4 (ARCTO batched, double-buffer assincrono,
pool host pinado), portao identico (bit-exato + politica + negativo).

## E22 — Passo 2 mamute: lz4, snappy e cascaded bit-exatos no RTM GPU (2026-09-05)

Commit `ddd257d9` (mamute fork): um store generico
(`GpuCkptStoreBatched<Ops>`) serve os tres codecs batched do ARCTO por uma
tabela de encaminhamento (APIs de forma identica, so as structs de opts
variam). Escrita: retirada D2D sincrona curta + compressao e copia para o
pool host pinado escondidas atras do proximo step no stream proprio
(padrao validado no probe P3), staging duplo guardado por evento. Leitura:
volta + descompressao no scratch, sincrona nesta versao. `reset()` no fim
do backward loga a razao por shot.

Portao na MI300A (quick-start RTM completo, 4 configuracoes do mesmo
insumo, 54 binarios comparados por codec):

| codec | veredicto | razao no wavefield | working set device | pool host |
|---|---|---|---|---|
| lz4 | **54/54 bit-exato** | 1.33 | 72.96 MB | 8.96 GB |
| snappy | **54/54 bit-exato** | 1.32 | 75.90 MB | 10.42 GB |
| cascaded | **54/54 bit-exato** | 1.21 | 72.85 MB | 8.93 GB |

A claim de capacidade materializada em log de producao: **~73 MB de device
contra os 8.9 GB do pool residente (122x)**, com os niveis vivendo no host
pinado (na APU, mesma HBM). Surpresa positiva: cascaded rende 1.21 no
wavefield double com borda damping (zonas suaves alimentam delta+RLE),
acima do ~1.0 previsto. Predicoes de razao: lz4 1.33 dentro do previsto
(>1 modesto), snappy 1.32 acima do previsto (~1).

Proximo: passo 3, ZFP com tolerancia obrigatoria (a regua vira a imagem
migrada, nao mais bit-exatidao) e depois a matriz do passo 4.

## E23 — Passo 3 mamute: ZFP com erro limitado, a claim medida (2026-09-05)

Commit `dee61f5b` (mamute fork): `gpu_ckpt_compress=zfp` com
`gpu_ckpt_zfp_tolerance` OBRIGATORIA (bound absoluto, modo fixed-accuracy,
niveis 1D nesta versao; a forma 3D so melhora razao, nunca o bound).
Portao de fidelidade na MI300A (quick-start RTM completo, referencia =
store residente bit-exato):

| bound | razao | max|err| imagem | RMSE | Pearson |
|---|---|---|---|---|
| 1e-2 | 3.94 | 1.30e-3 | 3.09e-4 | 0.998156 |
| 1e-4 | 3.89 | 6.42e-6 | 1.36e-6 | 0.99999993 |
| 1e-6 | 3.77 | 1.75e-7 | 2.37e-8 | 1.000000000 |

(range da imagem 3.36e-2; 53 binarios nao-imagem IDENTICOS nas tres
tolerancias, raio de explosao = so a correlacao de imagem, como previsto;
negativo sem bound aborta na factory.)

Leituras:
- **Escalonamento monotonico perfeito**: 4 ordens de bound viram ~4 ordens
  de erro na imagem, com Pearson indo a 1. E a resposta medida ao pedido da
  banca (erro avaliado pelo impacto no resultado final do RTM).
- **Razao ~3.8-3.9x quase constante** pelo bound: no wavefield suave o
  fixed-accuracy paga quase o mesmo em qualquer tolerancia deste intervalo,
  3x o melhor lossless (1.33), ainda em 1D.
- **Nota honesta para a matriz**: a amplitude do wavefield do quick-start e
  ~9e-3, entao o bound 1e-2 EXCEDE a amplitude do campo, e mesmo assim a
  imagem correlaciona 0.998. Impressionante, mas manda a matriz do passo 4
  expressar tolerancias RELATIVAS ao range do campo (como no E19), com o
  harness derivando o absoluto por caso.

Branch `feat/arcto-gpu-ckpt`: 6 commits (build AMD, store+none, log de
politica, 3 lossless, zfp, e os gates versionados aqui). Falta: passo 4
(matriz fidelidade x capacidade x custo x alternativas) e a validacao
portavel na GH200.

## E24 — Passo 4, rodada 1: a matriz na MI300A (2026-09-05)

`experiments/mamute-arcto/gate4-matriz.sh`; dados brutos (run.log de todas
as 16 configuracoes + imagens migradas) em
`experiments/mamute-arcto/results/matriz-r1-mi300a/`. Dois casos: quick
(31^3 interior, 131^3 expandido, 18.2 MB/nivel, 501 passos) e med (89^3
interior, 189^3 expandido, 54 MB/nivel, 601 passos, 20 shots). Referencia
de fidelidade = store residente (bit-exato ao CPU). Erro relativo = max|err|
dividido pelo range da imagem migrada (a moldura que a banca pediu).

### Fidelidade (ZFP, bound absoluto, modo fixed-accuracy, niveis 1D)

| caso | bound | razao | max|err| | rel. ao range | Pearson |
|---|---|---|---|---|---|
| quick | 1e-3 | 3.93 | 1.10e-4 | 3.3e-3 | 0.999986 |
| quick | 1e-4 | 3.89 | 6.42e-6 | 1.9e-4 | 0.99999993 |
| quick | 1e-5 | 3.83 | 1.08e-6 | 3.2e-5 | 1.000000000 |
| quick | 1e-6 | 3.77 | 1.75e-7 | 5.2e-6 | 1.000000000 |
| med | 1e-3 | 3.92 | 1.21e-5 | 7.7e-3 | 0.999961 |
| med | 1e-4 | 3.87 | 3.64e-7 | 2.3e-4 | 0.99999982 |
| med | 1e-5 | 3.82 | 1.05e-7 | 6.7e-5 | 0.999999997 |
| med | 1e-6 | 3.76 | 1.56e-8 | 9.9e-6 | 1.000000000 |

Monotonico nos dois casos; razao ~3.8-3.9x independente do caso e quase
independente do bound (o wavefield suave e o que paga). lz4 bit-exato nos
dois casos (razao 1.33 quick, 1.26 med).

### Alternativas (borda random: time-reversal vs checkpoint exato, mesma fisica)

| caso | TR vs exato: max|err| | rel. ao range | Pearson | custo TR | custo ckpt |
|---|---|---|---|---|---|
| quick | 1.79e-5 | **5.3e-4** | 0.99999991 | 0.363 s/shot | 0.497 s/shot |
| med | 2.44e-6 | **1.7e-3** | 0.9999993 | 1.056 s/shot | 1.525 s/shot |

**A claim mais forte da campanha**: o time-reversal, o metodo padrao sem
memoria, introduz erro de 5e-4 a 1.7e-3 do range na imagem. O ZFP com bound
1e-4 introduz 1.9e-4 a 2.3e-4: **o checkpoint comprimido a 3.9x e MAIS fiel
que a reconstrucao por time-reversal**, e a 1e-5/1e-6 e uma a duas ordens
mais fiel ainda. E faz isso mantendo o adjunto exato, que vale tambem sob
borda dissipativa, onde o TR nem e aplicavel. E a resposta medida ao eixo
das alternativas que a banca pediu.

### Custo (media por shot, forward+backward, MI300A, v1 dos stores)

| caso | none | lz4 | zfp (1e-3..1e-6) | ckpt random | TR random |
|---|---|---|---|---|---|
| quick | 0.299 s | 1.473 s (4.9x) | 1.7-2.3 s (6-7.5x) | 0.497 s | 0.363 s |
| med | 0.977 s | 3.267 s (3.3x) | 5.6-7.0 s (5.7-7.2x) | 1.525 s | 1.056 s |

Leitura honesta: a v1 dos stores custa caro em tempo. Por nivel, lz4 soma
~2.3 ms (quick) e ~3.8 ms (med), zfp ~3 ms e ~7.7 ms: vazoes efetivas de
7-14 GB/s, uma ordem abaixo dos kernels (lz4 175 GB/s nesta APU). O custo
NAO e o kernel de compressao: e a sincronizacao por nivel (level() sincrono,
zfp sincrono nas duas direcoes, round-trips host-device, chamadas batched
de 292-1000 chunks por nivel). Dois sinais apontam a solucao: a fracao de
overhead cai do quick para o med (lz4 4.9x -> 3.3x) porque o step fica mais
caro enquanto o custo por nivel e quase fixo, e o probe P3 mostrou que a
copia some atras do compute quando ha overlap. A v2 (prefetch do nivel
ti-1 durante o step do backward, zfp assincrono, compactacao do pool) e a
otimizacao de aplicacao que a banca antecipou com a pergunta do
assincronismo. Em grades de producao (steps de dezenas de ms) o custo
fixo por nivel vira fracao pequena; medir isso e a rodada 2.

### Pendentes da matriz

Capacidade (OOM do residente vs comprimido) fica para o lunaris (device de
20 GB, onde o teto e real; na APU unificada o pool worst-case do zfp ainda
ocupa a mesma memoria, compactacao e v2). Validacao portavel na GH200
(build CUDA, ARCTO=OFF) em andamento. Os dois eixos fecham no E25.

## E25 — Passo 4, rodada 1 (fecho): portabilidade na GH200, capacidade e custo na GPU discreta (2026-09-05)

### Portabilidade (GH200 120 GB, CUDA 13.2, GPUAPI=CUDA, ARCTO=OFF)

`experiments/mamute-arcto/gate-gh200-portabilidade.sh`; logs em
`experiments/mamute-arcto/results/portabilidade-gh200/`. O build CUDA do
`dev` upstream nao linka nesta toolchain (`makeImagingRange` indefinido em
`CUDAKernels.cu:840/872/906`, archive estatico fora de ordem); conferido no
`dev` f45ea6d7 sem nenhuma alteracao nossa, falha identica. A primeira
tentativa (ciclo de archives no CMake) quebrou o nvlink; a que ficou e
`mamute@0bbc528e`, a funcao vira `inline` no header, sem depender de ordem
de archive. Tres provas no mesmo log: a linha de politica ("forward-field
recovery: checkpoint store" / "GPU checkpoint store: none"), a imagem
migrada do caso quick **bit-identica** a da MI300A em OMP-offload
(max|err| = 0, Pearson = 1.000000000), e o negativo: pedir `lz4` num build
sem ARCTO aborta com "requires a build with -D ARCTO=ON" em vez de cair em
`none` em silencio. O caminho portavel segue funcional, e a imagem identica
entre CUDA/NVIDIA e OMP/AMD diz de quebra que o kernel de imagem e
deterministico entre fornecedores neste caso.

### Capacidade (lunaris, RX 7900 XT 20 GB, ROCm 7.0.1 no container, OMP-offload gfx1100)

`experiments/mamute-arcto/gate5-capacidade.sh`; logs em
`experiments/mamute-arcto/results/capacidade-lunaris/`. A libarcto e a do
`bench/sdrbench-2026-08` (5c60be3, Release, gfx1100, wave32), a mesma da
campanha SDRBench.

| caso | store | resultado |
|---|---|---|
| quick (18.2 MB/nivel, 501 passos) | none | OK, 0.614 s/shot |
| med (53.7 MB/nivel, 601 passos, 25 shots) | none | **FALHOU rc=134**, `HSA_STATUS_ERROR_INVALID_ALLOCATION`: 32.5 GB residentes num device de 20 GB |
| med | lz4 | working set de device **215 MB** (2 stages + slot + scratch), pool pinado no host 31.67 GB; 168.7 s/shot; **INVALIDA** (pool numa alocacao unica, ver o bug abaixo; guardada em `results/capacidade-lunaris/invalido-pool-unico/`) |
| med | zfp 1e-4 | idem, nao completou um shot em 45 min com o pool quebrado |

A metade negativa da claim ja esta: o residente nao cabe. A positiva so
vale com o store corrigido (secao "Capacidade, fechada", abaixo). O ponto
que interessa para a tese: o que o device precisa manter e o working set
do store, 215 MB, e nao os 32.5 GB de niveis; os niveis vivem comprimidos
no host.

### O custo na GPU discreta nao e o mesmo custo da APU

168.7 s/shot no med com lz4 e 50x o que a MI300A gasta no mesmo caso
(3.27 s). Diagnostico feito no caso quick, na segunda GPU do lunaris (o
gate seguia rodando na primeira), com o probe de interop
(`probe/probe_interop.cpp`, agora com P5 e P6 e cronometros) e com o
rocprofv3 do container.

Reproducao: quick lz4 24.4 s/shot contra 0.62 s sem store (39x). As
primitivas isoladas sao rapidas nesta GPU: compress LZ4 10.6 GB/s e
decompress 31 GB/s no campo sintetico do probe, D2H pinado 26 GB/s (P1/P3).
O que o probe P5 achou: o take-out D2D a partir de um ponteiro
`omp_target_alloc` anda a 54 GB/s (0.62 ms por 32 MB) contra 655 GB/s
(0.05 ms) entre dois ponteiros HIP, 12x, embora `hipPointerGetAttributes`
reconheca o ponteiro como device; uma copia por kernel OMP `is_device_ptr`
faz o mesmo em 0.10 ms. E um D2H direto de ponteiro OMP para host pinado
leva 1553 ms por 32 MB (20 MB/s): o store nao usa esse caminho, mas fica
registrado como armadilha da interop OMP x HIP em GPU discreta.

`HSA_ENABLE_SDMA=0` (copias por kernel blit em vez do engine SDMA): quick
lz4 cai de 24.4 para **7.74 s/shot** no lunaris (3.2x) e de 1.47 para
**0.946 s/shot** na MI300A (1.55x), imagem bit-exata nos dois. O P6
descarta a copia isolada como causa: fatias de 18 MB para regioes frias de
um pool pinado de 4 GB andam a 10-12 GB/s com SDMA ligado ou desligado,
coerente ou nao. A patologia e a combinacao SDMA + quatro esperas por
nivel (hipotese: conclusao de copia SDMA sinalizada por interrupcao, ms de
latencia cada). Fica como knob de ambiente documentado, nao como mecanismo
fechado.

rocprofv3 (quick lz4, SDMA=0, 20 shots x 501 niveis, 18.2 MB/nivel), tudo
serializado na GPU porque a v1 sincroniza por nivel:

| trabalho | chamadas | media | por shot |
|---|---|---|---|
| lz4DecompressBatchKernel | 10020 | **4.47 ms** (4.1 GB/s) | 2.24 s |
| lz4CompressBatchKernel | 10020 | 2.41 ms (7.6 GB/s) | 1.20 s |
| D2H slot -> pool pinado | 10020 | 2.28 ms (8 GB/s) | 1.14 s |
| H2D (slot + tamanhos) | 20040 | 0.69 ms | 0.69 s |
| laplacian (RTM, fwd+bwd) | 20040 | 0.435 ms | 0.44 s |
| soma | | | 5.7 s (medido sob o profiler: 5.65 s/shot) |

Leitura, e ela inverte a do E24: na APU o custo era a sincronizacao (os
kernels andam a 175 GB/s la); na GPU discreta o custo **e o codec no regime
denso** (descompressao a 4 GB/s na razao 1.33, compressao a 7.6 GB/s) mais
o PCIe. E o regime em que o ICCSA ja mostrava que o lossless byte a byte
rende pouco. E a v2 assincrona sozinha nao resolve aqui: o step da RTM
(0.435 ms) e 8x menor que o trabalho do store por nivel (~3.7 ms), entao o
overlap esconde no maximo 0.435 ms. O piso do lz4 v1 na dGPU e ~5 s/shot no
quick contra 0.62: um habilitador de capacidade, nao de velocidade.

O que a rodada 2 ataca, agora com numero e em ordem de retorno por esforco:

1. `HSA_ENABLE_SDMA=0` no ambiente dos gates: 3.2x no lunaris, 1.55x na
   MI300A, gratis.
2. Codec com menos bytes e descompressao independente do conteudo: o zfp
   move 3.9x menos que o lz4 e e o candidato natural da dGPU; o c5_med_zfp
   em andamento diz quanto.
3. Compactacao do slot: o D2H move `slot_bytes` (pior caso), 1.33x mais que
   o comprimido no lz4 e ~4x no zfp batched.
4. Take-out por kernel OMP em vez de `hipMemcpyAsync` (0.62 -> 0.10 ms por
   32 MB).
5. Prefetch assincrono do nivel ti-1: ganho limitado ao step, vale mais em
   grade de producao (steps de dezenas de ms) do que nestes casos.

### Rodada 2, item 1, medido: a matriz inteira da MI300A com `HSA_ENABLE_SDMA=0`

`experiments/mamute-arcto/gate4b-nosdma.sh` (deriva do gate4 por sed:
prefixo `m4s_`, variavel exportada apos a escolha do device; mesmos
inputs); logs e imagens em
`experiments/mamute-arcto/results/matriz-r2-nosdma-mi300a/`. Fidelidade
identica a rodada 1 em todas as celulas (mesma computacao, so muda o engine
de copia); lz4 bit-exato nos dois casos. Tempos medios por shot:

| caso | store | rodada 1 (SDMA) | rodada 2 (blit) | ganho |
|---|---|---|---|---|
| quick | none (residente) | 0.299 s | **0.136 s** | 2.2x |
| quick | lz4 | 1.473 s | **0.967 s** | 1.5x |
| quick | zfp 1e-3..1e-6 | 1.73-2.22 s | 1.78-1.82 s | nenhum |
| quick | ckpt residente, borda random | 0.497 s | 0.336 s | 1.5x |
| quick | time-reversal | 0.363 s | 0.352 s | nenhum |
| med | none (residente) | 0.977 s | **0.407 s** | 2.4x |
| med | lz4 | 3.267 s | **1.567 s** | 2.1x |
| med | zfp 1e-3..1e-6 | 5.55-7.04 s | 5.55-5.64 s | nenhum |
| med | ckpt residente, borda random | 1.525 s | 0.920 s | 1.7x |
| med | time-reversal | 1.056 s | 1.012 s | nenhum |

O padrao diz o mecanismo, e corrige a primeira leitura (que atribuia o
ganho do baseline as transferencias por passo do mamute): o time-reversal,
que nao guarda nivel nenhum, nao muda; tudo que faz uma copia
device-to-device de 18-54 MB por nivel (o store residente, o take-out do
lz4) ganha ~0.6 s/shot no med, que e o que 601 x 54 MB custam num engine
SDMA a ~60 GB/s contra um blit kernel a TB/s. Na APU, portanto, o custo do
E24 tinha duas partes: a copia D2D por SDMA (some com o knob) e a
sincronizacao por nivel (fica). O custo do lz4 sobre o baseline cai de
2.29 para 1.16 s/shot no med (0.97 ms por operacao de 54 MB, 55 GB/s
efetivos), e agora e 3.9x o baseline em vez de 3.3x porque o baseline caiu
mais.

O zfp nao mexe: 4.3 ms por operacao no med, 4.5x o lz4, inteiramente dentro
do wrapper (`arcto/src/lowlevel/ZFPBatch.cpp` abre stream, cabecalho e
indice por chamada, e o backend HIP do zfp aloca, copia e sincroniza por
chamada). Isso reordena a rodada 2 para a APU: o item de maior retorno
passa a ser o caminho zfp persistente (buffers de device e de indice
alocados uma vez no store, chamada assincrona), antes do prefetch.

TR vs checkpoint exato no med (borda random): max|err| 2.27e-6 (1.56e-3
do range), Pearson 0.9999994; na rodada 1 foi 2.44e-6 (1.67e-3). Mesma
ordem, a claim das alternativas se mantem.

### O bug que a GPU discreta expos: pool pinado de 4 GiB ou mais perde dados em silencio

Ao colher o c5_med_lz4 do lunaris, a imagem tinha 24 NaN e maximo 20x o da
MI300A. Cadeia de discriminacao, toda no proprio no (a GPU livre, com o gate
rodando na outra):

1. `none` repetido e bit-exato (deterministico); os inputs do med sao
   byte-identicos aos da MI300A, inclusive o `dobs` que a modelagem na GPU
   gera (md5 igual, diferenca numerica zero): os kernels de propagacao do
   gfx1100 estao certos. (Os inputs *quick* diferem entre os nos porque o
   gate4 usa o `inputs` pre-existente e o gate5 gera outro; a comparacao
   entre nos no quick era invalida e foi descartada.)
2. quick lz4, snappy e cascaded, com chunk de 32, 64 e 256 KB, com e sem
   SDMA: **todos** diferem do `none` (max 2.8e-3 do range, mediana 8e-4,
   todas as celulas). Tres codecs distintos afastam bug de codec; tres chunks
   afastam o chunk parcial.
3. Probe P7: hipMemcpyAsync D2D logo apos um kernel OMP e coerente (0 erros
   em 80 M elementos, tres caminhos). Afasta a hipotese de L2 sujo.
4. Hook `MAMUTE_CKPT_VERIFY=<stride>` no store (copia host do nivel no
   take-out, comparacao byte a byte no restore, mais os `arctoStatus` por
   chunk): niveis 0 a 276 voltam identicos; **todo nivel a partir do 280
   volta com 257 dos 292 chunks em status de erro**, em todos os shots, e o
   scratch fica com os bytes do nivel anterior. 280 x 19.2 MB = 5 GiB de
   offset no pool pinado de 8.96 GB.
5. Probe P6b/P6c (copias verificadas fatia a fatia): uma alocacao
   `hipHostMalloc` de 8 GiB perde as copias (na maioria das rodadas desde o
   offset 0, numa delas a partir de 3.98 GiB); 4 GiB tambem; 2 e 3 GiB
   passam; **8 pedacos de 1 GiB somando 8 GiB passam inteiros**. Nao e GTT
   (135 GB), nao e memlock (ilimitado), e o driver nao registra nada.

Duas falhas somadas: a plataforma (RX 7900 XT, ROCm 7.0.1 no container sobre
driver do host 7.2.3) descarta em silencio copias contra uma alocacao pinada
unica de 4 GiB ou mais, e o restore v1 nao conferia os status por chunk, entao
o adjunto correlacionou o nivel anterior deixado no scratch: uma imagem quase
certa em toda parte, o pior tipo de erro. A MI300A nunca mostrou nada porque
na APU o caminho e outro (todos os gates la eram bit-exatos de verdade, mas
por sorte de plataforma, nao por construcao).

Correcao, `mamute@4e7f7b07`: `GpuCkptPinnedPool` aloca o pool em pedacos de
ate 1 GiB (nenhum slot atravessa dois pedacos) e os dois stores usam isso; o
restore batched le os status e os tamanhos descomprimidos de cada nivel e
aborta no primeiro chunk falho; o hook de verificacao fica, desligado por
padrao. Prova no lunaris, quick lz4 64 KB: pool de 8.96 GB em 10 pedacos,
126 niveis verificados, 0 divergencias, imagem bit-exata contra `none`.
Consequencias: o `c5_med_lz4` da rodada anterior (168.7 s/shot, imagem com
NaN) e invalido e sai da tabela; a matriz da MI300A e refeita com o store
corrigido (gate4b com prefixo `m4f_`), e o gate 5 e refeito como
`gate5b-capacidade-fix.sh` (quick com todos os codecs contra `none`, med
lz4 e zfp, verificacao 1/8). Os numeros entram abaixo quando fecharem.

### Capacidade, fechada (lunaris, store corrigido, gate5b, `HSA_ENABLE_SDMA=0`, verificacao 1/8)

`experiments/mamute-arcto/gate5b-capacidade-fix.sh`; logs e imagens em
`experiments/mamute-arcto/results/capacidade-lunaris/` (`c6_*`, `gate5b.log`).

| caso | store | resultado | por shot |
|---|---|---|---|
| quick | none | referencia | 0.514 s |
| quick | lz4 | bit-exato vs none; 63 niveis verificados, 0 divergencias | 3.145 s |
| quick | snappy | bit-exato vs none; 63/0 | 3.172 s |
| quick | cascaded | bit-exato vs none; 63/0 | 2.035 s |
| quick | zfp 1e-4 | max|err| 3.77e-6 (1.83e-4 do range), Pearson 0.99999995 | 2.825 s |
| med | none | **nao aloca**: 32.5 GB residentes num device de 20 GB (rc=134) | |
| med | lz4 | **completa**: working set de device 215 MB, pool no host 31.67 GB em 34 pedacos; 76 niveis verificados, 0 divergencias | 8.354 s |
| med | zfp 1e-4 | **completa**: working set 53.7 MB, pool ate 41.2 GB em 43 pedacos | 7.169 s |

E o que fecha o eixo de vez: sobre inputs byte-identicos, a imagem do med
lz4 do lunaris e **bit-identica** a do residente da MI300A (m4_med_none), e a
do med zfp 1e-4 e **bit-identica** a do zfp 1e-4 da MI300A (mesmos max|err|
3.638e-7, rmse 5.261e-8, Pearson 0.999999818 contra o residente). Ou seja:
num device onde o residente nem aloca, o store comprimido reproduz bit a bit
a imagem que a APU de 128 GB produz com tudo residente, com e sem perda. A
claim de capacidade nao depende de "parecido": e igualdade.

Custo na dGPU com o store certo: lz4 8.35 s/shot no med contra 1.58 s na
MI300A (5.3x, PCIe e codec no regime denso, como o perfil do rocprofv3
antecipou); o 168.7 s/shot da corrida invalida era o pool quebrado (copias
falhando sao tambem copias lentas). O zfp, que na APU custa 3.5x o lz4, na
dGPU custa 0.86x: move 3.9x menos bytes pelo PCIe, e e o codec natural da
GPU discreta, como previsto no plano da rodada 2.

### Matriz da MI300A refeita com o store corrigido (`gate4b`, prefixo `m4f_`, `HSA_ENABLE_SDMA=0`)

`experiments/mamute-arcto/results/matriz-r2-fix-mi300a/`. Fidelidade
identica as duas rodadas anteriores em todas as celulas (o pool em pedacos
nao muda um byte). Tempos por shot, contra a rodada `m4s_` (mesmo knob, store
anterior):

| caso | store | m4s_ | m4f_ (corrigido) |
|---|---|---|---|
| quick | none | 0.136 s | 0.142 s |
| quick | lz4 | 0.967 s | 0.966 s |
| quick | zfp 1e-3..1e-6 | 1.78-1.82 s | 1.79-1.81 s |
| quick | ckpt residente random / TR | 0.336 / 0.352 s | 0.336 / 0.350 s |
| med | none | 0.407 s | 0.415 s |
| med | lz4 | 1.567 s | 1.582 s |
| med | zfp 1e-3..1e-6 | 5.55-5.64 s | 5.44-5.59 s |
| med | ckpt residente random / TR | 0.920 / 1.012 s | 0.916 / 1.014 s |

Na APU o pool em pedacos e o check de status por nivel custam nada
mensuravel (diferencas de 1-2%, dentro do ruido). Esta e a tabela de custo
que vale daqui em diante; as duas anteriores ficam como historia da rodada.

## E26 — O caso grande do RTM na MI300A: 81 GB residentes, imagem dimensionada para imagear (2026-09-14)

`experiments/mamute-arcto/gate6-imagem.sh`; logs e imagens em
`experiments/mamute-arcto/results/caso-grande-mi300a/` (`m6_*`, `gate6.log`, e a calibracao
`gate6c.log`). Job 612492, sdumont2nd4010, mamute 4e7f7b07, `HSA_ENABLE_SDMA=0`.

Fixture: 89^3 interior (189^3 com halo, 54.0 MB por nivel em double), dx = 12.5 m (cubo de
1.1 km), T = 1.2 s a dt = 0.8 ms (1501 niveis, **81.1 GB residentes**), tres camadas (1500,
2200, 3000 m/s) com a segunda interface inclinada de 55 % a 70 % da profundidade e uma lente de
2600 m/s, Ricker de 12 Hz (o mamute impoe dx <= vmin/(10 fpeak); a 15 Hz o limite era 10 m),
36 tiros em grade 6x6 a z = dx, 625 receptores em toda a superficie, `[imaging]` com
`illumination = "both"` e `zeroes_nplanes = 10`, filtro Laplaciano. Modelagem e RTM na GPU.

| store | por shot | imagem migrada (normalizada pela iluminacao) |
|---|---|---|
| residente (81 GB) | 0.998 s | referencia |
| lz4 | 3.656 s | **bit-exata** |
| zfp 1e-4 | 13.96 s | max err 7.07e-3 do range, Pearson 0.99985 |
| zfp 1e-6 | 13.80 s | max err 8.02e-5 do range, Pearson 0.99999999 |
| zfp 1e-9 | 13.43 s | max err 8.70e-8 do range, Pearson 1.000000000 |
| ckpt exato, borda random | 1.467 s | referencia do TR |
| time-reversal, borda random | 1.734 s | max err 1.00e-3 do range, Pearson 0.999999027 |

Tres leituras:

1. **Capacidade com um caso que nao cabe em lugar nenhum a nao ser na APU.** 81 GB de niveis
   residentes alocam na MI300A de 128 GB unificados; o lz4 reproduz a imagem bit a bit passando
   os mesmos 81 GB comprimidos a ~1.3x pelo host, e e o que roda esse caso em MI210 (64 GB),
   MI50 (16 GB) e RX 7900 XT (20 GB) quando houver no.
2. **A metrica depende de em qual imagem se mede.** Na calibracao de 4 tiros, o mesmo zfp 1e-6
   deu 6.1e-6 do range sem normalizacao e 2.1e-4 com `illumination = "both"`; na matriz de 36
   tiros, o zfp 1e-4 fica em 7.1e-3 na imagem normalizada, **pior que o time-reversal**
   (1.0e-3), enquanto no caso curto sem normalizacao (E24) ficava em 2.3e-4, melhor que o TR
   (1.6e-3). A normalizacao divide pela iluminacao e amplifica a diferenca onde a iluminacao e
   fraca (bordas e fundo). O zfp 1e-6 (8.0e-5) e o 1e-9 (8.7e-8, o numero da literatura) ficam
   abaixo do TR em qualquer imagem. Para o artigo: dizer em qual imagem a fidelidade foi medida,
   e de preferencia reportar as duas (a bruta exige `filter_type = "none"` e
   `illumination = "none"` ou o build QC que escreve `partials/`; este build CI_TEST nao
   escreveu o `partials/`).
3. **Legibilidade e limitada por resolucao, nao por tempo.** Com 10 pontos por comprimento de
   onda, cada refletor tem >= 10 celulas de espessura e o cubo de 89 celulas comporta 8
   comprimentos de onda: a primeira interface aparece como uma faixa larga, a inclinada como
   uma faixa tenue (visivel no corte x-z, de z = 55 a 62), a lente nao. Uma imagem legivel pede
   150 a 200 celulas por lado, e 200^3 com registro >= 1.2 s sao > 250 GB residentes, sem
   referencia possivel. Proposta (a decidir): o store guardar so os niveis que a condicao de
   imagem le (`[imaging] step = "auto"` da k = 8 aqui), o que traz 200^3 x 1876 passos a 51 GB
   residentes e corta o custo do store 8x. A alternativa sem codigo e usar o lz4 (bit-exato por
   construcao) como referencia do caso grande.

Custo: a APU faz o residente a 1.0 s por shot; lz4 3.7x e zfp 14x na v1 sincrona (o zfp e
insensivel ao knob do SDMA, ver E25; o caminho persistente do wrapper e o item 2 da rodada 2).

### E19 (fecho 2) — a coluna MI300A e a razao que o comparativo escondia (2026-09-14)

Coluna gfx942 medida no sdumont2nd4010 (job 612492), container 7.0.1, mesmo `sdrbench-run.sh`,
30 reps, sobre os tres campos que chegaram inteiros do lunaris com sha256 identico ao do E19
(Miranda densidade e pressao, Nyx); velocity x e TTI ficam para quando o lunaris voltar
(`--only`). Dados em `experiments/sdrbench/results/run1-gfx942/`; `COMPARATIVO.md` regenerado
com as quatro GPUs.

MI300A, compressao port -> otimizado (GB/s): LZ4 pressao 11.8 -> 158 (13.5x), Nyx 13.4 -> 178
(13.3x), densidade 3.4 -> 16.3 (4.8x); cascaded 84-95 -> 339-363 (4.0x); snappy paridade (7.5,
70, 73). Descompressao: LZ4 x2.0 (pressao), x1.5 (Nyx), x0.82 (densidade); cascaded x1.3-1.6;
snappy x1.1-1.2. ZFP: mesmas razoes e PSNR das outras GPUs (o bitstream nao depende da GPU).

**A razao que o comparativo escondia.** A tabela do E19 tinha uma coluna de razao so, a do
build otimizado. Lendo os CSVs por ref: em **todas as GPUs o LZ4 otimizado perde razao no
Miranda density, o unico campo com redundancia real: 1.61 no port contra 1.41 no wave32 e 1.36
no wave64**. Nos outros campos (razao 1.00 a 1.04) e nos outros codecs nada muda, e o snappy
segue em 1.62 na densidade. O "custo de razao +0.0075 %" do E08 valia para o tamanho da tabela
sozinho, sobre fixtures sem redundancia de longo alcance; a linhagem inteira (tabela pequena
mais a reescrita do twin-scan e a claim table) troca 12 a 15 % de razao por velocidade onde ha
o que comprimir. Vai para o artigo como ressalva na tabela (razao port -> otimizado) e no texto;
`comparativo.py` agora imprime as duas razoes. Item para a rodada 2: medir a razao ao longo da
linhagem no Miranda density (qual peca paga o quanto) e ver se a tabela de 256 ou 512 entradas
recupera parte sem perder a vazao.

### E26 (cont.) — a mesma matriz na imagem bruta, e o que a metrica "fracao do range" esconde (2026-09-14)

`gate6-imagem.sh` com `ILLUM=none FILTER=none` (prefixo `m6raw_`, mesmos inputs, so a formacao
da imagem muda: sem normalizacao pela iluminacao e sem Laplaciano; o mute de 10 planos fica).
Razoes neste caso (log do store): lz4 1.21x; zfp 1e-4 3.90x, 1e-6 3.75x, 1e-9 3.41x. Bound relativo a
amplitude de pico nos receptores: 1e-4 = 1.5 % do pico aqui, 1.1 % no caso med do E24 (a
escala do campo e parecida nas duas fixtures).

| forward de | imagem normalizada + Laplaciano | imagem bruta (correlacao) |
|---|---|---|
| lz4 | bit-exata | bit-exata |
| zfp 1e-4 | 7.07e-3 do range, Pearson 0.999850 | 1.40e-2 do range, Pearson 0.999710 |
| zfp 1e-6 | 8.02e-5, Pearson 0.99999999 | 3.42e-4, Pearson 0.99999994 |
| zfp 1e-9 | 8.70e-8, Pearson 1.000000000 | 3.51e-7, Pearson 1.000000000 |
| time-reversal | 1.00e-3, Pearson 0.99999903 | 2.66e-3, Pearson 0.99999146 |

Leituras:

1. **A ordem entre zfp e time-reversal e a mesma nas duas imagens**: 1e-4 fica acima do TR
   (7x e 5x), 1e-6 fica abaixo (12x e 8x), 1e-9 muito abaixo. O que muda com a formacao da
   imagem e o valor, nao o veredito. E o veredito difere do caso curto do E24 (onde 1e-4
   ficava abaixo do TR): com 2.5x mais passos e o dobro de tiros, o erro limitado por nivel
   acumula mais na correlacao, e o TR, que e determinista, nao piora na mesma proporcao.
2. **"Fracao do range" depende do mute.** No E24 (sem mute) o range era dominado pela marca da
   fonte, o que encolhe qualquer erro relativo; aqui o mute tira a marca e o range e o dos
   refletores. A metrica so e comparavel entre casos com a mesma formacao de imagem. Para o
   artigo: fixar uma formacao (bruta, com o mute declarado), reportar max|err|/range e Pearson
   lado a lado, e dizer que o bound e absoluto no campo (1e-4 = 1.5 % do pico registrado).
3. **Para o caso de uso, a tolerancia que a literatura cita (1e-6 a 1e-9 relativos) e a que
   sustenta a claim**: 1e-6 ja fica abaixo do TR em qualquer imagem a 3.75x de razao; 1e-9 a
   3.41x e indistinguivel (Pearson 1.000000000). 1e-4 (3.90x) nao e mais barato o bastante para
   justificar ficar acima do TR: afrouxar o bound mil vezes (1e-9 -> 1e-6) rende so 3.41x ->
   3.75x, e mais cem vezes (-> 1e-4) so 3.90x; o zfp fixed-accuracy em campo suave satura
   perto de 4x nesta grade.

Custo (imagem bruta, sem filtro): residente 0.917 s, lz4 3.57 s, zfp 13.1 a 13.5 s, TR 1.66 s
por shot; a formacao da imagem nao muda o custo do store.

## E08 (fecho MI300A, 2026-09-14) — Varredura da tabela por repetição na MI300A, no ponto herdado

Fecha a coluna gfx942 da varredura da tabela de hash com o protocolo da tese: commit `f3e70b7`
(`feat/ht-size-override`, o port herdado mais o knob `ARCTO_LZ4_MAX_HASH_TABLE_SIZE`), nove
tamanhos (16384 a 64 entradas) em dois chunks (64 KiB e 8 KiB), **30 repetições cruas, cada
uma um processo** (`-w 3 -i 1 -x 512`; o benchmark desse commit não tem saída por repetição),
entrada `tti_rsf_64x64x64_t050.bin` x512 (527 MB, TTI denso, razão 1.00), container 7.0.1 no
`sdumont2nd4010` (job 612492). 540 CSVs, zero falhas, `.err` vazios. Dados em
`ht-occupancy/campaign-mi300a-2026-09-14-htsweep/runs/` (README e `provenance.txt` lá).

| tabela | 64 KiB: mediana GB/s (IQR) | 8 KiB: mediana GB/s (IQR) |
|---|---|---|
| 16384 (herdado) | 13.17 (13.13–13.20) | 16.98 (16.96–17.03) |
| 4096 | 14.32 (14.29–14.35) | 17.37 (17.34–17.41) |
| 1024 | 15.98 (15.93–16.01) | 19.02 (19.00–19.06) |
| 256 | 17.39 (17.30–17.43) | 21.20 (21.17–21.24) |
| 64 | 17.68 (17.61–17.70) | 21.68 (21.64–21.70) |

Leitura: na MI300A o tamanho da tabela sozinho vale **1.34x** a 64 KiB e **1.28x** a 8 KiB
(razão inalterada em 1.00), e a curva não tem joelho marcado: sobe suave até 256 e satura.
Isso confirma, com 30 repetições e IQR de 0.05 GB/s, o que o E18 tinha com 5: no ponto
herdado a MI300A é pouco sensível à tabela (o E18 dá 13.37 herdado e 18.15 com tabela + LDS),
porque o gargalo do port nessa GPU não é a tabela contra o L1 (32 KB por CU, tabela de 32 KB
cabe), e o salto de 13 para 147 GB/s vem da tabela de reivindicação em LDS (E07) e da
reescrita do twin-scan (E04). Contraste com as GPUs de L1 menor: MI210 (16 KB) 26x, MI50 4.4x,
RX 7900 XT (32 KB, wave32) 4.5x no mesmo knob. Consumidor: `pdp2027/data/ht_sweep_chunks.csv`
(arch gfx942) e a figura `opt_1-1b_sweep_chunks`.

## E27 — Passo 5: o store guarda só os níveis que a condição de imagem lê (2026-09-14)

Mudança em `AdjointRTMGPU.cpp` (mamute 80617d2a sobre 4e7f7b07): o store nasce no primeiro
`forward()` (o `[imaging] step` é instalado depois do construtor), com `(ns-1)/step + 1`
slots, e o nível ti vive no slot `ti/step`; o forward só guarda quando `ti % step == 0`, que é
exatamente quando o backward lê. Nenhuma chave nova, nenhuma mudança no store. Predição do
commit: com step 1 nada muda; com step 8 a imagem é a mesma do build velho, que guardava todos
os níveis e lia um a cada oito.

Gate na MI300A (`gate7-stride.sh`, `HSA_ENABLE_SDMA=0`, resultados em
`mamute-arcto/results/stride-mi300a/`):

| gate | caso | store | novo contra | veredito | s/shot velho | s/shot novo |
|---|---|---|---|---|---|---|
| G1 | quick, step 1 | none | `m4f_quick_none` (4e7f7b07) | **byte-idêntico** | 0.142 (E25) | 0.158 |
| G1 | quick, step 1 | lz4 | `m4f_quick_lz4` | byte-idêntico | 0.966 | 1.059 |
| G1 | quick, step 1 | zfp 1e-6 | `m4f_quick_zfp1e-6` | byte-idêntico | | 1.900 |
| G2 | med, step 8 | none | build velho, mesmo step | byte-idêntico (76 de 601 níveis) | 0.392 | 0.370 |
| G2 | med, step 8 | lz4 | build velho, mesmo step | byte-idêntico; `VERIFY`: 76 níveis, 0 divergências por tiro | 1.301 | 3.582 (com VERIFY ligado) |
| G2 | med, step 8 | zfp 1e-6 | build velho, mesmo step | byte-idêntico | 5.162 | **1.125** |

Leitura: (1) o regime antigo é intocado (G1 byte a byte, inclusive o zfp); (2) com step 8 o
store cai para 1/8 dos níveis e a imagem não muda um byte, porque o backward nunca leu os
outros sete; (3) o custo do store cai junto: o zfp no med vai de 5.16 para 1.13 s/shot (o
residente é 0.37), ou seja, o sobrecusto do codec cai 4.6x por guardar 8x menos níveis; o lz4
novo mediu com `MAMUTE_CKPT_VERIFY=1` (cópia host e comparação byte a byte por nível), então
seu tempo não é comparável. A memória do store no med cai de 32.3 GB para 4.1 GB.
Consequência: o caso de imagem de 200³ (300³ com halo, 216 MB por nível, T 2.4 s, dt 0.8 ms,
step auto = 8, 376 níveis, 81 GB) cabe na APU como referência residente, e todos os stores
comprimidos também. Lançado em seguida (`gate6-imagem.sh` com `STEP=auto`, prefixo `m8`).

## E28 — O caso de imagem: 200³ com stride na MI300A, imagem migrada e matriz completa (2026-09-14)

Primeiro caso que só existe por causa do passo 5 (E27): interior 200³, dx 12.5 m (2.49 km de
lado, ~14 comprimentos de onda a 12 Hz contra 8 no 89³), T 2.4 s, dt 0.8 ms (3001 passos),
Ricker 12 Hz, 36 tiros (6×6), 3025 receptores, iluminação "both", Laplaciano, mute de 10
planos, `[imaging] step = "auto"` = 8 → **376 de 3001 níveis guardados**, 77.66 GB por tiro no
store (o mesmo envelope do E26). Sem o stride seriam 620 GB. `gate6-imagem.sh` com
`STEP=auto MAM=build_s5` (mamute 80617d2a), `HSA_ENABLE_SDMA=0`, sdumont2nd4010 (job 612492),
prefixo `m8`; calibração com 4 tiros (`m8c_`) antes. Resultados em
`mamute-arcto/results/caso-imagem-mi300a/` (imagens de 32 MB fora do git; logs, tomls,
métricas e figuras dentro). Modeling dos 36 tiros: 119 s.

| store | razão | s/shot mediana (IQR, 36 tiros) | imagem migrada (normalizada + Laplaciano) |
|---|---|---|---|
| residente (81 GB) | | 6.57 (6.56–6.57) | referência |
| lz4 | 1.14 | 7.83 (7.68–7.93) | **bit-exata** |
| zfp 1e-4 | 3.91 | 21.73 (21.70–21.76) | 9.9e-3 do range, Pearson 0.99987 |
| zfp 1e-6 | 3.68 | 22.51 (22.39–22.60) | 1.34e-4 do range, Pearson 0.99999998 |
| zfp 1e-9 | 3.23 | 22.72 (22.69–22.77) | 1.50e-7 do range, Pearson 1.000000000 |
| ckpt exato, borda random | | 7.85 (7.84–7.85) | referência do TR |
| time-reversal, borda random | | 10.54 (10.54–10.55) | 2.30e-3 do range, Pearson 0.9999979 |

**Errata (14/09, noite)**: a primeira versão desta tabela trazia 3.15e-2, 4.84e-4, 5.01e-7 e
1.65e-2 para os quatro erros, lidos pelo `metrics` do `gate6-imagem.sh` com a heurística
"len % 8 == 0 → double": a imagem QC é float32 e 200³ × 4 = 32 000 000 bytes também é
divisível por 8, então o gate leu pares de floats como doubles. O E26 (89³, 2 819 876 bytes)
não caía nisso. Os valores acima vêm da releitura em float32 (numpy) das mesmas imagens; o
gate foi corrigido para decidir o tipo pela contagem cúbica de elementos.

Leituras:

1. **Custo**: com 1/8 dos níveis o lz4 custa 19 % sobre o residente (era 3.7x no E26 com
   todos os níveis) e é mais barato que o time-reversal (10.5 s). O zfp v1 segue 3.4x o
   residente: são 376 chamadas síncronas por tiro a ~40 ms cada, o item 2 da rodada 2
   (caminho zfp persistente) continua sendo o de maior retorno na APU.
2. **Fidelidade contra o TR**: o veredito do E26 se repete: com a mesma razão bound/pico do
   registro (1e-4 = 1.52 % do pico de |dobs| aqui, 1.5 % no E26), zfp 1e-4 fica acima do TR
   (9.9e-3 contra 2.3e-3), zfp 1e-6 fica **17x abaixo** do TR e 1e-9 é numericamente
   idêntico. Os erros relativos sobem 1.4x a 1.7x em relação ao 89³ para o mesmo bound, e o
   TR piora 2.3x (3001 passos de reconstrução em vez de 1501). Métrica mais estável que a
   fração do range (que depende do mute, ver E28 cont.): RMSE relativo ao RMS da imagem,
   zfp 1e-6 2.2e-4, TR 2.1e-3.
3. **Memória**: o store comprimido em host pinado fica em 79 GB (lz4) e 103 GB de RSS (zfp,
   pool de pior caso), contra 81 GB residentes no device: na APU nenhum reduz a pegada (nota
   do passo 5 no DESIGN). O que o caso demonstra é a viabilidade do residente como referência
   bit-exata num tamanho legível, e que a mesma execução excede os 64 GB da MI210 e os 20 GB
   da RX 7900 XT em residente.
4. **Imagem**: a energia da imagem normalizada cai 200x com a profundidade (RMS por plano:
   1.0 logo abaixo do mute, 0.06 a 0.09 entre 10 % e 35 %, 0.003 a 0.005 na zona da interface
   inclinada, 55 % a 70 %), então sem ganho de exibição só a primeira interface aparece, como
   no E26. Com ganho por profundidade (cada plano dividido pelo RMS da referência naquele
   plano, o mesmo ganho nos três painéis) e mute de exibição de 10 %, **as três estruturas
   aparecem**: a interface plana a 30 %, a lente a 35 % a 45 % e a interface inclinada de 55 %
   a 70 %, com o mergulho visível; o painel ZFP 1e-6 é indistinguível a olho e a diferença
   (2e-3 do range com ganho) concentra-se no fundo, onde o ganho é maior. Figuras
   `fig_rtm_images_big[_1e-9]` (sem ganho) e `fig_rtm_images_big_gain[_1e-9]` (com ganho) no
   pdp2027. O ganho é escolha de exibição, comum em RTM; a métrica segue sendo a da imagem
   sem ganho.

## E19 (fecho 3, 2026-09-14) — SDRBench na MI300A: os dois campos que faltavam

Miranda velocity x e o TTI wavefield chegaram ao SDumont via a máquina local (lunaris→local a
menos de 1 MB/s; sha256 conferidos contra o MANIFEST do lunaris: velocity x
`a33607c8…`, TTI `f246fcff…`) e rodaram com o mesmo `sdrbench-run.sh --only "velocityx|tti"`
(30 reps, dois refs, `sdumont2nd4010`, container 7.0.1). Coluna gfx942 agora com os cinco
campos, `results/run1-gfx942/` e `COMPARATIVO.md` regenerado.

| campo | codec | comp base → otim (GB/s) | decomp base → otim |
|---|---|---|---|
| velocity x | lz4 | 11.8 → 158 (13.4x) | 548 → 793 |
| velocity x | cascaded | 84 → 338 (4.0x) | 454 → 1030 |
| velocity x | snappy | 70.5 → 70.9 (paridade) | 266 → 332 |
| TTI | lz4 | 12.3 → 171 (13.9x) | 288 → 403 |
| TTI | cascaded | 98.6 → 339 (3.4x) | 429 → 619 |
| TTI | snappy | 69.2 → 69.7 (paridade) | 235 → 270 |

Mesmo quadro dos três primeiros campos: LZ4 13x, cascaded 3.4x a 4x, snappy no mesmo lugar
(a rodada do snappy foi de descompressão), razões inalteradas (velocity x 1.00, TTI 1.04).

## E19 (fecho 4, 2026-09-14) — SDRBench na MI300X (vianden-1, Grid'5000, kadeploy)

Quinta GPU da matriz: MI300X (gfx942 discreta, 8 aceleradores no nó, 192 GB HBM3 cada),
`vianden-1` reimageada por kadeploy (Ubuntu 24.04, ROCm 7.0.1 no host, DKMS 6.14.14, sudo), o
mesmo container 7.0.1 e o mesmo `sdrbench-run.sh` (5 campos, dois refs, 30 reps, GPU 1,
enquanto a linhagem rodava na GPU 0). Oito minutos de parede. Resultados em
`sdrbench/results/run1-mi300x/`, `COMPARATIVO.md` com as cinco GPUs; no `prepare_data.py` a
chave é `mi300x` porque MI300A e MI300X partilham o `gfx942`.

| campo | codec | comp base → otim (GB/s) | decomp base → otim |
|---|---|---|---|
| density | lz4 | 3.22 → 17.6 (5.5x; razão 1.61 → 1.36) | 30.5 → 26.8 |
| pressure | lz4 | 11.7 → 182 (15.5x) | 418 → 1008 |
| velocity x | lz4 | 11.8 → 181 (15.3x) | 600 → 1133 |
| nyx | lz4 | 13.6 → 258 (18.9x) | 773 → 1123 |
| TTI | lz4 | 12.3 → 166 (13.5x) | 309 → 467 |
| pressure | cascaded | 118 → 373 (3.2x) | 959 → 1357 |
| nyx | cascaded | 120 → 405 (3.4x) | 957 → 1406 |
| pressure | snappy | 79.5 → 79.2 (paridade) | 359 → 406 |

Leitura: o mesmo quadro da MI300A com magnitudes um pouco maiores (LZ4 15x a 19x contra 13x;
cascaded 3.2x a 3.4x; snappy paridade na compressão e +13 % a +40 % na descompressão), a
mesma perda de razão do LZ4 no density (1.61 → 1.36, wave64) e o mesmo teto de ~400 GB/s no
cascaded. A MI300X descomprime mais rápido que a MI300A em tudo (HBM3 discreta contra a
memória unificada da APU).

## E18 (fecho MI300X, 2026-09-14) — Linhagem add-one-in na quinta GPU

`vianden-1` (MI300X, gfx942 discreta), kadeploy + container 7.0.1, `commit-sweep.sh` com os sete
commits do E18, 30 reps, GPU 0, 16 minutos de parede. Dados em
`ht-occupancy/campaign-mi300x-2026-09-14-lineage/`.

| estágio | commit | MI300X (mediana, GB/s) | MI300A (E18) |
|---|---|---|---|
| herdado | 1cea1b3 | 13.20 | 13.37 |
| + tabela + LDS (O1+O2) | 4d49ad2 | 20.20 (1.53x) | 18.15 |
| + twin-scan (E04) | 39768fb | 31.44 (1.56x) | 29.67 |
| + tabela de reivindicação em LDS (E07) | 46eac67 | **227.5 (7.2x)** | 147.6 |
| + E05 | 210e52a | 225.6 | 151.6 |
| curado (E02+E05, portão) | 35a6442 | 261.6 (1.16x) | 175.1 |
| tip | 062800d | 262.6 | 174.8 |

Ganho total 19.9x (MI300A 13.1x). A forma da curva é a mesma da MI300A, degrau grande na
tabela de reivindicação em LDS; a MI300X sobe mais no fim (curadoria +16 % contra +19 % na
APU, mas de um patamar mais alto) e termina 1.5x acima da MI300A, coerente com a HBM3
discreta contra a memória unificada. Portão de bytes exatos: idêntico ao E18 (o `!!` no
synth_binary é a diferença conhecida de 9 KB entre o herdado e a linhagem, presente em todas
as GPUs).

## E28 (cont., 2026-09-14) — Variante com mute maior e fonte mais funda

A pedido do usuário, o mesmo caso com mute de 30 planos (375 m, 15 %) e fonte a 10 células
(125 m) em vez de 1 (`SRCZ=10`, novos parâmetros do gerador), prefixo `m9`, matriz completa
de 36 tiros (cadeia rodou de 17:47 a 18:52 no job 612492, que terminou às 19:53 por walltime
de 9 h). Custo por tiro igual ao m8. Fidelidade (float32, numpy):

| store | max\|err\|/range | RMSE/RMS | Pearson |
|---|---|---|---|
| lz4 | 0 (bit-exata) | 0 | 1 |
| zfp 1e-4 | 2.80e-2 | 6.0e-2 | 0.99821 |
| zfp 1e-6 | 4.90e-4 | 7.6e-4 | 0.9999997 |
| zfp 1e-9 | 4.44e-7 | 7.7e-7 | 1.000000000 |
| time-reversal | 2.58e-3 | 2.5e-3 | 0.999997 |

Leitura: (1) os erros absolutos são os mesmos do m8 (3.7e-5 contra 3.8e-5 no 1e-6), mas o
range da imagem cai 3.8x (o mute tirou a faixa rasa mais forte), então a fração do range
sobe 3.7x: confirma que **a fração do range não é métrica comparável entre mutes**; o RMSE
relativo ao RMS e o Pearson são. (2) O veredito zfp × TR não muda: 1e-4 acima, 1e-6 abaixo
(5x aqui, 17x no m8), 1e-9 idêntico. (3) Legibilidade: com ganho por profundidade as duas
variantes mostram as três estruturas; a fonte funda deixa a interface inclinada um pouco
mais nítida e a faixa rasa some, mas o ganho de exibição é o que faz a diferença, não o mute
nem a profundidade da fonte. Figuras `fig_rtm_images_big2[_gain][_1e-9]`. Para o artigo: o
m8 (fonte na superfície, geometria convencional) com ganho de exibição.

## E18 (fecho MI300X, PMC, 2026-09-15) — Contadores nos quatro estados na quinta GPU

Segunda janela na `vianden-1` (kadeploy; contadores funcionam sem ajuste, ao contrário do
lunaris). `rocprofv3` do container 7.0.1, kernel `lz4CompressBatchKernel`, soma sobre os
dispatches, entrada densa x64 e chunk 64 KiB como no E18. Dados em
`ht-occupancy/campaign-mi300x-2026-09-14-pmc/`.

| estado | TCP_TCC_READ_REQ | TCP_TOTAL_CACHE_ACCESSES | L1→L2 | TCC_HIT / MISS | GRBM_COUNT (ciclos) |
|---|---|---|---|---|---|
| herdado (1cea1b3) | 1.93e8 | 3.60e8 | **54 %** | 2.31e8 / 8.07e7 | 4.20e8 |
| + tabela + LDS (4d49ad2) | 1.91e6 | 8.43e7 | 2.3 % | 2.93e6 / 2.83e6 | 4.00e8 |
| + claim em LDS (46eac67) | 1.91e6 | 8.34e7 | 2.3 % | 2.90e6 / 2.86e6 | 4.51e7 |
| curado (35a6442) | 1.96e6 | 8.40e7 | 2.3 % | 2.96e6 / 2.97e6 | 4.17e7 |

Leitura: a assinatura do E18 se repete na MI300X: dimensionar a tabela derruba o tráfego
L1→L2 em **100x** (1.9e8 → 1.9e6 requisições) e os acessos ao L1 em 4.3x; mas na CDNA3 isso
sozinho quase não muda os ciclos do kernel (4.2e8 → 4.0e8 neste regime x64), porque o tempo
está no twin-scan e na reivindicação de matches, não no cache: os ciclos só caem 9x quando a
tabela de reivindicação vai para LDS (E07), com o tráfego de cache já resolvido. É o mesmo
desacoplamento visto na MI300A (E18) e o oposto da MI210, onde o cache é o gargalo. Os
contadores do herdado na MI300A (E18: 3.9e8 / 7.5e8, 52 %) têm a mesma fração L1→L2 com o
dobro das contagens (dup diferente ou agregação por XCD), o que não muda a leitura.

## E29 — Passo 6: o store em disco e o codec raw, gate no med (2026-09-14/15)

mamute 7458158b: `gpu_ckpt_place = disk` (chunks compactados no device por kernel OMP-offload,
anel de 4 slots pinados, thread escritora com `pwrite`, leitura com `pread` direto para o
layout compacto, `fdatasync` + `POSIX_FADV_DONTNEED` antes da primeira leitura) e
`gpu_ckpt_compress = raw` (mesmo caminho sem codec, em host ou disco). O nó desta vez foi o
sdumont2nd4008, que só tem ROCm 6.3.3 nativo: build e execução inteiros no container 7.0.1
(`s6-chain-c.sh`), com o arcto 5c60be3 compilado no container. Med, 601 níveis, 32.3 GB por
tiro, 20 tiros, arquivo no home (Lustre). Resultados em `mamute-arcto/results/disco-mi300a/`.

| caso | imagem | s/shot mediana (IQR) | disco por tiro (mediana) |
|---|---|---|---|
| residente | referência | 0.41 (0.41–0.41) | |
| raw em host | **byte-idêntica** | 0.48 (0.48–0.48) | |
| lz4 em host | byte-idêntica | 1.58 (1.56–1.62) | |
| raw em disco | **byte-idêntica** | 53.9 (53.7–54.6) | 31.5 GB escritos em 22.7 s (1.49 GB/s), lidos em 22.1 s (1.53 GB/s) |
| lz4 em disco, VERIFY ligado | byte-idêntica, 601 níveis verificados, 0 divergências | 76.6 (76.1–77.3) | 25.1 GB em 18.5 s (1.46 GB/s), lidos em 18.1 s (1.49 GB/s) |
| snappy em disco | byte-idêntica | 48.2 (47.8–48.8) | 25.1 GB em 18.7 s (1.44 GB/s), lidos em 17.7 s (1.53 GB/s) |

Leituras:

1. **Correção**: os cinco caminhos novos reproduzem a imagem residente byte a byte, e o
   VERIFY do lz4 em disco confere os 601 níveis por tiro. O anel de 4 slots (216 MB pinados)
   e o working set de device de 269 MB substituem o pool de 32 GB do placement em host: no
   disco o custo de memória do store é constante, independe de `ns`.
2. **Custo, no Lustre a 1.5 GB/s**: o disco domina e a compressão sem perdas compra pouco,
   porque a razão no campo denso é 1.26: raw 45 s de E/S por tiro, lz4 e snappy 36 s (20 %
   a menos, proporcional aos bytes). O resto do tempo (9 s no raw, 12 s no snappy) é D2H/H2D,
   sincronização por nível e o `fdatasync`. O lz4 em disco leva 76 s só porque o VERIFY
   copia e compara 32 GB por tiro no host; sem VERIFY fica como o snappy.
3. **O que o disco pede**: a razão. Com o zfp (3.7x no mesmo campo, E26/E28) a E/S por tiro
   cairia para ~12 s, abaixo do tempo de propagação em casos grandes. O zfp em disco
   (passo 6b) é o item que transforma o placement em disco de "viável" em "útil".
   Medir também num NVMe local, se o nó tiver (o Lustre do home não é o melhor caso).
4. Os tempos do residente e do lz4 em host mudaram em relação ao E24/E25 (0.41 e 1.58 contra
   0.39 e 1.30 no 4010): nó, ROCm 7.0.1 do container e arcto 5c60be3 (otimizado) em vez do
   `build_probe_native`; não misturar com a série anterior.

## E08 (fecho MI300X, 2026-09-15) — Varredura da tabela por repetição na quinta GPU

Segunda janela na `vianden-1` (a primeira perdeu esta varredura com o `/tmp` do nó, ver a
lição em `campaign-mi300x-2026-09-14-htsweep/README.md`): mesmo protocolo da MI300A (E08
fecho MI300A), 540 CSVs na home, zero falhas. Dados em
`ht-occupancy/campaign-mi300x-2026-09-14-htsweep/` (`runs/`, `ratio-gate/` com os bytes
exatos por tamanho).

| tabela | 64 KiB: mediana GB/s (IQR) | 8 KiB: mediana GB/s (IQR) |
|---|---|---|
| 16384 (herdado) | 13.09 (11.92–13.20) | 17.68 (17.62–17.76) |
| 4096 | 15.07 (15.01–15.09) | 17.88 (17.79–17.96) |
| 1024 | 17.22 (16.83–17.28) | 20.40 (20.35–20.45) |
| 256 | 19.55 (19.48–19.64) | 23.32 (23.23–23.41) |
| 64 | 20.05 (19.98–20.12) | 24.23 (24.18–24.36) |

Leitura: a tabela sozinha vale **1.53x** a 64 KiB e **1.37x** a 8 KiB na MI300X (MI300A: 1.34x e
1.28x), curva suave sem joelho marcado, saturando em 256. A mesma conclusão do fecho MI300A:
na CDNA3 o gargalo do port não é a tabela contra o L1, e o salto grande vem da tabela de
reivindicação em LDS (E18 fecho MI300X: 7.2x). Uma configuração (64 KiB, 2048) tem IQR largo
(14.03–15.78), bimodal, registrada como está (o protocolo marca, não remove).

## E30 — Passo 6b: o anel de disco compartilhado e o zfp em disco (2026-09-15)

mamute a54c25b1: o anel de disco vira `GpuCkptDiskRing` (slots pinados, thread escritora,
extents por nível, leitura para o slot 0, contabilidade) usado pelo batched (chunks compactados,
evento HIP por slot) e pelo zfp (o wrapper escreve o stream direto num slot do anel, chamada
síncrona, sem evento). `gpu_ckpt_place = disk` vale para todos os codecs. Gate9 no med, 20 tiros,
container 7.0.1 no sdumont2nd4008, arquivo no NVMe local (Micron 7450, ext4), `HSA_ENABLE_SDMA=0`.
Resultados em `mamute-arcto/results/disco-mi300a/` (`s9_*`); o gate8 repetido no NVMe está em
`s8n_*`.

| caso | imagem | s/shot mediana (IQR) | disco por tiro (medianas) |
|---|---|---|---|
| residente | referência | 0.40 (0.40–0.40) | |
| raw em disco | byte-idêntica (regressão do anel) | 33.8 (33.7–33.9) | 31.5 GB: escrita 10.6 s (3.2 GB/s), leitura 12.3 s (2.8 GB/s) |
| lz4 em disco | byte-idêntica | 37.2 (37.0–38.0) | 25.1 GB: 12.3 s (2.2 GB/s), 10.0 s (2.7 GB/s) |
| zfp 1e-6 em host | 9.9e-6 do range (= E24) | 5.58 (5.56–5.58) | |
| zfp 1e-6 em disco | **byte-idêntica ao zfp em host** | 13.4 (13.3–13.5) | 8.5 GB (razão 3.76): 2.8 s (3.2 GB/s), 3.7 s (2.5 GB/s) |
| zfp 1e-4 em disco | 2.3e-4 do range (= E24) | 13.4 (13.1–13.5) | 8.2 GB (3.87) |
| zfp 1e-9 em disco | 7.4e-8 do range | 14.4 (14.1–14.7) | 9.1 GB (3.51) |

Leituras:

1. **Correção**: raw e lz4 em disco continuam byte-idênticos depois do refactor; o zfp em disco
   devolve exatamente a imagem do zfp em host no mesmo bound (mesmo codec, só muda onde o
   stream vive), e os erros por bound são os do E24.
2. **No disco a razão decide.** Com razão 1.26 o lossless não paga o codec num NVMe (lz4 37 s
   contra raw 34 s: economiza 6 GB mas gasta mais no codec e nas sincronizações por nível);
   com razão 3.8 o zfp reduz a E/S por tiro de 23 s para 6.5 s e o tiro de 34 s para 13 s,
   **2.5x mais barato que o raw em disco**. O resto do tiro do zfp (13.4 − 6.5 = 6.9 s) é o
   próprio wrapper síncrono (5.6 s no placement em host) mais ~1.3 s de sincronização: o item
   2 da rodada 2 (zfp persistente e assíncrono) continua sendo o próximo ganho grande.
3. **Memória**: com o disco, o store ocupa 4 slots pinados (216 MB no batched, 4 × max_out no
   zfp) e um working set de device de um a três níveis, independente de `ns`: é o terceiro
   nível da hierarquia (device, host, disco) com custo de memória constante.
4. **Lustre × NVMe** (gate8 nas duas): no Lustre do home a escrita fica em 1.5 GB/s e a leitura
   em 1.5 GB/s; no NVMe local 3.2 e 2.8 GB/s (medianas; o primeiro tiro no NVMe escreve a
   0.9 GB/s, cache de página fria). O raw em disco vai de 54 s (Lustre) para 34 s (NVMe).
