# Edge-keyed compile cache measurements

Measured on 2026-12-12 at core-dev
[`499729b65`](https://github.com/nupp-lang/nupp/tree/499729b65) for
[the edge-keyed compile cache](../../specs/todo/compiler/edge-keyed-compile-cache.md).
Host: Apple M5 Pro, 18 cores, 48 GiB, macOS 26.7.3. Every run held the
machine's lock for heavy Nupp work, so no other build or suite ran beside it.
One trial per case, so differences of a few seconds are noise.

## Which suites load modules the bundle leaves out

A full `./bin/nupp test --fresh --jobs=6` on an empty module cache
(`NUPP_CORE_MODULE_CACHE`) passed all 5728 tests in 2163 s and kept 31 chunks
of 29 modules, with 361 records. These are the modules the compiler bundle
does not carry and some suite loads:

- `serde`, `serde.document`, `serde.adapters` and `nupp.serde.internal.*`
  (`aggregate`, `document`, `documentwriter`, `indexed`, `list`, `readplan`,
  `view`)
- `nupp.codec.json.internal.*` (`builder`, `decode`, `decoder.eager`,
  `decoder.fused`, `decoder.serde`)
- `events`, `coroutine.host`, `io.net`, `io.internal.uritypes`,
  `nupp.io.net`, `nupp.io.net.internal`, `nupp.io.net.internal.tls`,
  `nupp.io.net.internal.tlstypes`, `nupp.io.http.contracts`,
  `nupp.runtime.browser.uri`
- `nupp.compiler.neutralpolicy`, `nupp.compiler.pe.stitch`,
  `nupp.compiler.vm.coregraphcodec`, `nupp.compiler.vm.guestprofile`

The suites the verify workflow names (`nativephysicalgraphtest`,
`nativeobjecthashtest`, `pehandlertest`) keep nothing now: the bundle carries
every module they load. On an empty cache, a warm one and with verify mode
on, the three took 36-39 s each time and wrote no entry.

## Suite times

The twelve suites that load those modules, `./bin/nupp test --fresh --jobs=6`.
Times are each suite's runner-reported duration in seconds, summed over its
shards. All 206 tests passed in every case.

- **before**: `NUPP_TEST_MODULE_CACHE=0`, nothing kept.
- **cold**: an empty `NUPP_CORE_MODULE_CACHE`.
- **warm**: the same directory again.
- **verify**: the same pair in a second directory with
  `NUPP_COMPILE_CACHE_VERIFY=1`.

| Suite | before | cold | warm | cold, verify | warm, verify |
| --- | ---: | ---: | ---: | ---: | ---: |
| `coregraphcodectest` | 383.9 | 590.3 | 99.8 | 392.8 | 363.6 |
| `pestitchtest` | 101.0 | 128.0 | 57.0 | 139.9 | 110.0 |
| `serdetest` | 62.2 | 76.5 | 63.7 | 76.8 | 79.4 |
| `eventschecktest` | 39.6 | 30.4 | 32.6 | 31.3 | 33.4 |
| `tlstest` | 35.5 | 68.5 | 68.0 | 92.4 | 93.6 |
| `jsonfacadedefaulttest` | 22.9 | 21.8 | 21.7 | 22.1 | 25.1 |
| `eventstest` | 12.8 | 26.0 | 24.0 | 23.9 | 28.0 |
| `uritest` | 12.7 | 12.7 | 12.9 | 13.0 | 13.5 |
| `jsonfuseddifferentialtest` | 10.9 | 12.2 | 8.1 | 11.3 | 54.6 |
| `nettest` | 8.5 | 25.0 | 37.9 | 43.8 | 63.5 |
| `jsonpolicytest` | 4.2 | 4.4 | 1.3 | 2.9 | 46.8 |
| `neutralpolicytest` | 0.0 | 0.0 | 0.0 | 0.0 | 39.6 |
| **Run, wall s** | 240.5 | 318.6 | 151.7 | 269.1 | 267.0 |

### Findings

- Warm, the run takes 151.7 s against 240.5 s with nothing kept, 37% less.
  Nearly all of it is `coregraphcodectest` (383.9 s to 99.8 s) and
  `pestitchtest` (101.0 s to 57.0 s).
- Cold costs more than keeping nothing: 318.6 s against 240.5 s, and
  `coregraphcodectest` goes from 383.9 s to 590.3 s. A process that keeps a
  chunk checks the module through the recording session and writes a record
  of every module that session checked.
- `nettest`, `tlstest` and `eventstest` are slower with the cache, warm as well
  as cold (`nettest` 8.5 s before, 37.9 s warm). Each loads a few small
  modules, so a hit's validation, which opens the recording session, may cost
  more than compiling them did. Not confirmed with a trace.
- Verify mode costs what the cache saves: warm with verify takes 267.0 s,
  above nothing kept. That is the reason it runs only on the schedule.
- The 40 s that `jsonpolicytest`, `jsonfuseddifferentialtest` and
  `neutralpolicytest` gain warm with verify is not their own verify cost: run
  alone, `jsonpolicytest` took 16.3 s cold, 14.0 s warm and 16.5 s warm with
  verify. In the twelve-suite run it is load time in a shared-lane process
  (39-47 s), where the process's first verified hit compiles fresh through the
  recording session beside five other shards and is charged to whichever
  suite loaded it.

## Interfaces

What a fresh process spends checking modules it reuses, which restoring their
interfaces from records would save.

### `nupp check` of the compiler

`./bin/nupp check --json` in a fresh worktree of this checkout (1022 modules),
from its `timing` report. The edits are private body edits, reverted after.

| Case | Wall s | Check total s | Modules redone | Serial check s |
| --- | ---: | ---: | ---: | ---: |
| cold | 76.2 | 71.0 | 1022 | 1.5 (parallel 55.2) |
| warm | 8.8 | 6.7 | 0 | 1.3 |
| body edit in `nupp.compiler.fs` | 253.2 | 75.6 | 1022 | 1.5 (parallel 57.4) |
| that edit reverted | 79.1 | 74.1 | 2 | 65.5 |
| body edit in `nupp.serde.internal.document` | 144.9 | 76.0 | 1022 | 1.7 (parallel 57.4) |
| that edit reverted | 29.0 | 24.1 | 18 | 15.3 |

- An edit under `src/` rebuilds the core compiler first (the rest of the wall
  time), and its new identity redoes all 1022 modules. Records are keyed by
  the compiler identity, so they miss here too and restore saves nothing.
- With the compiler unchanged, the session checks only the modules that
  changed, but it checks reused modules again to learn their interfaces. With
  2 modules to redo, the serial check took 65.5 s; its slowest entries were
  reused modules (`nupp.compiler.vm.legacylower` 8.9 s,
  `nupp.compiler.types.generics` 5.0 s). With 18 modules to redo, it took
  15.3 s. That is 10-60 s a process spent on modules whose inputs did not move.

### Build, bundle and builtin suites

Every suite of the three: `buildtest`; the whole `bundle` group
(`./bin/nupp test --list-groups`: `bundlebuffertest`, `bundlechanneltest`,
`bundleddeclstest`, `bundlededicatedtest`, `bundleforktest`,
`bundlelifetimetest`, `bundleprovidertest`, `bundleschedulertest`,
`bundlescopetest`, `bundlesignaturetest`, `bundletest`, `bundlethreadtest`);
and every `builtin*test` suite (`builtinregistrytest`, `builtinwithouttest`,
`builtinpackagetest`, `builtinclosuretest`, `builtinyamltest`). Each ran with
`NUPP_COMPILE_CACHE_TRACE=1`, which names every module that reaches the chunk
path and why it was or was not kept.

| Run | Cache | Wall s | Kept modules checked |
| --- | --- | ---: | ---: |
| `buildtest`, `bundletest` and the five builtin suites | warm from the full run | 553.2 | 0 |
| the 12 `bundle` suites | empty | 816.4 | 0 |

Per suite in the `bundle` run, summed over its shards: `bundletest` 1374.7 s
(8 shards), `bundleschedulertest` 283.9 s, `bundlethreadtest` 201.5 s
(2 shards), `bundlededicatedtest` 192.3 s, `bundlechanneltest` 190.7 s,
`bundlelifetimetest` 169.5 s, `bundleforktest` 163.9 s, `bundleddeclstest`
154.2 s, `bundlescopetest` 149.3 s, `bundleprovidertest` 146.6 s,
`bundlebuffertest` 122.3 s, `bundlesignaturetest` 0.7 s.

In both runs the only module the chunk path met was `nupp.snapshot`, which is
checked in a project's environment and so keeps nothing; the empty-cache run
kept no file. These suites spend 0 s a process checking modules whose records
hold, so restore saves them nothing. Two `bundletest` cases failed in both
runs only because the trace wrote to stderr where they read it; the full run
without the trace failed none.

### Core module chunks

A fresh core chunk session spent 13.7 s checking `nupp.compiler.neutralpolicy`,
which reads no other module, so that time is session setup and restore would
not save it. The per-module comparison for the other 28 kept modules, a check
with their imports checked from source against one with those interfaces
installed through `importModules`, was not measured.

### Decision

Restore. `nupp check` of the compiler spends 15-65 s a process checking
reused modules again, well over a second. The saving is in project check
sessions, which write no records today, so
[`edge-cache-interface-restore`](../../specs/todo/compiler/edge-keyed-compile-cache.md)
makes them write records with interface images and installs clean ones
through `importedModule`.

### After restore

Every baseline case again, as paired runs: before is `core-dev` at
`2f155348a`, before restore; after is this branch at `0fc9a16b0`. Each worktree
had its core compiler built and its check cache filled once first. A trial
runs every case in the before worktree and then in the after worktree, case
by case, inside one `/tmp/nupp-cpu.sh` hold, so no other build that takes the lock ran beside
them; the 1-minute load average when each run started was
3.28-7.57. Each run is `./bin/nupp check --json`: wall time, and
`Check total` from its `timing` report. A cold run moves the worktree's check
cache (`build/cache`) aside first; the compiler is already built.

A trial's steps are cold, warm, a body edit in `nupp.compiler.fs`, that edit
reverted, a body edit in `nupp.serde.internal.document`, that edit reverted.
Both files are compiler sources, so one run of each edit and revert pair meets
a compiler identity with no records and redoes all 1022 modules. Which run of
the pair that is depends on which compiler the core CLI already holds: in the
first trial it was the edit, in the later ones the revert. Runs are grouped
below by what they did, with medians over every run in the group.

| Case | Runs | Wall s before | Wall s after | Change | Check total s before | Check total s after | Change | Modules redone |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| cold | 3 + 3 | 71.4 | 99.5 | +28.1 | 69.2 | 97.5 | +28.3 | 1022 |
| warm | 3 + 3 | 8.7 | 8.3 | -0.4 | 6.9 | 6.5 | -0.4 | 0 |
| a body edit under `src/` (new compiler identity) | 6 + 6 | 80.2 | 109.5 | +29.2 | 73.6 | 102.6 | +29.0 | 1022 |
| `nupp.compiler.fs` differs from its record, compiler unchanged | 3 + 3 | 14.3 | 14.3 | +0.0 | 9.2 | 8.8 | -0.4 | 1 |
| `nupp.serde.internal.document` differs from its record, compiler unchanged | 3 + 3 | 29.0 | 25.4 | -3.6 | 24.0 | 20.4 | -3.5 | 14-15 |

- cold: wall before 71.1, 71.4, 74.4; after 102.3, 97.4, 99.5. Check total before 69.0, 69.2, 72.2; after 99.1, 95.6, 97.5. Phase medians, before → after: parallel check 53.8 → 77.9, check 1.5 → 1.5, persist 1.8 → 5.2, scan 2.4 → 3.0, generate 9.6 → 9.7.
- warm: wall before 8.7, 8.7, 8.8; after 8.2, 8.5, 8.3. Check total before 6.9, 6.7, 6.9; after 6.5, 6.5, 6.4. Phase medians, before → after: check 1.3 → 0.2, persist 0.8 → 0.9, scan 2.3 → 2.9, generate 1.9 → 1.9.
- a body edit under `src/` (new compiler identity): wall before 251.6, 140.8, 77.2, 79.2, 76.2, 81.2; after 285.2, 171.4, 108.0, 109.0, 106.0, 109.9. Check total before 74.0, 74.0, 71.4, 73.3, 70.5, 75.7; after 102.2, 104.1, 102.1, 103.1, 99.8, 104.3. Phase medians, before → after: parallel check 55.6 → 78.3, check 1.5 → 1.5, persist 3.0 → 9.2, scan 2.4 → 3.0, generate 10.1 → 9.9.
- `nupp.compiler.fs` differs from its record, compiler unchanged: wall before 15.0, 14.3, 14.2; after 14.8, 14.0, 14.3. Check total before 10.3, 9.2, 9.1; after 10.0, 8.8, 8.8. Phase medians, before → after: check 2.1 → 0.2, persist 2.3 → 2.5, scan 2.3 → 3.7, generate 1.9 → 1.9.
- `nupp.serde.internal.document` differs from its record, compiler unchanged: wall before 28.2, 29.3, 29.0; after 24.4, 25.4, 25.8. Check total before 23.5, 24.1, 24.0; after 19.3, 20.4, 20.7. Phase medians, before → after: check 15.2 → 7.6, persist 3.3 → 4.2, scan 2.5 → 5.5, generate 2.2 → 2.2.

The `src/` rows' wall times include rebuilding the core compiler where the
core CLI held none for those sources (the first trial's two edits); their
check totals do not. At the start of a run, 0-2 other Nupp processes were
found; this trial held the CPU lock.

What the rows say:

- Gains are only where the compiler is unchanged and a module differs from
  its record. There the serial check falls from 2.1 s to 0.2 s for
  `nupp.compiler.fs` (wall unchanged, check total -0.4 s) and from 15.2 s to
  7.6 s for `nupp.serde.internal.document` (wall -3.6 s); in the second, scan
  rises from 2.5 s to 5.5 s, where restore decides and installs the records
  the session reads. The 65.5 s serial check the `## Interfaces` table records
  for the `nupp.compiler.fs` revert did not recur in any before run here
  (2.1 s), so that table overstates what restore saves on that case.
- Warm is within noise (wall -0.4 s): its serial check falls from 1.3 s to
  0.2 s and its scan rises by 0.6 s.
- Cold and every edit under `src/` cost about 29 s more of check total, which
  is this branch's work, not machine drift: the paired before runs did not
  move. 23-24 s of it is the parallel check. A worker checks again,
  against the finished cycle, each of the 34 modules it first checked inside
  a require cycle entered at another module, so that the module's record
  says what it reads, and every worker makes and encodes a record with an
  interface image for each module it checks. Persist, which writes those
  records, adds 3-6 s, and scan about 0.6 s.
- One cold run each, outside these pairs, at this code with parts turned off
  by a local patch: check total 73.0 s with no worker records at all, and
  95.6 s with everything on; at the code before workers encoded their own
  records, 87.5 s with only the cycle recheck turned off.
- Three cuts brought the cost down from round 3's runs (cold check total
  134.5 s, warm 16.6 s, in another worktree): pruning no longer opens the
  record of every file the project lists; workers encode their records and
  the coordinator only writes them (its share of persist fell from 10.7 s to
  2.4 s in one cold run); and a carried declaration's header is parsed once a
  session, and not at all while the restore hook is itself running.
- What is checked: with the session's counts printed by a local patch, warm
  checks 5 modules and installs 30 at `0fc9a16b0`; at `049ac6ece`, whose
  checking this branch has not changed since, the `nupp.compiler.fs` revert
  checks 6 (1 redone) and the `nupp.serde.internal.document` revert 19
  (14 redone). Beyond the modules redone, each checks only the 5 plain Lua
  modules the source set links (`nupp.array.internal.storage`,
  `nupp.io.internal.nativebuffer`, the two `lunajson` modules and
  `nupp.serde.internal.identity`), which have no image, and no reused `.nupp`
  module.

## Reproduce

```sh
SUITES="serdetest jsonfuseddifferentialtest jsonfacadedefaulttest jsonpolicytest eventstest eventschecktest nettest tlstest uritest coregraphcodectest neutralpolicytest pestitchtest"
NUPP_TEST_MODULE_CACHE=0 ./bin/nupp test --fresh --jobs=6 --json $SUITES
dir=$(mktemp -d)
NUPP_CORE_MODULE_CACHE=$dir ./bin/nupp test --fresh --jobs=6 --json $SUITES   # cold
NUPP_CORE_MODULE_CACHE=$dir ./bin/nupp test --fresh --jobs=6 --json $SUITES   # warm
```

Add `NUPP_COMPILE_CACHE_VERIFY=1` and a fresh directory for the verify pair.
