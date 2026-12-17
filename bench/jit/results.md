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
