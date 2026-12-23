# JIT measurements

## Tier-up compile time by pass

What `petieruptest` compiles at run time: the loops of
`tests/compiler/pe/tierup/measure.nupp`, each tiered up by the program's
own compiler (`nupp.compiler.pe.tierup`) running as bytecode, measured with
`NUPP_PE_MEASURE=1 ./bin/nupp test --case=petieruptest/measuredLoops`,
which writes `build/pe-tierup-measure.md`.

- Host: Apple M5 Pro, 18 cores, 48 GB, macOS 26.7.4, arm64. Other work ran
  on the machine throughout (load average 10 to 16), so absolute times move
  between runs by up to about 1.5x; the before and after runs alternated.
- Before: `77ee62c29` (`core-dev` at `452dbe23f`) with this change's
  measurement code and the allocator as it was. After: this change.
- Runs: two pairs, before then after, 03:06 to 04:14 CST on 2026-12-15.
  Each run takes the least of three program runs for each number. The
  tables below are the second pair; the first pair is summarized after them.
- Pass times are processor milliseconds of one compile. `build` is the
  graph made from the handlers' graphs, the named passes after it are the
  graph stage's optimizing passes, then the owned backend's `lower`,
  `allocate` (`nupp.compiler.s0.allocate`) and `select`. `instructions` is
  the machine IR instructions the allocator was given, and `code` the words
  of the compiled loop and a hash of them.

The allocator was the longest pass on `toggle`, `moves` and `branchy`
and second on the rest. Two parts of it grew faster than the code:
choosing a register compared a value's live ranges with those of every
value already in the register, each pair of ranges against each other, and
finding the blocks each back edge spans and the block that defines each
value scanned every block. Each register now keeps what it holds by block
in order, so a value is checked only against the ranges it could meet, a
value stops looking once a register gives it the best score it can have,
and the spans and blocks are found in one pass each. The allocations are
unchanged: every loop compiles to the same words, with the same hash,
before and after.

### Before
| loop | iterations | interpreted ns | tiered ns | tiered, integers ns | interpreted / tiered | compile ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| branchy | 3000000 | 16.11 | 5.29 | 3.99 | 3.05 | 579 |
| floats | 3000000 | 20.00 | 7.41 | 19.99 | 2.70 | 697 |
| moves | 3000000 | 14.09 | 3.65 | 3.44 | 3.86 | 824 |
| narrow | 3000000 | 17.73 | 5.68 | 3.84 | 3.12 | 890 |
| sum | 3000000 | 15.31 | 3.95 | 3.17 | 3.88 | 594 |
| sums | 3000000 | 78.59 | 78.24 | 100.33 | 1.00 | 1104 |
| toggle | 3000000 | 11.05 | 3.65 | 2.89 | 3.03 | 610 |

