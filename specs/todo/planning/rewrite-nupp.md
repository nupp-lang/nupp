---
category: Planning
projected: true
---

# Rewrite Nupp

## Requirements

Nupp uses a runtime written in Nupp and a C bridge. The Rust VM and
Cranelift are removed on `core-dev`, and generated C is the default for all
five native bootstrap targets until the owned backend builds the runtime.
The owner accepted the flip at
[`e0b815c24`](https://github.com/nupp-lang/nupp/commit/e0b815c24bc79777a6c373be17a758d300dd89b2).
The [landing receipt](../../done/runtime/native-core-landing.md#native-runtime-landing)
records the platform, bootstrap, snapshot and worker coverage.

Generated C is not where this ends. Nupp is moving to one compiler route
to machine code, shared by ahead-of-time builds and the JIT: source, core
form, partial evaluator, graph stage, Nupp-owned backend. Today generated
C still builds the runtime, no running program tiers up into compiled code
and `functiongraph` still lowers what the evaluator refuses. The
[partial-evaluation compiler](../compiler/partial-evaluation-compiler.md#design)
and the specs split from it retire each (`owned-runtime` and
`delete-cemit`, `graph-retire-stitching`, `derived-aot-delete`).

## Design

The [native runtime plan](../runtime/nupp-native-runtime/nupp-native-runtime.md#design)
records the accepted scope and the current architecture.
[Required CI](https://github.com/nupp-lang/nupp/actions/runs/47197511688)
passed on core-dev at b0b437c80. At the reviewed revision, Nupp main still
contains the Rust workspace. Main's changes since its merge base with
core-dev reach core-dev first, one reviewable area per phase, so the
candidate merge resolves each conflict to the core-dev side. Run the repaired hosted macOS catalog while
preparing the promotion candidate. Both results inform the owner's
promotion decision. Explicit SIMD operations stay in the source; the
vector work's `graph-vectorize` adds automatic
vectorization beside them.

The legacy lowerer and emitter, the CLIF text lowerer and the kernel and
GPU emitters are deleted.

### How the member plans fit together

Each spec with tasks lands, phase by phase, in the stage the
[landing order](#landing-order) gives it.

| Member | Stage | Role in the rewrite |
| --- | --- | --- |
| [partial-evaluation-compiler](../compiler/partial-evaluation-compiler.md#design) | 1 | One definitional interpreter, partially evaluated into the compiler, the JIT and the handlers, with one route to machine code through the graph stage and the owned backend, and the removal of the opcodes only the legacy emitter used. It holds the design the next six specs share. |
| [graph-stage](../compiler/graph-stage.md#design) | 1 | Guest functions compiled from their bytecode through the graph stage. |
| [compiled-tiers](../compiler/compiled-tiers.md#design) | 1 | The background JIT, ahead-of-time guest code, speculation and the JIT goals. |
| [owned-backend-x86-64](../compiler/owned-backend-x86-64.md#design) | 1 | The owned backend on x86-64, and the comparison with clang. |
| [owned-runtime](../compiler/owned-runtime.md#design) | 1 | The runtime built by the owned backend, its seed, and the end of generated C. |
| [vectorization](../compiler/vectorization.md#design) | 1 | Vector operations on both targets, and explicit SIMD. |
| [gpu-kernels](../compiler/gpu-kernels.md#design) | 1 | GPU map kernels from the evaluator's graph. |
| [shared-incremental-compiler](../compiler/shared-incremental-compiler.md#design) | 1 | Self-build baseline, faster cold and incremental builds, and the shared compiler pilots. |
| [edge-keyed-compile-cache](../../done/compiler/edge-keyed-compile-cache.md#design) | 1 | Check records and core module chunks kept by what each check read. |
| [ci-reliability-and-speed](../testing/ci-reliability-and-speed.md#design) | 1 | CI cost, feedback time, job deadlines and flake repairs. |
| [cheap-to-change](../../done/testing/cheap-to-change.md#design) | 1 | Test cost budgets and shared test infrastructure. |
| [landing-stage-1](landing-stage-1.md#design) | 1 | One task that waits on all of stage 1. Stage 2's first tasks wait on it. |
| [nupp-native-runtime](../runtime/nupp-native-runtime/nupp-native-runtime.md#design) | Any, 2 | Accepted flip, current architecture and runtime follow-ups. Its `math-library-values` phase lands in any stage, and the rest in stage 2. |
| [core-design-values](../../done/runtime/core-design-values.md#design) | 2 | Value representation. |
| [core-design-frames-and-calls](../../done/runtime/core-design-frames-and-calls.md#design) | done | Frames and calling convention. |
| [core-design-collector](../runtime/core-design-collector.md#design) | 2 | Collector. |
| [nupp-allocation-elimination](../performance/nupp-allocation-elimination.md#design) | 2 | Allocation and recovery contracts for the performance phase. |
| [nupp-table-memory](../standard-library/nupp-table-memory.md#design) | 2 | `table.fill`, `table.reserve` and capacity inspection. |
| [landing-stage-2](landing-stage-2.md#design) | 2 | One task that waits on the six stage 2 specs. Stage 3's first tasks wait on it. |
| [associated-types-adoption](../language/associated-types-adoption.md#design) | 3 | Associated types where the library needs them. |
| [nupp-api-on-main](../standard-library/nupp-api-on-main.md#design) | Any, 3 | Public API ownership, landed batches and current follow-ups. Its `public-api-callers-and-reference` phase lands in any stage, and the rest in stage 3. |
| [nupp-direct-module-exports](../standard-library/nupp-direct-module-exports.md#design) | 3 | Direct declarations for the remaining `export =` namespaces. |
| [os-filesystem](../standard-library/os-filesystem.md#design) | 3 | Streaming `os.glob`, and the public `os` filesystem functions in the compiler and tools. |
| [nupp-text-patterns](../standard-library/nupp-text-patterns.md#design) | 3 | Patterns. |
| [compression](../standard-library/compression.md#design) | 3 | Codec alternatives behind `bytes.compress`. |
| [math-everyday-geometry](../standard-library/math-everyday-geometry/math-everyday-geometry.md#design) | Any, 3 | Vectors, matrices, quaternions, transforms and bounds in `math.geometry`. Its `geometry-baseline` phase lands in any stage, and the rest in stage 3. |
| [workers-and-channels](../standard-library/workers-and-channels.md#design) | Any, 3 | Worker and channel contracts the core adopts. Its channels phase has no gate, and its checkpoints phase lands in stage 3. |
| [task-queues-and-progress](../standard-library/task-queues-and-progress.md#design) | 3 | `coroutine.queue` and `coroutine.report`. |
| [parallel-game-storage](../runtime/parallel-game-storage.md#design) | 3 | Checked partitions and VM-free jobs on the core's worker lanes. |
| [copy-reduction](../performance/copy-reduction.md#design) | 3 | Fewer copies on the native byte paths. |
| [graphics-surface](../graphics/graphics-surface/graphics-surface.md) | 3 | Native graphics command transport. |
| [device-track](../graphics/device-track.md) | Any | The SDL3 pin, bindings and runtime module, and the minimal `io.window`. It has no gate. |
| [simd-and-wasm-packs](../testing/simd-and-wasm-packs.md#design) | 3 | SIMD and Wasm conformance packs, once the owned backend selects SIMD and a Wasm emitter exists. |
| [nupp-workspaces](../tooling/nupp-workspaces/nupp-workspaces.md#design-direction) | Any, 3 | Project dependencies and workspace manifests. Its `workspaces-boundaries` phase lands in any stage, and the rest in stage 3. |
| [author-checks](../../done/testing/author-checks.md#design) | Any | Checks that run before review. It has no gate. |

These design records have no tasks of their own. The spec that owns their
work lands them.

| Design record | Owned by | Role in the rewrite |
| --- | --- | --- |
| [nupp-owned-backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design) | partial-evaluation-compiler | Machine IR, selection, allocation and encoding for all compiled code, ahead of time and at run time, held to `clang -O2` on the same graph. |
| [nupp-runtime-contracts](../../design/runtime/nupp-native-runtime/nupp-runtime-contracts.md#design) | nupp-native-runtime | Value, object, bytecode, collector, execution and suspension contracts. `core-dev` code cites its section numbers. |
| [core-design-tables-and-objects](../../design/runtime/nupp-native-runtime/core-design-tables-and-objects.md#design) | nupp-native-runtime | Tables, records and object layout. |
| [core-design-suspension](../../design/runtime/nupp-native-runtime/core-design-suspension.md#design) | nupp-native-runtime | Suspension model. |
| [vm-snapshots-rewind-tecs](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#design) | nupp-native-runtime | Snapshots, replacement, rewind and the Tecs migration. |
| [struct-references](../../design/runtime/nupp-native-runtime/struct-references.md#design) | nupp-native-runtime | Struct and reference semantics. |
| [nupp-set](../../done/language/nupp-set.md#design) | done | The `Set<T>` contract and its table kind. |

### Landing order

Work lands in three stages. The core compiler and the work that cuts build
and CI time go first, then the runtime contracts the compiler emits against
and the table memory operations, then the language, library, graphics and
tooling work. Specs in one stage run side by side.

| Stage | Specs | Why this place |
| --- | --- | --- |
| 1 | partial-evaluation-compiler, graph-stage, compiled-tiers, owned-backend-x86-64, owned-runtime, vectorization, gpu-kernels, shared-incremental-compiler, edge-keyed-compile-cache, ci-reliability-and-speed, cheap-to-change | The JIT and the derived compiler, faster self-builds, and cheaper CI and tests speed up every later task. |
| 2 | nupp-native-runtime, core-design-values, core-design-frames-and-calls, core-design-collector, nupp-allocation-elimination, nupp-table-memory | The runtime contracts verify or tune what stage 1 builds: loader-derived bytecode, admission, frame layouts, the owned backend and exit recovery. nupp-table-memory builds its table operations on the core's table storage, which needs only stage 1. |
| 3 | The fourteen language, library, concurrency, graphics, tooling and test pack specs, counting workers-and-channels, whose `worker-core-checkpoints` phase stays in stage 3, and math-everyday-geometry, whose phases after `geometry-baseline` do | None of stage 1 or 2 waits on them. |

The rollout tasks below are release work, so they start now in any stage.
`rewrite-nupp-runtime` waits on `nupp-native-runtime`.

The device-track spec is in no stage either. It needs only `cdef` FFI,
which the wgpu-native provider already uses, so its first task names no
gate and its phases start in any stage.

The author-checks spec is in no stage either. It changes only the checks
that run before review, nothing a stage builds on, so its phases start in
any stage and no gate waits on it.

Four first phases are in no stage either. `math-library-values` in
nupp-native-runtime fixes [#296](https://github.com/nupp-lang/nupp/issues/296)
in the core's `math` value lists, which nothing stage 1 builds touches.
`workspaces-boundaries` in nupp-workspaces stops the source walk at nested
manifests, which needs nothing stage 1 or 2 builds.
`public-api-callers-and-reference` in nupp-api-on-main moves callers to
`io.cli.table`, which `core-dev` and the pinned seeds already have, and
documents what `core-dev` ships. `geometry-baseline` in
math-everyday-geometry checks a declared API and writes worked examples with
today's checker, which needs nothing stage 1 or 2 builds. The rest of each
spec stays in its stage: the tasks that wait only on the early phase name
its gate.

Each stage's first tasks name the stage before it with
`- Depends on spec:`, through the two gate specs
[landing-stage-1](landing-stage-1.md) and
[landing-stage-2](landing-stage-2.md). A first task is a task that waits on
no other task of its spec, and every later task of the spec waits on one. A
gate lets each first task name one spec.

`native-scheduled-task-capture` in nupp-allocation-elimination has no
gate. Its work was already in review when the order was set, so it and
`scoped-storage-task-stacks`, the task that waits on it, go on alongside
stage 1.

The `worker-core-channels` phase of workers-and-channels has no gate
either. It stress-tests the core's worker channels, which are on
`core-dev` now. Its test keeps running in CI, so it covers the background
compile workers of compiled-tiers once they land.
Its `worker-core-checkpoints` phase still waits on landing-stage-2.

`values-raw-loader-lifetime` in core-design-values has no gate either.
It tests the binary chunk loader that is on `core-dev` now, and needs
nothing stage 1 builds.

These waits come from the specs themselves, and the stages keep them:

- `patterns-static-specialization`, `patterns-dynamic-templates`,
  `patterns-dynamic-specialization`, `patterns-optimization` and
  `patterns-timing` in nupp-text-patterns name
  graph-stage or compiled-tiers, since compiled patterns are the matcher
  specialized by its evaluator and, for dynamic patterns, by its graph
  stage.
- `escape-guarded-exit-ready` in nupp-allocation-elimination needs
  `graph-function-compile` from graph-stage.
- `frame-admission-agreement` checks the loader against the bytecode that
  `derived-aot` derives.
- `backend-quality` in nupp-native-runtime measures the owned backend that
  the graph-stage tasks compile through.
- `target-parity` in nupp-native-runtime records GPU runs on the kernels
  `gpu-map-kernels` rebuilds and covers the vectorizer `graph-vectorize`
  adds, from gpu-kernels and vectorization.
- `geometry-simd-native` in math-everyday-geometry and `simd-packs-start`
  in simd-and-wasm-packs need `simd-native-route` from
  vectorization, and `backend-quality` in nupp-native-runtime
  measures through `clang-comparison` from owned-backend-x86-64.

```mermaid
graph TD
  subgraph release["Release track, starts now"]
    rewrite_nupp["rewrite-nupp rollout"]
  end
  subgraph device["Device track, starts now"]
    device_track["device-track"]
  end
  subgraph checks["Author checks, start now"]
    author_checks["author-checks"]
  end
  subgraph early["Early phases, start now"]
    nupp_native_runtime_math["nupp-native-runtime math-library-values phase"]
    nupp_workspaces_boundaries["nupp-workspaces workspaces-boundaries phase"]
    nupp_api_on_main_callers["nupp-api-on-main public-api-callers-and-reference phase"]
    math_everyday_geometry_baseline["math-everyday-geometry geometry-baseline phase"]
  end
  subgraph channels["Worker channels, start now"]
    workers_and_channels_channels["workers-and-channels channels phase"]
  end
  subgraph stage1["Stage 1: compiler, build and CI speed"]
    partial_evaluation_compiler["partial-evaluation-compiler"]
    graph_stage["graph-stage"]
    compiled_tiers["compiled-tiers"]
    owned_backend_x86_64["owned-backend-x86-64"]
    owned_runtime["owned-runtime"]
    vectorization["vectorization"]
    gpu_kernels["gpu-kernels"]
    shared_incremental_compiler["shared-incremental-compiler"]
    edge_keyed_compile_cache["edge-keyed-compile-cache"]
    ci_reliability_and_speed["ci-reliability-and-speed"]
    cheap_to_change["cheap-to-change"]
    partial_evaluation_compiler ~~~ shared_incremental_compiler
    edge_keyed_compile_cache ~~~ ci_reliability_and_speed
    ci_reliability_and_speed ~~~ cheap_to_change
  end
  spec_landing_stage_1[["spec landing-stage-1"]]
  subgraph stage2["Stage 2: runtime contracts and table memory"]
    nupp_native_runtime["nupp-native-runtime"]
    nupp_allocation_elimination["nupp-allocation-elimination"]
    core_design_values["core-design-values"]
    core_design_frames_and_calls["core-design-frames-and-calls"]
    core_design_collector["core-design-collector"]
    nupp_table_memory["nupp-table-memory"]
    nupp_native_runtime ~~~ nupp_allocation_elimination
    core_design_values ~~~ core_design_frames_and_calls
    core_design_collector ~~~ nupp_table_memory
  end
  spec_landing_stage_2[["spec landing-stage-2"]]
  subgraph stage3["Stage 3: language, library, graphics, tooling and test packs"]
    subgraph language["Language"]
      associated_types_adoption["associated-types-adoption"]
    end
    subgraph library["Standard library"]
      nupp_api_on_main["nupp-api-on-main"]
      nupp_direct_module_exports["nupp-direct-module-exports"]
      os_filesystem["os-filesystem"]
      nupp_text_patterns["nupp-text-patterns"]
      compression["compression"]
      math_everyday_geometry["math-everyday-geometry"]
      nupp_api_on_main ~~~ nupp_direct_module_exports ~~~ os_filesystem
      nupp_text_patterns ~~~ compression ~~~ math_everyday_geometry
    end
    subgraph concurrency["Concurrency and data"]
      workers_and_channels["workers-and-channels checkpoints phase"]
      task_queues_and_progress["task-queues-and-progress"]
      parallel_game_storage["parallel-game-storage"]
      copy_reduction["copy-reduction"]
      workers_and_channels ~~~ task_queues_and_progress
      parallel_game_storage ~~~ copy_reduction
    end
    subgraph tools["Graphics, tooling and test packs"]
      graphics_surface["graphics-surface"]
      nupp_workspaces["nupp-workspaces"]
      simd_and_wasm_packs["simd-and-wasm-packs"]
      graphics_surface ~~~ nupp_workspaces ~~~ simd_and_wasm_packs
    end
    language ~~~ concurrency
    library ~~~ tools
  end
  stage1 --> spec_landing_stage_1 --> stage2
  stage2 --> spec_landing_stage_2 --> stage3
  graph_stage --> compiled_tiers --> nupp_text_patterns
  graph_stage --> owned_backend_x86_64 --> owned_runtime
  owned_backend_x86_64 --> vectorization
  workers_and_channels_channels --> workers_and_channels
  nupp_native_runtime_math --> nupp_native_runtime
  nupp_workspaces_boundaries --> nupp_workspaces
  nupp_api_on_main_callers --> nupp_api_on_main
  math_everyday_geometry_baseline --> math_everyday_geometry
  nupp_native_runtime --> rewrite_nupp
```

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_core_main_port_native_libraries["core-main-port-native-libraries Port main's logical native library changes to core-dev"]
    core_main_port_native_libraries["core-main-port-native-libraries Port main's logical native library changes to core-dev"]
  end
  subgraph phase_core_main_port_project["core-main-port-project Port main's other compiler project changes to core-dev"]
    core_main_port_project["core-main-port-project Port main's other compiler project changes to core-dev"]
  end
  subgraph phase_core_main_port_check["core-main-port-check Port main's compiler check changes to core-dev"]
    core_main_port_check["core-main-port-check Port main's compiler check changes to core-dev"]
  end
  subgraph phase_core_main_port_self_contained["core-main-port-self-contained Port main's self-contained inputs to core-dev"]
    core_main_port_self_contained["core-main-port-self-contained Port main's self-contained inputs to core-dev"]
  end
  subgraph phase_core_main_port_compiler["core-main-port-compiler Port main's remaining compiler and library changes to core-dev"]
    core_main_port_compiler["core-main-port-compiler Port main's remaining compiler and library changes to core-dev"]
  end
  subgraph phase_core_main_port_tools["core-main-port-tools Port main's tooling and test runner changes to core-dev"]
    core_main_port_tools["core-main-port-tools Port main's tooling and test runner changes to core-dev"]
  end
  subgraph phase_core_main_port_platform_ci["core-main-port-platform-ci Port main's platform, CI and docs changes to core-dev"]
    core_main_port_platform_ci["core-main-port-platform-ci Port main's platform, CI and docs changes to core-dev"]
  end
  subgraph phase_core_main_delivery["core-main-delivery Validate and promote the native core"]
    macos_hosted_catalog_followup["macos-hosted-catalog-followup Complete the repaired hosted macOS catalog"]
    core_main_candidate["core-main-candidate Record the native core promotion candidate"]
    core_main_promotion["core-main-promotion Promote the accepted native core to Nupp main"]
  end
  subgraph phase_rewrite_nupp_runtime["rewrite-nupp-runtime Deliver the remaining native runtime work"]
    rewrite_nupp_runtime["rewrite-nupp-runtime Deliver the remaining native runtime work"]
  end
  spec_nupp_native_runtime[["spec nupp-native-runtime"]]
  core_main_port_native_libraries --> core_main_port_project
  core_main_port_project --> core_main_port_check
  core_main_port_check --> core_main_port_self_contained
  core_main_port_self_contained --> core_main_port_compiler
  core_main_port_compiler --> core_main_port_tools
  core_main_port_tools --> core_main_port_platform_ci
  core_main_port_platform_ci --> macos_hosted_catalog_followup
  core_main_port_platform_ci --> core_main_candidate
  macos_hosted_catalog_followup --> core_main_promotion
  core_main_candidate --> core_main_promotion
  core_main_promotion --> rewrite_nupp_runtime
  spec_nupp_native_runtime --> rewrite_nupp_runtime
```
<!-- /task-graph -->

## Tasks

- [x] `core-main-port-native-libraries` Port main's logical native library changes to core-dev (**PHASE**)
  - Each change main made to logical native libraries in `src/nupp/compiler/project/` and `tests/compiler/project/` (resolving them from project manifests, staging them with target artifacts, loading checked libraries through their resolved paths, and keeping their identity through reload and cleanup) since main's merge base with core-dev is ported to core-dev, or `specs/done/runtime/native-core-landing.md` lists its commit as not needed there, with the reason and the core-dev equivalent when one exists.
  - Required core-dev CI passes on the phase PR's head.
- [x] `core-main-port-project` Port main's other compiler project changes to core-dev (**PHASE**)
  - Each change main made to `src/nupp/compiler/project/` and `tests/compiler/project/` outside logical native libraries, other than `d3aa6fb1b`, since main's merge base with core-dev is ported to core-dev, or `specs/done/runtime/native-core-landing.md` lists its commit as not needed there, with the reason and the core-dev equivalent when one exists.
  - Required core-dev CI passes on the phase PR's head.
- [x] `core-main-port-check` Port main's compiler check changes to core-dev (**PHASE**)
  - Each change main made to `src/nupp/compiler/check/` and `tests/compiler/check/`, other than `d3aa6fb1b`, since main's merge base with core-dev is ported to core-dev, or `specs/done/runtime/native-core-landing.md` lists its commit as not needed there, with the reason and the core-dev equivalent when one exists.
  - Required core-dev CI passes on the phase PR's head.
- [x] `core-main-port-self-contained` Port main's self-contained inputs to core-dev (**PHASE**)
  - Main's `d3aa6fb1b` (Require self-contained inputs for independent resource lifetimes) is ported to core-dev whole, including its type, check, project, library, docs and test parts, and `specs/done/runtime/native-core-landing.md` records it.
  - Required core-dev CI passes on the phase PR's head.
- [ ] `core-main-port-compiler` Port main's remaining compiler and library changes to core-dev (**PHASE**)
  - Each change main made to the rest of `src/` and `tests/compiler/` since main's merge base with core-dev is ported to core-dev, or `specs/done/runtime/native-core-landing.md` lists its commit as not needed there, with the reason and the core-dev equivalent when one exists.
  - Required core-dev CI passes on the phase PR's head.
- [ ] `core-main-port-tools` Port main's tooling and test runner changes to core-dev (**PHASE**)
  - Each change main made to `src/nupp/tools/`, `tests/tools/`, `tests/run.lua`, `tests/cache.lua`, `tests/groups.lua`, `tests/helpers/`, `tests/fixtures/`, `bin/` and `scripts/` since main's merge base with core-dev is ported to core-dev, or `specs/done/runtime/native-core-landing.md` lists its commit as not needed there, with the reason and the core-dev equivalent when one exists.
  - Required core-dev CI passes on the phase PR's head.
- [ ] `core-main-port-platform-ci` Port main's platform, CI and docs changes to core-dev (**PHASE**)
  - Each change main made to every other path, including `tests/stdlib/`, `tests/integration/`, `native/`, `host/`, `editors/`, `.github/`, `docs/`, `bench/`, `CONTRIBUTING.md` and `.gitattributes` since main's merge base with core-dev is ported to core-dev, or `specs/done/runtime/native-core-landing.md` lists its commit as not needed there, with the reason and the core-dev equivalent when one exists.
  - A main change to a file core-dev removed with the Rust VM is checked for a core-dev equivalent, including the Windows hostevents, browser channel and macOS shell-lane fixes.
  - Required core-dev CI passes on the phase PR's head.
- [ ] `core-main-delivery` Validate and promote the native core (**PHASE**)
  - [ ] `core-main-readiness` Collect promotion evidence (**PARALLEL**)
    - [ ] `macos-hosted-catalog-followup` Complete the repaired hosted macOS catalog
      - Run every configured catalog and compiler-workload shard on one exact source revision, including normal and spill coverage. Resolve failures and timeouts and retain the expected-case inventory.
      - The [Native core CI follow-up](../testing/ci-reliability-and-speed.md#native-core-ci-follow-up) section records the workflow run, covered revision, shard durations and cache reuse.
    - [ ] `core-main-candidate` Record the native core promotion candidate
      - Merge current main into core-dev in a candidate revision, resolving each conflict to the ported core-dev side. A main commit that the port phases did not cover is ported in this merge or listed in `specs/done/runtime/native-core-landing.md` the same way.
      - `specs/done/runtime/native-core-landing.md` records the candidate SHA, its required CI run and its native bootstrap evidence.
  - [ ] `core-main-promotion` Promote the accepted native core to Nupp main (**MANUAL**)
    - Door: one-way: advancing main replaces the Rust workspace that main's users build with the native core.
    - Review both results. If the candidate changes inputs covered by the catalog receipt, rerun the affected shards on the candidate before promotion.
    - Record the approved candidate and advance Nupp main to that revision.
- [ ] `rewrite-nupp-runtime` Deliver the remaining native runtime work (**PHASE**)
  - Depends on spec: `nupp-native-runtime`
  - `specs/done/runtime/nupp-native-runtime/nupp-native-runtime.md` exists on `core-dev`.
