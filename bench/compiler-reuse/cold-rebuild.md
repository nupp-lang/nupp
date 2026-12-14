# Cold self-build setup

Measured on 2026-12-13 on the [baseline](baseline.md)'s host (Apple M5 Pro, 18
cores, 48 GiB, macOS 26.7.3) with four check, native and build workers. Every
build compiled the same sources, core-dev
[`e604db59d`](https://github.com/nupp-lang/nupp/tree/e604db59d), so trials
differ only in the compiler that builds them. "Before" is the compiler built
from `e604db59d`, and "after" is the one built from this change. The same
launcher-installed compiler built both, and both sit at installed-generation
paths, as in [frontend.md](frontend.md).

## What the profile showed

A cold `scripts/core-self-build` took about 189 s. The parallel check (about
70 s) and catalog lowering (describe, prepare and emit, about 70 s) take most
of it. The generated runtime's C compile and link run beside the compiler and
end about 52 s in, so C compilation and linking are not on the critical path.
Timestamps put about 40 s of serial work around the check and lowering:

| Step | s |
| --- | ---: |
| Keying cold pieces before lowering (`piecestore.observe`) | 10.1 |
| of which: interfaces of 90 modules no record carries, made by the coordinator | 6.7 |
| Catalog bundle encode | 5.3 |
| Packaged C library lookups (`scripts/c-library-paths`, one per library) | 3.9 |
| Ordering the catalog facts (`scripts/order-core-facts.lua`) | 3.7 |
| Program catalog setup before discovery | 3.0 |
| Link, keeping pieces | 3.3 |
| Markdown library lookup (`scripts/toolchain cmark`) | 1.9 |
| libffi lookup (`scripts/native-libraries libffi`) | 1.5 |

The 90 modules are what the workers' checks read that the program does not
carry: declaration modules (`*.d.nupp`), modules outside the project index and
names that resolve to no module. The coordinator checked each of them itself
to digest its interface for the piece keys.

## The change

- Before keying, the coordinator asks each lane for the piece-key facts of
  what its checks read that has no record (`read-facts`): the interface's
  digest, its image key and the modules its check read. A name a lane checked
  is asked of that lane, and any other of every lane that read it. A name two
  lanes give different digests or reads is left to the coordinator. With
  `NUPP_GUEST_PIECES=compare` the coordinator also keys every piece the old
  way and fails on a difference. A compare build of the self-build matched all
  663 piece keys, and every trial below took all 90 facts from the workers
  (`cold piece keys: 90 read facts from workers, 0 left to the coordinator`).
- The self-build looks up libffi and the Markdown library at once at its
  start, and the standard C libraries its bundle names at once at its end
  (`process.captureAll`). Windows still runs them one after another.

## Clean self-build

Each trial is a cold `scripts/core-self-build` with an empty `NUPP_CACHE_HOME`
and an empty `build/`. All 10 builds ran in one hold of the machine's lock for
heavy Nupp work, in alternating order. Before each build the script waited
until no other Nupp compiler build or suite was running (`foreign=0` for
every build), then up to three minutes for a 1-minute load under 5. Load
before is the 1-minute load when the build started. Read facts is the
`read-facts` requests' wall time, the slowest lane per round. Keying is the
`piecestore.observe` and key time the catalog reports. Every build produced the
same compiler bundle (SHA-256 prefix `7230431602779865`).

| Pair | Trial | Load before | Check s | Read facts s | Keying s | Describe s | Prepare s | Emit s | Catalog s | Build wall s |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | before | 4.38 | 70.4 |  | 10.2 | 16.3 | 27.4 | 26.9 | 160.2 | 183.2 |
| 1 | after | 4.79 | 68.4 | 0.49 | 3.1 | 21.8 | 29.3 | 26.7 | 164.7 | 184.5 |
| 2 | after | 4.88 | 68.5 | 0.55 | 3.0 | 15.2 | 26.4 | 25.9 | 154.3 | 173.7 |
| 2 | before | 4.19 | 69.1 |  | 10.2 | 15.7 | 28.4 | 26.4 | 158.7 | 180.4 |
| 3 | before | 4.41 | 69.9 |  | 10.2 | 16.9 | 27.7 | 26.9 | 160.7 | 183.0 |
| 3 | after | 4.05 | 70.5 | 0.56 | 3.1 | 14.7 | 29.1 | 25.5 | 158.3 | 177.2 |
| 4 | after | 4.63 | 69.7 | 0.48 | 3.1 | 21.4 | 27.2 | 24.8 | 161.8 | 181.3 |
| 4 | before | 4.67 | 68.9 |  | 10.2 | 20.2 | 26.9 | 26.1 | 161.8 | 183.8 |
| 5 | before | 4.84 | 70.3 |  | 10.1 | 16.8 | 30.2 | 27.8 | 164.1 | 186.1 |
| 5 | after | 4.35 | 67.6 | 0.46 | 3.1 | 13.9 | 27.5 | 25.1 | 152.6 | 171.4 |

Medians over the five pairs:

| | Before | After |
| --- | ---: | ---: |
| Check s | 69.9 | 68.5 |
| Read facts s | | 0.5 |
| Keying s | 10.2 | 3.1 |
| Catalog s | 160.7 | 158.3 |
| Build wall s | 183.2 | 177.2 |

- Keying drops 7.1 s at the median and the read-facts requests add 0.5 s, so
  the coordinator's own work before lowering is 6.6 s shorter in every pair.
- Build wall time drops 5.9 s at the median and is lower in four of five
  pairs. In pair 1 the after build's describe took 21.8 s against 16.3 s;
  describe varies by 6 s between builds of the same compiler (pair 4).

The trace does not time the C library lookups, so they were timed alone, in
the same hold, from the same checkout with the libraries already built: five
alternating trials of the lookups one after another, as before, and at once.
At the start, libffi and the Markdown library; at the end, the CRC library and
zlib, which the compiler bundle names (1-minute load 4.59).

| Trial | Start, one after another s | Start, at once s | End, one after another s | End, at once s |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 3.71 | 2.08 | 3.79 | 2.01 |
| 2 | 3.57 | 2.03 | 3.82 | 2.04 |
| 3 | 3.32 | 2.14 | 3.75 | 2.12 |
| 4 | 3.39 | 2.03 | 4.03 | 2.02 |
| 5 | 3.36 | 2.14 | 3.57 | 2.13 |
| median | 3.39 | 2.08 | 3.79 | 2.04 |

Together the lookups take 3.1 s less at the median. With the 6.6 s from
keying that makes 9.7 s, against the 5.9 s the build wall medians show; the
wall time varies by about 6 s between builds of one compiler.

## Progress toward 120 seconds

Every trial ran on a generated-C runtime, and its compiler bundle ran as
bytecode: at `e604db59d`, `scripts/core-self-build` always links the
generated-C runtime in place of the owned-backend runtime code the bundle
carries, and `guest-aot` does not exist.

The cold self-build is 177 s at the median, 57 s above 120 s. What is left is
mostly the check (about 69 s, of which the longest dependency chain is about
62 s) and catalog lowering (about 68 s). The serial setup that remains is the
bundle encode (5.3 s), facts ordering (3.7 s), catalog setup (3.0 s), link and
keep (3.3 s) and keying (3.1 s).

Found while profiling and outside this change: the launcher's installed
compiler checks about 10 s slower than a compiler it builds from the same
sources. `bin/nupp` reports that the modules bundled into it "were lowered by
an older builder" and that `NUPP_CORE_SECOND_STAGE=1 sh scripts/core-cli build`
lowers them with the new one. Both compilers in the trials above were built by
that installed compiler, so neither carries the gap.

`nupp fixpoint` at `c5a14838a`, which merges core-dev `5d2c5ac6a`, reports
that the core compiler emits itself and its runtime outputs byte-identically
(stage 3 compiler bundle
`3b6fced4809f97be692c64352076b9cf1f2d80725ea9df6a68ae03197fbfffec`).

## Reproduce

Build both compilers with the same installed compiler and put each at an
installed-generation path (`DIR/.nupp/core-cli/HASH/`, where `HASH` is 64 hex
digits). Then, in a checkout at `e604db59d` with `build/` moved aside, run, with
`BUILDER` one of the two:

```sh
NUPP_CACHE_HOME=$(mktemp -d) NUPP_CORE_BUILD_JOBS=4 NUPP_NATIVE_JOBS=4 NUPP_CHECK_JOBS=4 \
NUPP_PARALLEL_CHECK_TRACE=1 sh scripts/core-self-build core BUILDER/runtime BUILDER/compiler.bundle OUT
```

The trace's `cold check wall`, `cold catalog wall time`, `cold piece keys`,
`parallel request` and `guest cold catalog` lines hold the numbers above. Add
`NUPP_GUEST_PIECES=compare NUPP_CORE_DISCOVERY_PROBE=emit` to key every piece
both ways.