| pass | branchy | floats | moves | narrow | sum | sums | toggle |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| instructions | 1411 | 1546 | 1946 | 1555 | 1223 | 1555 | 1706 |
| allocate | 121.56 | 127.42 | 228.73 | 137.40 | 90.91 | 135.78 | 171.56 |
| bits | 107.31 | 151.22 | 156.27 | 165.65 | 102.82 | 156.34 | 127.96 |
| prune | 28.05 | 31.37 | 42.08 | 30.14 | 24.36 | 27.85 | 38.04 |
| promote | 32.44 | 30.35 | 30.73 | 35.33 | 25.45 | 34.22 | 21.42 |
| decide | 27.60 | 29.20 | 39.57 | 28.48 | 21.00 | 27.33 | 31.01 |
| number | 22.73 | 21.17 | 26.07 | 22.06 | 23.89 | 24.70 | 24.49 |
| build | 22.86 | 23.20 | 20.67 | 23.43 | 20.23 | 24.61 | 19.30 |
| lower | 16.68 | 23.10 | 26.35 | 16.52 | 12.75 | 16.68 | 24.66 |
| literals | 13.31 | 13.58 | 21.97 | 13.98 | 10.89 | 14.28 | 18.38 |
| thread | 13.11 | 11.81 | 15.79 | 13.71 | 9.09 | 12.12 | 16.21 |
| parameters | 10.06 | 9.41 | 19.64 | 10.13 | 6.91 | 10.03 | 15.22 |
| select | 9.24 | 9.31 | 16.61 | 9.95 | 7.88 | 9.63 | 15.05 |
| sink | 6.29 | 7.30 | 13.44 | 6.86 | 4.54 | 7.11 | 12.27 |
| disjoin | 6.04 | 6.55 | 13.29 | 7.31 | 4.08 | 6.98 | 13.53 |
| hoist | 4.81 | 9.14 | 4.99 | 8.81 | 4.82 | 8.30 | 4.03 |
| merge | 4.48 | 5.17 | 5.11 | 4.58 | 3.78 | 4.39 | 4.68 |
| split | 3.07 | 3.06 | 3.12 | 3.08 | 2.52 | 3.69 | 2.73 |
| choose | 1.63 | 1.64 | 1.95 | 1.66 | 1.36 | 1.57 | 1.81 |
| rotate | 1.20 | 0.86 | 0.86 | 0.65 | 1.19 | 0.64 | 0.85 |
| unnegate | 0.87 | 0.87 | 0.93 | 0.86 | 0.70 | 0.82 | 0.98 |
| peel | 0.37 | 0.39 | 2.00 | 0.39 | 0.34 | 0.36 | 1.91 |
| forward | 0.63 | 0.64 | 0.74 | 0.68 | 0.54 | 0.64 | 0.67 |
| vectorize | 0.35 | 0.38 | 0.51 | 0.36 | 0.31 | 0.35 | 0.57 |
| carry | 0.07 | 0.12 | 0.13 | 0.10 | 0.06 | 0.08 | 0.14 |
| orient | 0.04 | 0.04 | 0.06 | 0.04 | 0.04 | 0.04 | 0.07 |
| longest | allocate | bits | allocate | bits | bits | bits | allocate |
| code | 765 words, 25f7f4be | 848 words, 93dd24bb | 1382 words, 75b5d1b0 | 838 words, 181e16e6 | 720 words, 3aae75c0 | 838 words, 5f3bbfc0 | 1214 words, cea14b4a |

| bytecode instructions | instructions | allocate ms | allocate us per instruction | compile ms |
| ---: | ---: | ---: | ---: | ---: |
| 6 | 1189 | 93.27 | 78.44 | 397.53 |
| 11 | 2438 | 339.46 | 139.24 | 1281.92 |
| 21 | 4883 | 1401.67 | 287.05 | 4785.24 |
| 41 | 9421 | 4301.28 | 456.56 | 11626.24 |
| 81 | 18509 | 16419.69 | 887.12 | 34637.83 |

### After
| loop | iterations | interpreted ns | tiered ns | tiered, integers ns | interpreted / tiered | compile ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| branchy | 3000000 | 18.64 | 4.88 | 3.73 | 3.82 | 548 |
| floats | 3000000 | 22.09 | 7.69 | 19.64 | 2.87 | 644 |
| moves | 3000000 | 14.41 | 4.23 | 3.02 | 3.41 | 785 |
| narrow | 3000000 | 21.27 | 6.24 | 3.80 | 3.41 | 641 |
| sum | 3000000 | 15.88 | 4.78 | 3.19 | 3.32 | 476 |
| sums | 3000000 | 115.82 | 108.53 | 87.34 | 1.07 | 652 |
| toggle | 3000000 | 12.01 | 3.86 | 3.03 | 3.11 | 602 |

