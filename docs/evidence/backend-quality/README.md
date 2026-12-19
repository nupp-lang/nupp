# Clang comparison for the owned backend

`pegraphstagetest` compiles the same native handler graphs through the owned
backend and Clang 23.1.1 at `-O2`. The test renders those graphs to C with
[`graphc.lua`](../../../tests/compiler/pe/graphc.lua). The renderer uses
[`nuppcore.h`](../../../native/corec/nuppcore.h) for the handler ABI and
runtime operations.

Put the Clang version named by
[`BACKEND_CLANG_VERSION`](../../../scripts/toolchain.pins) on `PATH`.
The measurement runs on ARM64 and on x86-64 Linux and Windows.

```sh
NUPP_PE_MEASURE=1 ./bin/nupp test --fresh --case=pegraphstagetest/test_measure
```

`build/pe-graphstage-measure.md` records owned-backend and Clang timings
and their ratios, with and without speculation. ARM64 reports nanoseconds
per iteration. The x86-64 report includes both samples in each pair as
reference ticks. Each measurement checks the program results. Measuring
with a different Clang version fails before writing timing results.

See the [x86-64 results](x86-64-graph-comparison.md) for the scalar comparison.

## ARM64 wrapping sums

On an Apple M5 Pro with Clang 23.1.1, `pegraphstagetest` ran the same checked
`wsum` graph through both backends at revision `3e74c02a7`. Each iteration
summed 4,096 words and both backends returned identical results. These are
the lowest of nine measurements, in nanoseconds per word.

| Pipeline | Owned ARM64 | Clang `-O2` | Owned / Clang |
| --- | ---: | ---: | ---: |
| Plain | 0.03969 | 0.03978 | 0.9976 |
| Speculating | 0.03975 | 0.04009 | 0.9915 |

The vector loop sums 32 words per iteration across eight accumulators. The
ARM64 selector pairs adjacent loads and branches on the decrement's flags.
The graph combines partial sums as a tree before returning to the scalar
loop for the remaining words.

## Renderer equivalence

The paired run used an Apple M5 Pro running macOS 26.6, Homebrew Clang
23.1.1, and compiler bundle
`480b31a664467f90833108f3ed92e0ea61e4fcdccf532acae8a63021718c245a`.
It sent each graph to the old `cemit.handlergraph` renderer and the new
test renderer. All fourteen graph pairs produced byte-identical C.
Each mode compiled its two executables independently and confirmed they
were byte-identical. Each executable ran once before measurement.

The final run measured 48 pairs per mode, alternating which executable
ran first. The virtual counter timed the loop body. Each executable ran
sixteen times the comparison suite's usual iterations. `wsum` reports
time per array word. Each output field compared equal across both
renderers.

A 24-pair calibration of the byte-identical executables reached 3.74%
from parity at the widest interval endpoint. The final run used a 5%
equivalence margin, set before collecting its samples. Its widest
endpoint was 2.50% from parity. Ratios are medians of paired timing
ratios. The 95% intervals use 10,000 bootstrap resamples of the pairs
with seed 2334. [Measured pairs](renderer-pairs.tsv)

| Mode | Loop | Old median (ns) | Test median (ns) | Test / old | 95% interval |
| --- | --- | ---: | ---: | ---: | --- |
| Plain | `toggle` | 0.2191 | 0.2192 | 1.0000 | 0.9975–1.0026 |
| Plain | `moves` | 0.2189 | 0.2188 | 0.9997 | 0.9991–1.0011 |
| Plain | `branchy` | 0.2200 | 0.2199 | 1.0006 | 0.9984–1.0020 |
| Plain | `sum` | 1.5030 | 1.5054 | 1.0038 | 0.9880–1.0199 |
| Plain | `sums` | 3.4825 | 3.4890 | 1.0000 | 0.9939–1.0082 |
| Plain | `cells` | 0.4705 | 0.4696 | 0.9962 | 0.9897–1.0042 |
| Plain | `wsum` | 0.0426 | 0.0426 | 1.0000 | 0.9995–1.0007 |
| Speculating | `toggle` | 0.2192 | 0.2189 | 0.9994 | 0.9968–1.0013 |
| Speculating | `moves` | 0.2189 | 0.2189 | 0.9999 | 0.9991–1.0006 |
| Speculating | `branchy` | 0.2194 | 0.2191 | 1.0004 | 0.9972–1.0015 |
| Speculating | `sum` | 1.1461 | 1.1345 | 0.9822 | 0.9758–0.9957 |
| Speculating | `sums` | 0.2814 | 0.2784 | 1.0010 | 0.9754–1.0250 |
| Speculating | `cells` | 0.4755 | 0.4765 | 1.0017 | 0.9984–1.0049 |
| Speculating | `wsum` | 0.0428 | 0.0428 | 1.0001 | 0.9996–1.0003 |
