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

Every case above again at `049ac6ece`, in a worktree of its own whose last
runs were under another compiler, so the first run is cold (its wall time
includes rebuilding the core compiler). Each is `nupp check --json`, with a
local patch that prints `stats.sessionChecks` and `stats.restoredInterfaces`
beside its `timing` report: `Session checks` is every
module the session checked, and `Installed` the interfaces installed from
records instead. The edits are the same kind of private body edit, reverted
after.

| Case | Wall s | Check total s | Modules redone | Serial check s | Session checks | Installed | Baseline serial check s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| cold | 365.4 | 134.5 | 1022 | 1.5 (parallel 89.2) | 105 | 0 | 1.5 |
| warm | 18.4 | 16.6 | 0 | 0.2 | 5 | 30 | 1.3 |
| body edit in `nupp.compiler.fs` | 201.1 | 125.9 | 1022 | 1.5 (parallel 82.4) | 105 | 0 | 1.5 |
| that edit reverted | 22.9 | 18.0 | 1 | 0.2 | 6 | 56 | 65.5 |
| body edit in `nupp.serde.internal.document` | 207.1 | 127.1 | 1022 | 1.5 (parallel 83.1) | 105 | 0 | 1.7 |
| that edit reverted | 35.4 | 30.4 | 14 | 8.0 | 19 | 67 | 15.3 |

- With the compiler unchanged, the serial check fell from 65.5 s to 0.2 s when
  1 module is redone, and from 15.3 s to 8.0 s when the edited module's readers
  are redone (14 modules here, 18 in the baseline run). The warm run's fell
  from 1.3 s to 0.2 s.
- An edit under `src/` still redoes all 1022 modules: the new core compiler's
  identity misses every record.
- Session checks beyond the modules redone are, in every row after cold, the 5
  plain Lua modules the source set links (`nupp.array.internal.storage`,
  `nupp.io.internal.nativebuffer`, the two `lunajson` modules and
  `nupp.serde.internal.identity`), which have no image and are checked where
  they are read. No reused `.nupp` module is checked again.
- A parallel check worker does not settle require cycles, so 34 of the modules
  it checks were checked inside a cycle entered at another module, and such a
  check is no record of what the module reads. Each is now checked again
  against the finished cycle so its record can be made
  (`nupp.compiler.runtime.typewitness`, which the
  `nupp.serde.internal.document` revert reads, was one). That raised the cold
  parallel check from 60.3-67.8 s in six cold runs at `7fda318ae` to
  82.4-89.2 s here.
- Persist, which now also writes each checked module's record and interface
  image, took 10.2-27.5 s. The runs above did not report persist, so how much
  of that the records add is not measured here.

## Reproduce

```sh
SUITES="serdetest jsonfuseddifferentialtest jsonfacadedefaulttest jsonpolicytest eventstest eventschecktest nettest tlstest uritest coregraphcodectest neutralpolicytest pestitchtest"
NUPP_TEST_MODULE_CACHE=0 ./bin/nupp test --fresh --jobs=6 --json $SUITES
dir=$(mktemp -d)
NUPP_CORE_MODULE_CACHE=$dir ./bin/nupp test --fresh --jobs=6 --json $SUITES   # cold
NUPP_CORE_MODULE_CACHE=$dir ./bin/nupp test --fresh --jobs=6 --json $SUITES   # warm
```

Add `NUPP_COMPILE_CACHE_VERIFY=1` and a fresh directory for the verify pair.
