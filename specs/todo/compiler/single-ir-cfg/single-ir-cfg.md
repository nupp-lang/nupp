---
repo: nupp
category: Compiler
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
the emitter. Keep release-pinned input formats readable until the pin no
longer needs them.

Preserve the validation boundary for untrusted images and loaded programs.
Validate graph references, version and bounds before publication. Use
behavioral coverage for new trusted graph operations. Preserve the pinned
image decoder and its recorded format guarantees.

## Tasks

- [ ] `cfg-independent-work` Advance independent CFG work (**PARALLEL**)
  - [ ] `cfg-retire-legacy-lowering` Retire the remaining legacy lowering callers
    - Account for each lower.emit caller. Migrate or retire it with CLI, chunk and benchmark coverage. Preserve compatibility for the pinned input image until a valid seed transition.
  - [ ] `cfg-regions-and-consumers` Reconcile structured regions and consumers
    - [ ] `cfg-structured-regions` Finish structured regions shared by graph consumers
      - Verify short-circuit joins, terminal arms and loop entry, test and continue identities for graph image and GPU consumers.
    - [ ] `cfg-consumer-contracts` Reconcile remaining graph consumer contracts
      - Identify differences in GPU, resume/recovery, hot reload and retained cache consumers. Preserve logical identities, roots and versioned image constraints.
  - [ ] `cfg-retained-admission` Extend retained graph contracts and raw admission
    - [ ] `cfg-closure-transport` Extend closure transport coverage under collection
      - Exercise captures, ownership moves and roots across collection, failure and suspension using executable guests.
    - [ ] `cfg-retained-contracts` Validate retained call, type and effect contracts
      - Revalidate references and contracts on load for captures, refined types, checked effects and physical ownership. Encode additions in a versioned schema.
    - [ ] `cfg-raw-admission` Verify raw admission and actual guest execution
      - Exercise malformed register windows, invalid function and signature references, and failure before publication under both normal and spill modes.
