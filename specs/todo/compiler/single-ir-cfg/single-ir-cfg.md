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
the common owner of effects, lifetimes, source identity and recovery.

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
  - [ ] `plan-dd4d3e402bf40b2a6c` Retire the remaining legacy lowering callers
    - Account for each lower.emit caller. Migrate or retire it with CLI, chunk and benchmark coverage. Preserve compatibility for the pinned input image until a valid seed transition.
  - [ ] `cfg-regions-and-consumers` Reconcile structured regions and consumers
    - [ ] `plan-e3b186e28c096bebdd` Finish structured regions shared by graph consumers
      - Verify short-circuit joins, terminal arms and loop entry, test and continue identities for graph image and GPU consumers.
    - [ ] `plan-74da3d2f7ec7e56969` Reconcile remaining graph consumer contracts
      - Identify differences in GPU, resume/recovery, hot reload and retained cache consumers. Preserve logical identities, roots and versioned image constraints.
  - [ ] `cfg-retained-admission` Extend retained graph contracts and raw admission
    - [ ] `plan-1a6a16d19601611b5a` Extend closure transport coverage under collection
      - Exercise captures, ownership moves and roots across collection, failure and suspension using executable guests.
    - [ ] `plan-17c63eba186cdf318c` Validate retained call, type and effect contracts
      - Revalidate references and contracts on load for captures, refined types, checked effects and physical ownership. Encode additions in a versioned schema.
    - [ ] `plan-caa0f870cbb7ff3da6` Verify raw admission and actual guest execution
      - Exercise malformed register windows, invalid function and signature references, and failure before publication under both normal and spill modes.

## Completed work

<details>
<summary>Earlier completion records</summary>

These tasks were marked complete before the toolkit migration. Their IDs
and acceptance criteria are kept with the spec.

- [x] `plan-df31fb41509b404a88` Restore the pre-deletion whole-language emitter and private frozen codec;
  - Restore the pre-deletion whole-language emitter and private frozen codec; preserve mapper, graph observer, listing, coverage and reuse behavior.

- [x] `plan-2cb21d4ecb379c0c22` Verify the actual branch launcher at 5b3bee777 from the pinned seed with
- [x] `plan-bf62b6a51d208ab3dc` Make the frozen/core boundary permanent at cb1609c05 in the shared lane.
  - Make the frozen/core boundary permanent at `cb1609c05` in the shared lane. Reject frozen imports (including computed/protected imports), removed conversion imports and core access to `lower.emit`. Verify the checker rejects planted violations.

- [x] `plan-09adfd7eba0563185e` Hold live graph/kernel changes to shared-lane and fixpoint coverage, both
  - Hold live graph/kernel changes to shared-lane and fixpoint coverage, both in CI selection and before private migration integration. Frozen emission and image writing still consume those live non-native interfaces. The boundary/CI selection suites pass all 26 tests. Receipt `native/core/receipts/frozen-boundary-2026-10-28.json` binds the checks and local tool repair; no compiler/runtime implementation or core capability changed.

- [x] `plan-d46df793700384df56` Repair local sccache startup without disabling caching
  - Repair local sccache startup without disabling caching. A user-local wrapper gives sccache a short temporary path; the previously absent `.zprofile` selects it only when `RUSTC_WRAPPER` is unset. A fresh server under a deliberately long task TMPDIR passes, with one Rust miss, one hit and identical outputs. Proof is under durable root `build/core-boundary-sccache-check1/`. At `8ec6a6a33`, unset, explicitly empty and custom wrapper selection cases all pass.

- [x] `plan-cb133cc307899ac9cd` Make the startup repair portable in repository launcher selection at
  - Make the startup repair portable in repository launcher selection at `b97918b18`: Darwin selects `scripts/sccache-wrapper`, with no Homebrew path; explicit empty/custom overrides and other platform defaults are preserved. Twelve launcher tests and a fresh long-TMPDIR miss/hit proof pass. Receipt `native/core/receipts/portable-sccache-2026-10-28.json`.

- [x] `plan-3eef706d499691e4b1` Refuse unsupported variadic signatures cleanly during catalog construction
  - Refuse unsupported variadic signatures cleanly during catalog construction at `31758fe51`, before reading an absent parameter name. The real parsed/checked fixed-plus-variadic fixture and all 36 programgraph cases pass on the composed root. Composed acceptance at `ae8dfe569` passes 2,207 shared tests and pinned byte-identical fixpoint. Frozen whole-language tools stay unchanged. Receipt `native/core/variadic-catalog-validation.json` retains source/formatting; `native/core/receipts/lexical-invoke-integration-2026-10-28.json` records execution.

