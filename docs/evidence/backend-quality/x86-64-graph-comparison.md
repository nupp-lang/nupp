# x86-64 graphs against Clang

The test sends one checked graph per workload and mode to the owned
selector and the C renderer. Both receive the same input, and the test
compares all 17 result fields before recording reference-counter ticks.
The graph stage uses scalar graphs on x86-64. Clang 23.1.1 compiles the
rendered C at `-O2` and may vectorize it.

Each mode runs five pairs on native x86-64 runners, alternating which
implementation goes first. The counter brackets the native call and
excludes preparation and process launch. The work per sample is ten
million iterations, or 39,062 reductions of 4,096 words for `wsum`.
The table gives the median of the paired owned-to-Clang ratios. A ratio
above one means the owned code took more ticks.

## Native results

Ubuntu 24.04 ran on an Intel Xeon Platinum 8573C. All 70 pairs agreed.
The compiler bundle SHA-256 was
`0328831c052d444346b1ab77a2027156fee703f8446a971c16c7852df6c8b4e4`.
[Native Linux measurement](https://github.com/nupp-lang/nupp/actions/runs/50481371363)

Windows Server 2022 ran on an AMD EPYC 7763. All 70 pairs agreed.
The compiler bundle SHA-256 was
`c6735576409f9611605e03dec255c8c9f299cb2206228ade84c6e43514fb4f5e`.
[Native Windows measurement](https://github.com/nupp-lang/nupp/actions/runs/50481734309)

[Reference-counter ticks for every pair](x86-64-graph-pairs.tsv)

| Workload | Linux plain | Linux speculative | Windows plain | Windows speculative |
| --- | ---: | ---: | ---: | ---: |
| `toggle` | 1.99 | 1.96 | 3.84 | 3.92 |
| `moves` | 2.60 | 2.61 | 2.02 | 2.01 |
| `branchy` | 3.48 | 3.46 | 4.02 | 4.03 |
| `sum` | 7.48 | 7.50 | 8.57 | 11.74 |
| `sums` | 5.75 | 4.70 | 7.16 | 6.47 |
| `cells` | 7.09 | 5.54 | 5.70 | 5.32 |
| `wsum` | 8.71 | 8.09 | 11.71 | 11.71 |

## Generated code

The Linux disassembly uses the same scalar SysV graphs and compiler flags
as the timing run. Whole-function counts include exits and fallback paths.

| Workload | Additional work in the owned code |
| --- | --- |
| `toggle` | The owned body materializes tag constants and separates the register moves, tests, and conditional selection. It emits 76 `movabs` instructions. Clang emits four. |
| `moves` | The owned body repeats slot-address arithmetic and materializes constants before its copies and tests. It has 576 instructions and 103 `movabs` instructions. Clang folds addresses into memory operands and emits 117 instructions with seven `movabs` instructions. |
| `branchy` | Separate boolean tests and materialized tag values increase the owned body's size across both arms. It emits 32 jump instructions. Clang emits 18. |
| `sum` | Tag guards, arithmetic, and side exits generate repeated arena accesses. The plain owned body has 1,992 references through its arena register, `r15`. The speculative body has 1,043. |
| `sums` | Carrying both accumulators increases arena traffic. The plain owned body has 3,421 references through `r15`. Speculation reduces that to 1,249, alongside the lower measured ratio. |
| `cells` | The owned body materializes constants for tag and address calculations and moves values through the arena. Clang uses direct displacement loads for the cell payload. The plain bodies have 725 and 136 instructions, respectively. |
| `wsum` | The owned reduction loads one word at a time and materializes slot addresses and tag masks. Clang loads and adds four words per iteration using two SSE2 accumulators, then handles the remainder with a scalar loop. |

To inspect an emitted loop, set `NUPP_PE_DISASSEMBLE=1` and
`NUPP_PE_WITHOUT=vectorize`, select the loop with `NUPP_PE_LOOP`, and
run `pegraphstagetest/test_disassemble`. Set `NUPP_PE_PLAIN=1` for the
plain graph. Compile the generated C with the pinned Clang at `-O2`.
