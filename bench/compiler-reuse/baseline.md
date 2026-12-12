# Generated-C self-build and incremental reuse baseline

Measured on 2026-12-12 at core-dev
[`44f2fd7ac`](https://github.com/nupp-lang/nupp/tree/44f2fd7ace4a7ef4307a640369a475338ad0d8c7),
starting from the pinned seed `v0.0.15-core-seed.10` with empty compiler
caches. Raw numbers, reuse counters, process limits and the SHA-256 of every
clean-build product are in [results.json](results.json).

Host: Apple M5 Pro, 18 cores, 48 GiB, macOS 26.7.3, Apple clang 21.0.0
(clang-2100.1.1.101). Every build used four check, native and build workers
(`NUPP_CHECK_JOBS`, `NUPP_NATIVE_JOBS`, `NUPP_CORE_BUILD_JOBS`). The run held
the machine's lock for heavy Nupp work, so no other build or test suite ran
beside it. One trial per case. The sandbox refused `ps`, so there are no
per-second RSS or core samples, and those fields are null. CPU seconds and peak
RSS come from `/usr/bin/time -l`: user plus sys CPU covers the build and every
descendant it waited for, and only peak RSS is for the largest single process.
Phase times come from the compiler's own trace.

## Reproduce

```sh
bench/compiler-reuse/run NEW_CHECKOUT NEW_PEER_CHECKOUT 44f2fd7ac
```

`run` makes two fresh worktrees at the revision, bootstraps from the seed, runs
`matrix.py` (self-builds), `app-matrix.py` and `check-control.py` (a small
project), `watch.py` and `c-control.sh`, and writes `build/reuse/results.json`
in the first checkout.

## Self-build

| Case | What changes | Wall s | CPU s | Peak RSS GiB | Modules redone |
| --- | --- | ---: | ---: | ---: | --- |
| seed bootstrap | first build from the seed | 236.84 | 652.13 | 2.13 | 663 of 663 |
| cold | `scripts/core-cli build`, empty caches | 238.26 | 608.58 | 2.30 | 663 of 663 |
| noop | unchanged sources, warm cache | 85.61 | 103.43 | 2.32 | 0 (663 of 663 reused) |
| body | private body edit in `nupp.cli.internal.terminal` | 67.63 | 79.37 | 1.86 | 1 of 663 |
| layout | field order of an exported type in the same module | 95.50 | 238.30 | 1.86 | 70 of 663 |
| prime | retained-piece writer, empty cache | 433.77 | 451.09 | 5.72 | 663 of 663 |
| retained-noop | unchanged, retained pieces | 63.76 | 86.23 | 2.29 | 0 (663 of 663 reused) |
| retained-body | private body edit, retained pieces | 58.97 | 69.47 | 1.86 | 1 of 663 |
| retained-layout | exported-type edit, retained pieces | 93.64 | 225.27 | 1.86 | 70 of 663 |
| peer | fresh checkout, same retained-cache store, build-local caches copied | 209.15 | 566.93 | 2.07 | 663 of 663 (0 kept pieces reused) |
| peer-fresh | fresh checkout, empty cache | 208.51 | 559.93 | 2.27 | 663 of 663 |

Cold build phases, from the compiler trace: the parallel check took 90.5 s of
wall time, and its longest dependency chain was 89.0 s across 38 components.
Catalog describe took 14.5 s, prepare 33.7 s and emit 38.1 s. Emitting the 663
modules took 197.0 s in total. The generated runtime closure took 27.1 s.

The launcher took 2.07 s to select the installed compiler in the first
checkout and 4.74 s in the peer.

## Findings

- The seed bootstrap took 236.84 s against the 388.04 s self-build accepted on
  2026-12-02 for [the native core landing](../../specs/done/runtime/native-core-landing.md),
  and against 325.91 s for this benchmark's earlier cold run at `d8dc9456d`.
  That run had 622 modules; this one has 663.
- Warm builds reuse every module, and a private body edit redoes one module.
  The floor is the work outside module checking: about 60-85 s, of which the
  generated runtime closure is 22-27 s.
- An exported-type edit redoes 70 modules in about 95 s. In the earlier run
  the same edit took 309.35 s with the default cache, and 722.75 s with
  retained pieces, where it checked the whole compiler afresh.
- A fresh checkout reuses nothing from a copied cache: `peer` and `peer-fresh`
  take the same time and produce the same bytes. Their bundle and runtime
  differ from the first checkout's because the compiler embeds the checkout
  path, as [compiler-overlay/default.md](compiler-overlay/default.md) records.
- Priming the retained-piece cache from empty costs 433.77 s, 1.8 times a
  cold build, at 5.72 GiB peak RSS.
- The warm standalone check still accepts the invalid field rename
  (`check-invalid-warm` is `ok` with no diagnostics), while a fresh check
  reports `NUPP2004`. The project build rejects it warm and fresh.
- `matrix.py` checked the products byte for byte: unchanged builds match the
  cold build, each retained build matches the default-cache build of the same
  source, and `peer` matches `peer-fresh`.