- [x] `plan-a681e79981354da338` Identify the two lowering paths and their reconstruction boundary
  - Identify the two lowering paths and their reconstruction boundary. Existing guest execution receipts establish behavior on the old path, not this correction.

- [x] `plan-7a0fdb499a7f7e2b78` Move CST evaluation, declaration bindings, assignments and structured control
  - Move CST evaluation, declaration bindings, assignments and structured control into one builder behind `lower.functionGraph`; make `nativegraph` a native profile with checked ABI/intrinsic contracts and no independent syntax walker.

- [x] `plan-48574caf201713562a` Route checked guest functions through the same builder into ordinary graph operations
  - Route checked guest functions through the same builder into ordinary graph operations. First scope: signed integer/boolean locals, arithmetic/comparisons, assignments, joins, loops and returns. Refuse unimplemented forms explicitly.

- [x] `plan-52fe6f6bc4245e1746` Derive the 21-opcode core transport from those graphs through graph.lower;
  - Derive the 21-opcode core transport from those graphs through `graph.lower`; remove core extraction's `graphSink`, `lower.emit`, register conversion and listing round trip. Reproduce results, not obsolete byte layouts.

- [x] `plan-b381dc8a4ce9de96bc` Remove convert's register-block path, the old bytecode emission in
- [x] `plan-dde4e60a7dc0f44b35` Validate shared guest/native structured cases, simultaneous assignments,
  - Validate shared guest/native structured cases, simultaneous assignments, joins, zero-trip/back-edge loops, source positions, signed endpoints, exact native kinds, forged contracts and parallel-copy cycles. Run actual native guest programs and runtime-service probes, normal and forced spills.

- [x] `plan-be592fb0182b100c59` Native-validate bounded logical-frame services at 0ef60f02d. NativeSelect
  - Native-validate bounded logical-frame services at `0ef60f02d`. NativeSelect argument ordering and large-offset arena spill addressing are fixed. Normal and zero-register forced spills, guarded ABI/high-water, mapping/capacity refusals and exact 21-handler production identity pass. Explicit 128 KiB fixture capacity leaves the 64 KiB production default unchanged. Root entry and guest Call/Ret remain separate pending work.

- [x] `plan-a54d1a903965e692c1` Add the checked shared-graph catalog foundation at d1d53a88c, retaining
  - Add the checked shared-graph catalog foundation at `d1d53a88c`, retaining real module roots, declaration/capture/constant identities and complete-or-refuse graph plumbing. All 15 catalog tests, 2,152 shared tests, 30 native runs and source-cold three-stage fixpoint pass. Receipt `native/core/receipts/graph-catalog-2026-10-28.json`.

- [x] `plan-4a558b99f1c70660a4` Reserve real module initializer and function identities before body lowering;
  - Reserve real module initializer and function identities before body lowering; preserve lexical parents, checker declaration identities and entry selection.

- [x] `plan-5108210ea639d9a160` Discover ordinary checked captures with shadowing, recursive self-capture,
  - Discover ordinary checked captures with shadowing, recursive self-capture, grandparent forwarding, mutable cells and const/take/borrow metadata. Exclude type-only dependencies from runtime captures. Methods and constructors retain their actual checked owners but execution remains explicitly refused.

- [x] `plan-b91cff8ba5322c00c9` Verify catalog references and reverse identity maps: entry, module/function
  - Verify catalog references and reverse identity maps: entry, module/function owners, captures/sources, constants, ambient declarations and checker-owned intrinsic sites. Reassigned or qualified direct composition lacks a stable target proof and refuses. External/intrinsic execution remains unsupported.

- [x] `plan-96c2fc7082966a2ce5` Verify deterministic independently checked catalogs, exact wide integer,
  - Verify deterministic independently checked catalogs, exact wide integer, signed-zero and binary-string payloads, invalid references, complete-or-refuse image plumbing and unchanged bounded artifacts. Fifteen catalog cases and all shared tests pass. Thirteen prior program streams are exact;14 total artifacts execute30 normal/spill cases including dispatch reuse. No Call/Ret claim.

- [x] `plan-5ba60c6b51d4015307` Extend the one CST walker with graph declaration/cell reads/writes,
  - Extend the one CST walker with graph declaration/cell reads/writes, closure construction and zero/one-result module completion hooks. Preserve parallel RHS evaluation, recursive cell initialization, shadowing and shared parent forwarding. Focused/native identity proof is committed at `aac8e507c`; composed shared/fixpoint acceptance passes at `ae8dfe569`.