| pass | branchy | floats | moves | narrow | sum | sums | toggle |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| instructions | 1411 | 1546 | 1946 | 1555 | 1223 | 1555 | 1706 |
| bits | 115.09 | 178.84 | 156.41 | 200.07 | 124.74 | 204.94 | 137.69 |
| allocate | 68.96 | 71.44 | 135.92 | 77.54 | 65.05 | 83.35 | 87.67 |
| prune | 33.22 | 35.21 | 46.66 | 40.66 | 28.17 | 38.92 | 39.34 |
| promote | 37.39 | 33.48 | 33.64 | 46.91 | 28.75 | 45.67 | 23.44 |
| decide | 30.02 | 31.45 | 40.95 | 35.88 | 27.51 | 38.43 | 33.48 |
| number | 25.03 | 26.44 | 27.14 | 30.97 | 21.08 | 27.10 | 27.00 |
| build | 24.72 | 26.35 | 23.64 | 29.84 | 22.70 | 32.40 | 21.48 |
| lower | 17.62 | 19.12 | 29.06 | 20.94 | 15.50 | 21.24 | 24.91 |
| literals | 15.43 | 15.27 | 20.86 | 18.12 | 14.43 | 18.24 | 19.53 |
| thread | 14.46 | 14.57 | 16.31 | 15.90 | 11.98 | 14.00 | 17.65 |
| parameters | 10.41 | 11.32 | 26.16 | 12.05 | 9.18 | 13.06 | 14.08 |
| select | 9.71 | 12.54 | 20.59 | 11.89 | 9.69 | 12.11 | 15.30 |
| disjoin | 6.02 | 8.43 | 14.28 | 8.86 | 5.88 | 8.12 | 13.06 |
| sink | 6.14 | 8.26 | 13.80 | 8.91 | 5.66 | 8.86 | 12.45 |
| hoist | 5.49 | 9.44 | 4.67 | 10.71 | 5.91 | 10.62 | 4.82 |
| merge | 4.79 | 5.83 | 5.14 | 5.75 | 4.33 | 5.62 | 5.17 |
| split | 3.30 | 4.55 | 3.10 | 3.90 | 2.91 | 3.95 | 3.09 |
| choose | 1.72 | 1.81 | 1.85 | 1.92 | 1.69 | 1.97 | 1.97 |
| unnegate | 0.94 | 1.04 | 0.95 | 1.13 | 0.85 | 1.19 | 1.03 |
| peel | 0.41 | 0.43 | 2.23 | 0.43 | 0.39 | 0.50 | 2.25 |
| rotate | 0.69 | 1.98 | 0.78 | 0.77 | 0.64 | 0.76 | 0.86 |
| forward | 0.70 | 0.72 | 0.70 | 0.78 | 0.68 | 0.94 | 0.86 |
| vectorize | 0.38 | 0.47 | 0.67 | 0.45 | 0.37 | 0.45 | 0.57 |
| carry | 0.12 | 0.11 | 0.15 | 0.10 | 0.08 | 0.11 | 0.16 |
| orient | 0.05 | 0.07 | 0.11 | 0.06 | 0.05 | 0.06 | 0.07 |
| longest | bits | bits | bits | bits | bits | bits | bits |
| code | 765 words, 25f7f4be | 848 words, 93dd24bb | 1382 words, 75b5d1b0 | 838 words, 181e16e6 | 720 words, 3aae75c0 | 838 words, 5f3bbfc0 | 1214 words, cea14b4a |

| bytecode instructions | instructions | allocate ms | allocate us per instruction | compile ms |
| ---: | ---: | ---: | ---: | ---: |
| 6 | 1189 | 58.66 | 49.33 | 427.97 |
| 11 | 2438 | 137.88 | 56.55 | 1285.32 |
| 21 | 4883 | 316.88 | 64.90 | 4248.94 |
| 41 | 9421 | 604.22 | 64.14 | 8432.10 |
| 81 | 18509 | 1153.22 | 62.31 | 22013.79 |

The last table of each is allocation time against code size: synthetic
loops of 1 to 16 groups of five instructions (`Add`, `Sub`, `Lt`, `Not`,
`Move`) and a jump back, compiled with the same kit. Before, the
allocator's time per instruction grew about 11x over a 16x growth in
code (78 to 887 microseconds); after, it stays between 49 and 65.

### The first pair

| | before | after |
| --- | --- | --- |
| allocate ms, `toggle` `moves` `branchy` `sum` `narrow` `floats` | 194, 286, 149, 119, 188, 195 | 91, 129, 74, 66, 81, 77 |
| longest pass | `allocate` on `toggle`, `moves`, `branchy`; `bits` on the rest | `bits` on every loop |
| allocate us per instruction, 1189 to 18509 instructions | 103 to 1129 | 52 to 75 |
| tiered ns, `toggle` `moves` `branchy` `sum` `narrow` `floats` | 4.54, 4.74, 6.18, 6.28, 8.49, 10.77 | 3.95, 4.25, 5.41, 4.92, 5.83, 8.54 |

### Compiled code

Each loop's compiled code is the same words before and after (the `code`
rows), so it runs as fast: the tiered times differ between runs only as the
machine's load did, by as much in one direction as the other.

## Graph stage compile cost

On December 17, 2026, the seven loops in the tier-up measurement ran on an
Apple M5 Pro with macOS 26.6. The compiler was `c3f7d25f3` with the generated
core call table from #901. Catalog tests ran concurrently.

