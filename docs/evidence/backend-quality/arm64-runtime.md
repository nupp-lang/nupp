# Linked ARM64 runtime

The opt-in ARM64 runtime selects the checked runtime graphs through the graph
stage and links their assembler output into the core bridge. The build prints
the directory containing the executable, its libraries, and `catalog-facts`.

```sh
sh scripts/core-owned
```

## Runtime verification

The packaged runtime accepts the same catalog bundle format as the generated-C
runtime. macOS uses Mach-O, Linux uses ELF, and Windows uses COFF.

The fixpoint and measurements here use runtime revision `cde0b5378`.
The pinned macOS rebuild produced byte-identical compiler bundles, executors,
and catalog facts in stages two and three. These are the SHA-256 digests for
the builds in the same checkout.

| Output | SHA-256 |
| --- | --- |
| Compiler bundle | `ec87a50a73176bdea097ab5d6d4344d63b09e2e1e3239ba63f10124616d53319` |
| Runtime | `24cac0aef8a32132647d5a1af3a6cb00dbd9066ebfc657b24a05bc4e5d69798c` |
| Catalog facts | `1423e21a1e30d6d2ceefd474c9b384aa88ffa513752e2796a05c4bedb67388dc` |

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

## Cold self-build

Each run starts from the same compiler bundle with a fresh project cache and
shared cache. The measured command is `scripts/core-self-build core`, which
emits a compiler bundle and links the selected runtime in parallel. Each run
uses 16 compiler workers and caps native builds at four jobs. The pairs ran in
opposite orders on the same Apple M5 Pro. Platform validation shared the host.

| Pair | Runtime | Elapsed (s) | Compiler emission (s) | User CPU (s) |
| --- | --- | ---: | ---: | ---: |
| 1 | Generated C | 171.37 | 151.652 | 818.83 |
| 1 | Owned | 317.14 | 282.861 | 1,530.85 |
| 2 | Owned | 427.40 | 383.090 | 1,719.90 |
| 2 | Generated C | 247.32 | 226.288 | 826.94 |

Each run emitted 661 modules and reused zero pieces. The four compiler bundles
were byte-identical with SHA-256
`b301409d09c133244faed7d9c71e2dafafac721ef29b619e8484da284ed58a2e`.
The catalog facts also matched, and each runtime reproduced its own executable.

The owned build took 1.85 and 1.73 times as long in the two pairs. The compiler
emission step's additional time accounted for 90% and 87% of the elapsed gaps.
That step runs the compiler on the selected executor. The increased CPU time
also appeared in both orders, alongside the VM workload differences above.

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
