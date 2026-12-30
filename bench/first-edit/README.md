# Private edits to native code

The [first executable slice](../../specs/design/planning/rewrite-core/compiler-reset.md#a-complete-first-edit)
lowers [integer functions](terminal.nupp) to portable typed IR and then to
ARM64 and x64 Mach-O objects. Run these commands in order from the root of
the checkout on the MacBook Pro.

```bash
./bin/nupp test firstedittest
./bin/nupp run bench/first-edit/run.nupp
REOPEN=1 ./bin/nupp run bench/first-edit/run.nupp
FOUR=1 ./bin/nupp run bench/first-edit/run.nupp
SAMPLE=1 ./bin/nupp run bench/first-edit/run.nupp
SAMPLE=1 FOUR=1 ./bin/nupp run bench/first-edit/run.nupp
```

The [driver](run.nupp) compares each revision with a clean build and the
IR evaluator. The executable writes 15 signed 64-bit results to stdout.
The three entry functions each receive the minimum integer, -1, 0, 1 and
the maximum integer. The second argument is 0 where needed. The test suite
also opens the new writer's image in the existing portable IR verifier and
interpreter. The replacement imports neither.

## Declaration reuse

Changing the negative result in `sign` from -7 to -18 leaves the parameter
and result types, effects and ownership unchanged. The call in `run` uses
a relative tail branch to the same slot. The compiler parses the file and
checks each declaration key. The linker visits only the changed slots.

| Revision | Bodies checked | Fragments selected | ARM64 bytes written | x64 bytes written |
| --- | --- | ---: | ---: | ---: |
| Empty cache | All four | 4 | 4096 | 4096 |
| Private edit | `sign` | 1 | 36 | 38 |
| Same source | None | 0 | 0 | 0 |
| Undo | None | 0 | 36 | 38 |
| Add an unused parameter to `run` | `run` | 1 | 0 | 0 |
| Repeat the edit after reopening | None | 0 | 36 | 38 |

Each declaration occupies a 1024-byte development slot. Apple `ld` places
the text on the first link. An edit clones the executable on APFS, patches
the changed code, signs the copy, verifies the signature and publishes it
by rename. Counts include the ranges written in declaration slots. They
exclude the probe, object file, headers, signature and filesystem metadata.
The driver retains the signed bytes of the current executable and checks
the entire file before reuse and launch. A damaged executable fails.

The second process maps the compiler cache read-only, verifies each
selected fragment and links the original executable once. It then repeats
the edit. The file has a versioned header, a sorted directory of 72-byte
rows and a pool of machine code. A bad header or damaged entry causes a
cache miss. The cache assumes a trusted local writer. A 4 MiB limit bounds
the serialized rows and code retained in a session.

## Decision sharing

The [decision pass](../../src/compiler/edit/decisions.nupp) orders pure
predicates within a function and interns each node by full structural
equality. An exhausted budget of 8192 work units or 2048 nodes restores
the original decisions. Tests force a constant hash and exhaust the budget.

| Function | ARM64 off | ARM64 on | x64 off | x64 on |
| --- | ---: | ---: | ---: | ---: |
| `sign` | 52 | 36 | 54 | 38 |
| `run` | 4 | 4 | 5 | 5 |
| `same` | 40 | 32 | 35 | 29 |
| `boundary` | 48 | 48 | 31 | 31 |

These are instruction bytes before padding. In `sign`, the nested
`0 > x` disappears under `x < 0`. The equality test remains distinct.
In `same`, the two paths returning 5 reach the same code.

```bash
otool -tvV .nupp/edit_arm64.next.o
otool -tvV .nupp/edit_x86_64.next.o
```

## Edit latency

Measurements use commit `95fec2be64607005d4e812384713b2f03492e388`
based on `852ec465cf5ad077fdd10d26fd2ad1edbdce47b0` and main
`5cf43b1d4e0fd67db3ffdcd532bd3cdc9079c4ac`. The host is a MacBook Pro
with an Apple M5 Pro, 48 GiB and macOS 26.6 (25G72). The checkout uses
the pinned `v0.0.15-core-seed.15` for `aarch64-apple-darwin`, SHA-256
`d345a7fd4035d8ee72d4672d77ed332684b32e35c7f6786d84083e5cadb7bfdc`.
The benchmark ran under the worktree helper's existing compiler with
`NUPP_CORE_AUTO_REBUILD=0` and the host's exclusive heavy job lock.

Each sample starts with an empty declaration cache inside a running
compiler process. It builds the original program, changes the return
value to a new negative integer, then builds that source unchanged.
Each step ends after the executable runs and the driver reads its output.
The separate clean build and IR comparison follow the timer. Filesystem
and OS caches stay warm.

| Execution | Worker limit | Step | Median ms | p95 ms | 95% interval for p95, ms |
| --- | ---: | --- | ---: | ---: | ---: |
| ARM64 native | 1 | Empty cache | 146.5 | 153.6 | 150.7 to 157.0 |
| ARM64 native | 1 | Edit | 144.0 | 152.3 | 148.8 to 152.3 |
| ARM64 native | 1 | Unchanged | 9.2 | 10.6 | 10.0 to 15.2 |
| ARM64 native | 4 | Empty cache | 224.4 | 231.1 | 226.5 to 242.3 |
| ARM64 native | 4 | Edit | 117.7 | 126.3 | 120.3 to 127.5 |
| ARM64 native | 4 | Unchanged | 10.1 | 10.9 | 10.3 to 11.0 |
| x64 Rosetta | 1 | Empty cache | 259.9 | 267.4 | 263.7 to 271.3 |
| x64 Rosetta | 1 | Edit | 261.0 | 271.5 | 263.4 to 338.5 |
| x64 Rosetta | 1 | Unchanged | 13.8 | 15.4 | 14.2 to 18.4 |
| x64 Rosetta | 4 | Empty cache | 340.6 | 355.4 | 345.0 to 357.4 |
| x64 Rosetta | 4 | Edit | 222.3 | 230.0 | 224.1 to 298.0 |
| x64 Rosetta | 4 | Unchanged | 13.9 | 14.7 | 14.3 to 14.7 |

Each row summarizes 20 observations. The p95 is the 19th sorted time.
The intervals use the 2.5th and 97.5th percentiles of 5000 bootstrap
resamples within a row. They describe variation within one process per
worker setting. Process startup and variation across runs remain
unmeasured. One edited function uses only the calling thread under
either limit. The measurements cannot establish a parallel speedup.

With one worker, median ARM64 edit time includes 0.066 ms for decision
sharing, 0.028 ms for encoding, 4.46 ms for linking, 15.83 ms for signing
and verification, and 120.14 ms for checking the final file and running
the executable. The driver prints these last five times after total
milliseconds in each tab-separated row.

## Limits

The subset accepts one file, one or two signed integer parameters per
function, decimal literals, comparisons, branches, returns and tail calls
that forward parameters in order to an earlier function. Unsupported
syntax reports a line and byte column. All values use the plain integer
or boolean representation. No managed value crosses this ABI.

The results cover this fixture only. Imports, generic collections,
ownership, partial construction, cancellation, suspension, full
conformance, native x64 hardware and self-hosting remain outside the
measurement. See the [build order](../../specs/design/planning/rewrite-core/compiler-reset.md#build-order)
for the remaining checks.
