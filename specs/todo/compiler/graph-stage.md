---
category: Compiler
projected: true
---

# Graph stage

## Design

The graph stage compiles a guest function from its bytecode: it specializes
the interpreter's handler graphs on the function's instructions and hands
one native graph to the owned backend. Its design, evidence and decisions
are in the [partial-evaluation compiler](../../done/compiler/partial-evaluation-compiler.md#graph-stage),
and the backend's are in the [owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design).

`graph-function-compile` is the gate for the compiler work after it. The
x86-64 backend, the owned runtime, the compiled tiers and the vector work
start once its code beats the interpreter, so each of their specs waits on
this one.

`pe-tier-experiments-start` was the owner's hold on the tier experiments
(#588 to #594). The hold is lifted. A typed function is the graph stage's
with type facts, and no phase builds on stitched code.

These phases extend what #781 left in the tree rather than rebuild
it. For `graph-specializer`, the passes in `pe/graph*.nupp` run from
`pe/graphstage.nupp`, without the builder, the policy or the
specialization cache, and `s0/inline.nupp` is still present. For
`graph-function-compile`, `compose` in `pe/graphstage.nupp` composes
graphs and `pegraphstagetest` checks that generated programs agree
with the interpreter; safepoints, entry and exit records, the scalar
corpus through the stage, an exit forced at every instruction boundary
and the bench record are still to build.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_graph_stage["graph-stage Compile a guest function through the graph stage and the owned backend"]
    pe_tier_experiments_start["pe-tier-experiments-start Confirm the tier experiments may start"]
    graph_specializer["graph-specializer Specialize native graphs"]
    graph_function_compile["graph-function-compile Compile a guest function from its bytecode"]
  end
  pe_tier_experiments_start --> graph_specializer
  graph_specializer --> graph_function_compile
```
<!-- /task-graph -->

## Tasks

- [ ] `graph-stage` Compile a guest function through the graph stage and the owned backend (**PHASE**)
  - [x] `pe-tier-experiments-start` Confirm the tier experiments may start (**MANUAL**)
    - A person ticks this task on the phase PR once the owner lets the tier experiments start.
  - [ ] `graph-specializer` Specialize native graphs
    - Folding, branch pruning, inlining of known callees and promotion of frame window slots run over native graphs through the builder, the policy and the specialization cache, and every output passes `graph.verify`.
    - Derived handlers and runtime functions lowered through the owned backend on ARM64 go through it first, agree with the generated-C runtime on the full suite, and no handler compiles to more instructions than before.
    - `s0/inline.nupp` is deleted.
  - [ ] `graph-function-compile` Compile a guest function from its bytecode
    - A function's handler graphs are specialized on its instructions and composed into one native graph with a safepoint wherever the interpreter charges and the frame window written back at each exit.
    - The scalar corpus and generated programs agree with the interpreter, with an exit forced at every instruction boundary in turn.
    - On `bench/vm/workloads.bench.nupp` the compiled code is faster than the interpreter, by the paired `--against` protocol, and `bench/jit/results.md` records compile time per instruction by pass.