```sh
NUPP_PE_MEASURE=1 ./bin/nupp test --fresh --case=petieruptest/measuredLoops
```

Each pass shows processor microseconds per machine IR instruction handed to
the allocator. The table divides the best processor time for each pass
across three runs by the instruction count for that loop.

| pass | branchy | floats | moves | narrow | sum | sums | toggle |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| instructions | 1420 | 1558 | 1175 | 1567 | 1232 | 1567 | 1718 |
| bits | 71.35 | 105.03 | 75.95 | 110.36 | 89.94 | 110.20 | 66.64 |
| allocate | 55.94 | 54.50 | 63.71 | 57.40 | 53.77 | 60.32 | 56.62 |
| prune | 23.95 | 19.65 | 22.35 | 21.90 | 19.53 | 21.32 | 20.02 |
| promote | 21.61 | 21.05 | 23.53 | 23.89 | 21.27 | 24.67 | 12.36 |
| decide | 20.16 | 19.87 | 21.80 | 21.67 | 20.33 | 20.80 | 17.04 |
| build | 14.94 | 15.68 | 13.71 | 15.69 | 16.29 | 16.73 | 10.78 |
| number | 13.22 | 14.67 | 13.19 | 13.66 | 15.34 | 14.98 | 12.34 |
| lower | 12.45 | 12.47 | 12.66 | 12.69 | 12.73 | 12.66 | 13.66 |
| literals | 8.30 | 8.55 | 8.38 | 9.21 | 8.33 | 8.77 | 8.25 |
| parameters | 8.11 | 7.87 | 9.91 | 7.96 | 7.78 | 8.36 | 8.83 |
| thread | 8.61 | 8.99 | 7.97 | 8.20 | 8.91 | 8.98 | 6.66 |
| select | 7.19 | 7.25 | 7.39 | 7.26 | 7.45 | 7.17 | 8.93 |
| hoist | 4.44 | 7.12 | 4.47 | 7.90 | 5.17 | 7.77 | 2.18 |
| disjoin | 2.70 | 2.86 | 2.82 | 2.87 | 2.85 | 2.50 | 3.92 |
| merge | 2.84 | 2.99 | 2.77 | 2.94 | 3.03 | 2.92 | 2.47 |
| sink | 2.51 | 2.50 | 2.71 | 2.57 | 2.45 | 2.58 | 3.70 |
| split | 2.18 | 2.81 | 2.50 | 2.32 | 2.37 | 2.31 | 1.84 |
| choose | 1.22 | 1.27 | 1.15 | 1.27 | 1.28 | 1.27 | 1.10 |
| unnegate | 0.61 | 0.65 | 0.58 | 0.64 | 0.67 | 0.64 | 0.53 |
| rotate | 0.48 | 0.93 | 0.48 | 0.51 | 0.53 | 0.50 | 0.48 |
| peel | 0.29 | 0.32 | 0.28 | 0.30 | 0.33 | 0.30 | 1.12 |
| forward | 0.43 | 0.46 | 0.42 | 0.45 | 0.46 | 0.45 | 0.37 |
| vectorize | 0.27 | 0.31 | 0.26 | 0.65 | 0.30 | 0.61 | 0.34 |
| carry | 0.05 | 0.06 | 0.05 | 0.06 | 0.06 | 0.06 | 0.07 |
| orient | 0.04 | 0.03 | 0.03 | 0.04 | 0.03 | 0.04 | 0.04 |

## Graph stage on the VM workloads

On December 17, 2026, the Apple M5 Pro ran the six workloads from
[workloads.bench.nupp](../vm/workloads.bench.nupp) at scale 1. One bundle
built at `ebaadd374` ran with the graph tier on and off. Both modes ran the
same workload twice to warm up, and the tiered mode processed pending
compile requests between those runs. The warmup finished before the
runner's seven timed rounds. Local compiler tests ran during part of the
measurement. The tier-up kit used the same 15 opcode handler graphs as
[petieruptest.lua](../../tests/compiler/pe/petieruptest.lua).

The benchmark runner interleaved 12 pairs per case using the `--against`
protocol, seed 2334 and a 2% equivalence margin. Checksums matched in every
fork. Separate tiered runs with runtime counters recorded the number of
published loops for each case.

