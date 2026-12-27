---
category: Compiler
projected: true
---

# Release register allocation

## Design

Release builds compile with tier 2 and the owned backends on x86-64 and ARM64,
so this is the allocator both use there. It takes more time than code compiled
at run time can, which keeps the
[linear scan](optimizing-tier.md#register-allocation) tier 2 has. Its eventual
target is `clang -O2` on the same graph on both architectures, as the
[owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design)
says. A comparison is recorded and stops nothing: a phase lands when its code is
right and its counts are no worse.

### What there is

| Part | Where |
| --- | --- |
| Input | Tier 2's graph (`src/nupp/compiler/vm/graphflat.nupp`), lowered by `backend/nativegraph.nupp` to the machine IR of `backend/ir.nupp` |
| Allocator | `backend/allocate.nupp`: linear scan over SSA intervals, with edge moves |
| Checker | `backend/allocationcheck.nupp`: replays an allocation and proves what each use reads |
| Registers and conventions | The `allocate` field of each `Backend` record, from `backend/arm64/target.nupp` and `backend/x64/target.nupp` |
| Calls | `backend/arm64/calls.nupp`, `backend/x64/calls.nupp` |
| Fixed registers | `backend/x64/integer.nupp` for shifts and divisions, `backend/x64/convert.nupp`, `backend/x64/memory.nupp` |

The two targets differ today. ARM64 sets `saveAcrossCalls`: a value live across
a call that clobbers its register keeps the register, with a save slot written
once and read after the call. x86-64 spills such a value for its whole life.
The [native x86-64 runtime report](https://github.com/nupp-lang/nupp/pull/938)
found that this is most of the arena traffic of handlers with many calls. The
[Rattle quick backend](https://github.com/anthropics/rattle/blob/3237c1496/rattle/compiler/backend/codegen/quick/README.md)
is a model for keeping values in registers across calls and reusing slots.

Every phase works in the shared allocator and gives both targets what it adds,
unless the target has no use for it: ARM64 has no fixed registers outside calls.
The `Backend` record's `allocate` field chooses the release allocator or the
linear scan, so neither changes the other's code.

### Measuring

Measure each change alone, on the same graph. The graphs are those of the
conformance functions the `tiers` check compiles
(`tests/compiler/checks/tiercodes.nupp`), one function with many calls, one
summing loop, and one compiler function. For both architectures, report the
bytes of code, the arena loads and stores, the bytes of frame and the refusals,
beside the same counts from `clang -O2` on the graph's C rendering
(`src/nupp/core/stencils/render.nupp`), under
[`docs/evidence/backend-quality/`](../../../docs/evidence/backend-quality/README.md).
A small paired run confirms that better counts improve the workload.

Every phase keeps the random check (`tests/compiler/checks/passes.nupp`) and the
`tiers` check passing on both architectures, with every register and with few,
and the allocation checker accepts each allocation.

These phases wait on the [optimizing tier](optimizing-tier.md#design).

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_x64_call_preservation["x64-call-preservation Keep frequently used values in registers across calls"]
    x64_call_preservation["x64-call-preservation Keep frequently used values in registers across calls"]
  end
  subgraph phase_x64_spill_slots["x64-spill-slots Reuse slots whose live ranges are disjoint"]
    x64_spill_slots["x64-spill-slots Reuse slots whose live ranges are disjoint"]
  end
  subgraph phase_x64_fixed_register_uses["x64-fixed-register-uses Allocate registers around their fixed uses"]
    x64_fixed_register_uses["x64-fixed-register-uses Allocate registers around their fixed uses"]
  end
  subgraph phase_x64_remnant_pressure["x64-remnant-pressure Address measured register pressure on hot paths"]
    x64_remnant_pressure["x64-remnant-pressure Address measured register pressure on hot paths"]
  end
  spec_optimizing_tier[["spec optimizing-tier"]]
  x64_call_preservation --> x64_spill_slots
  x64_spill_slots --> x64_fixed_register_uses
  x64_fixed_register_uses --> x64_remnant_pressure
  spec_optimizing_tier --> x64_call_preservation
```
<!-- /task-graph -->

## Tasks

- [ ] `x64-call-preservation` Keep frequently used values in registers across calls (**PHASE**)
  - Depends on spec: `optimizing-tier`
  - x86-64 keeps a value live across a call in its register, saved once and reloaded after a call that clobbers it, as ARM64 does. A value live across a call in a loop gets a register the callee preserves where one is free.
  - `backend/allocationcheck.nupp` proves each save and reload against the live values, the argument moves and the result moves, for the System V, Win64 and ARM64 conventions, and refuses an allocation with a reload left out.
  - The counts are recorded for both architectures. A graph with no call, a vector loop included, compiles to the same bytes as before on both.
- [ ] `x64-spill-slots` Reuse slots whose live ranges are disjoint (**PHASE**)
  - On both architectures, spill and save slots are shared by values whose live ranges do not meet, holes included. The checker rejects overlapping values in one slot, for integer and float slots, loops, and saves at calls.
  - A `V128` value of the machine IR has a spill slot of 16 bytes, so a vector can be live across a call and under pressure, and the random check runs its vector graphs with few float registers.
  - Frame bytes and refusals before and after are recorded for both architectures.
- [ ] `x64-fixed-register-uses` Allocate registers around their fixed uses (**PHASE**)
  - The allocator knows the exact positions that need one hardware register: on x86-64 the shifts and divisions of `backend/x64/integer.nupp`, conversions and addressing, and on both the operands of calls and returns. No register is kept aside for the whole function for one of them. A value whose range meets such a position has another register or a slot there, and the checker proves it.
  - The backend suites and the random check pass on Linux x64, Windows x64 and macOS arm64. Instruction, spill and frame counts are recorded apart from slot reuse.
- [ ] `x64-remnant-pressure` Address measured register pressure on hot paths (**PHASE**)
  - The first three phases' counts choose the workload furthest from `clang -O2` on the same graph on each architecture. Weighted spill choice, or splitting an interval across a cold region, is kept only where it improves that workload, and the time release allocation takes is recorded before and after.
  - The record says whether pressure still comes from calls on hot paths. Inlining at a call site is tried on a named case only when the calls left are most of its measured cost, with the code size and frame it costs.
