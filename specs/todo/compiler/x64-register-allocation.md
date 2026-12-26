---
category: Compiler
projected: true
---

# x86-64 register allocation quality

## Design

Use the existing [owned allocator](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design)
for x86-64 and ARM64. The [native x86-64 runtime report](https://github.com/nupp-lang/nupp/pull/938)
identifies excessive arena traffic in call-heavy handlers. The
[Rattle quick backend](https://github.com/anthropics/rattle/blob/3237c1496/rattle/compiler/backend/codegen/quick/README.md)
provides a model for keeping values in registers across calls and reusing slots.

Measure changes separately on the same input graph. Start with `CallK`, the
`closures` VM workload, and one compiler workload. Report generated code bytes,
arena loads and stores, frame bytes, and named refusals. Use a small paired
native run to confirm that better static counts improve the affected workload.
Keep the full release acceptance of the owned runtime in its current spec.

These phases wait on the [optimizing tier](optimizing-tier.md#design).
Before they start, its `opt-retarget-specs` task rewrites this spec as the
allocator release builds use on both x86-64 and ARM64. Its eventual target is
`clang -O2` on the same graph, as the
[owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design)
says.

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
  - Separate call preservation from machine IR optimization. Verify the save and reload sequence against live values, argument moves, result moves, and both host conventions.
  - Record deterministic code and frame counts and the scoped workload comparison. Preserve the call-free vector path and ARM64 output.
- [ ] `x64-spill-slots` Reuse slots whose live ranges are disjoint (**PHASE**)
  - The allocation checker rejects overlapping values in a reused slot. Check scalar and floating slots, loops, and saves at calls.
  - Report frame bytes and refuses before and after for `CallK`, records, and the selected compiler case.
- [ ] `x64-fixed-register-uses` Allocate registers around their fixed uses (**PHASE**)
  - Track and check the exact positions that need hardware registers, including shift and division, conversion, addressing, and call or return operands. Values with overlapping live ranges retain a safe home.
  - The focused ABI and differential tests pass on Linux and Windows. Record instruction, spill, and frame counts independently of slot reuse.
- [ ] `x64-remnant-pressure` Address measured register pressure on hot paths (**PHASE**)
  - Use the first three phases' results to choose a hot workload where weighted spill choice or splitting across a cold region would reduce measured traffic. Keep only changes that improve the chosen workload without increasing allocator compile time materially.
  - Record whether pressure still depends on hot helper calls. Try call-site inlining on a named case only when the remaining calls dominate its measured cost, and measure the resulting code size and frame.