- [x] `plan-d55cfa625ce96f95d7` Record actual checked require call sites, including type-only imports, and emit runtime requires in graph source order
  - Record actual checked require call sites, including type-only imports, and emit runtime requires in graph source order. Focused proof is committed at `aac8e507c`; this does not establish runtime module initialization.

- [x] `plan-8450d674a39f1080f0` Accept explicit closure capture SSA, generic use walking, derived disjoint
  - Accept explicit closure capture SSA, generic use walking, derived disjoint staging and frozen-v5 refusal after composed shared/fixpoint checks at `d2ebf5fd0`; receipts `capture-ssa-2026-10-28.json` and `entry-capture-integration-2026-10-28.json`.

- [x] `plan-6d4b484069ce827092` Represent the actual callee and every evaluated call argument as SSA uses,
  - Represent the actual callee and every evaluated call argument as SSA uses, with scalar/discard continuations at `4de069428` and `72d66358d`. A known-function hint never replaces the callee value.

- [x] `plan-01eadcc001f4255458` Add a bounded guest invocation terminator with an explicit actual callee,
  - Add a bounded guest invocation terminator with an explicit actual callee, all evaluated arguments and a dedicated normal continuation. A scalar result is defined by that continuation edge, never by the predecessor. Verify the checked source/signature identity, unique continuation entry, exact classes, pruning/remapping and structured-region traversal. Keep frontend/runtime admission and frozen encoders refused until their respective contracts exist. Focused acceptance at `4de069428` passes 117 cases, fresh extraction and native identity proofs. Receipt `native/core/receipts/invoke-ssa-2026-10-28.json`. Composed shared/fixpoint acceptance passes at `ae8dfe569`; this is not guest-call execution acceptance.

- [x] `plan-7aa2248c147ce435cb` Transport live expression temporaries across guest invocations at
  - Transport live expression temporaries across guest invocations at `72d66358d`, including nested callees/arguments, unpublished local/parallel RHS values and binary operands. Preserve actual callee SSA, checked catalog membership and conservative call effects. All 162 focused cases pass; 16 verifier cases, 14 exact streams and both exact 21-handler native selections pass. The branching-expression fixture returns 42 with ABI guards in normal and forced-spill modes. Receipt `native/core/receipts/call-front-2026-10-28.json`. This is graph/frontend acceptance, not guest invoke execution.

- [x] `plan-35053f5869c977155a` Preserve checked physical signature/pointee metadata and lower plain raw-local
  - Preserve checked physical signature/pointee metadata and lower plain raw-local pointer casts/uint64 fields through the shared walker at `c9ca7fa7b`. Native leaf-only proof passes; typed sidecars survive held-value/block transport and pruning. Borrowed/managed field authority and pointer-result calls remain open.

- [x] `plan-ad15bc5bb7e259b915` Refuse raw window-based and frame-wide implicit-read forms in complete
  - Refuse raw window-based and frame-wide implicit-read forms in complete core-program admission using canonical opcode contracts. Composed acceptance at `d2ebf5fd0` passes focused and shared refusal tests; frozen toolchain forms and the v5 wire format remain unchanged.

- [x] `plan-fc9e32eed2eca8050c` Native-prove canonical physical graph rows at bb69b2512: 45 focused
  - Native-prove canonical physical graph rows at `bb69b2512`: 45 focused tests, 101 host fixtures and 200 native cases pass with ABI/canary and short-region checks. All 2,899 bound files and selected bundle words were independently verified. Phase 2 validates ownership/reference/string shape only; raw catalog, SSA/provenance and bytecode derivation remain pending. Receipt `native/core/receipts/raw-shape-2026-10-29.json`.

- [x] `plan-c1add9aea1887175b4` Keep final-frame provenance through graph→MIR→selection→linking in the
  - Keep final-frame provenance through graph→MIR→selection→linking in the closed diagnostic at `fa6b8675a`: real publish/reload/dispatch passes normal/spill, with 17 dataflow and 18 provenance refusals per mode. Exact context and canonical register modes are enforced; residual/CLIF copies and legacy issued-Code linking refuse. Receipt `native/core/receipts/final-frame-contract-2026-10-29.json`. General entry/call/return State authority and catalog binding remain pending.

- [x] `plan-509a1d80f1bdd80904` Implement the bounded complete-graph wire codec at 96ec261f1: 102 focused
  - Implement the bounded complete-graph wire codec at `96ec261f1`: 102 focused cases pass, covering exact semantic round trips, section/record ownership, limits and malformed-data refusals. Existing source graph verification remains checked-source authentication; numeric structural verification is explicit. Receipt `native/core/receipts/graph-codec-2026-10-29.json`.

</details>
