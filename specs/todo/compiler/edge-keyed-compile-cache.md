---
repo: nupp
category: Compiler
---

# Edge-keyed compile cache

## Design

Source baseline: Nupp `core-dev` at [`1f3c50e55`](https://github.com/nupp-lang/nupp/tree/1f3c50e55).
Every new process redoes two kinds of work that an earlier process already
did with the same inputs:

| Work | Cost measured on 2026-12-07 | Kept across processes today |
| --- | --- | --- |
| Checking the compiler's library for a guest build | 19.7 s first time in a process, 0.55 s after | Headers and the prelude only |
| Compiling a Nupp module the compiler bundle does not carry, on the core | 69 s for `require("nupp.compiler.clif.graph")` | Plain Lua chunks only |

This plan keeps both results on disk, keyed by what each compile actually
read, so a new process reuses them when those reads are unchanged. It is the
disk half of the retained state that
[shared incremental compilation](shared-incremental-compiler.md#design)
measures; that plan's daemon experiment starts with these caches warm.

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

The test-only module cache in nupp-lang/nupp#286 keeps core module chunks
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

Any difference is a miss. A miss recomputes, and recomputing is always
correct. A record that does not decode, has the wrong format, or lacks a
field is a miss too.

### What is cached

**Checked interfaces.** After an incremental session checks a module, it
writes the module's record, interface image and diagnostics. When a later
session's query asks for a clean module's interface or exports, it decodes
the image into the session's own identities and installs it through the
`importedModule` input that parallel check workers already use. The module is
not checked. A caller that wants the module's diagnostics or parse still
gets a full check, so `nupp check` reports exactly what it does now.
`checkinputs` and the piece store read a clean module's recorded interface
digest instead of encoding the interface again.

**Core module chunks.** `luaload` compiles a Nupp module on the core through
[`corechunk`](../../../src/nupp/compiler/vm/corechunk.nupp). Its
module-instance environment becomes an incremental session with stores on,
and the wrapped module text is checked through it, so the check records the
same edges. The record adds the lowering reads and keeps the chunk's bytes.
`luaload` asks for the record before compiling and keeps it after.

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
bytes for chunks, the interface digest and diagnostics for interfaces. A
difference raises an error naming the module, the record's edges and the
first difference, and the run fails. A missed edge shows up as a red run,
never as stale code.

CI sets the variable for its test and build jobs. `nupp fixpoint` sets it
for each stage it runs after the stage-zero image. Verify mode costs a full
compile on every hit, so local runs leave it off.

### Layout and lifetime

Records live in the cache directory of the project whose session checks the
module: `<outDir>/cache/edges/`, or `NUPP_CACHE_DIR` when set, as the other
stores do. The core chunk compiler's own environment is rooted at
`NUPP_COMPILER_ROOT`, so its entries live under that checkout's build
directory. `nupp clean` removes the output directory and the cache with it.

- **One file per module and kind.** An entry is named by the module's name
  and the kind (`interface` or `chunk`). It holds at most `KEEP_STAMPS`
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
Interface entries stay plain data under the store's own seal.

### Stage-zero constraints

The pinned stage-zero image compiles these sources, so the new code uses
only language features that image already understands. The design adds no
graph image format and no `nupp.lua` key: the pinned image reads the
manifest and fails on a key it does not know. Settings are environment
variables. `nupp fixpoint` checks both.

### Order

Interfaces come first. The chunk key needs each import's interface digest,
and only a kept interface makes that digest cheap to validate. The interface
store also helps every process that checks the library: guest builds,
`nupp check`, `nupp build` and the first request of an LSP session. The
compiler bundle carrying `nupp.compiler.clif.*` removes the largest chunk
cost on its own, which leaves chunks less urgent.

## Tasks

- [ ] `edge-cache-interfaces` Keep checked interfaces across processes
  - Add `nupp.compiler.project.edges`: a record from an incremental session's query edges, a validation that recurses through clean imports by strongly connected group, and a store of records, interface images and diagnostics under `<outDir>/cache/edges/`.
  - An incremental session with stores on writes a record for each module it checks and installs a clean module's interface through `importedModule` instead of checking it. Diagnostics and parse requests still check.
  - Tests in a fresh process: an unchanged project restores every module; a body edit checks that module only; an interface edit checks its readers; an external input edit, a project index change, a settings change and a compiler stamp change each miss.
  - `NUPP_COMPILE_CACHE_VERIFY=1` checks each restored module too and fails on a different interface digest or diagnostics. A test plants a record with a wrong interface and expects the failure.
  - The second process's library check for a guest build costs less than half the first's, measured in the same test run.
- [ ] `edge-cache-lifetime` Prune entries and turn verify mode on in CI and fixpoint
  - A persisting session removes entries of modules its index no longer has. A test removes a module and sees its entry go.
  - CI's test and build jobs set `NUPP_COMPILE_CACHE_VERIFY=1`, and `nupp fixpoint` sets it for every stage after stage zero.
  - `checkinputs` and the piece store use a clean module's recorded interface digest instead of encoding it again.
- [ ] `edge-cache-chunks` Keep core module chunks by their edges
  - [ ] `edge-cache-corechunk-session` Check core module instances through an incremental session
    - `corechunk`'s module-instance environment is an incremental session with stores on, and the wrapped text is checked through it. Diagnostics and chunk bytes are unchanged for the core chunk suites.
  - [ ] `edge-cache-chunk-store` Replace the whole-source chunk key with edges
    - A chunk record holds the module-instance check's edges, the record factory's source as an external input, the settings `chunkfiles.moduleEntry` lists, and the core compiler identity. `luaload` reuses a chunk whose record holds.
    - Chunk entries carry an HMAC-SHA-256 under a per-user key in the cache home. A test plants an entry without one and expects a compile.
    - The tests in nupp-lang/nupp#286's `modulecachetest` pass. An edit to an unrelated file under `src/` still hits; an edit to an imported constant misses.
    - Verify mode compiles each hit fresh and fails on different bytes.
- [ ] `edge-cache-emitcache` Move the VM emit cache onto the shared records
  - The VM emit cache reads records and interfaces from `nupp.compiler.project.edges` instead of wrapping `check.check` and `env.loaded`. Its replay counts on the existing emit tests are unchanged.
- [ ] `edge-cache-measure` Measure the caches on the test suites
  - Publish before and after suite times for `buildtest`, the bundle and builtin suites, and the suites that require `nupp.compiler.clif.*`, cold and warm, with verify mode on and off.
