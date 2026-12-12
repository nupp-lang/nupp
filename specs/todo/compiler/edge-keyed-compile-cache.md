---
category: Compiler
projected: true
---

# Edge-keyed compile cache

## Design

Source baseline: Nupp `core-dev` at [`1f3c50e55`](https://github.com/nupp-lang/nupp/tree/1f3c50e55).
On the core, a Nupp module the compiler bundle does not carry is compiled
from source by every process that requires it:
`require("nupp.compiler.clif.graph")` took 69 s on 2026-12-07. This plan
keeps each compiled module chunk on disk, keyed by what its compile actually
read, so a new process reuses it when those reads are unchanged. It is part
of the disk half of the retained state that
[shared incremental compilation](shared-incremental-compiler.md#design)
measures; that plan's daemon experiment starts with these caches warm.

Checking is not the cost it looked like. A guest build's first library setup
took 20.7 s of wall time but 1.9 s of CPU: 19 s of it was
`scripts/toolchain openssl` hashing OpenSSL's 161 installed files with one
process each, which nupp-lang/nupp#294 replaces with one. With the header
store warm, a fresh process indexed the 981 library files in 0.3 s and
checked 61 library modules in 3.3 s. So this plan keeps per-module records of
what each check read, which the chunk key needs, and leaves restoring checked
interfaces from disk as a measured follow-up rather than its first task.

### What already persists

These stores exist and stay. The design reuses their parts rather than
adding parallel ones.

| Store | What it keeps | Keyed by |
| --- | --- | --- |
| [`project.store`](../../../src/nupp/compiler/project/store.nupp) | Sealed plain-data bodies, two compiler stamps per file, atomic writes | Caller's key and stamp |
| Header store (`headers.buf`) | Parsed declaration headers | File bytes, path, module name |
| Prelude store (`prelude.buf`) | The checked prelude image | Prelude inputs |
| [Build state](../../../src/nupp/tools/build/cache.nupp) (`.nupp-state.json`, `checks.buf`) | Per-module artifacts and diagnostics | Source hash, dependency interface hashes, `projectDependencies`, `externalInputs` |
| [VM emit cache](../../../src/nupp/tools/vm/emitcache.nupp) | Interface images and lowering fragments for an image emit | Loads, index reads and interface digests it records itself |
| [Core chunk cache](../../../src/nupp/runtime/chunkfiles.nupp) (`NUPP_CORE_CHUNK_CACHE`) | Plain Lua chunks | Text digest, one directory per core compiler |

The build state reuses a module's artifact without checking it, but a
dependent that does need checking checks the reused module again to learn its
interface. Only the VM emit cache restores a checked interface from disk, and
it does so with its own tracker: it wraps `check.check` and `env.loaded`
instead of reading the edges that
[`incremental`](../../../src/nupp/compiler/project/incremental.nupp) records.

The test-only module cache from nupp-lang/nupp#286 keeps core module chunks
across one test run's processes. It keys every entry on a digest of all of
`src/`, so any edit under `src/` misses every module. This plan replaces that
key.

### Edges

A compile's result depends on the inputs it read. Each saved result carries
the list of those inputs, its edges, with the value each had:

| Edge | Value recorded | Source today |
| --- | --- | --- |
| Own text | Content digest and resolved path | Build state `sourceHash` |
| Compiler | `subsystemFingerprint` of the code that produced the result, `runtimeidentity`, `declarationFingerprint`, or `coreCompilerIdentity` on the core | `fingerprint` |
| Imports | Interface digest of each module whose interface or exports the check read | `inc.moduleReads` |
| Project index reads | Semantic fingerprint of each keyed lookup | `inc.projectDependencies`, `projectDependencyFingerprint` |
| External inputs | Digest of each non-module file read, absent and empty kept distinct | `inc.externalInputs`, `externalInputFingerprint` |
| Settings | Name and value of each environment variable and option the compile read | Listed by the producer |
| Lowering reads | Whatever lowering reads beyond the check (below) | New |

There is one tracker: `incremental`'s query graph. A new module,
`nupp.compiler.project.edges`, turns a checked file's query edges into a
record and asks a session whether a record still holds. It does not observe
checks itself. Producers outside the query graph (the core chunk compiler,
the VM emit cache) move onto an incremental session rather than keeping
their own read tracking.

An interface digest is the content digest of `interfacetext.text` over the
module's `interfaceimage` encoding, with source positions left out, as
`checkinputs` and the VM emit cache compute it today. A body edit that keeps
the interface keeps the digest, so the module's readers still hit.

### Validating a record

A record holds when every edge's current value equals the recorded one.
Asking an import's current interface digest must not check the import when
the import's own record holds, or validation would cost what it saves. So
validation recurses, as the VM emit cache's `isClean` does:

1. A module is fresh when its text, path, project index reads, external
   inputs and settings match its record.
2. Modules that read each other are grouped into strongly connected
   components. A group is clean when every member is fresh and every
   import outside the group has the interface digest its reader recorded.
3. An import's current digest is its recorded one when it is clean, and
   otherwise the digest of checking it now.

So every module a session checks gets a record, even when nothing but a
chunk is kept: the record is what lets a later process vouch for that module
as an import without checking it. Records are plain data: the edges, the
interface digest and the source digest, a few hundred bytes a module.

Any difference is a miss. A miss recomputes, and recomputing is always
correct. A record that does not decode, has the wrong format, or lacks a
field is a miss too.

### What is cached

**Records.** After an incremental session checks a module, it writes the
module's record when it persists. Checking is unchanged: a record only
answers whether a module's inputs moved since it was written.

**Core module chunks.** `luaload` compiles a Nupp module on the core through
[`corechunk`](../../../src/nupp/compiler/vm/corechunk.nupp). Its
module-instance environment becomes an incremental session with stores on,
and the wrapped module text is checked through it, so the check records the
same edges. The record adds the lowering reads and keeps the chunk's bytes.
`luaload` asks for the record before compiling and keeps it after. When the
chunk's own record and every import's record hold, the chunk is loaded and
nothing is checked. When an import changed, that import is checked and its
new interface digest compared, so a body edit in an import still hits.

**Checked interfaces.** A record also keeps the module's interface image and
interface digest, and a project check session writes records when it
persists, as the core chunk session does. A later session installs the
interface of an import whose record holds through the `importedModule` input
that parallel check workers already use, instead of checking the module.
With the compiler unchanged and two modules to redo, `nupp check` of the
compiler spent 65.5 s of its 74.1 s checking reused modules again for their
interfaces, so restoring them is worth its risk.

### Lowering reads

Lowering reads things the checker does not. Each is recorded as an edge:

- `recordOpening` reads the record factory's source file. It is an external
  input with its digest.
- Constant and compile-time values a module folds from an import. They are
  part of the import's exports, so its interface digest covers them. A test
  edits an imported constant and expects a miss.
- Dependency bodies used for inlining or constant specialization. The core
  chunk compiler does not inline across modules today. A producer that
  starts to records the body's content digest as an edge.
- Compile-time code and generators. Their inputs are external inputs, and
  the generator's code is covered by the compiler edge.
- The tagged profile version and the bundled declarations. Both are covered
  by the compiler edge.

A read nobody recorded is the one failure this design cannot rule out by
construction. Verify mode exists to find it.

### Verify mode

`NUPP_COMPILE_CACHE_VERIFY=1` turns every hit into a check. The producer
computes the result fresh as well and compares it with the kept one: chunk
bytes for chunks, and the interface digest for a restored interface. A
difference raises an error naming the module, the record's edges and the
first difference, and the run fails. A missed edge shows up as a red run,
never as stale code.

Verify mode costs a full compile on every hit, which would undo the cache's
saving wherever it ran. So pull requests, pushes, per-push fixpoint runs and
local runs use the cache with verify mode off. A scheduled workflow runs
twice a day on `core-dev`: it builds the compiler and runs the suites that
load cached chunks with `NUPP_COMPILE_CACHE_VERIFY=1`, starting from the
cache the previous run left, and goes red on any mismatch. A missed edge
reaches `core-dev` at most half a day before that run names it.

### Layout and lifetime

Records live in the cache directory of the project whose session checks the
module: `<outDir>/cache/edges/`, or `NUPP_CACHE_DIR` when set, as the other
stores do. The core chunk compiler's own environment is rooted at
`NUPP_COMPILER_ROOT`, so its entries live under that checkout's build
directory. `nupp clean` removes the output directory and the cache with it.

- **One file per module and kind.** An entry is named by the module's name
  and the kind (`record` or `chunk`). It holds at most `KEEP_STAMPS`
  compiler stamps, as `project.store` does, so a project holds at most two
  entries per module and kind. An edit replaces the module's entry rather
  than adding one.
- **Pruning.** A session that persists removes the entries of module names
  its project index no longer has. Nothing else grows.
- **Atomic writes.** Every write goes through `fs.writeFile`, which stages a
  file and renames it into place, with its Windows fallback. Concurrent
  processes can both write one entry; either result is correct. A reader
  sees a whole entry or none.
- **Never load-bearing.** Deleting the directory, or any entry in it, costs
  time and changes no answer.

### Code entries

`project.store` keeps plain data only. That is why its files may sit in a
project's build directory. A chunk is code, so a chunk entry found in a
checkout someone else prepared could run without its source ever being
read. A chunk entry is accepted only with an HMAC-SHA-256 over the whole
entry under a per-user key. The key is 32 random bytes kept in the user's
cache home (`NUPP_CACHE_HOME`, by default `~/.cache/nupp`), created with
owner-only permissions on first use. An entry without a valid MAC is a miss.
Records stay plain data under the store's own seal.

### Stage-zero constraints

The pinned stage-zero image compiles these sources, so the new code uses
only language features that image already understands. The design adds no
graph image format and no `nupp.lua` key: the pinned image reads the
manifest and fails on a key it does not know. Settings are environment
variables. `nupp fixpoint` checks both.

### Order

Records come first, because the chunk key reads them. Chunks follow; they
replace #286's whole-source key. The compiler bundle carrying
`nupp.compiler.clif.*` removes the largest chunk cost on its own, so the
chunk cache matters most for modules the bundle still leaves out and for
edits under `src/`, which no longer miss every module. Measuring the chunk
cache and the interface check time comes next, then restoring interfaces.
The VM emit cache moves onto records after the restore, since its cutoff
needs interface digests in the records.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_edge_cache_foundations["edge-cache-foundations Record reads, keep chunks by edge and prune them"]
    edge_cache_records["edge-cache-records Record what each check read"]
    edge_cache_corechunk_session["edge-cache-corechunk-session Check core module instances through an incremental session"]
    edge_cache_chunk_store["edge-cache-chunk-store Replace the whole-source chunk key with edges"]
    edge_cache_lifetime["edge-cache-lifetime Prune entries"]
    edge_cache_verify_schedule["edge-cache-verify-schedule Run verify mode in a scheduled workflow"]
  end
  subgraph phase_edge_cache_followups["edge-cache-followups Measure the records and decide on interfaces"]
    edge_cache_measure["edge-cache-measure Measure the chunk cache on the test suites"]
    edge_cache_interfaces["edge-cache-interfaces Decide whether to restore checked interfaces from records"]
  end
  subgraph phase_edge_cache_restore["edge-cache-restore Restore checked interfaces from records"]
    edge_cache_interface_restore["edge-cache-interface-restore Install interfaces from records that hold"]
  end
  subgraph phase_edge_cache_emit["edge-cache-emit Share the records with the VM emit cache"]
    edge_cache_emit_session["edge-cache-emit-session Check VM emit modules through an incremental session"]
    edge_cache_emitcache["edge-cache-emitcache Move the VM emit cache onto the shared records"]
  end
  edge_cache_records --> edge_cache_corechunk_session
  edge_cache_corechunk_session --> edge_cache_chunk_store
  edge_cache_chunk_store --> edge_cache_lifetime
  edge_cache_lifetime --> edge_cache_verify_schedule
  edge_cache_verify_schedule --> edge_cache_measure
  edge_cache_measure --> edge_cache_interfaces
  edge_cache_interfaces --> edge_cache_interface_restore
  edge_cache_interface_restore --> edge_cache_emit_session
  edge_cache_emit_session --> edge_cache_emitcache
```
<!-- /task-graph -->

## Tasks

- [ ] `edge-cache-foundations` Record reads, keep chunks by edge and prune them (**PHASE**)
  - [x] `edge-cache-records` Record what each check read
    - Add `nupp.compiler.project.edges`: a record from an incremental session's query edges (own source, imports' interface digests, project index reads, external inputs, settings), kept under `<outDir>/cache/edges/` when the session persists.
    - Validation recurses through imports by strongly connected group and checks an import only when its own record does not hold.
    - Tests in a fresh session: an unchanged project validates every record without a check; a body edit invalidates that module's record only; an interface edit invalidates its readers; an external input edit, a project index change, a settings change and a compiler stamp change each invalidate.
  - [x] `edge-cache-chunks` Keep core module chunks by their edges
    - [x] `edge-cache-corechunk-session` Check core module instances through an incremental session
      - `corechunk`'s module-instance environment is an incremental session with stores on, and the wrapped text is checked through it. Diagnostics and chunk bytes are unchanged for the core chunk suites.
    - [x] `edge-cache-chunk-store` Replace the whole-source chunk key with edges
      - A chunk entry holds the module-instance check's record, the record factory's source as an external input, the settings `chunkfiles.moduleEntry` lists, and the core compiler identity. `luaload` reuses a chunk whose record holds.
      - Chunk entries carry an HMAC-SHA-256 under a per-user key in the cache home. A test plants an entry without one and expects a compile.
      - `modulecachetest` passes. An edit to an unrelated file under `src/` still hits; an edit to an imported constant misses.
      - `NUPP_COMPILE_CACHE_VERIFY=1` compiles each hit fresh and fails on different bytes. A test plants a chunk with wrong bytes under a valid record and expects the failure.
  - [x] `edge-cache-lifetime` Prune entries
    - A persisting session removes entries of modules its index no longer has. A test removes a module and sees its entry go.
  - [x] `edge-cache-verify-schedule` Run verify mode in a scheduled workflow
    - A workflow on a twice-daily schedule (and on dispatch) checks out `core-dev`, restores the previous run's chunk cache, and runs the suites that load cached chunks with `NUPP_COMPILE_CACHE_VERIFY=1`. Any mismatch fails the run.
    - No pull request, push or fixpoint job sets the variable. The CI change classifier and `.github/ci-coverage.json` account for the new workflow, and `cichangeclassifiertest` passes.
- [ ] `edge-cache-followups` Measure the records and decide on interfaces (**PHASE**)
  - [ ] `edge-cache-measure` Measure the chunk cache on the test suites
    - `bench/compile-cache/results.md` records before and after suite times for the suites that load modules the compiler bundle does not carry, cold and warm, with verify mode on and off.
  - [ ] `edge-cache-interfaces` Decide whether to restore checked interfaces from records
    - Measure what a fresh process spends checking modules whose records hold, across `buildtest`, the bundle and builtin suites and `nupp check` of the compiler, and decide to restore when it saves more than a second a process.
    - The `## Interfaces` section of `bench/compile-cache/results.md` records the measured check time per process and the restore or close decision.
- [ ] `edge-cache-restore` Restore checked interfaces from records (**PHASE**)
  - [ ] `edge-cache-interface-restore` Install interfaces from records that hold
    - Records carry the module's interface image and its interface digest. A project check session writes records when it persists, as the core chunk session does.
    - A session installs the interface of an import whose record holds through `importedModule` rather than checking it. `edges.holds` cuts off at an import whose interface digest is unchanged.
    - After a private body edit with the compiler unchanged, `nupp check` redoes the edited module and its readers and checks no reused module again. `bench/compile-cache/results.md` records the time against the numbers above.
    - `NUPP_COMPILE_CACHE_VERIFY=1` also checks each restored module and fails on a different interface digest. A test plants a record with a wrong image and expects the failure.
- [ ] `edge-cache-emit` Share the records with the VM emit cache (**PHASE**)
  - [ ] `edge-cache-emit-session` Check VM emit modules through an incremental session
    - `nupp.tools.vm.project`'s emit environment is an incremental session's, and the emit's checks go through it, so they record query edges. Emitted images are unchanged on the VM emit suites.
  - [ ] `edge-cache-emitcache` Move the VM emit cache onto the shared records
    - The VM emit cache reads records from `nupp.compiler.project.edges` instead of wrapping `check.check` and `env.loaded`, and restores interfaces from the records' interface images instead of keeping its own. Its replay counts on the existing emit tests are unchanged.
