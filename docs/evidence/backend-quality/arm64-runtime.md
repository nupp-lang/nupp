# Linked ARM64 runtime

The opt-in ARM64 runtime selects the checked runtime graphs through the graph
stage and links their assembler output into the core bridge. The build prints
the directory containing the executable and its libraries.

```sh
sh scripts/core-arm
```

## Runtime verification

The packaged runtime accepts the same catalog bundle format as the generated-C
runtime. macOS uses Mach-O, Linux uses ELF, and Windows uses COFF.

The pinned macOS rebuild produced matching compiler bundles and catalog facts
in stages two and three. Both compilers emitted the same assembler input and
linked the same runtime after the bridge disabled debug paths in the URI
conversion object.

## VM workloads

Both runtimes execute one bundle built from the bodies and inputs of
[`bench/vm/workloads.bench.nupp`](../../../bench/vm/workloads.bench.nupp).
Each process warms the workload once, collects garbage, and stops collection
around one measured call. The test checks each result against the workload's
checksum at scale 1. Pairs alternate which runtime goes first.

The benchmarks ran on an Apple M5 Pro with macOS 26.6. The generated-C runtime
was built with Apple Clang 21.0.0 at `-O2` and linked with ThinLTO.

Six pairs per workload ran while platform validation was active on the host.
The ratio is the median of the paired ratios. The 95% interval uses 10,000
bootstrap resamples of the pairs. The loop workload's interval includes
parity. [Timing pairs](arm64-vm-pairs.tsv)

| Workload | Generated C median (ms) | Owned median (ms) | Owned / generated C | 95% interval |
| --- | ---: | ---: | ---: | --- |
| `fib` | 180.90 | 283.28 | 1.58 | 1.55–1.62 |
| `loops` | 13,490.96 | 17,044.83 | 1.22 | 0.93–1.34 |
| `tables` | 292.51 | 452.48 | 1.62 | 1.31–1.85 |
| `strings` | 542.44 | 1,078.62 | 1.92 | 1.75–2.51 |
| `records` | 259.71 | 446.05 | 1.74 | 1.72–2.06 |
| `closures` | 291.03 | 535.87 | 1.72 | 1.54–1.86 |

## Hot paths

Separate samples of the two runtimes identified the functions below.
Instruction and call counts are static counts from the linked executables.
The owned executable contains 814,336 bytes of machine code. The generated-C
executable contains 571,404 bytes.

| Workload | Source of additional work in the owned runtime |
| --- | --- |
| `fib` | Recursive calls spend time initializing frames. The owned slot-fill loop stores one value per iteration. Clang's vector loop stores eight values per iteration and uses a scalar loop for the remainder. |
| `loops` | Wide integer results use the weak integer index. The owned `probe` calls four helpers that Clang inlines. The owned erase path also calls the bucket and backward-shift helpers. |
| `tables` | Boxed integer checks remain separate calls in the arithmetic loop. The owned arithmetic helper has six direct calls, including two boxed integer checks. Clang's helper has one direct call. |
| `strings` | The pattern matcher calls byte, class, and backtracking helpers more often. Its owned body has 54 direct calls. Clang's body has 12. |
| `records` | Indexed reads and boxed arithmetic are hot. The owned indexed-read handler has 460 instructions, including 132 instructions that access the helper arena through `x23`. Clang's handler has 369 instructions. |
| `closures` | Closure calls spend time preparing and initializing frames and storing results in arrays. Frame initialization uses the same scalar slot-fill loop as `fib`, with the arithmetic and indexed-read costs seen in `tables` and `records`. |