| Workload | Checksum | Interpreted median (ms) | Tiered median (ms) | Paired mean ratio | Verdict | Published loops |
| --- | ---: | ---: | ---: | ---: | --- | ---: |
| fib | 832040 | 154.00 | 154.51 | 1.002 | unchanged | 0 |
| loops | 761038 | 7739.42 | 7445.35 | 0.960 | improved | 1 |
| tables | 487886131 | 248.28 | 210.65 | 0.831 | improved | 2 |
| strings | 5281858 | 415.29 | 413.71 | 1.004 | unchanged | 0 |
| records | 800000 | 305.79 | 318.53 | 1.031 | inconclusive | 0 |
| closures | 499892 | 259.52 | 268.43 | 1.024 | inconclusive | 0 |

`records` and `closures` missed the noninferiority check. The runtime
recorded 163,230,453 compiled entries for `loops` and 35,999,982 for `tables`.

## Warm Graph Stage loop tier-up

On December 17, 2026, the Apple M5 Pro ran the same six workloads at scale
1 with compiler bundle `b3315ed915a3`, reproduced by the pinned self-build.
The runner interleaved 12 pairs per workload with seed 2334 and a 2%
practical margin. Both modes ran the same bundle and the same two warmups.
The tier processed compile requests between warmups. No compiler tests ran
on the host during measurement.

| Workload | Checksum | Interpreted median (ms) | Tiered median (ms) | Paired ratio | Interval | Verdict | Published loops | Poll CPU (ms) |
| --- | ---: | ---: | ---: | ---: | --- | --- | ---: | ---: |
| fib | 832040 | 136.18 | 137.47 | 1.003 | 0.996–1.011 | unchanged | 0 | 389.6 |
| loops | 761038 | 7380.76 | 7256.68 | 0.982 | 0.979–0.985 | inconclusive | 1 | 1786.0 |
| tables | 487886131 | 207.90 | 187.36 | 0.904 | 0.894–0.917 | improved | 2 | 916.7 |
| strings | 5281858 | 391.06 | 392.06 | 1.002 | 0.997–1.006 | unchanged | 0 | 399.2 |
| records | 800000 | 207.70 | 221.23 | 1.056 | 1.046–1.072 | regressed | 0 | 498.8 |
| closures | 499892 | 235.44 | 244.61 | 1.033 | 1.025–1.041 | regressed | 0 | 430.4 |

Every checksum matched. The two regressions occurred with tier-up enabled
and no native loops published. At the measured medians, `loops` recovers
the poll's CPU time after about 15 repetitions and `tables` after about 45.
The poll includes rejected requests and code publication.

The refused-header fast path reduced `Jmp`, `JmpIf`, and `JmpIfNot` by
three ARM64 instructions each, for 11,015 words across all 39 handlers
against the original 11,227. In a follow-up run, the benchmark released
the decoded kit after publication and collected before the second warmup
in both modes. For `records`, the extra live heap at guest exit fell from
5.7 MB to 1.3 MB. Individual 12-pair reruns classified `closures` as
unchanged (ratio 1.003, interval 0.996–1.010) and `records` as inconclusive
(ratio 1.019, interval 1.008–1.031). Neither published a native loop.
Repeating `records` with 24 pairs gave a ratio of 1.021 (interval 1.013–1.031).
In a separate four-pair pilot, adding `GetIdx` to the tier-up kit published
five loops, spent about 23 CPU seconds polling, and gave a ratio of 1.124
on `records`. The control used the original 15 handler graphs.

The next build (`d741cecf2187`) declined loop-free graphs before optimization.
The benchmark drained setup requests before either workload warmup, released
the tier-up kit after publication, and collected in both modes before the
second warmup. The full run interleaved 12 pairs per workload on a quiet
host. Every fork used program bundle `38bf70b0a366`, and the tiered forks
used kit `50df6daadd76`. The table reports the timed rounds after warmup.

| Workload | Checksum | Interpreted median (ms) | Tiered median (ms) | Paired ratio | Interval | Verdict | Published loops | Poll CPU (ms) |
| --- | ---: | ---: | ---: | ---: | --- | --- | ---: | ---: |
| fib | 832040 | 137.28 | 137.38 | 0.999 | 0.995–1.003 | unchanged | 0 | 0.0 |
| loops | 761038 | 7410.27 | 7267.89 | 0.981 | 0.980–0.983 | inconclusive | 1 | 1392.1 |
| tables | 487886131 | 206.49 | 184.69 | 0.895 | 0.885–0.904 | improved | 2 | 532.4 |
| strings | 5281858 | 395.54 | 395.38 | 0.997 | 0.991–1.005 | unchanged | 0 | 0.8 |
| records | 800000 | 208.19 | 210.73 | 1.022 | 1.011–1.032 | inconclusive | 0 | 8.0 |
| closures | 499892 | 235.28 | 235.15 | 1.001 | 0.998–1.005 | unchanged | 0 | 3.9 |

