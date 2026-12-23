---
category: Compiler
projected: true
---

# Owned runtime

## Design

The [core rewrite](../../todo/planning/rewrite-core.md#spec-triage) builds
the x86-64 runtime, publishes the seed without generated C and deletes
generated C.

The runtime's native graphs go through the graph stage and the
[owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design), and generated C is then deleted. ARM64 waits
on the [graph stage](graph-stage.md#design) and x86-64 on the
[x86-64 backend](owned-backend-x86-64.md#design).

Generated C stays the default build of the runtime until the owner ticks
`owned-runtime-accept`. Until then each target's owned build is opt-in, so
a phase lands without changing what the default build runs.

`delete-cemit` comes last, after a seed whose runtime the owned backend
built. `clang-comparison` in the x86-64 spec lands first, so the comparison
with clang is never without a home.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_owned_runtime_arm64["owned-runtime-arm64 Build the ARM64 runtime through the owned backend"]
    owned_runtime_arm64["owned-runtime-arm64 Build the ARM64 runtime through the owned backend"]
  end
  spec_graph_stage[["spec graph-stage"]]
  spec_graph_stage --> owned_runtime_arm64
```
<!-- /task-graph -->

## Tasks

- [x] `owned-runtime-arm64` Build the ARM64 runtime through the owned backend (**PHASE**)
  - Depends on spec: `graph-stage`
  - The runtime's native graphs go through the graph stage and the owned backend, linked as assembler data by the platform linker, and the full suite passes on macOS, Linux and Windows ARM64.
  - `docs/evidence/backend-quality/` records the VM workloads and self-build time against the generated-C runtime, and names the cause of each one that is slower.
