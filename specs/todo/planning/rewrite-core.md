---
category: Planning
---

# Rewrite the compiler core

Nupp compiles one portable typed IR ahead of time with its own arm64
and x86-64 backends. An optional interpreter reads that IR directly.
There is no JIT. A saved task can move between those machines even if
neither application ships the interpreter.

```text
source -> checked declarations -> verified portable typed IR
                                    |-> Nupp backend -> native artifact
                                    |-> optional direct interpreter
```

## Requirements

- Define each operation once. Preserve checked types, effects, ownership
  and suspension through serialization, optimization and execution.
  A module encodes this IR. There is no second bytecode instruction set.
- Build development and release binaries ahead of time. Neither requires
  LLVM or a runtime compiler. Dynamic code needs a compatible prebuilt
  artifact or the interpreter. Fail before initialization otherwise.
- Keep the core easy to extend. Resolve operation definitions and target
  implementations at build time as [source layout](../../design/planning/rewrite-core/handlers-and-staging.md#source-layout-and-extension)
  describes.
- Keep portable modules, target-specific artifacts and saves distinct.
  A save describes logical state and the program it needs. Restore through
  compatible resume entries without generating code.
- Make the core correct first. Phases, landings and deletions wait on tests,
  conformance and fixpoint, never on a performance number, as
  [Correct first](#correct-first) says.
- Reach the targets in [Gates](#gates) after that, by proving lifetimes and
  eliminating unnecessary storage and reference traffic.
- Run without GC in every target, including the compiler, language server,
  interpreter, native builds and dynamically loaded
  code. Infer ownership without lifetime annotations. See the
  [decision](../../design/planning/rewrite-core/placement-and-collector.md)
  and [evidence](../../design/planning/ownership-evidence.md).
  The existing runtime remains a migration baseline until cutover.
- Rebuild after a body edit within the development budget, by
  invalidating per declaration and reusing unaffected native objects.
- Keep the stage-zero rules in [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler):
  `src/` uses only what the pinned image understands, and the runtime loads
  the pinned image's format until the pin moves past it.
- Delete each piece of the old route as soon as the new core covers it, as
  [Deletion schedule](#deletion-schedule) says, and hold the new core to
  [Line budget](#line-budget).
- Settle each one-way door in a contract the owner approves before any
  phase that cites it starts.

## Design

Build a new compiler and runtime in Nupp under `src/compiler/`. Freeze
the legacy compiler after batch 17 except for bootstrap blockers. Use
the existing stage-zero path until the new native seed can take over.
See [the compiler reset](../../design/planning/rewrite-core/compiler-reset.md)
for the implementation order, module boundaries and MBP handoff.

The first executable slice includes typed checking, direct typed IR,
hash-consing, bounded decision sharing, mapped storage and incremental
native fragments. Validate the entire edit through launch. No new compiler
implementation goes under `src/nupp/`. Use Nupp's own native lowering from
the start. Preserve the existing public `compiler` API during migration.

The contracts below still define required behavior. The reset replaces the
previous plan to extend the old checker and VM graph. Keep the old task
IDs as a coverage checklist. An old task cannot restart work on a frozen
implementation.

### Contracts

Five design records hold the decisions the phases build. Each is approved
by the owner before a phase that cites it starts, and each says what it
replaces.

| Contract | Holds |
| --- | --- |
| [Language core](../../design/planning/rewrite-core/language-core.md) | Numbers and untyped constants, 0-based indexing, `T?`, UTF-8 strings and `bytes`, nominal records and structs, structural interfaces, the method protocol, collections, errors, closures, module state, effects, refinements, comptime |
| [Portable typed IR](../../design/planning/rewrite-core/typed-bytecode.md) | Typed blocks and edges, ownership, wire format, verification and logical resume points |
| [Execution](../../design/planning/rewrite-core/handlers-and-staging.md) | Shared semantics, optional direct interpretation, comptime and native lowering |
| [Storage and reclamation](../../design/planning/rewrite-core/placement-and-collector.md) | Inferred owners, regions, result storage, explicit destruction, independent sharing, cycle safety, history and worker transfer |
| [Incremental compiler](../../design/planning/rewrite-core/incremental-compiler.md) | Queries per declaration, early cutoff, flat interned data, arenas, parallel checking, per-function artifacts and linking |

### Gates

A gate measures how far the new core is from an eventual target. A missed
target stops no merge, phase or deletion. Each throughput or latency target is
a ratio against a reference implementation of the same program run on the same
machine. [Performance gates](../performance/performance-gates.md#targets) holds
the approved numbers, names the references and builds the fixtures and the
scripts that report each gate.

| Gate | Measured on | Eventual target | Measured by |
| --- | --- | --- | --- |
| Rebuild | The compile fixtures | The [rebuild budgets](../performance/performance-gates.md#targets), such as 0.1 s from a body edit to the first diagnostic and 0.5 s to a runnable dev binary | `core-rebuild-measured` |
| Throughput checkpoint | Are We Fast Yet | Geometric mean at or below 1.0 of HotSpot limited to its C1 tier | `opt-checkpoint-measured` |
| Throughput | Are We Fast Yet, at steady state | Geometric mean at or below 1.0 of the managed-runtime reference | `core-throughput-measured` |
| Native throughput | Idiomatic Benchmarks Game programs | Geometric mean at or below 1.2 of the native reference | `core-throughput-measured` |
| Tail latency | The 60 Hz game fixture and a libuv server under load | p99 and p999 at or below 1.1 of the native reference | `core-latency-measured` |
| Ownership cost | The placement report and executed operations | Zero avoidable shared allocations on hot paths without annotations | `collector-budgets-measured` |

The tasks in the last column belong to
[performance tuning](../performance/performance-tuning.md#tasks), which no
other spec waits on.

Run the replacement work on the MacBook Pro. Report local development
measurements separately from historical reference-host gates. Leave any
unavailable cross-host evidence open until measured.

### Correct first

Run conformance first on the direct interpreter, then compare both
native profiles against the same cases. Verify the native compiler and
language server, fixpoint, and cross-host restore. A speed result cannot
substitute for any of these checks. Tune each correct implementation
using [performance tuning](../performance/performance-tuning.md#design).
Ownership inference and `Region<T>` follow their own dependencies.

### Phases

Follow the [build order](../../design/planning/rewrite-core/compiler-reset.md#build-order).
Start the source database, direct producer, native lowering and runtime
against the same typed IR fixtures. Prove a private edit, signature change,
undo and cache reopen before scaling out language coverage. Include
inferred ownership and explicit destruction in the first managed values.

Run the interpreter and native conformance suites, portable saves and
patched replay, then verify the new compiler's self-build. Publish the
new seed before deleting bootstrap compatibility.

### Deletion schedule

- Replace the separate comptime evaluator when direct IR evaluation
  passes conformance and frozen data round trips.
- Remove runtime compilation, stencils, tier transitions and executable
  memory management when prebuilt artifacts cover native execution.
  Keep ordinary error handling, suspend points and debugger locations.
- Prove the new compiler rebuilds itself starting with the pinned seed.
  Publish a compatible successor and advance the pins before deleting
  the last required legacy decoder. Remove old bytecode writers, handlers,
  generated C and redundant lowering as their consumers switch.
- Remove tracing and migration counters after ownership, rewind and
  retention checks pass. Snapshot traversal runs only for capture and
  restore.

### Line budget

Keep the new core within 45,000 lines across IR, verification, lowering,
the interpreter, optimization and native emission. Check at each phase's
duplication and structure pass.

### Landing order

Within each reset milestone, take the lowest applicable stage first.
The stages below prioritize work on the replacement. Legacy migrations
and tuning outside the bootstrap exception stay frozen.

| Stage | Specs | Why this place |
| --- | --- | --- |
| 1 | rewrite-core and its member specs: performance-gates, editions-and-migration, edition-two-types, test-suite-reset, then core-interpreter, incremental-core, nogc, snapshot-cards, regions, native-code, stencil-tier, optimizing-tier, owned-backend-arm64 and collector-and-barrier as their phases write them | Every later task runs on the new core. |
| 2 | nupp-text-patterns (except specialization), snapshot-policies (except dirty tracking, delta capture and cross-host exchange), nupp-language-contract's library and diagnostic tasks, associated-types-adoption, nupp-workspaces, nupp-api-on-main, os-filesystem, compression, copy-reduction, debugger's first release | They do not depend on the route being replaced. |
| 3 | vectorization, x64-register-allocation, nupp-text-patterns specialization, parallel-game-storage worker-lane jobs, simd-and-wasm-packs, math-everyday-geometry, task-queues-and-progress, workers-and-channels, error-handling, effect-bounds, imports, write-tracking, if-expressions, syntax-boundaries | They wait to be re-pointed at the native optimizer and the ownership runtime, or are language features, which wait for core-interpreter. |

device-track, performance-tuning and value-contracts have no stage. Take
value-contracts in the new compiler as the bounds pass it extends allows, device-track whenever
someone is free for it, and a tuning step whenever the implementation it measures has
landed.

The member specs give the exact waits. The names `stencil-tier` and
`optimizing-tier` now refer to removing runtime compilation and optimizing
ahead of time. The interpreter checks semantics during development.
Applications can omit it.

```mermaid
graph TD
  core_interpreter["core-interpreter"] --> nogc["nogc"]
  core_interpreter --> owned_backend_arm64["owned-backend-arm64"]
  incremental_core["incremental-core"] --> native["native-code"]
  nogc --> native
  native --> removal["stencil-tier"]
  native --> optimizing_tier["optimizing-tier"]
  native --> exchange["snapshot-policies exchange"]
  core_interpreter --> cards["snapshot-cards"]
  cards --> exchange
  cards --> regions["regions"]
  nogc --> regions
  regions --> runtime["collector-and-barrier"]
  optimizing_tier --> runtime
  owned_backend_arm64 --> runtime
```

### Spec triage

These actions apply to the specs that exist today. A spec this plan replaces
is deleted, not kept as a pointer.

| Spec | Action |
| --- | --- |
| compiled-tiers, owned-runtime, shared-incremental-compiler, nupp-allocation-elimination, core-design-collector | Deleted. The member specs above replace them. |
| core-design-tables-and-objects, struct-references | Deleted. The language core replaces them. |
| nupp-native-runtime | Narrowed. Its core tasks (values, records, numbers, image, collector, execution, `hot-reload`, `benchmark-suite`, `target-parity`) leave it for the core specs. Its TLS, task, reactor, process, I/O, HTTP, snapshot history and LSP tasks stay. |
| rewrite-nupp | Deleted. This spec takes over the landing order and folds in `rewrite-nupp-runtime`. |
| vectorization, x64-register-allocation | Target the offline optimizer and its typed graph. Register allocation is the allocator that release builds need on both architectures. |
| nupp-language-contract | Revised. Its requirement to keep tables, dynamic values and protected calls, and its `.lua` input, give way to the language core. Its library and diagnostic tasks continue. |
| nupp-runtime-contracts, vm-snapshots-rewind-tecs | Kept as the records of the current core, which source comments cite. The contracts replace their bytecode, value, collector and dirty-tracking sections when the current core is deleted. |
| snapshot-policies | Continues, except `snapshot-dirty-tracking` and `snapshot-delta-capture`, which wait on snapshot-cards. Cross-host exchange needs native-code. |
| nupp-text-patterns | Rewritten as text matching: the string helpers and `regex` on UTF-8 strings, the retirement of Lua patterns at edition 2, and regex specialization, which waits on rewrite-core. |
| parallel-game-storage, simd-and-wasm-packs | Their waits on graph-stage, compiled-tiers and `guest-aot` wait on rewrite-core until optimizing-tier exists, then move to it. Specialization tasks pause. |
| compiler-checks | Deleted. Its goal is folded into test-suite-reset. |
| nupp-workspaces | Continues. editions-and-migration owns the manifest format. |
| associated-types-adoption, copy-reduction, device-track and the other standard library specs | Continue unchanged. |

Two branches carry work the rewrite builds on and land before phase 1:
`retire-metatables`, with its examples moved off `number` and its built-in
table keying replaced by the explicit collections, and `utf8-text`, whose
regex and string helpers land as
[text matching](../standard-library/nupp-text-patterns.md#tasks) phase
`text-regex` while the language core takes over string semantics.

### Moved runtime tasks

The language contract and conformance suite cover number semantics,
equality, nominal identity and struct copies. Queries retain declaration
identity. The other responsibilities divide as follows.

| Responsibility | Owner |
| --- | --- |
| Module identity, linking, reload, native calls and logical frames | [Native code](../compiler/native-code.md) |
| Scalar, escape and vector passes | [Offline optimization](../compiler/optimizing-tier.md) |
| Legacy decoders and seed transition | [Migration](../compiler/stencil-tier.md) |
| History, deltas and cross-platform restore | [Snapshot policies](../runtime/snapshot-policies.md) |
| Retention, bytes, ownership and removal of tracing | [Ownership runtime](../runtime/collector-and-barrier.md) |
| Benchmarks and code quality | [Performance tuning](../performance/performance-tuning.md) |

### Rejected alternatives

A separate bytecode would duplicate verification and require a mapping
between two sets of suspension points. Compiling on load introduces a
runtime compiler dependency. Making LLVM the release backend adds a
second lowering. A native stack dump ties history to one ABI and one
build. None is part of the target.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_core_plan["core-plan Approve the contracts and triage the specs"]
    core_contracts_approval["core-contracts-approval Approve the five rewrite contracts"]
    core_spec_triage["core-spec-triage Apply the spec triage"]
  end
  subgraph phase_core_baselines["core-baselines Record the gates' baselines"]
    core_baselines["core-baselines Record the gates' baselines"]
  end
  subgraph phase_core_edition["core-edition Move the repository to the new edition"]
    core_edition["core-edition Move the repository to the new edition"]
  end
  subgraph phase_core_tests["core-tests Reset the test suite"]
    core_tests["core-tests Reset the test suite"]
  end
  subgraph phase_core_interpreter_plan["core-interpreter-plan Write the interpreter and incremental specs"]
    core_interpreter_spec["core-interpreter-spec Write the core interpreter spec"]
    incremental_core_spec["incremental-core-spec Write the incremental core spec"]
  end
  subgraph phase_core_interpreter_landed["core-interpreter-landed Run the conformance suite on the new interpreter"]
    core_interpreter_landed["core-interpreter-landed Run the conformance suite on the new interpreter"]
  end
  subgraph phase_core_stencil_plan["core-stencil-plan Write the stencil tier spec"]
    core_stencil_plan["core-stencil-plan Write the stencil tier spec"]
  end
  subgraph phase_core_rebuild_gate["core-rebuild-gate Land incremental native builds"]
    core_incremental_landed["core-incremental-landed Land the incremental core"]
    core_native_landed["core-native-landed Build the compiler and LSP ahead of time"]
  end
  subgraph phase_core_optimizing_plan["core-optimizing-plan Write the optimizing tier specs"]
    optimizing_tier_spec["optimizing-tier-spec Write the optimizing tier spec"]
    owned_backend_arm64_spec["owned-backend-arm64-spec Write the arm64 owned backend spec"]
    core_runtime_tasks_moved["core-runtime-tasks-moved Take over the native runtime's core tasks"]
  end
  subgraph phase_core_throughput_gate["core-throughput-gate Land both targets and retire the VM"]
    core_optimizing_landed["core-optimizing-landed Land offline optimization"]
    core_arm64_landed["core-arm64-landed Land the arm64 owned backend"]
    core_portability["core-portability Exchange actual saves"]
    core_migration["core-migration Finish the seed transition"]
  end
  subgraph phase_core_collector_plan["core-collector-plan Write the collector and barrier spec"]
    core_collector_plan["core-collector-plan Write the collector and barrier spec"]
  end
  subgraph phase_core_regions_gate["core-regions-gate Run a game frame with inferred ownership"]
    core_nogc_landed["core-nogc-landed Land inferred ownership and the placement report"]
    core_snapshot_cards_landed["core-snapshot-cards-landed Land snapshot cards"]
    core_regions_landed["core-regions-landed Land regions"]
  end
  subgraph phase_core_latency_gate["core-latency-gate Remove the collector and check the finished core"]
    core_collector_landed["core-collector-landed Land the ownership runtime and remove the collector"]
    core_scheduler_scaling["core-scheduler-scaling Keep the server's cost flat in parked tasks"]
    core_structure_pass["core-structure-pass Check the new core's size and structure"]
  end
  spec_performance_gates[["spec performance-gates"]]
  spec_editions_and_migration[["spec editions-and-migration"]]
  spec_test_suite_reset[["spec test-suite-reset"]]
  spec_core_interpreter[["spec core-interpreter"]]
  spec_incremental_core[["spec incremental-core"]]
  spec_stencil_tier[["spec stencil-tier"]]
  spec_native_code[["spec native-code"]]
  spec_optimizing_tier[["spec optimizing-tier"]]
  spec_owned_backend_arm64[["spec owned-backend-arm64"]]
  spec_snapshot_policies[["spec snapshot-policies"]]
  spec_collector_and_barrier[["spec collector-and-barrier"]]
  spec_nogc[["spec nogc"]]
  spec_snapshot_cards[["spec snapshot-cards"]]
  spec_regions[["spec regions"]]
  core_contracts_approval --> core_spec_triage
  core_spec_triage --> core_baselines
  core_baselines --> core_edition
  core_edition --> core_tests
  core_tests --> core_interpreter_spec
  core_tests --> incremental_core_spec
  core_interpreter_spec --> core_interpreter_landed
  incremental_core_spec --> core_interpreter_landed
  core_interpreter_landed --> core_stencil_plan
  core_stencil_plan --> core_incremental_landed
  core_incremental_landed --> core_native_landed
  core_native_landed --> optimizing_tier_spec
  core_native_landed --> owned_backend_arm64_spec
  core_native_landed --> core_runtime_tasks_moved
  optimizing_tier_spec --> core_optimizing_landed
  owned_backend_arm64_spec --> core_optimizing_landed
  core_runtime_tasks_moved --> core_optimizing_landed
  core_optimizing_landed --> core_arm64_landed
  core_arm64_landed --> core_portability
  core_portability --> core_migration
  core_migration --> core_collector_plan
  core_collector_plan --> core_nogc_landed
  core_nogc_landed --> core_snapshot_cards_landed
  core_snapshot_cards_landed --> core_regions_landed
  core_regions_landed --> core_collector_landed
  core_collector_landed --> core_scheduler_scaling
  core_scheduler_scaling --> core_structure_pass
  spec_performance_gates --> core_baselines
  spec_editions_and_migration --> core_edition
  spec_test_suite_reset --> core_tests
  core_interpreter_spec --> spec_core_interpreter
  spec_core_interpreter --> core_interpreter_landed
  incremental_core_spec --> spec_incremental_core
  spec_incremental_core --> core_incremental_landed
  core_stencil_plan --> spec_stencil_tier
  spec_stencil_tier --> core_migration
  spec_native_code --> core_native_landed
  optimizing_tier_spec --> spec_optimizing_tier
  spec_optimizing_tier --> core_optimizing_landed
  owned_backend_arm64_spec --> spec_owned_backend_arm64
  spec_owned_backend_arm64 --> core_arm64_landed
  spec_snapshot_policies --> core_portability
  core_collector_plan --> spec_collector_and_barrier
  spec_collector_and_barrier --> core_collector_landed
  spec_nogc --> core_nogc_landed
  spec_snapshot_cards --> core_snapshot_cards_landed
  spec_regions --> core_regions_landed
```
<!-- /task-graph -->

## Tasks

- [x] `core-plan` Approve the contracts and triage the specs (**PHASE**)
  - [x] `core-contracts-approval` Approve the five rewrite contracts (**MANUAL**)
    - Door: one-way: every later phase builds the bytecode, handlers, placement and queries these contracts fix.
    - The owner approves language-core, typed-bytecode, handlers-and-staging, placement-and-collector and incremental-compiler, and each open question they list has an answer recorded in the contract.
  - [x] `core-spec-triage` Apply the spec triage
    - Each spec in [Spec triage](#spec-triage) carries its action, and the graph lint passes on every spec under `specs/todo/`.
    - Every link to the old landing order points at [Landing order](#landing-order).
- [ ] `core-baselines` Record the gates' baselines (**PHASE**)
  - Depends on spec: `performance-gates`
  - Every gate in [Gates](#gates) reports a result for today's compiler, with each reference implementation beside it on both machines.
- [ ] `core-edition` Move the repository to the new edition (**PHASE**)
  - Depends on spec: `editions-and-migration`
  - Every package in the repository is in the new edition, the old edition, the `edition` key and the migration tool are deleted, and the stage-zero pin names a seed that understands the new one.
- [ ] `core-tests` Reset the test suite (**PHASE**)
  - Depends on spec: `test-suite-reset`
  - The conformance suite runs in-process in Nupp, and no Lua test remains that tests retired semantics.
- [ ] `core-interpreter-plan` Write the interpreter and incremental specs (**PHASE**) (**PARALLEL**)
  - [x] `core-interpreter-spec` Write the core interpreter spec
    - Writes spec: `specs/todo/compiler/core-interpreter.md`
    - The spec has `## Requirements`, `## Design` and `## Tasks`, builds the typed bytecode, the handlers and the interpreter derived from them, encodes placement in the bytecode, and moves comptime onto the interpreter.
    - It lays the handlers out as [source layout and extension](../../design/planning/rewrite-core/handlers-and-staging.md#source-layout-and-extension) says, and one of its tasks adds an instruction whose diff touches only its family file, the numbering list and its tests.
    - Its last phase deletes `src/nupp/compiler/pe/interpret.nupp` and the comptime evaluator built on it.
  - [x] `incremental-core-spec` Write the incremental core spec
    - Writes spec: `specs/todo/compiler/incremental-core.md`
    - The spec has `## Requirements`, `## Design` and `## Tasks`, and builds the queries, early cutoff, flat data and arenas the incremental compiler contract fixes.
- [ ] `core-interpreter-landed` Run the conformance suite on the new interpreter (**PHASE**)
  - Depends on spec: `core-interpreter`
  - The direct interpreter passes conformance on verified IR and comptime results round trip as portable frozen values.
- [x] `core-stencil-plan` Write the stencil tier spec (**PHASE**)
  - Writes spec: `specs/todo/compiler/stencil-tier.md`
  - The spec has `## Requirements`, `## Design` and `## Tasks`, builds clang-built stencils on arm64 and x86-64 and dev builds from them, and has the compiler build itself on the new core.
  - Its last phase deletes the untyped bytecode and the `gueststep` handlers.
- [ ] `core-rebuild-gate` Land incremental native builds (**PHASE**)
  - [ ] `core-incremental-landed` Land the incremental core
    - Depends on spec: `incremental-core`
    - Body edits stop at unchanged summaries. Only consumers of changed facts recompute.
  - [ ] `core-native-landed` Build the compiler and LSP ahead of time
    - Depends on spec: `native-code`
    - The compiler rebuilds itself. A private edit reuses unaffected native units and relinks a runnable executable.

- [x] `core-optimizing-plan` Write the optimizing tier specs (**PHASE**) (**PARALLEL**)
  - [x] `optimizing-tier-spec` Write the optimizing tier spec
    - Writes spec: `specs/todo/compiler/optimizing-tier.md`
    - The spec has `## Requirements`, `## Design` and `## Tasks`, builds the optimizing tier from staged handlers with partial escape analysis, profile-driven inlining and profile-guided ahead-of-time builds, takes over the rewrite of vectorization and x64-register-allocation, and specializes a regex with a constant pattern, as [text matching](../standard-library/nupp-text-patterns.md#tasks)' `text-regex-specialized` asks.
    - Its last phase deletes the core-form route and generated C.
  - [x] `owned-backend-arm64-spec` Write the arm64 owned backend spec
    - Writes spec: `specs/todo/compiler/owned-backend-arm64.md`
    - The spec has `## Requirements`, `## Design` and `## Tasks`, and holds arm64 output to `clang -O2` on the same graph as the x86-64 backend's spec does.
    - The backend implements the `Backend` record in its own directory, and the x86-64 backend is moved onto the same record.
  - [x] `core-runtime-tasks-moved` Take over the native runtime's core tasks
    - Each core task the triage removed from `nupp-native-runtime` (values, records, numbers, image, collector, tiers, `hot-reload`, `benchmark-suite`, `target-parity`) and `rewrite-nupp-runtime` is a task of optimizing-tier or collector-and-barrier, or is recorded in this spec as not needed with the reason.
    - Paused waits on rewrite-core in nupp-text-patterns' `text-regex-specialized`, parallel-game-storage, vectorization and x64-register-allocation name optimizing-tier instead.
- [ ] `core-throughput-gate` Land both targets and retire the VM (**PHASE**)
  - [ ] `core-optimizing-landed` Land offline optimization
    - Depends on spec: `optimizing-tier`
    - Both profiles pass conformance and preserve logical resume points.
  - [ ] `core-arm64-landed` Land the arm64 owned backend
    - Depends on spec: `owned-backend-arm64`
    - The same IR runs on arm64 and x86-64.
  - [ ] `core-portability` Exchange actual saves
    - Depends on spec: `snapshot-policies`
    - Restore across targets and execution modes, including native-only to native-only.
  - [ ] `core-migration` Finish the seed transition
    - Depends on spec: `stencil-tier`
    - Fixpoint passes without a JIT or a second instruction set.

- [x] `core-collector-plan` Write the collector and barrier spec (**PHASE**)
  - Writes spec: `specs/todo/runtime/collector-and-barrier.md`
  - The spec has `## Requirements`, `## Design` and `## Tasks`, and builds the shared barrier, untraced storage, the frozen start-up region, time-sliced collection and safepoint elision the placement contract fixes.
  - Its tasks include what `snapshot-dirty-tracking` and `snapshot-delta-capture` need from the barrier.
- [ ] `core-regions-gate` Run a game frame with inferred ownership (**PHASE**)
  - [ ] `core-nogc-landed` Land inferred ownership and the placement report
    - Depends on spec: `nogc`
    - Every allocation and outgoing edge has a verified plan, including exceptional exits, without source annotations.
  - [ ] `core-snapshot-cards-landed` Land snapshot cards
    - Depends on spec: `snapshot-cards`
    - A capture names changed and retired identities without collector metadata.
  - [ ] `core-regions-landed` Land regions
    - Depends on spec: `regions`
    - A Tecs frame runs with rewind and no ownership annotations or target switch.
- [ ] `core-latency-gate` Remove the collector and check the finished core (**PHASE**)
  - [ ] `core-collector-landed` Land the ownership runtime and remove the collector
    - Depends on spec: `collector-and-barrier`
    - The compiler and LSP run without tracing, cycle search or runtime graph discovery. Conformance, snapshot replay, retention and bootstrap checks pass in native and interpreted execution.
  - [ ] `core-scheduler-scaling` Keep the server's cost flat in parked tasks
    - The scheduler does the same work per request, counted in tasks it visits, with one task or 256 parked on `io.net`, and visits none while the server is idle, each in an in-process test. Today 256 parked tasks make a request about twelve times slower and burn about 0.6 of a core while idle.
    - A connection accepted in one task can be handed to a task it spawns and served there. Today its cell closes when the accept loop's iteration ends, before the child runs, and the client sees a reset.
  - [ ] `core-structure-pass` Check the new core's size and structure
    - `./bin/nupp duplicates` over the new core reports no duplication that should be shared, and the new core is within [Line budget](#line-budget).
    - Every piece in [Deletion schedule](#deletion-schedule) is gone from `main`.
