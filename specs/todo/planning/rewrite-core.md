---
category: Planning
---

# Rewrite the compiler core

Nupp extends the existing compiler with verified ownership, typed bytecode
and shared handlers for the interpreter, optional JIT and ahead-of-time
builds. The checker, project model, tooling, graph stage, owned backend
and library move to the new semantics through the edition migration.

## Requirements

- Define every operation's meaning once, in handlers. The interpreter, the
  stencil tier, the optimizing tier, ahead-of-time builds and comptime are all
  derived from those handlers, and nothing restates their semantics by hand.
- Keep the core easy to read and extend. An instruction, a handler variant
  or a backend is added in its own files without editing a shared dispatch
  file, and that structure costs nothing at run time, because the build
  resolves everything it composes into closed tables and switches, as
  [source layout and extension](../../design/planning/rewrite-core/handlers-and-staging.md#source-layout-and-extension)
  says.
- Carry what the checker proves into typed bytecode, so no tier rediscovers a
  type, a layout, a bound or an effect the checker already knew.
- Make the core correct first. Phases, landings and deletions wait on tests,
  conformance and fixpoint, never on a performance number, as
  [Correct first](#correct-first) says.
- Reach the targets in [Gates](#gates) after that, by proving lifetimes and
  eliminating unnecessary storage and reference traffic.
- Run without GC in every target, including the compiler, language server,
  interpreter, optional JIT, ahead-of-time builds and dynamically loaded
  code. Infer ownership without lifetime annotations. See the
  [decision](../../design/planning/rewrite-core/placement-and-collector.md)
  and [evidence](../../design/planning/ownership-evidence.md).
  The existing runtime remains a migration baseline until cutover.
- Rebuild after a body edit in about the time it takes to start, by
  invalidating per declaration and building dev binaries from stencils.
- Keep the stage-zero rules in [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler):
  `src/` uses only what the pinned image understands, and the runtime loads
  the pinned image's format until the pin moves past it.
- Delete each piece of the old route as soon as the new core covers it, as
  [Deletion schedule](#deletion-schedule) says, and hold the new core to
  [Line budget](#line-budget).
- Settle each one-way door in a contract the owner approves before any
  phase that cites it starts.

## Design

The ownership contract governs all new work. Checked tasks record the
implementation at the time they landed.
Changing storage policy does not restart the checker, editor, existing
typed lowering, stencil JIT or optimizing tier. Extend their contracts,
then remove the collecting execution path after bootstrap and parity.

### Contracts

Five design records hold the decisions the phases build. Each is approved
by the owner before a phase that cites it starts, and each says what it
replaces.

| Contract | Holds |
| --- | --- |
| [Language core](../../design/planning/rewrite-core/language-core.md) | Numbers and untyped constants, 0-based indexing, `T?`, UTF-8 strings and `bytes`, nominal records and structs, structural interfaces, the method protocol, collections, errors, closures, module state, effects, refinements, comptime |
| [Typed bytecode](../../design/planning/rewrite-core/typed-bytecode.md) | Instruction encoding, typed opcodes, frame layouts, generics, placement opcodes, debug tables, versioning, verification, the image format |
| [Handlers and staging](../../design/planning/rewrite-core/handlers-and-staging.md) | Handlers as the one semantics, static and dynamic values, `assume`, builder functions, the interpreter, specialized opcodes, stencils, the optimizing tier, deoptimization, profile-guided ahead-of-time builds |
| [Storage and reclamation](../../design/planning/rewrite-core/placement-and-collector.md) | Inferred owners, regions, result storage, explicit destruction, independent sharing, cycle safety, history and worker transfer |
| [Incremental compiler](../../design/planning/rewrite-core/incremental-compiler.md) | Queries per declaration, early cutoff, flat interned data, arenas, parallel checking, per-function code units and image patching |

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
| Stencil speedup | The generated interpreter on the same fixtures | At least 2x the interpreter. The earlier stitching attempt recorded in partial-evaluation-compiler Decision 11 was no faster than the interpreter because untyped operands went through frame memory | `stencil-measured` |
| Throughput | Are We Fast Yet, at steady state | Geometric mean at or below 1.0 of the managed-runtime reference | `core-throughput-measured` |
| Native throughput | Idiomatic Benchmarks Game programs | Geometric mean at or below 1.2 of the native reference | `core-throughput-measured` |
| Tail latency | The 60 Hz game fixture and a libuv server under load | p99 and p999 at or below 1.1 of the native reference | `core-latency-measured` |
| Ownership cost | The placement report and executed operations | Zero avoidable shared allocations on hot paths without annotations | `collector-budgets-measured` |

The tasks in the last column belong to
[performance tuning](../performance/performance-tuning.md#tasks), which no
other spec waits on.

The gates run on two machines: an Apple M1 Mac mini and one x86-64 Linux host.

### Correct first

The order is correctness, then speed:

1. **Make it correct.** A phase lands, and the old code it replaces is
   deleted, when its tests, the conformance suite and `nupp fixpoint` pass. Its
   speed at that point is recorded at most.
2. **Make it fast.** Once a tier is correct, agents improve it one measured
   change at a time, as
   [performance tuning](../performance/performance-tuning.md#design) says. The
   gates show how far each step moved and what is left.

New language and runtime features wait for the conformance suite to pass on the
new interpreter, so that each is written once, for the new core. Ownership inference and
`Region<T>` do not wait beyond their own specs.

### Phases

Phases land in order, except that 3b starts once phase 3's interpreter lands
and runs beside phases 4 and 5. Each one ends at its exit and deletes what the new
core has replaced by then.

| Phase | Work | Exit |
| --- | --- | --- |
| 0 | Contracts approved, spec triage, gate fixtures and baselines | Baselines recorded |
| 1 | New edition in the current compiler, seed release, repository-wide flip | The repository is on the new edition |
| 2 | Conformance suite in Nupp, Lua tests retired or ported, runner ported, suite budgets | The suite is in Nupp, and no Lua test of retired semantics remains |
| 3 | Typed bytecode, handlers, generated interpreter, placement in bytecode, comptime on the interpreter, incremental queries | The conformance suite passes on the interpreter |
| 3b | Ownership summaries, verified placement and drops, snapshot cards and regions | A Tecs frame rewinds without annotations |
| 4 | Clang-built stencils on both architectures, dev builds from stencils, the compiler built by the new core | The compiler builds itself on the new core, and fixpoint passes |
| 5 | Optimizing tier from staged handlers, partial escape analysis, profile-guided ahead-of-time builds, the arm64 owned backend | The conformance suite passes on tier 2 and in release builds |
| 6 | Nontracing owners, frozen data, release queues and worker transfer | All tiers pass conformance, retention checks and fixpoint with no collector linked |

Phases 0 to 2 have member specs now. Each later phase starts with a task
that writes its member spec, so the spec reflects what the earlier phases
learned.

### Deletion schedule

The old route and the new core run side by side only as long as each piece
is still needed.

| Phase | Deleted |
| --- | --- |
| 1 | The old edition, the `edition` key and the migration tool, once nothing in the repository uses them |
| 3 | The all-known evaluator and the comptime evaluator built on it, once comptime runs on the new interpreter |
| 4 | The untyped bytecode and the `gueststep` handlers, once the compiler builds itself on the new core, and the per-module query graph, interface images and record-tree syntax, once every check runs through declaration queries |
| 5 | The core-form route (`pe/evaluate.nupp`'s per-construct rules, `pe/policy.nupp`) and generated C, once the conformance suite and fixpoint pass on the optimizing tier without them |
| 6 | Tracing, remembered sets, collector barriers, finalizers and experimental runtime graph discovery after bootstrap and parity checks |

### Line budget

The compiler is about 197,000 lines today, and the pieces this rewrite
replaces are about 90,000 of them. The new core (bytecode, handlers,
lowering, staging and the tiers) is held to 45,000 lines, checked at each
phase's duplication and structure pass. With the deletion schedule the
compiler peaks near 242,000 lines in phase 5 and ends near 152,000.

### Landing order

Stages are a priority, not a gate. When more than one phase is open, take
one from the lowest stage first. A phase of any stage may start as soon as
the waits its own spec names are met.

| Stage | Specs | Why this place |
| --- | --- | --- |
| 1 | rewrite-core and its member specs: performance-gates, editions-and-migration, edition-two-types, test-suite-reset, then core-interpreter, incremental-core, nogc, snapshot-cards, regions, stencil-tier, optimizing-tier, owned-backend-arm64 and collector-and-barrier as their phases write them | Every later task runs on the new core. |
| 2 | nupp-text-patterns (except specialization), snapshot-policies (except dirty tracking and delta capture), nupp-language-contract's library and diagnostic tasks, associated-types-adoption, nupp-workspaces, nupp-api-on-main, os-filesystem, compression, copy-reduction, debugger's first release | They do not depend on the route being replaced. |
| 3 | vectorization, x64-register-allocation, nupp-text-patterns specialization, parallel-game-storage worker-lane jobs, simd-and-wasm-packs, math-everyday-geometry, task-queues-and-progress, workers-and-channels, error-handling, effect-bounds, imports, write-tracking | They wait to be re-pointed at the optimizing tier and the ownership runtime, or are language features, which wait for core-interpreter. |

device-track and performance-tuning have no stage. Take device-track whenever
someone is free for it, and a tuning step whenever a tier it measures has
landed.

These are the waits between specs beyond each member spec's own:

- editions-and-migration waits on retire-metatables landing on `main`, and its
  seed on edition-two-types, so the flip rewrites each module once.
- core-interpreter and incremental-core run beside editions-and-migration and
  test-suite-reset. The lowering reads whichever edition a package declares,
  and the interpreter runs the conformance cases that exist when it starts.
- nogc and snapshot-cards wait on core-interpreter. regions waits on both, and
  its game phase on snapshot-policies.
- snapshot-policies' `snapshot-dirty-tracking` and `snapshot-delta-capture`
  wait on snapshot-cards, which marks what each store changes.
- The ownership runtime (`collector-and-barrier`) builds on snapshot-cards
  and the verified plans in `nogc`. Final removal waits on regions, the
  optimizing tier and the arm64 backend. The filenames keep existing
  links and dependencies stable.
- debugger's first release waits on no other spec. debugger-copies waits on
  snapshot-policies, debugger-history on snapshot-cards and snapshot-policies,
  debugger-live on stencil-tier, and debugger-optimized on optimizing-tier.
- write-tracking, effect-bounds, error-handling and imports wait on
  core-interpreter, and on no performance gate.
- performance-tuning waits on the tier each of its phases measures, and nothing
  waits on it.
- nupp-text-patterns' regex specialization, parallel-game-storage,
  vectorization and x64-register-allocation wait on optimizing-tier where
  they named graph-stage, compiled-tiers or `guest-aot`.

```mermaid
graph TD
  performance_gates["performance-gates"] --> editions_and_migration["editions-and-migration"]
  retire_metatables["retire-metatables"] --> editions_and_migration
  edition_two_types["edition-two-types"] --> editions_and_migration
  editions_and_migration --> test_suite_reset["test-suite-reset"]
  performance_gates --> core_interpreter["core-interpreter"]
  performance_gates --> incremental_core["incremental-core"]
  core_interpreter --> stencil_tier["stencil-tier"]
  incremental_core --> stencil_tier
  stencil_tier --> optimizing_tier["optimizing-tier"]
  stencil_tier --> owned_backend_arm64["owned-backend-arm64"]
  optimizing_tier --> collector_and_barrier["collector-and-barrier"]
  owned_backend_arm64 --> collector_and_barrier
  core_interpreter --> nogc["nogc"]
  core_interpreter --> snapshot_cards["snapshot-cards"]
  nogc --> regions["regions"]
  snapshot_cards --> regions
  snapshot_cards --> snapshot_policies["snapshot-policies deltas"]
  snapshot_policies --> regions
  nogc --> collector_and_barrier
  regions --> collector_and_barrier
  optimizing_tier --> stage_three["stage 3 specs"]
```

### Spec triage

These actions apply to the specs that exist today. A spec this plan replaces
is deleted, not kept as a pointer.

| Spec | Action |
| --- | --- |
| compiled-tiers, owned-runtime, shared-incremental-compiler, nupp-allocation-elimination, core-design-collector | Deleted. The member specs above replace them. |
| core-design-tables-and-objects, struct-references | Deleted. The language core replaces them. |
| nupp-native-runtime | Narrowed. Its core tasks (values, records, numbers, image, collector, tiers, `hot-reload`, `benchmark-suite`, `target-parity`) leave it for the phase 5 and 6 specs. Its TLS, task, reactor, process, I/O, HTTP, snapshot history and LSP tasks stay. |
| rewrite-nupp | Deleted. This spec takes over the landing order and folds in `rewrite-nupp-runtime`. |
| vectorization, x64-register-allocation | Wait on the optimizing tier, whose `opt-retarget-specs` wrote them against its graph. Register allocation is the allocator that release builds need on both architectures. |
| nupp-language-contract | Revised. Its requirement to keep tables, dynamic values and protected calls, and its `.lua` input, give way to the language core. Its library and diagnostic tasks continue. |
| nupp-runtime-contracts, vm-snapshots-rewind-tecs | Kept as the records of the current core, which source comments cite. The contracts replace their bytecode, value, collector and dirty-tracking sections when the current core is deleted. |
| snapshot-policies | Continues, except `snapshot-dirty-tracking` and `snapshot-delta-capture`, which wait on snapshot-cards. |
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

The core tasks the triage took out of nupp-native-runtime, and
`rewrite-nupp-runtime`, went to the phase 5 and 6 specs or are not needed.
Collector-and-barrier is written by `core-collector-plan`, whose tasks
include the ones this table gives it.

| Task | Goes to | Why |
| --- | --- | --- |
| `value-layouts` | Not needed | Typed values carry no tags and tables retire, so numeric subtypes, packed array switches and their equality have no layout left to verify. Equality and identity are conformance cases. |
| `image-identity` | optimizing-tier `opt-native-section` | Code identity, source positions, plugin loading and the pinned format's decoder are checked where the loader reads the native code section. |
| `memory-stress` | collector-and-barrier | Test retention across repeated edits, cancellation and release. |
| `byte-types` | collector-and-barrier | Bytes are untraced storage, and shared backing is the shared immutable heap. |
| `nominal-metadata` | Not needed | Interface images are deleted in phase 4, and declaration queries carry nominal identity instead. |
| `schema-roots` | Not needed | Prototypes, weak modes and metamethod roots go with metatables, whose collector paths phase 6 deletes. |
| `number-model`, `number-model-sized`, `number-model-fma` | optimizing-tier `opt-scalar-differential` | The conformance suite holds the interpreter to the number model, and tier 2 is held to the interpreter on those cases, `fma` rounding included. |
| `records-structs`, `records-structs-layout`, `records-structs-writes` | Not needed | The language core replaces the struct-reference design, its record and struct sections have conformance cases, and the lowering takes layouts from types. |
| `hot-reload` | optimizing-tier `opt-hot-reload` | Inlined bodies are tier 2's to invalidate. |
| `benchmark-suite` | Not needed | performance-gates pins the references, the workloads and the reports. |
| `generational-gc`, `allocation-fast-path`, `gc-tuning` | collector-and-barrier | Retire generational tuning. Measure allocation and destruction instead. |
| `frame-layouts` | optimizing-tier `opt-safepoint-maps` | Frame and region storage is rooted through frame layout tables in the interpreter and through safepoint maps in tier 2. |
| `backend-quality` | performance-tuning `opt-backend-quality` | Tier 2's graphs are what the owned backends are compared with `clang -O2` on. |
| `graph-optimizations` | performance-tuning `opt-graph-optimizations` | Frame write-back, typed calls and grouped exits are tier 2's. |
| `result-destinations` | optimizing-tier `opt-result-destinations` | Caller-owned destinations are built where tier 2 compiles calls. |
| `target-parity`, no-codegen delivery | optimizing-tier `opt-jit-free` | Release and profile-guided code run with executable mappings denied. |
| `target-parity`, browser, Wasm, GPU and console ABI runs | Not needed | No spec in this plan builds a Wasm or console backend, and GPU kernels are gpu-kernels' to cover. |
| `rewrite-nupp-runtime` | Not needed | It only waited for nupp-native-runtime, which keeps its own tasks. |

### Rejected alternatives

- **Rewrite everything.** The checker, tooling, standard library and test
  suite do not depend on the Lua semantics being retired, and the suite is
  how the new core is judged. Starting over resets every goal at once.
- **Patch the current core.** The untyped bytecode, the core-form route and
  the evaluator that infers what is static are where the edge cases come
  from. Typed bytecode and declared binding times cannot be retrofitted
  under them.
- **Partial evaluation as the only lowering.** Whole-program specialization
  of an interpreter compiles slowly, needs heuristics to decide what is
  static, and rediscovers what the types already say. Specialization stays,
  one handler at a time with declared static values, as the handlers
  contract says.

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
  subgraph phase_core_rebuild_gate["core-rebuild-gate Land the incremental core and the stencil tier"]
    core_incremental_landed["core-incremental-landed Land the incremental core"]
    core_stencils_landed["core-stencils-landed Land the stencil tier"]
  end
  subgraph phase_core_optimizing_plan["core-optimizing-plan Write the optimizing tier specs"]
    optimizing_tier_spec["optimizing-tier-spec Write the optimizing tier spec"]
    owned_backend_arm64_spec["owned-backend-arm64-spec Write the arm64 owned backend spec"]
    core_runtime_tasks_moved["core-runtime-tasks-moved Take over the native runtime's core tasks"]
  end
  subgraph phase_core_throughput_gate["core-throughput-gate Land the optimizing tier and the arm64 backend"]
    core_optimizing_landed["core-optimizing-landed Land the optimizing tier"]
    core_arm64_landed["core-arm64-landed Land the arm64 owned backend"]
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
  spec_optimizing_tier[["spec optimizing-tier"]]
  spec_owned_backend_arm64[["spec owned-backend-arm64"]]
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
  core_incremental_landed --> core_stencils_landed
  core_stencils_landed --> optimizing_tier_spec
  core_stencils_landed --> owned_backend_arm64_spec
  core_stencils_landed --> core_runtime_tasks_moved
  optimizing_tier_spec --> core_optimizing_landed
  owned_backend_arm64_spec --> core_optimizing_landed
  core_runtime_tasks_moved --> core_optimizing_landed
  core_optimizing_landed --> core_arm64_landed
  core_arm64_landed --> core_collector_plan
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
  spec_stencil_tier --> core_stencils_landed
  optimizing_tier_spec --> spec_optimizing_tier
  spec_optimizing_tier --> core_optimizing_landed
  owned_backend_arm64_spec --> spec_owned_backend_arm64
  spec_owned_backend_arm64 --> core_arm64_landed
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
  - The conformance suite passes on the interpreter derived from the handlers, and comptime results reach the image as frozen heap data.
- [x] `core-stencil-plan` Write the stencil tier spec (**PHASE**)
  - Writes spec: `specs/todo/compiler/stencil-tier.md`
  - The spec has `## Requirements`, `## Design` and `## Tasks`, builds clang-built stencils on arm64 and x86-64 and dev builds from them, and has the compiler build itself on the new core.
  - Its last phase deletes the untyped bytecode and the `gueststep` handlers.
- [ ] `core-rebuild-gate` Land the incremental core and the stencil tier (**PHASE**)
  - [ ] `core-incremental-landed` Land the incremental core
    - Depends on spec: `incremental-core`
    - A body edit invalidates only the queries that read what changed, and an unchanged signature stops invalidation at the function.
  - [ ] `core-stencils-landed` Land the stencil tier
    - Depends on spec: `stencil-tier`
    - The compiler builds itself on the new core, and a dev build after a body edit re-stitches only the changed function.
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
- [ ] `core-throughput-gate` Land the optimizing tier and the arm64 backend (**PHASE**)
  - [ ] `core-optimizing-landed` Land the optimizing tier
    - Depends on spec: `optimizing-tier`
    - The conformance suite passes on the tier, the core-form route and generated C are gone, and `nupp fixpoint --runtime core` passes.
  - [ ] `core-arm64-landed` Land the arm64 owned backend
    - Depends on spec: `owned-backend-arm64`
    - The optimizing tier runs on arm64 with the same graph as on x86-64.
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
    - The compiler and LSP run without tracing, cycle search or runtime graph discovery. Conformance, snapshot replay, retention and bootstrap checks pass on every supported tier.
  - [ ] `core-scheduler-scaling` Keep the server's cost flat in parked tasks
    - The scheduler does the same work per request, counted in tasks it visits, with one task or 256 parked on `io.net`, and visits none while the server is idle, each in an in-process test. Today 256 parked tasks make a request about twelve times slower and burn about 0.6 of a core while idle.
    - A connection accepted in one task can be handed to a task it spawns and served there. Today its cell closes when the accept loop's iteration ends, before the child runs, and the client sees a reset.
  - [ ] `core-structure-pass` Check the new core's size and structure
    - `./bin/nupp duplicates` over the new core reports no duplication that should be shared, and the new core is within [Line budget](#line-budget).
    - Every piece in [Deletion schedule](#deletion-schedule) is gone from `main`.
