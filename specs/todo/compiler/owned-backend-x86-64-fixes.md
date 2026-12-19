---
category: Compiler
projected: true
---

# Measure the owned x86-64 backend against Clang

The [finished-spec review](https://github.com/nupp-lang/nupp/pull/919#issuecomment-7862317279)
found that the x86-64 timing used separately authored inputs. The
[backend spec](../../done/compiler/owned-backend-x86-64.md) calls for a
comparison on the same graph.

## Design

Extend the graph-stage measurement harness to emit each composed graph
through the x86-64 owned backend and the existing test-local C renderer.
Check equivalent results before recording the measurement. Keep the ARM64
report and the pinned Clang version check.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_x64_same_graph_clang["x64-same-graph-clang Measure checked x86-64 graphs against Clang"]
    x64_same_graph_clang["x64-same-graph-clang Measure checked x86-64 graphs against Clang"]
  end
```
<!-- /task-graph -->

## Tasks

- [ ] `x64-same-graph-clang` Measure checked x86-64 graphs against Clang (**PHASE**)
  - The opt-in graph-stage measurement runs on Linux x86-64 and uses the
    same graph instance for the owned selector and the extracted renderer
    in both plain and speculative modes.
  - Each measured pair agrees on the workload result. The report records
    the Clang version from `scripts/toolchain.pins`, the `-O2` flag, the
    paired timings and the owned-to-Clang ratios.
  - Record available Windows x86-64 results and explain any slower
    workloads in `docs/evidence/backend-quality/`.
