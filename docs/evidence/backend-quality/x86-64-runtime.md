# Linked x86-64 runtime

The opt-in runtime selects the checked catalog through the owned x86-64
backend and links its assembler output into the core bridge. Linux uses ELF
and Windows uses COFF.

## Pinned seed packages

Native Linux and Windows built source revision `a1434b27b` from the pinned
seed and launched the resulting owned catalog runtime. Both packages report
catalog facts with SHA-256
`1423e21a1e30d6d2ceefd474c9b384aa88ffa513752e2796a05c4bedb67388dc`.
[Linux package](https://github.com/nupp-lang/nupp/actions/runs/50512206535) ·
[Windows package](https://github.com/nupp-lang/nupp/actions/runs/50512847839)

| Platform | Runtime SHA-256 | Compiler bundle SHA-256 |
| --- | --- | --- |
| Linux x86-64 | `1f00a08e86cf681fc245db915794c70401ddf44dc7e9dc8e1412c4b167871546` | `3dda2a57e3cf3eb84a06b391521640d2810fb85e49aa65920ee7306d5980c0ae` |
| Windows x86-64 | `a2568ef6569324c4ba70703064e85f8d0b39d8cd160bcecaea5de861d73f0d51` | `0828120d21f62dd4b46d9860758dc5be82ef1c3f81496bd459e19bb3c6b376d1` |

The package jobs exercised the linker and catalog contracts, incremental
compilation, and the fake gamepad provider on both hosts. Linux passed
123 compiler and package cases plus nine gamepad cases. Windows passed
121 compiler and package cases, skipped two platform-specific cases,
and passed nine gamepad cases.

Both native fixpoints rebuilt the compiler and every runtime output
byte for byte in stage three. The executors and catalog facts match
the respective packages above.

| Platform | Fixed-point compiler bundle SHA-256 |
| --- | --- |
| Linux x86-64 | `75dcbd5767ec4c72faddecef54866fbf2ab0bde5f0d11669fd0e1d66397d7d10` |
| Windows x86-64 | `d68c0e7d0d54db6ceed5de0db5001ec8defb1df476ded939e8cac87201d512a4` |

## Native suite coverage

The full Linux and Windows runs are incomplete. The existing publication
test reached its ten-minute child timeout on both hosts. The isolated
Linux retry reached the same timeout. Several suite shards were canceled
after partial execution. [Linux suites](https://github.com/nupp-lang/nupp/actions/runs/50513906290) ·
[Windows suites](https://github.com/nupp-lang/nupp/actions/runs/50514699594) ·
[Windows shell retry](https://github.com/nupp-lang/nupp/actions/runs/50515125281) ·
[Isolated publication retry](https://github.com/nupp-lang/nupp/actions/runs/50525220510)

Two Linux URI corpus cases failed against Node 22.23.5. On the same native
Linux runner, the generated-C and owned executors loaded the same compiler
bundle and reported the same failures. Both cases passed on both executors
with Node 26.13.1 in the local x86-64 Linux container.
[Native matched URI rerun](https://github.com/nupp-lang/nupp/actions/runs/50527207234)

## Linux x86-64 workloads

The native runner uses an AMD EPYC 9V45 with Ubuntu 24.04. The generated-C
baseline ran the same workload bundle as the owned executor. Each process
warms the workload once, collects garbage, and stops collection around one
measured call. All checksums match
[the VM workloads](../../../bench/vm/workloads.bench.nupp) at scale 1.
Six pairs alternate which executor runs first. Ratios are medians of paired
ratios. The 95% intervals resample the session pairs. [Measurement run and
raw pairs](https://github.com/nupp-lang/nupp/actions/runs/50513905082)

The generated-C executor SHA-256 is
`d55f094626541c4a6b796b548a876b78acf2818267b8d0c755d4e5417a26cc6e`.
The workload bundle SHA-256 is
`76132afce336c4ad1ca40123c17cd91a7201ac5cb843e0d9812e2cf98eed85aa`.

| Workload | Generated C median (ms) | Owned median (ms) | Owned / generated C | 95% interval |
| --- | ---: | ---: | ---: | ---: |
| `fib` | 119.56 | 581.45 | 4.86 | 4.74–4.97 |
| `loops` | 13736.84 | 25384.06 | 1.85 | 1.77–1.92 |
| `tables` | 231.12 | 878.51 | 3.81 | 3.68–3.87 |
| `strings` | 523.21 | 1785.71 | 3.38 | 3.21–3.69 |
| `records` | 221.30 | 896.38 | 4.06 | 3.98–4.18 |
| `closures` | 241.01 | 1660.27 | 6.89 | 6.60–7.07 |

### Extra work in the linked runtime

The linked Linux executables have 577,557 bytes of text for generated C
and 2,187,181 bytes for the owned backend. The owned selector materializes
constants and uses more arena loads and stores for intermediate values.
These static counts cover all paths through each handler.

| Handler | Generated C instructions | Owned instructions | Owned arena operands |
| --- | ---: | ---: | ---: |
| `Add` | 223 | 800 | 214 |
| `CallK` | 387 | 1,324 | 379 |
| `GetIdx` | 441 | 1,440 | 479 |
| `Mod` and `Mul`, each | 168 | 545 | 152 |
| `SetIdx` | 338 | 1,086 | 271 |

The recursive `fib` repeatedly enters the expanded known-call handler.
`loops` repeatedly multiplies and takes a remainder. `tables` repeatedly
reads and writes indexed values, and `records` adds field reads and boxed
arithmetic to its indexed reads. The `strings` loop formats values and
stores each string, and the measured time also covers concatenation and
pattern matching. `closures` calls a passed-in function using `CallK`
and reads and writes indexed values on each mapped element. The linked
handler costs identify work to reduce in each workload. Their relative
impacts need execution counts or samples on x86-64.

## Cold self-build

Two pairs ran in opposite orders on one native Linux x86-64 runner with
an AMD EPYC 9V74. Both routes started with the same compiler bundle and
empty project and shared caches. The build used three compiler workers.
Each run emitted 664 modules and reused zero pieces. [Build logs and
output digests](https://github.com/nupp-lang/nupp/actions/runs/50513905082)

| Pair | Runtime | Elapsed (s) | Compiler emission (s) | User CPU (s) |
| --- | --- | ---: | ---: | ---: |
| 1 | Generated C | 512.650 | 487.831 | 1,431.286 |
| 1 | Owned | 2,365.298 | 2,240.898 | 7,160.502 |
| 2 | Owned | 2,400.499 | 2,277.415 | 7,200.719 |
| 2 | Generated C | 507.334 | 483.215 | 1,451.247 |

The owned route took 4.61 and 4.73 times as long. Running the compiler
on the selected runtime accounts for about 95% of the elapsed difference
in both pairs. All four output compiler bundles and catalog facts match
the Linux fixpoint above. Each runtime produced its own byte-identical
executor in both orders.
