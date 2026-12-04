# Native allocation workload profiles

These profiles use the [pinned native allocation baseline](baseline.md) on
an Apple M5 Pro with 48 GiB of RAM and macOS 26.6. They establish the timing,
memory, and correctness controls for allocation elimination.

```sh
NUPP_CHECK_JOBS=1 /usr/bin/time -lp ./bin/nupp check --json >check.json
```

## Compiler check

The first command checked a fresh archive of the baseline revision using a
new `NUPP_CACHE_DIR`. Subsequent commands used that source tree and
persistent cache. The edit changed the diagnostic text
`invalid escape sequence` to `unexpected escape sequence` in
`src/nupp/compiler/syntax/lexer.nupp`. Restoring the original text then
exercised the same incremental path again.

All commands used the pinned runtime and compiler image directly. Times are
wall seconds. RSS is the peak reported by macOS `/usr/bin/time -lp` for
the command.

| Check | Wall time | Peak RSS | Compiled | Reused |
| --- | ---: | ---: | ---: | ---: |
| Cold | 216.11 s | 2.81 GiB | 978 | 0 |
| Unchanged | 10.06 s | 344 MiB | 0 | 978 |
| Unchanged, repeated | 9.74 s | 344 MiB | 0 | 978 |
| Diagnostic text edit | 12.77 s | 381 MiB | 1 | 977 |
| Restore original text | 9.95 s | 360 MiB | 1 | 977 |

The cold timing attributed 191.4 s to check, 15.2 s to generate, 4.0 s to
scan, and 3.6 s to persist. The unchanged run still spent 3.0 s in generate,
2.0 s in check, and 1.7 s in scan. All five commands returned no errors.

## Parser and checker

The parser read the 18 largest `.nupp` files under `src/nupp/compiler`,
`src/nupp/tools`, and `src/nupp/core` by source bytes. After reading the
files and warming the parser on a separate short declaration, it
parsed 2,814,862 source bytes and 369,653 tokens without errors in 1.51 s.
The 18 retained trees, including their token streams and trivia, added
171.1 MiB of live guest heap after collection.

The checker used `src/nupp/compiler/project/query.nupp` as a bounded
compiler workload. A priming check used a project environment with `src`
as its include root and the shared cache and native compiler services
disabled. The trials reused that environment. Five checks of freshly
parsed trees, each 12,067 bytes and
1,499 tokens, ran in 45.60–49.12 ms with a median of 47.34 ms and no errors.
The median post-collection live-heap increase was 145 KiB with the tree
still reachable. File reads, parsing, project environment setup, and the
collections used to read live heap were outside the checker intervals.

## VM and scheduler workloads

The six standalone `tests/core/catalog-workload-*.nupp` programs run the
case bodies from [the VM benchmark](../../vm/workloads.bench.nupp). Each ran
with `BENCH_SCALE=1`. The scheduler workload was
[`catalog-tasks-basic.nupp`](../../../tests/core/catalog-tasks-basic.nupp).

Compile each program once with the settings in [the baseline](baseline.md).
Use the same runtime to start three fresh processes per bundle and time
execution separately from compilation. The allocation column comes from a
fourth invocation with `GC_STATS=1` and includes guest initialization.

```sh
"$core/runtime" "$core/compiler.bundle" /dev/null /dev/null \
    __core-compiler "$out" tests/core/catalog-workload-records
BENCH_SCALE=1 /usr/bin/time -lp "$core/runtime" \
    "$out/catalog-workload-records.bundle" /dev/null "$out/result.bin"
```

| Case | Checksum | Median wall time | Peak RSS | Allocations |
| --- | ---: | ---: | ---: | ---: |
| checkpoint | 63 | 0.23 s | 9.9 MiB | 1,964 |
| fib | 832,040 | 0.24 s | 7.5 MiB | 8 |
| loops | 761,038 | 5.76 s | 8.2 MiB | 36,273,386 |
| tables | 487,886,131 | 0.36 s | 17.2 MiB | 589 |
| strings | 5,281,858 | 0.66 s | 53.9 MiB | 1,590,595 |
| records | 800,000 | 0.36 s | 44.0 MiB | 200,659 |
| closures | 499,892 | 0.41 s | 11.5 MiB | 679 |

Peak RSS is the highest value across the three regular invocations.
The allocation counter counts managed objects. A table with a large
backing allocation can have a small object count and a higher RSS.

The regular trials kept the collector running. The generic benchmark
harness stops collection across its measured rounds. Its loops process
exceeded 2.2 GiB RSS before it was stopped. With ordinary collection, the
same loop workload allocated 36.27 million objects in the diagnostic run,
reclaimed 36.27 million, and ran 4,427 minor collections.

## A1 workload and fixture

Select the VM `records` case as A1's real workload control. It constructs
200,000 `Point` values and publishes them into the `points` array. Those
allocations must still be present after a pass limited to local records.
Use its checksum and timings to check that declining a published record
preserves behavior and throughput.

Select `pair` in
[`catalog-instance-module.nupp`](../../../tests/core/catalog-instance-module.nupp)
as A1's positive mechanism fixture. It constructs one known `Pair` from
scalar arguments, reads both fields in the same block, and returns only
the scalar expression. Passing `2` and `3` yields `23`. The fixture can
test removal of the construction from the emitted artifact. The profiles
establish the controls for A1 and leave its speedup gate unmeasured.
