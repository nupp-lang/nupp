---
category: Compiler
projected: true
---

# Single IR: the CFG

## Design

The [checked CFG builder](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/compiler/vm/functiongraph.nupp)
is the current frontend for core functions. Core execution has coverage for
module initialization and cycles, closures and captures, call and result
windows, and source execution. The
[native core receipt](../../../done/runtime/native-core-landing.md#native-runtime-landing)
records the accepted whole-compiler and runtime gates. The graph remains
the common owner of effects, lifetimes, source identity and recovery. The
[partial-evaluation compiler](../partial-evaluation-compiler.md#design)
replaces this builder construct by construct and emits the same graph.

One older route still exists.
[`lower.emit`](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/compiler/vm/lower.nupp)
uses the Nupp legacy emitter. Its remaining call sites include
`compiler/vm/chunks.nupp`, `tools/vm/project.nupp` and
`bench/emitbench.nupp`. Review or migrate those consumers before removing
the emitter. The [opcode retirement design](../../../design/compiler/single-ir-cfg/opcode-retirement.md) records
the bytecode compatibility constraints and the removal criteria.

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
  subgraph phase_cfg_retire_legacy_lowering["cfg-retire-legacy-lowering Remove the legacy emitter and unused opcode handlers"]
    cfg_retire_legacy_lowering["cfg-retire-legacy-lowering Remove the legacy emitter and unused opcode handlers"]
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
  - [ ] `cfg-legacy-lowering-retirement` Prepare legacy lowering retirement
    - [x] `cfg-freeze-core-opcode-ids` Give the native core stable opcode IDs
      - The encoder, admission metadata, and C and native guest dispatch use one authoritative ID definition. Preserve every shipped ID, operand layout, and dispatch mapping in this step.
      - Verify the shipped ID map independently of the generator, compare representative executable bytes, and pass a cold core fixpoint from the current pinned seed.
    - [ ] `cfg-legacy-lowering-callers` Move independent callers to core lowering (**PARALLEL**)
      - [x] `cfg-core-artifact-inspection` Move bytecode and image inspection to the core compiler
        - Share one inspection path for `nupp bc` and LSP artifacts. Format listings from core output and preserve instruction source positions, unsaved buffer contents, and structured errors.
      - [ ] `cfg-core-source-chunks` Retire legacy lowering for dynamically loaded source
        - Account for chunk loading and the legacy CLI run path. Migrate reachable callers or remove unreachable adapters. Exercise text chunks, custom environments, imports, and syntax failures through the supported entry points.
  - [ ] `cfg-regions-and-consumers` Reconcile structured regions and consumers
    - [x] `cfg-structured-regions` Finish structured regions shared by graph consumers
      - Verify short-circuit joins, terminal arms and loop entry, test and continue identities for graph image and GPU consumers.
    - [ ] `cfg-consumer-contracts` Reconcile remaining graph consumer contracts
      - Identify differences in GPU, resume/recovery and retained cache consumers. Preserve logical identities, roots and versioned image constraints. Hot reload consumers belong to `cfg-legacy-tooling-cutover`.
      - `docs/evidence/graph-consumer-contracts/` lists each GPU, resume/recovery and retained cache consumer difference and its resolution, and a test per consumer covers each resolved difference.
  - [ ] `cfg-retained-admission` Extend retained graph contracts and raw admission
    - [x] `cfg-closure-transport` Extend closure transport coverage under collection
      - Exercise captures, ownership moves and roots across collection, failure and suspension using executable guests.
    - [x] `cfg-retained-contracts` Validate retained call, type and effect contracts
      - Revalidate references and contracts on load for captures, refined types, checked effects and physical ownership. Encode additions in a versioned schema.
    - [x] `cfg-raw-admission` Verify raw admission and actual guest execution
      - Exercise malformed register windows, invalid function and signature references, and failure before publication under both normal and spill modes.
- [ ] `cfg-legacy-tooling-cutover` Migrate the remaining tooling consumers (**PHASE**)
  - Account for hot reload and relinking, VM project emission and packaging, the emission benchmark, and retained developer tools. Preserve supported behavior and move each qualifying benchmark or fixture to its supported successor.
  - Record the disposition of every remaining `lower.emit` reference and test the supported entry points before removing the emitter.
  - The `## Caller migration and removal` section of `specs/design/compiler/single-ir-cfg/opcode-retirement.md` lists each remaining `lower.emit` reference and its disposition.
- [ ] `cfg-retire-legacy-lowering` Remove the legacy emitter and unused opcode handlers (**PHASE**)
  - Door: one-way: removing legacy-only opcode handlers and admission entries makes the runtime reject images that use those instructions.
  - Use the [opcode retirement design](../../../design/compiler/single-ir-cfg/opcode-retirement.md) to remove unused definitions, handler cases, admission entries, and graph signatures across their consumers. Regenerate derived tables from their source.
  - Keep supported archived image decoding and dedicated rejection coverage. Exercise retained fixtures, prove cold self-build and core fixpoint, and verify that the shipped opcode IDs stay fixed.