The 12-pair run gave an inconclusive result for `records` against the 2%
noninferiority margin. A separate 64-pair run of the same bundle and kit
established noninferiority (ratio 1.015, interval 1.010–1.019). Checksums
matched in both runs. The paired estimate for `loops` is a 1.9% reduction in
warm runtime, with the interval crossing the 2% practical threshold.
`tables` used 10.5% less time after warmup. The other four workloads
published no compiled loops.

Rebuilding after the channel checkpoint changes produced identical linked
ARM64 code and the same bytecode for all 7,166 functions in the workload
bundle. The decoded kit matched after normalizing checkout paths. All six
checksums and publication counts matched in an interpreter and tiered rerun
with the rebuilt bridge.

The table below reports the median CPU time for one-time work outside the
timed rounds. Polling includes compile attempts and publication. Summing
kit and poll CPU time, the warm median savings recover that cost after
about 11 `loops` repetitions or 30 `tables` repetitions.

| Workload | Kit CPU (ms) | Setup refusal CPU (ms) | Poll CPU (ms) | Settle CPU (ms) | Collection interpreter / tiered CPU (ms) |
| --- | ---: | ---: | ---: | ---: | --- |
| fib | 104.0 | 0.030 | 0.0 | 0.003 | 0.68 / 1.15 |
| loops | 104.0 | 0.034 | 1392.1 | 0.067 | 0.81 / 4.85 |
| tables | 104.1 | 0.032 | 532.4 | 0.069 | 0.51 / 2.61 |
| strings | 104.0 | 0.033 | 0.8 | 0.004 | 17.45 / 20.06 |
| records | 104.3 | 0.032 | 8.0 | 0.027 | 4.65 / 5.33 |
| closures | 103.9 | 0.034 | 3.9 | 0.023 | 0.60 / 1.15 |

Each pass reports the median CPU microseconds per machine IR instruction
across the compiled forks.

| Pass | loops 1 | tables 1 | tables 2 |
| --- | ---: | ---: | ---: |
| IR instructions | 2770 | 1085 | 792 |
| promote | 59.26 | 24.36 | 23.74 |
| merge | 3.25 | 2.61 | 3.25 |
| literals | 10.53 | 7.65 | 7.99 |
| number | 16.27 | 15.18 | 14.58 |
| unnegate | 0.60 | 0.65 | 0.67 |
| prune | 25.42 | 19.73 | 20.71 |
| split | 2.62 | 2.08 | 2.22 |
| thread | 12.33 | 8.82 | 8.12 |
| decide | 25.32 | 19.27 | 21.05 |
| bits | 199.27 | 78.54 | 80.33 |
| forward | 0.46 | 0.44 | 0.46 |
| choose | 1.20 | 1.24 | 1.31 |
| peel | 0.30 | 0.15 | 0.15 |
| hoist | 17.38 | 0.09 | 0.09 |
| rotate | 0.51 | 0.31 | 0.32 |
| carry | 0.05 | 0.07 | 0.06 |
| disjoin | 5.39 | 4.22 | 3.96 |
| sink | 5.33 | 4.03 | 4.68 |
| vectorize | 0.29 | 0.31 | 0.34 |
| orient | 0.03 | 0.03 | 0.03 |
| parameters | 11.49 | 5.64 | 6.52 |
| build | 16.09 | 13.44 | 14.55 |
| lower | 12.97 | 11.52 | 11.76 |
| allocate | 69.38 | 51.40 | 53.79 |
| select | 6.51 | 6.31 | 7.29 |

## Whole-function entry on the VM workloads

The Apple M5 Pro ran the same six workload bodies at scale 1. The pinned
compiler bundle `8c02de1f0948` built the interpreted program and compiled
each checked workload body from its first instruction with
`tierup.compileFunction`. The candidate bundles used the one-shot checked
guest entry to enter that code at the start of the timed call. Both modes
left runtime tier-up disabled. Each process measured one call on the
monotonic clock after setup, with compilation and process startup outside
the timer. The benchmark runner interleaved 12 pairs at seed 2334 under
`--against` and used the 2% practical margin. Every compiled fork reported
the native-entry marker and every fork matched its published checksum.

