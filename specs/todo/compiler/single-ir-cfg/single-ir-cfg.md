---
category: Compiler
projected: true
---

# Single IR: the CFG

## Design

The graph is the one semantic IR, and one route leads from source to it and
from it to machine code: the
[partial-evaluation compiler](../partial-evaluation-compiler.md#design)'s
evaluator builds the graph from the core form, its graph stage specializes
native graphs, and the
[owned backend](../../../design/compiler/single-ir-cfg/nupp-owned-backend.md#design)
lowers them, for ahead-of-time builds and for the JIT. The graph remains
the common owner of effects, lifetimes, source identity and recovery. The
[native core receipt](../../../done/runtime/native-core-landing.md#native-runtime-landing)
records the accepted whole-compiler and runtime gates.

The [checked CFG builder](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/compiler/vm/functiongraph.nupp)
(`vm/functiongraph.nupp`) was the frontend before the evaluator. It stays
only for the runtime's native units, reached through `lower.functionGraph`,
and for user functions the evaluator refuses, reached through
`programgraph`'s fallback. It emits the same graph, and the
partial-evaluation compiler's `derived-aot-delete` deletes it once both
move to the evaluator.

No older route is left. The legacy lowerer and emitter behind `lower.emit`
(`vm/legacylower`, `legacyemit`, `legacyimage`, `relink`), the CLIF text
lowerer, the kernel emitter (`vm/kernels.nupp`) and the GPU emitters
(`compiler/gpu/`) are deleted, with every caller moved or removed. GPU map
kernels return through the partial-evaluation compiler's `gpu-map-kernels`
and automatic SIMD through its `graph-vectorize`. What remains here is
removing the opcodes and handlers that only the legacy emitter's output
used. The [opcode retirement design](../../../design/compiler/single-ir-cfg/opcode-retirement.md) records
the bytecode compatibility constraints, each caller's disposition and the
removal criteria.

Preserve the validation boundary for untrusted images and loaded programs.
Validate graph references, version and bounds before publication. Use
behavioral coverage for new trusted graph operations. Preserve the pinned
image decoder and its recorded format guarantees.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_cfg_independent_work["cfg-independent-work Advance independent CFG work"]
    cfg_freeze_core_opcode_ids["cfg-freeze-core-opcode-ids Give the native core stable opcode IDs"]
    cfg_core_artifact_inspection["cfg-core-artifact-inspection Move bytecode and image inspection to the core compiler"]
    cfg_core_source_chunks["cfg-core-source-chunks Retire legacy lowering for dynamically loaded source"]
    cfg_structured_regions["cfg-structured-regions Finish structured regions shared by graph consumers"]
    cfg_consumer_contracts["cfg-consumer-contracts Reconcile remaining graph consumer contracts"]
    cfg_closure_transport["cfg-closure-transport Extend closure transport coverage under collection"]
    cfg_retained_contracts["cfg-retained-contracts Validate retained call, type and effect contracts"]
    cfg_raw_admission["cfg-raw-admission Verify raw admission and actual guest execution"]
  end
  subgraph phase_cfg_legacy_tooling_cutover["cfg-legacy-tooling-cutover Migrate the remaining tooling consumers"]
    cfg_legacy_tooling_cutover["cfg-legacy-tooling-cutover Migrate the remaining tooling consumers"]
  end
  subgraph phase_cfg_retire_legacy_lowering["cfg-retire-legacy-lowering Remove the opcodes and handlers only the legacy emitter used"]
    cfg_retire_legacy_lowering["cfg-retire-legacy-lowering Remove the opcodes and handlers only the legacy emitter used"]
  end
  cfg_freeze_core_opcode_ids --> cfg_core_artifact_inspection
  cfg_freeze_core_opcode_ids --> cfg_core_source_chunks
  cfg_structured_regions --> cfg_consumer_contracts
  cfg_closure_transport --> cfg_retained_contracts
  cfg_retained_contracts --> cfg_raw_admission
  cfg_core_artifact_inspection --> cfg_legacy_tooling_cutover
  cfg_core_source_chunks --> cfg_legacy_tooling_cutover
  cfg_consumer_contracts --> cfg_legacy_tooling_cutover
  cfg_raw_admission --> cfg_legacy_tooling_cutover
  cfg_legacy_tooling_cutover --> cfg_retire_legacy_lowering
```
<!-- /task-graph -->

## Tasks

- [ ] `cfg-independent-work` Advance independent CFG work (**PARALLEL**) (**PHASE**)
  - [x] `cfg-legacy-lowering-retirement` Prepare legacy lowering retirement
    - [x] `cfg-freeze-core-opcode-ids` Give the native core stable opcode IDs
      - The encoder, admission metadata, and C and native guest dispatch use one authoritative ID definition. Preserve every shipped ID, operand layout, and dispatch mapping in this step.
      - Verify the shipped ID map independently of the generator, compare representative executable bytes, and pass a cold core fixpoint from the current pinned seed.
    - [x] `cfg-legacy-lowering-callers` Move independent callers to core lowering (**PARALLEL**)
      - [x] `cfg-core-artifact-inspection` Move bytecode and image inspection to the core compiler
        - Share one inspection path for `nupp bc` and LSP artifacts (`compiler/vm/coreinspect.nupp`). Format listings from core output and preserve instruction source positions, unsaved buffer contents, and structured errors.
      - [x] `cfg-core-source-chunks` Retire legacy lowering for dynamically loaded source
        - Account for chunk loading and the legacy CLI run path. Migrate reachable callers or remove unreachable adapters. Exercise text chunks, custom environments, imports, and syntax failures through the supported entry points.
  - [ ] `cfg-regions-and-consumers` Reconcile structured regions and consumers
    - [x] `cfg-structured-regions` Finish structured regions shared by graph consumers
      - Verify short-circuit joins, terminal arms and loop entry, test and continue identities for graph image and GPU consumers.
    - [ ] `cfg-consumer-contracts` Reconcile remaining graph consumer contracts
      - Identify differences in resume/recovery and retained cache consumers. Preserve logical identities, roots and versioned image constraints. The GPU consumer was deleted with the legacy emitter: its contract is settled by the partial-evaluation compiler's `gpu-map-kernels`, which rebuilds it over the evaluator's graph. Hot reload consumers belonged to `cfg-legacy-tooling-cutover`.
      - `docs/evidence/graph-consumer-contracts/` lists each resume/recovery and retained cache consumer difference and its resolution, and a test per consumer covers each resolved difference.
  - [x] `cfg-retained-admission` Extend retained graph contracts and raw admission
    - [x] `cfg-closure-transport` Extend closure transport coverage under collection
      - Exercise captures, ownership moves and roots across collection, failure and suspension using executable guests.
    - [x] `cfg-retained-contracts` Validate retained call, type and effect contracts
      - Revalidate references and contracts on load for captures, refined types, checked effects and physical ownership. Encode additions in a versioned schema.
    - [x] `cfg-raw-admission` Verify raw admission and actual guest execution
      - Exercise malformed register windows, invalid function and signature references, and failure before publication under both normal and spill modes.
- [x] `cfg-legacy-tooling-cutover` Migrate the remaining tooling consumers (**PHASE**)
  - Hot reload and relinking, VM project emission and packaging, the emission benchmark and the retained developer tools are each migrated to a supported successor or removed, with supported behavior kept.
  - No `lower.emit` reference is left and the emitter is deleted. The `## Caller migration and removal` section of `specs/design/compiler/single-ir-cfg/opcode-retirement.md` lists each removed reference and its disposition.
  - This phase landed ahead of `cfg-consumer-contracts`: the one consumer contract it waited on was the GPU consumer's, which was deleted with the emitter.
- [ ] `cfg-retire-legacy-lowering` Remove the opcodes and handlers only the legacy emitter used (**PHASE**)
  - Door: one-way: removing legacy-only opcode handlers and admission entries makes the runtime reject images that use those instructions.
  - The emitter itself is gone: `vm/legacylower`, `legacyemit`, `legacyimage`, `relink` and `lower.emit` are deleted, and `vm/lower.nupp` keeps only `functionGraph`.
  - Use the [opcode retirement design](../../../design/compiler/single-ir-cfg/opcode-retirement.md) to remove unused definitions in `vm/opcodes.nupp`, handler cases, admission entries, and graph signatures across their consumers. Regenerate derived tables from their source.
  - Keep supported archived image decoding and dedicated rejection coverage. Exercise retained fixtures, prove cold self-build and core fixpoint, and verify that the shipped opcode IDs stay fixed.
