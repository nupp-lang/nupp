---
category: Planning
projected: true
---

# Rewrite Nupp

## Requirements

Follow the [Nupp language contract](../language/nupp-language-contract.md#requirements)
for all stages. Nupp defines its syntax, runtime and library behavior.
Lua parity adds no release criteria. Preserve the pinned seed and migrate
actual consumers before retiring their APIs.

Nupp uses a runtime written in Nupp and a C bridge. The Rust VM and
Cranelift are gone from `main`. Generated C is the default for all
five native bootstrap targets until the owned backend builds the runtime.
The owner accepted the flip at
[`e0b815c24`](https://github.com/nupp-lang/nupp/commit/e0b815c24bc79777a6c373be17a758d300dd89b2).
The [landing receipt](../../done/runtime/native-core-landing.md#native-runtime-landing)
records the platform, bootstrap, snapshot and worker coverage.

Generated C is not where this ends. Nupp is moving to one compiler route
to machine code, shared by ahead-of-time builds and the JIT: source, core
form, partial evaluator, graph stage, Nupp-owned backend. The evaluator is
the only lowering. Today generated C still builds the runtime and no running
program tiers up into compiled code. The
[partial-evaluation compiler](../../done/compiler/partial-evaluation-compiler.md#design)
and the specs split from it retire each (`owned-runtime` and
`delete-cemit`, `graph-retire-stitching`).

## Design

The [native runtime plan](../runtime/nupp-native-runtime/nupp-native-runtime.md#design)
records the accepted scope and the current architecture.
The native core became the default on `main` at
[`f788fe6ee`](https://github.com/nupp-lang/nupp/commit/f788fe6eeaafd8aa17398cb9cdcacb56807a700d).
The [promotion checks](https://github.com/nupp-lang/nupp/actions/runs/50715757129)
covered that revision, including the hosted macOS catalog. The previous
Rust workspace remains on `luajit`. The port phases below refer to
`core-dev`, the integration branch before promotion.

Explicit SIMD operations stay in the source. The
vector work's `graph-vectorize` adds automatic
vectorization beside them.

The legacy lowerer and emitter, the CLIF text lowerer and the kernel and
GPU emitters are deleted.

### How the member plans fit together

Each spec with tasks lands, phase by phase, in the stage the
[landing order](#landing-order) gives it.

| Member | Stage | Role in the rewrite |
| --- | --- | --- |
| [partial-evaluation-compiler](../../done/compiler/partial-evaluation-compiler.md#design) | 1 | One definitional interpreter, partially evaluated into the compiler, the JIT and the handlers, with one route to machine code through the graph stage and the owned backend, and the removal of the opcodes only the legacy emitter used. It holds the design the next six specs share. |
| [graph-stage](../../done/compiler/graph-stage.md#design) | 1 | Guest functions compiled from their bytecode through the graph stage. |
| [compiled-tiers](../compiler/compiled-tiers.md#design) | 1 | The background JIT, ahead-of-time guest code, speculation and the JIT goals. |
| [owned-backend-x86-64](../../done/compiler/owned-backend-x86-64.md#design) | 1 | The owned backend on x86-64, and the comparison with clang. |
| [owned-runtime](../compiler/owned-runtime.md#design) | 1 | The runtime built by the owned backend, its seed, and the end of generated C. |
| [vectorization](../compiler/vectorization.md#design) | 1 | Vector operations on both targets, and explicit SIMD. |
| [gpu-kernels](../../done/compiler/gpu-kernels.md#design) | done | GPU map kernels from the evaluator's graph. |
| [shared-incremental-compiler](../compiler/shared-incremental-compiler.md#design) | 1 | Self-build baseline, faster cold and incremental builds, and the shared compiler pilots. |
| [edge-keyed-compile-cache](../../done/compiler/edge-keyed-compile-cache.md#design) | done | Check records and core module chunks kept by what each check read. |
| [ci-reliability-and-speed](../../done/testing/ci-reliability-and-speed.md#design) | 1 | CI cost, feedback time, job deadlines and flake repairs. |
| [cheap-to-change](../../done/testing/cheap-to-change.md#design) | done | Test cost budgets and shared test infrastructure. |
| [nupp-language-contract](../language/nupp-language-contract.md#design) | 2 | Stable bindings, runtime Nupp evaluation, math, diagnostics and cleanup. |
| [snapshot-identity](../../done/runtime/snapshot-identity.md#design) | done | Stable object IDs for history and compact saves. |
| [nupp-native-runtime](../runtime/nupp-native-runtime/nupp-native-runtime.md#design) | 2 | Accepted flip, current architecture and runtime follow-ups. |
| [core-design-values](../../done/runtime/core-design-values.md#design) | done | Value representation. |
| [core-design-frames-and-calls](../../done/runtime/core-design-frames-and-calls.md#design) | done | Frames and calling convention. |
| [core-design-collector](../runtime/core-design-collector.md#design) | 2 | Collector. |
| [nupp-allocation-elimination](../performance/nupp-allocation-elimination.md#design) | 2 | Allocation and recovery contracts for the performance phase. |
| [nupp-table-memory](../../done/standard-library/nupp-table-memory.md#design) | 2 | `table.fill`, `table.reserve` and capacity inspection. |
| [associated-types-adoption](../language/associated-types-adoption.md#design) | 3 | Associated types where the library needs them. |
| [nupp-api-on-main](../standard-library/nupp-api-on-main.md#design) | 3 | Public API ownership, landed batches and current follow-ups. |
| [nupp-direct-module-exports](../standard-library/nupp-direct-module-exports.md#design) | 3 | Direct declarations for the remaining `export =` namespaces. |
| [os-filesystem](../standard-library/os-filesystem.md#design) | 3 | Streaming `os.glob`, and the public `os` filesystem functions in the compiler and tools. |
| [nupp-text-patterns](../standard-library/nupp-text-patterns.md#design) | 3 | Patterns. |
| [compression](../standard-library/compression.md#design) | 3 | Codec alternatives behind `bytes.compress`. |
| [math-everyday-geometry](../standard-library/math-everyday-geometry/math-everyday-geometry.md#design) | 3 | Vectors, matrices, quaternions, transforms and bounds in `math.geometry`. |
| [workers-and-channels](../standard-library/workers-and-channels.md#design) | 3 | Worker and channel contracts the core adopts. |
| [task-queues-and-progress](../standard-library/task-queues-and-progress.md#design) | 3 | `coroutine.queue` and `coroutine.report`. |
| [parallel-game-storage](../runtime/parallel-game-storage.md#design) | 3 | Checked partitions and VM-free jobs on the core's worker lanes. |
| [snapshot-policies](../runtime/snapshot-policies.md#design) | 3 | Restore policies apart from types, operation drains, restore modes and compact saves. |
| [copy-reduction](../performance/copy-reduction.md#design) | 3 | Fewer copies on the native byte paths. |
| [graphics-surface](../../done/graphics/graphics-surface/graphics-surface.md) | 3 | Native graphics command transport. |
| [device-track](../graphics/device-track.md) | Any | The SDL3 pin, bindings and runtime module, the minimal `io.window`, and `io.gamepad` with the windowless pump. |
| [device-pads-audio](../../done/graphics/device-pads-audio.md) | Any | The gamepad and audio output designs. |
| [simd-and-wasm-packs](../testing/simd-and-wasm-packs.md#design) | 3 | SIMD and Wasm conformance packs, once the owned backend selects SIMD and a Wasm emitter exists. |
| [nupp-workspaces](../tooling/nupp-workspaces/nupp-workspaces.md#design-direction) | 3 | Project dependencies and workspace manifests. |
| [author-checks](../../done/testing/author-checks.md#design) | Any | Checks that run before review. |
| [compiler-checks](../testing/compiler-checks.md#design) | Any | Checks of at most 60 s each that take the place of review on compiler PRs. |

These design records have no tasks of their own. The spec that owns their
work lands them.

| Design record | Owned by | Role in the rewrite |
| --- | --- | --- |
| [nupp-owned-backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design) | partial-evaluation-compiler | Machine IR, selection, allocation and encoding for all compiled code, ahead of time and at run time, held to `clang -O2` on the same graph. |
| [nupp-runtime-contracts](../../design/runtime/nupp-native-runtime/nupp-runtime-contracts.md#design) | nupp-native-runtime | Value, object, bytecode, collector, execution and suspension contracts. The runtime code cites its section numbers. |
| [core-design-tables-and-objects](../../design/runtime/nupp-native-runtime/core-design-tables-and-objects.md#design) | nupp-native-runtime | Tables, records and object layout. |
| [core-design-suspension](../../design/runtime/nupp-native-runtime/core-design-suspension.md#design) | nupp-native-runtime | Suspension model. |
| [vm-snapshots-rewind-tecs](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#design) | nupp-native-runtime | Snapshots, replacement, rewind and the Tecs migration. |
| [struct-references](../../design/runtime/nupp-native-runtime/struct-references.md#design) | nupp-native-runtime | Struct and reference semantics. |
| [nupp-set](../../done/language/nupp-set.md#design) | done | The `Set<T>` contract and its table kind. |

### Landing order

Stages are a priority, not a gate. When more than one phase is open, take
one from the lowest stage first. A phase of any stage may start as soon as
the waits its own spec names are met, and nothing waits for a whole stage.

| Stage | Specs | Why this place |
| --- | --- | --- |
| 1 | partial-evaluation-compiler, graph-stage, compiled-tiers, owned-backend-x86-64, owned-runtime, vectorization, gpu-kernels, shared-incremental-compiler, ci-reliability-and-speed | The JIT and the derived compiler, faster self-builds, and cheaper CI and tests speed up every later task. |
| 2 | nupp-language-contract, retire-metatables, nupp-native-runtime, core-design-collector, nupp-allocation-elimination, nupp-table-memory | The runtime contracts verify or tune the core that every program runs on. |
| 3 | The fifteen language, library, concurrency, graphics, runtime, tooling and test pack specs | No stage 1 or 2 work needs them. |

The rollout tasks below, device-track, device-pads-audio, author-checks and
compiler-checks have no stage.
Take them whenever someone is free for them. `rewrite-nupp-runtime` waits
on `nupp-native-runtime`.

A task names another spec in a `- Depends on spec:` bullet only when it
needs something that spec builds. `Depends on spec:` waits for the whole
spec, so a spec that others wait on stays small. These are the waits
between specs. Tasks that need a browser runtime, which no spec builds
yet, start with a manual task instead.

- `snapshot-history-branches`, `snapshot-policy-declarations` and
  `snapshot-dirty-tracking` wait on `snapshot-identity` so they identify
  objects the same way after collection.
- `graph-background-jit` in compiled-tiers, `owned-x86-64`,
  `owned-runtime-arm64` and `graph-vectorize` need graph-stage, whose code
  has to beat the interpreter before they start.
- `owned-runtime-x86-64` and `vector-x86-64` need owned-backend-x86-64.
- `patterns-static-specialization`, `patterns-dynamic-templates`,
  `patterns-dynamic-specialization`, `patterns-optimization` and
  `patterns-timing` in nupp-text-patterns name
  graph-stage or compiled-tiers, since compiled patterns are the matcher
  specialized by its evaluator and, for dynamic patterns, by its graph
  stage.
- `escape-guarded-exit-ready` in nupp-allocation-elimination needs
  `graph-function-compile` from graph-stage.
- `target-parity` in nupp-native-runtime records GPU runs on the kernels
  `gpu-map-kernels` rebuilds and covers the vectorizer `graph-vectorize`
  adds, from gpu-kernels and vectorization.
- `geometry-simd-native` in math-everyday-geometry and `simd-packs-start`
  in simd-and-wasm-packs need `simd-native-route` from
  vectorization.
- `backend-quality` in nupp-native-runtime starts after `delete-cemit` in
  owned-runtime.
- `graph-optimizations` and `result-destinations` in nupp-native-runtime
  measure and extend compiled-tiers.
- `hot-reload` in nupp-native-runtime verifies the invalidation of inlined
  bodies that `plugin-invalidation` in compiled-tiers builds.
- `frame-layouts` and `result-destinations` in nupp-native-runtime cover
  the storage and the result destinations nupp-allocation-elimination
  introduces.
- `allocation-jit-destinations` in nupp-allocation-elimination needs the
  JIT, and `partition-worker-lane-jobs` in parallel-game-storage needs
  `guest-aot`, both from compiled-tiers.
- `geometry-gpu-prototype` in math-everyday-geometry needs
  `gpu-map-kernels` from gpu-kernels.
- `device-gamepad-slots` in device-track needs device-pads-audio, which
  writes the gamepad design it builds.

```mermaid
graph TD
  nupp_language_contract["nupp-language-contract"]
  partial_evaluation_compiler["partial-evaluation-compiler"]
  graph_stage["graph-stage"] --> compiled_tiers["compiled-tiers"]
  graph_stage --> owned_backend_x86_64["owned-backend-x86-64"]
  graph_stage --> owned_runtime["owned-runtime"]
  graph_stage --> vectorization["vectorization"]
  owned_backend_x86_64 --> owned_runtime
  owned_backend_x86_64 --> vectorization
  graph_stage --> nupp_allocation_elimination["nupp-allocation-elimination"]
  nupp_allocation_elimination --> nupp_native_runtime["nupp-native-runtime"]
  compiled_tiers --> nupp_native_runtime
  compiled_tiers --> nupp_allocation_elimination
  compiled_tiers --> parallel_game_storage["parallel-game-storage"]
  owned_runtime --> nupp_native_runtime
  vectorization --> nupp_native_runtime
  gpu_kernels["gpu-kernels"] --> nupp_native_runtime
  graph_stage --> nupp_text_patterns["nupp-text-patterns"]
  compiled_tiers --> nupp_text_patterns
  vectorization --> math_everyday_geometry["math-everyday-geometry"]
  gpu_kernels --> math_everyday_geometry
  vectorization --> simd_and_wasm_packs["simd-and-wasm-packs"]
  device_pads_audio["device-pads-audio"] --> device_track["device-track"]
  nupp_native_runtime --> rewrite_nupp["rewrite-nupp rollout's last phase"]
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
- [x] `core-main-port-compiler` Port main's remaining compiler and library changes to core-dev (**PHASE**)
  - Each change main made to the rest of `src/` and `tests/compiler/` since main's merge base with core-dev is ported to core-dev, or `specs/done/runtime/native-core-landing.md` lists its commit as not needed there, with the reason and the core-dev equivalent when one exists.
  - Required core-dev CI passes on the phase PR's head.
- [x] `core-main-port-tools` Port main's tooling and test runner changes to core-dev (**PHASE**)
  - Each change main made to `src/nupp/tools/`, `tests/tools/`, `tests/run.lua`, `tests/cache.lua`, `tests/groups.lua`, `tests/helpers/`, `tests/fixtures/`, `bin/` and `scripts/` since main's merge base with core-dev is ported to core-dev, or `specs/done/runtime/native-core-landing.md` lists its commit as not needed there, with the reason and the core-dev equivalent when one exists.
  - Required core-dev CI passes on the phase PR's head.
- [x] `core-main-port-platform-ci` Port main's platform, CI and docs changes to core-dev (**PHASE**)
  - Each change main made to every other path, including `tests/stdlib/`, `tests/integration/`, `native/`, `host/`, `editors/`, `.github/`, `docs/`, `bench/`, `CONTRIBUTING.md` and `.gitattributes` since main's merge base with core-dev is ported to core-dev, or `specs/done/runtime/native-core-landing.md` lists its commit as not needed there, with the reason and the core-dev equivalent when one exists.
  - A main change to a file core-dev removed with the Rust VM is checked for a core-dev equivalent, including the Windows hostevents, browser channel and macOS shell-lane fixes.
  - Required core-dev CI passes on the phase PR's head.
- [x] `core-main-delivery` Validate and promote the native core (**PHASE**)
  - [x] `core-main-readiness` Collect promotion evidence (**PARALLEL**)
    - [x] `macos-hosted-catalog-followup` Complete the repaired hosted macOS catalog
      - Run every configured catalog and compiler-workload shard on one exact source revision, including normal and spill coverage. Resolve failures and timeouts and retain the expected-case inventory.
      - The [Native core CI follow-up](../../done/testing/ci-reliability-and-speed.md#native-core-ci-follow-up) section records the workflow run, covered revision, shard durations and cache reuse.
    - [x] `core-main-candidate` Record the native core promotion candidate
      - Merge current main into core-dev in a candidate revision, resolving each conflict to the ported core-dev side. A main commit that the port phases did not cover is ported in this merge or listed in `specs/done/runtime/native-core-landing.md` the same way.
      - `specs/done/runtime/native-core-landing.md` records the candidate SHA, its required CI run and its native bootstrap evidence.
  - [x] `core-main-promotion` Promote the accepted native core to Nupp main (**MANUAL**)
    - Door: one-way: advancing main replaces the Rust workspace that main's users build with the native core.
    - Review both results. If the candidate changes inputs covered by the catalog receipt, rerun the affected shards on the candidate before promotion.
    - Record the approved candidate and advance Nupp main to that revision.
- [ ] `rewrite-nupp-runtime` Deliver the remaining native runtime work (**PHASE**)
  - Depends on spec: `nupp-native-runtime`
  - `specs/done/runtime/nupp-native-runtime/nupp-native-runtime.md` exists on `main`.