| Workload | Checksum | Interpreter (ms) | Candidate (ms) | Time ratio | Interval | Verdict |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| fib | 832040 | 138.17 | 137.07 | 0.9960 | 0.9826–1.0082 | unchanged |
| loops | 761038 | 9802.59 | 9604.18 | 0.9782 | 0.9702–0.9851 | inconclusive |
| tables | 487886131 | 206.60 | 136.85 | 0.6661 | 0.6576–0.6767 | improved |
| strings | 5281858 | 429.99 | 430.24 | 1.0026 | 0.9977–1.0080 | unchanged |
| records | 800000 | 205.62 | 209.73 | 1.0112 | 0.9896–1.0349 | inconclusive |
| closures | 499892 | 236.64 | 237.61 | 0.9976 | 0.9937–1.0018 | unchanged |

`tables` took 33.4% less time. The paired estimate for `loops` was a 2.2%
reduction, with the interval crossing the 2% practical threshold. `fib`,
`strings`, and `closures` stayed within the margin. `records` required a
112,976-byte frame and the compiler declined it because the handler arena
held 50,208 bytes. Both modes ran the same interpreted bundle for that
case. A separate 64-pair rerun resolved the inconclusive 12-pair result.
The time ratio was 0.9996 (interval 0.9952–1.0050), within the 2% margin,
and every checksum matched.

The compiler recorded processor microseconds per machine IR instruction
for each pass below. The separate compile CPU row is processor milliseconds
for the whole function before linking. The broad regression run was active
during compilation and finished before the timed forks started. At the
measured wall medians, the savings recover compile CPU time after about
24 `loops` repetitions and 158 `tables` repetitions.

| Whole-function stage | fib | loops | tables | strings | closures |
| --- | ---: | ---: | ---: | ---: | ---: |
| IR instructions | 1808 | 4286 | 14287 | 6323 | 5507 |
| Compile CPU (ms) | 682.36 | 4599.16 | 10975.99 | 3976.33 | 3044.30 |
| promote | 111.87 | 99.05 | 101.08 | 60.51 | 70.36 |
| merge | 4.59 | 5.49 | 4.81 | 7.06 | 4.09 |
| literals | 11.05 | 14.31 | 28.10 | 23.13 | 16.89 |
| number | 29.81 | 21.95 | 39.44 | 20.92 | 39.09 |
| unnegate | 1.08 | 1.00 | 1.55 | 1.00 | 1.19 |
| prune | 35.88 | 45.12 | 198.15 | 304.25 | 64.00 |
| split | 3.60 | 4.70 | 7.32 | 4.33 | 6.83 |
| thread | 11.01 | 14.86 | 19.79 | 12.99 | 26.16 |
| decide | 24.03 | 27.50 | 64.55 | 18.24 | 50.40 |
| bits | 58.29 | 178.88 | 158.06 | 57.95 | 92.97 |
| forward | 0.72 | 0.84 | 1.36 | 0.48 | 0.93 |
| choose | 1.26 | 1.39 | 2.11 | 1.04 | 1.52 |
| peel | 0.55 | 0.33 | 0.32 | 0.34 | 0.78 |
| hoist | 0.17 | 11.19 | 0.05 | 0.16 | 3.20 |
| rotate | 0.57 | 0.54 | 0.82 | 0.48 | 0.84 |
| carry | 0.17 | 0.05 | 0.57 | 0.13 | 0.06 |
| disjoin | 3.34 | 7.01 | 18.31 | 12.45 | 14.21 |
| sink | 2.39 | 6.79 | 17.21 | 10.13 | 8.94 |
| vectorize | 0.48 | 0.51 | 0.56 | 0.34 | 1.27 |
| orient | 0.08 | 0.08 | 0.11 | 0.08 | 0.11 |
| parameters | 6.66 | 14.73 | 27.76 | 16.45 | 44.61 |
| build | 12.84 | 18.09 | 16.87 | 15.76 | 29.28 |
| lower | 12.79 | 547.04 | 11.82 | 16.44 | 27.77 |
| allocate | 37.13 | 46.39 | 41.86 | 38.31 | 41.51 |
| select | 6.96 | 5.10 | 5.60 | 5.81 | 5.68 |

