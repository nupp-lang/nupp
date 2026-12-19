---
category: Compiler
projected: true
---

# Owned runtime

## Design

The runtime's native graphs go through the graph stage and the
[owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design), and generated C is then deleted. ARM64 waits
on the [graph stage](../../done/compiler/graph-stage.md#design) and x86-64 on the
[x86-64 backend](../../done/compiler/owned-backend-x86-64.md#design).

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
  subgraph phase_owned_runtime_x86_64["owned-runtime-x86-64 Build the x86-64 runtime through the owned backend"]
    owned_runtime_x86_64["owned-runtime-x86-64 Build the x86-64 runtime through the owned backend"]
  end
  subgraph phase_owned_runtime["owned-runtime Publish a seed built without generated C and delete generated C"]
    owned_runtime_accept["owned-runtime-accept Accept the owned runtime's measured difference"]
    owned_runtime_seed["owned-runtime-seed Publish a core seed built without generated C"]
    delete_cemit["delete-cemit Delete generated C"]
  end
  spec_graph_stage[["spec graph-stage"]]
  spec_owned_backend_x86_64[["spec owned-backend-x86-64"]]
  owned_runtime_arm64 --> owned_runtime_x86_64
  owned_runtime_x86_64 --> owned_runtime_accept
  owned_runtime_accept --> owned_runtime_seed
  owned_runtime_seed --> delete_cemit
  spec_graph_stage --> owned_runtime_arm64
  spec_owned_backend_x86_64 --> owned_runtime_x86_64
```
<!-- /task-graph -->

## Tasks

- [ ] `owned-runtime-arm64` Build the ARM64 runtime through the owned backend (**PHASE**)
  - Depends on spec: `graph-stage`
  - The runtime's native graphs go through the graph stage and the owned backend, linked as assembler data by the platform linker, and the full suite passes on macOS, Linux and Windows ARM64.
  - `docs/evidence/backend-quality/` records the VM workloads and self-build time against the generated-C runtime, and names the cause of each one that is slower.
- [ ] `owned-runtime-x86-64` Build the x86-64 runtime through the owned backend (**PHASE**)
  - Depends on spec: `owned-backend-x86-64`
  - The runtime's native graphs go through the graph stage and the owned backend on Linux x64 and Windows x64, linked as assembler data, and the full suite passes there.
  - `docs/evidence/backend-quality/` records the same measurements for x86-64.
- [ ] `owned-runtime` Publish a seed built without generated C and delete generated C (**PHASE**)
  - [ ] `owned-runtime-accept` Accept the owned runtime's measured difference (**MANUAL**)
    - A person ticks this task on the phase PR once the owner accepts the differences from the generated-C runtime that `docs/evidence/backend-quality/` records.
  - [ ] `owned-runtime-seed` Publish a core seed built without generated C (**MANUAL**)
    - Door: one-way: publishes the core seed release that `scripts/toolchain.pins` names.
    - The `STAGE0_CORE_URL_*` lines in `scripts/toolchain.pins` name a core seed whose runtime the owned backend built, and its first stage builds with no generated C.
  - [ ] `delete-cemit` Delete generated C
    - Door: one-way: removes `scripts/core-c` and the `--c-runtime` option of `scripts/core-bridge`, and the generated-C runtime that seeds before `owned-runtime-seed` build with.
    - `compiler/cemit/`, `scripts/core-c` and the `--c-runtime` bridge option are gone, and `nupp fixpoint` is byte-identical from the new seed.
    - With `compiler/cemit/` gone, `pegraphstagetest` still compiles its measured loops with the pinned `clang -O2` from `clang-comparison`'s C rendering of the same graph and reports the clang column for each.
