---
category: Compiler
projected: true
---

# x86-64 owned backend

## Design

The [owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#e4-x86-64)'s stage E4 is its x86-64 target. The
owned runtime and the vector work both need it on Linux x64 and Windows
x64, so it has its own spec.

The owned backend is held to `clang -O2` on the same graph. The C rendering
of a graph that clang compiles is `cemit.handlergraph` until
`clang-comparison` keeps one as a test tool outside `compiler/cemit/`. That
phase needs no other spec, and every later measurement against clang uses
its tool.

`owned-x86-64` waits on the [graph stage](../../done/compiler/graph-stage.md#design): E4 ends
when the compiled tier's tests pass on x86-64, and the backend's
[risks](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#risks) put the proof that compiled code pays before it.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_clang_comparison["clang-comparison Keep the clang -O2 comparison outside generated C"]
    clang_comparison["clang-comparison Keep the clang -O2 comparison outside generated C"]
  end
  subgraph phase_owned_x86_64["owned-x86-64 Build the x86-64 backend"]
    owned_x86_64["owned-x86-64 Build the x86-64 backend"]
  end
  spec_graph_stage[["spec graph-stage"]]
  clang_comparison --> owned_x86_64
  spec_graph_stage --> owned_x86_64
```
<!-- /task-graph -->

## Tasks

- [ ] `clang-comparison` Keep the `clang -O2` comparison outside generated C (**PHASE**)
  - A C rendering of a native graph lives under `tests/` or `bench/` as a tool that only tests and benchmarks load: it requires no module under `compiler/cemit/`, and no module under `src/` requires it.
  - `scripts/toolchain.pins` names the clang version the comparison uses, and the measurement refuses to report a clang number from any other version.
  - `pegraphstagetest` compiles its measured loops (`toggle`, `moves`, `branchy`, `sum`, `sums`, `cells` and `wsum`) with that `clang -O2` from the rendering of the same graph the owned backend compiles, without requiring `nupp.compiler.cemit.handlergraph`, and reports owned backend, clang and their ratio for each loop.
  - `docs/evidence/backend-quality/` records each loop through `cemit.handlergraph` and through the rendering in one paired run, and the two clang numbers agree within the run's margin.
- [ ] `owned-x86-64` Build the x86-64 backend (**PHASE**)
  - Depends on spec: `graph-stage`
  - The owned backend's stage E4 passes on Linux x64 and Windows x64.