## Background loop compilation

On December 18, 2026, an Apple M5 Pro ran `petieruptest` on macOS and in a
Linux ARM64 VM. Each platform reused its guest bundle and kit across pairs
of interpreter and tier-up runs. The pairs alternated run order. Only tiered
runs set `NUPP_CORE_JIT=1`. Every run returned checksum
`9223090583261377789`. Each tiered run published eight loops, entered them
over 2.1 million times, and checked about one million workload results while
replies were pending.

The running task timed the queue drain, bytecode snapshot, request encoding,
and nonblocking send on its monotonic clock. The queue drain was charged to
the batch's first request. Each request copies its bytecode when the worker
can take it. The task defers automatic collection during the drain and the
handoff and restores its previous collection mode before returning to the
workload. The scheduling timer includes that work. Worker startup,
compilation, and publication were outside the timer.

| Platform | Pairs | Requests | Median scheduling (µs) | Max scheduling (µs) |
| --- | ---: | ---: | ---: | ---: |
| macOS ARM64 | 8 | 120 | 39.687 | 64.417 |
| Linux ARM64 VM | 4 | 60 | 52.211 | 89.316 |

The macOS bundle and kit digests begin `da4ee94c6e18` and `5596dc70463c`.
The Linux digests begin `4b12a2db9d3d` and `bfad5d268f3e`. Every request in
both series finished in under 100 µs. The macOS and Linux correctness tests
recorded maxima of 63.375 and 76.028 µs.

An instrumented macOS run before the fix found a 463.376 µs handoff whose
thread used about 463 µs of CPU time as the live heap fell by about 1.46 MiB.
Twelve alternating pairs of the same instrumented bundle compared collection
policies during the handoff. The largest sample with collection deferred was
91.792 µs, with every checksum and generated word count matching.

The worker emitted the same ARM64 word counts on all tiered runs. These
counts describe generated code before executable-page padding.

| Published loop | ARM64 words |
| --- | ---: |
| `integers` | 739 |
| `floats` | 1,165 |
| `branches` | 2,707 |
| `nested`, first published | 334 |
| `nested`, second published | 354 |
| `early` | 549 |
| `texts` | 1,518 |
| `counted` | 1,620 |

## Known-bit propagation over changed inputs

Four checked ARM64 bytecode fixtures were compiled with a single native Mac
runtime and two compiler bundles. Each fixture ran once per bundle. The
candidate only revisits a block when a value it reads changes. It visits
blocks in graph order and abandons the analysis after 64 rounds.

| Bytecode instructions | Pass invocations | Before CPU ms | After CPU ms |
| ---: | ---: | ---: | ---: |
| 9 | 11 | 23.759 | 18.185 |
| 33 | 10 | 94.446 | 84.916 |
| 155 | 11 | 562.891 | 382.425 |
| 485 | 15 | 1,074.381 | 874.294 |

The pass reported the same transformations. Graph instruction counts,
machine instruction counts and emitted native bytes and relocations
matched in all four fixtures.

## Guards on composed calls

What `petieruptest/loopsContinueThroughTheirCalls` compiles: the loops of
`tests/compiler/pe/tierup/calls.nupp`, each continued into the functions
its calls enter. A composed call carries two guards and no others:

| Guard | Count per composed call | A failed guard |
| --- | ---: | --- |
| The function id of the frame entered | 1 | leaves for the interpreter in the callee's frame |
| The instruction the callee returns to | 1 | leaves for the interpreter at the return |

| Program | Kind of call | Calls composed in its loop |
| --- | --- | ---: |
| `direct` | typed, of a named function | 1 |
| `captured` | typed, of a closure that reads a captured local | 1 |
| `dynamic` | of a function value the call does not name | 1 |
| `alternating` | of a function value that is one of two in turn | 1, of whichever the compiler saw |
| `iterated` | of a closure used as an iterator | 1 |
| `recursive` | of a function that calls itself | 1, never into its own code |

A value typed `any` gets no tag, shape or metamethod guard: the composed
code is the handlers' own code, which tests what the interpreter tests. A
call of a stable import is guarded on the function id like any other; a
reload of the function invalidates the code (`tiering.invalidate`), so no
guard watches for ambient replacement.
