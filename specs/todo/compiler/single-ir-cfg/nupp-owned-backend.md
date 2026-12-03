---
repo: nupp
category: Compiler
---

# Nupp-owned machine backend

## Design

The shipped core uses generated C. This design describes the owned
machine backend for direct emission and future native execution tiers.
The [native runtime validation](../../../done/runtime/native-core-landing.md#native-runtime-landing)
records the generated-C delivery.

Nupp owns machine IR, instruction selection, register allocation,
and encoding. Measure compiled tiers against the generated-C baseline
on the same workloads. The early ARM64 proof exercised bounded arenas,
C ABI preservation, normal and forced spilling, and floating-point
handlers. Its measurements cover those fixtures.

### Purpose

Own native code generation in Nupp, with one calling convention across the
interpreter and future compiled tiers. Correctness drives the current core
work. After the flip, measure whole-program performance and improve machine
code and compiler speed without reopening the backend decision.

What owning the backend buys, beyond removing the dependency:

- **Compile latency.** Direct machine IR avoids textual emission and parsing.
  Historical host timings are diagnostic; measure the self-hosted core after
  the flip before making compile-speed claims.
- **One calling convention for Nupp code.** Interpreter handlers, compiled
  functions and calls between them share pinned registers for the context,
  frame and dispatch table. Platform conventions apply only at C boundaries.
  Tier crossings stop spilling through the heap frame.
- **Exits into the interpreter.** A failed guard jumps to the handler for its
  instruction after a generic stub restores the slots its exit map names. No
  exit-word protocol.
- **Recovery from register locations,** instead of spilling every live value at
  every safepoint.
- **Patchable code** for inline caches and call targets.
- **No Rust in code generation,** which removes the Cranelift crates from the
  Decision 2 inventory and moves Nupp closer to self-hosting.

What Nupp's design already removes from the usual cost of a backend:

- **Unwind tables.** Raises never unwind native frames (contracts 6.4a) and the
  collector finds roots in logical arena frames. Unwind data matters only to debuggers and
  profilers, so it is optional and late.
- **Legalization.** The operation set is chosen to be legal on both
  architectures. Narrow integers exist only as load and store widths.
- **A native stack frame.** Frame stacks live in bump arenas over mapped pages
  (Nupp VM in Nupp Decision 4; that plan is removed, and [Nupp native runtime](../../runtime/nupp-native-runtime/nupp-native-runtime.md#design) restates the rule), so the
  active frame is contiguous, hot and outside the collected heap, and a spill
  there is a plain store with no barrier. The frame is every guest value's
  home, and by default the allocator adds spill slots for temporaries at the
  end of each compiled frame (see the call-cost risk below). Compiled Nupp code then needs no native stack frame except at
  C calls: no prologue beyond the frame protocol, nothing to save at
  suspension, and no stack probes.
- **A large operation set.** The frozen ABI28 runtime corpus has 438 functions
  using the spike's 54 canonical scalar machine operations, including memory,
  control flow, calls and tail calls. The historical 227-handler count is not
  the current coverage limit.
- **A separate correctness oracle.** Compiled code is derived from handlers that
  the interpreter also runs, so differential runs check the backend directly.

### Prior evidence

A September spike did most of E1 for SIMD kernels, in Rust:
the abandoned direct native backend plan (removed),
branch `spike-direct-backend` (head `f37f0a754`, `spike/README.md`). It lowered
Nupp's old AOT IR straight to ARM64 with `regalloc2`, a hand-written encoder
checked against the system assembler, and a 42-line loader. Results on five
`bench/simd11` kernels, bit-identical to clang's output:

- **Compile time** 0.1-0.3 ms per kernel, lowering through encoding. The
  kernels are 16 to 192 machine instructions, so this is about 1 to 6 us per
  instruction. It is not comparable with the 16 ms Cranelift figure, which was
  measured on guest functions emitting about 47 CLIF lines per guest op, with
  the same `regalloc2` allocator.
- **Explicit SIMD at parity with clang `-O3`.** Scalar `refine` was 1.15x;
  scalar `map` lost 2-3x to clang's auto-vectorization, by policy.
- **Size** 2,223 lines of Rust for about 35 operations on one target.
- **What parity took:** constants hoisted once, rotated loops, compare and
  conditional-compare fusion, pointer induction variables, and tail masks.
- **x86-64 AVX2** images ran bit-identical under Rosetta. AVX-512 does not run
  under Rosetta and was checked by decoding only.

The plan was abandoned on 2026-10-15 because the AOT tier it served was deleted
for the VM, not because the backend failed. Its encoder, selection patterns and
golden tests are the starting point for E1 and E4, ported to Nupp. Its
`regalloc2` use is replaced by Decision 3's linear scan.

### Decisions

1. **One machine IR, below the semantic graph.** The Nupp graph stays the only
   place for semantic optimization (native runtime Decision 5). The machine IR
   is what the graph lowers to: typed virtual registers, blocks with arguments,
   explicit memory widths, calls with a named convention, tail calls, exits with
   recovery maps, and patch sites. Only the machine-level work below is done
   on it.
2. **One machine IR boundary.** Both the core interpreter and the derived tiers (runtime W7) lower the
   shared semantic graph directly to machine IR. The owned backend is selected;
   there is no fallback backend or MIR-to-CLIF deliverable.
3. **One register allocator.** Linear scan over SSA, in block order, with
   intervals that have no holes at first and splitting at uses only when a
   measured function needs it. It serves the interpreter handlers, the baseline
   tier and the optimizing tier. A second allocator needs a measured reason.
   The trace-style backward allocator LuaJIT uses does not fit control flow
   graphs with merges, which every Nupp tier has.

   Register sets are bitmasks (2026-10-28), as in LuaJIT, Go's compiler and
   most production backends:
   - **One 64-bit mask per register class,** each bit a register's index in
     its class: ARM64 uses 31 bits for integers and 32 for vectors; x86-64
     fits its general, vector and mask classes the same way. No 128-bit type.
   - **Allocation is mask arithmetic.** Candidates are `free & allowed`, and
     `& calleeSaved` for a value live across a call; the hint is one bit test;
     the pick is count-trailing-zeros, which also keeps rebuilds byte-identical.
   - **Spill choice narrows by mask, then compares.** Evictable registers are
     masked by rebuildable values (constants, frame addresses: drop rather
     than store) and by values ending after the current one; only the one to
     three survivors compare end positions.
   - **The same masks serve the rest:** the selector's occupied and used sets,
     spill-slot first fit (a pair is `mask & (mask >> 1)`), and the exit state:
     which registers cache frame slots and which of those are dirty, indexed
     by register, not slot.
   - **Overlapping registers** (x86's partial registers, ARM's S/D/Q views of
     one vector register) get one bit per register unit, not per name.
   - **Liveness bitsets are measured, not assumed.** A block-by-value matrix
     ORs 64 values per instruction but grows large and sparse on the largest
     handlers. Use bitsets where they measure faster and keep sparse lists or
     single-pass loop-extended liveness elsewhere.
4. **Fixed pass order, no iteration.** Select forward, compute liveness in one
   backward pass with loop extension, allocate in one linear pass, emit forward
   and patch branch fixups. Block layout and pair formation happen inside these
   passes. No fixpoint dataflow, no general rewrite framework, no pattern
   language.
5. **Targets are data.** Each architecture provides a register file, its
   conventions (Nupp, SysV, AAPCS64 with Apple's variadic rule, Win64), its
   scratch registers, and one encoding function per instruction form named after
   its manual mnemonic. Selection is one hand-written switch over machine IR
   operations per architecture.
6. **Two backends.** ARM64 and x86-64. Linux, macOS and Windows share each one
   and differ only in conventions and object format. The browser
   target is Wasm and does not use this backend. RISC-V is out of scope until a
   target needs it.
7. **The bridge does not grow.** Executable memory, the macOS JIT write toggle
   and instruction cache flushes stay in the existing bridge. Encoding,
   relocation, patching policy and object layout are Nupp.

### Small

Each component has a line budget. Exceeding one triggers a design review before
more code lands, not an increase. Budgets count maintained Nupp lines,
excluding tests and golden data.

| Component | Budget |
| --- | --- |
| Machine IR, builder, printer and CLIF printer | 900 |
| Machine IR interpreter, the test oracle | 400 |
| Liveness, linear scan, edge moves | 1,200 |
| Allocation checker | 300 |
| ARM64 target, selection and encoding | 2,200 |
| x86-64 target, selection and encoding | 3,200 |
| Mach-O, ELF and COFF writers | 1,500 |
| SIMD selection for both architectures | 2,000 |
| Total, with the CLIF printer deleted at the end | about 11,000 |

Rules that keep it there:

- **No generality without a consumer.** An operation, addressing mode or
  instruction form exists because emitted code uses it. A coverage test lists
  forms nothing selects and fails on them.
- **Only machine-level optimization in the backend.** Anything the graph can
  express belongs to the graph: folding, redundancy removal, loop-invariant
  motion, dead code and strength reduction. The backend does the work that only
  exists once instructions and registers do, listed under "Machine-level
  work". Scheduling is excluded, because out-of-order cores leave it little to
  win.
- **No unwind, debug-info or profiler formats until a named need.** The first
  is a Linux perf map file, about 30 lines.

### Machine-level work

The following machine-code improvements belong to the performance phase after
correctness and the flip. Existing implemented patterns remain; no missing
pattern blocks a correctness rung.

- **Selection patterns over single-use values.** Addressing modes, immediate
  folding and compares fused into branches. On ARM64 also shifted operands,
  multiply-add and multiply-subtract, bit-field extracts and conditional
  select. On x86-64 also loads folded into arithmetic operands, `lea` for
  address arithmetic and conditional moves for selects.
- **Move avoidance in the allocator.** Hints place a value in the register of
  its source or its use, so copies and block arguments mostly cost nothing.
  Parallel edge moves are ordered to need at most one scratch register.
- **Rematerialization.** Constants and frame addresses are recomputed at a use
  instead of being spilled and reloaded.
- **Block layout and branch folding.** The likely successor falls through.
  Jumps to the next block are removed, empty blocks are bypassed, and
  conditions are inverted to keep the fall-through. Handler code is most
  sensitive to this.
- **ARM64 pairs.** `ldp` and `stp` for saving and restoring registers and for
  adjacent frame slot copies.
- **Short constant sequences.** The cheapest instruction sequence for each
  constant, including `movz` and `movk` choices on ARM64 and the shortest
  immediate forms on x86-64.

After the flip, profile gaps against this list. Additions need a measured
function that shows the win and belong in selection or allocation.

### Fast

Compile speed is performance-phase work. The interim host dominated historical
latency, so those measurements cannot predict native backend latency by simply
subtracting sampled overhead. Before the flip, run nongating smoke measurements
at milestones and protect the frozen-tool development loop.

- **Flat storage.** Keep numeric machine IR arrays and reuse opportunities
  without tuning them ahead of correctness.
- **Opcode dispatch.** Use switches for selection and emission; dense switches
  must reach table dispatch through the compiler.
- **Bounded passes.** Keep pass costs explicit; measure actual large functions
  after the backend runs as typed native-shape code.
- **Whole-process measurement after the flip.** Report emission, allocation,
  encoding, complete rebuild time, memory and generated runtime behavior
  separately. Compare product workloads with LuaJIT as the runtime plan requires.

### Maintainable

- **Every operation has checked semantics and target selections.** Semantics
  live in the machine IR interpreter, with selection on each architecture.
  A test enumerates the operation table and fails if any is missing.
- **Encoders are tested against the platform assembler, once.** A script
  assembles every instruction form, over chosen register and immediate edge
  cases, with Xcode's assembler for both `arm64` and `x86_64`, and commits the
  bytes as golden data. Tests compare against the data and need no toolchain.
- **Per-operation execution tests.** Each operation runs over edge-case operands
  such as zero, minus one, minimum and maximum integers, NaN, signed zero and
  shift counts past the width, compiled for each target and compared with the
  machine IR interpreter.
- **An allocation checker** replays each allocated function symbolically and
  proves that every use reads the value its virtual register named. It runs on
  every compilation in tests and on demand in the product, and catches allocator
  bugs at the function that has them rather than in a later miscompile.
- **Random program testing.** Generate valid machine IR functions, run them in
  the machine IR interpreter and through owned native code, and compare results. A failure
  shrinks to a minimal function and is committed as a regression case.
- **Whole-system correctness.** Run each standalone ladder rung on the core.
  Generated Lua-subset programs use reference Lua 5.5 as their oracle. Stress
  collection, scheduling and cancellation before claiming runtime acceptance.

### Stages

Each stage lands on the migration branch with its tests and a receipt under
`native/core/`. Earlier spike receipts remain at their historical paths.

The owned backend is selected by Direction 2. Build E0/E3-E6 for the
standalone core in correctness order; retain earlier spike results as history.
Cranelift comparisons stop. Tuning waits for the performance phase. E7's
deletion happens at the runtime plan's flip.

#### E0: Machine IR boundary for the standalone core

- [x] Define the scalar machine IR, builder/interpreter, owned allocator and
      ARM64 selector/encoder; retain their source and operation proofs.
- [x] Lower the bounded checked Nupp handler graph directly to machine IR.
      Integer arithmetic, comparisons and multiple blocks/edges now execute
      with arena spills on the standalone core.
- [x] Extend direct lowering to raw F64 slots, arithmetic, comparisons, bitcasts
      and conversions;44 cases /88 normal-spill native executions pass.
- [ ] Extend checked artifacts for float results/F32 and boxed values,
      constants, logical calls/results, closures, heap services and all required
      shared graph operations. Preserve the semantic graph as authority.
- [ ] Route every native emission path through machine IR and retire the old
      emitters at the flip. A MIR-to-CLIF printer is not a deliverable.
- [ ] Complete one Nupp frame/entry/recovery convention across interpreter,
      calls and later compiled tiers. Current entry installs context, frame,
      dispatch/import state and arena spill base in the reserved roles.

Exit: the standalone core executes all required language/runtime capabilities
through graph→MIR→owned code. No CLIF identity or Cranelift comparison gate.

#### E1: ARM64 encoding and execution

- [x] Write the ARM64 target description and encoders, with golden data.
      Isolated S0: 748 assembler cases and 62 invalid operands pass.
- [x] Write linear scan, edge moves and the allocation checker. Spill slots are
      frame slots in the arena-backed frame, sized per compiled frame. All eight
      frozen corpora pass, including irreducible allocation and paired results.
- [x] Write ARM64 selection for the54 scalar machine IR operations, including
      direct/closed-target indirect calls and tail calls, with arena spill-base
      transport. All54 have explicit native fixtures;42 numeric operations have
      three-way coverage. General unknown indirect extents still refuse.
- [x] Do the ARM64 machine-level work: immediate/producer selection,
      rematerialization, RPO layout, compare/branch fusion, empty-target bypass,
      paired copies and constant sequences. Composed proof passes16,036 native
      and552 Cranelift executions; retained ARM64 code reaches
      2,200/2,200 after parallel-call transport.
- [x] Load results into executable memory through the bridge. Scalar/control
      tests and the full 105-export runtime provider execute on owned ARM64.

Exit: per-operation tests and random program tests pass against the
interpreter. Record per-instruction work/projection inputs and host diagnostics;
the final compile-speed verdict waits for typed native-shape execution.

#### E2: Standalone interpreter correctness

- [x] Execute first checked integer programs and bounded control flow with
      normal/forced spills, work/cancellation failures, C ABI and arena guards.
- [ ] Carry every required handler and Nupp service into the standalone core;
      execute the six workloads, generated reference subset comparisons, full
      suite/stress, platforms and compiler in the runtime plan's ladder order.

The backend is selected. Historical comparison receipts remain archived;
there is no decision gate or linked-Rust-runtime acceptance to complete.

#### Deferred compiler performance work

- [ ] Lower remaining64-bit multiply, shifts, division/remainder, negation and
      bitwise not directly through shared Nupp semantics and existing machine
      operations. Preserve exact numeric/error/evaluation and cold-bootstrap
      contracts; avoid another interpreter implementation.
- [ ] Remove per-function hot closures and reuse per-function arrays with explicit
      ownership/reset rules. Replace the comparator sort with stable bounded
      ordering, and remove repeated per-use assertions where construction proves
      their contracts. Keep invariant checks at the verified boundary.
- [ ] Make shifts, count-trailing-zeros and population count directly selectable
      on the target, with target-feature/expansion facts recorded. Only then start
      allocator/liveness bitsets. No bitset work while these still call wide helpers.
- [ ] Replace the allocator's per-value register scan and the selector's
      96-entry occupied/used arrays with per-class 64-bit masks (Decision 3):
      candidates, hints, call constraints, victim narrowing and spill-slot
      first fit. Verify with the allocation checker and byte-identical output
      across rebuilds; measure compile time against the scan.
- [ ] Try block liveness as bitsets on the corpus, including the two largest
      handlers. Adopt them only where they measure faster than the current
      single-pass liveness.

SIMD performance work belongs to runtime string handling, the lexer and the
collector, separately from this scalar backend work. Existing promised SIMD
opcode/backend coverage remains its own later matrix, not an S0 prerequisite.

#### E3: AOT runtime object on macOS ARM64

- [ ] Write the Mach-O writer: sections, symbols, and relocations for helper
      calls and data.
- [ ] Build `runtime.o` with the owned backend and link the installed compiler
      with it.

Exit: cold bootstrap and the three-stage fixpoint pass on a compiler whose
runtime was built without Cranelift.

#### E4: x86-64

- [ ] Write the x86-64 target, encoders with golden data, and selection,
      including its machine-level work.
- [ ] Add SysV and Win64 boundaries, including Win64 shadow space and its saved
      vector registers. Native stack frames exist only at these boundaries.
- [ ] Write the ELF and COFF writers.

Exit: E1 to E3's tests pass under Rosetta and on the Linux and Windows CI legs.

#### E5: Compiled tiers on the owned backend

- [ ] Point the runtime plan's derived baseline and optimizing tiers at machine IR directly.
- [ ] Add exits with recovery maps in register locations and a generic exit stub
      that resumes in the instruction's handler.
- [ ] Add patch sites of fixed length, with alignment and cache flushing, for
      inline caches and call targets.

Exit: the derived tiers' differential and recovery tests pass. After the flip, measure
compile latency and runtime behavior against the product goals and LuaJIT
comparison in the runtime plan; these do not block pre-flip correctness.

#### E6: SIMD

- [ ] Select and test NEON and SSE/AVX for the vector family in the machine backend.

Exit: the SIMD correctness matrix passes on both target architectures. Paired
kernel timings belong to the performance phase.

### Measurement

Before the flip, record a few nongating smoke timings at each runnable core
milestone. After the flip, use paired interleaved product runs with serialized
builds/timing and the runtime plan's practical margins. Report compile time,
emission time, memory and runtime separately. Cranelift comparisons are stopped.

### Risks

- **Missing machine patterns can add instructions.** After the flip, profile
  hot handlers and inspect owned output before choosing a tuning change.
- **Linear scan without splitting may spill too much in large handlers.** The
  performance phase measures it. The possible remedy is splitting at uses
  within the allocator's budget.
- **x86-64 encoding is where the size goes.** Variable-length forms, REX and VEX
  prefixes. Keep the form list driven by selection's needs, and add AVX only in
  E6.
- **Apple's ARM64 convention differs from AAPCS64** for variadic calls and small
  stack arguments. Only C boundaries see it, and golden tests should cover a
  variadic helper call.
- **Frames off the native stack cost memory traffic at calls and can cost
  return prediction.** LuaJIT shows the remedy: its Lua stack is heap memory,
  but traces inline calls and write slots back only at exits, and its spills go
  to the native stack. Nupp's equivalent, settled in E5 with the runtime plan's frame
  promotion: the arena frame is the logical frame, and compiled code
  materializes it only at exits, observable safepoints and suspension. Calls
  between compiled functions use native call and return so returns stay
  predicted, pass arguments in registers, and only bump the frame pointer.
  Spills use the Nupp arena frame; guest frames stay off the native stack.
  The native stack is reserved for platform boundaries.
- **Patching races with threads running the code.** Patch sites are single
  aligned instructions or a branch to a stub, written with the code
  non-executable for that thread and flushed. Workers that share code need an
  explicit ordering rule, decided in E5.

## Implementation

This spec provides design or historical context. Its implementation work is tracked in the owning spec.

## Prior task records


- `plan-23b2be9d8cb42cb5e6` Define the scalar machine IR, builder/interpreter, owned allocator and ARM64 selector/encoder; retain their source and operation proofs. (recorded complete)
- `plan-c37113d06ab45c903b` Lower the bounded checked Nupp handler graph directly to machine IR. Integer arithmetic, comparisons and multiple blocks/edges now execute with arena spills on the standalone core. (recorded complete)
- `plan-2d33fe59304a8700cf` Extend direct lowering to raw F64 slots, arithmetic, comparisons, bitcasts and conversions;44 cases /88 normal-spill native executions pass. (recorded complete)
- `plan-cdfe62d1da0bc3fcaf` Extend checked artifacts for float results/F32 and boxed values, constants, logical calls/results, closures, heap services and all required shared graph operations. Preserve the semantic graph as authority.
- `plan-1ca19e83916b1f927e` Route every native emission path through machine IR and retire the old emitters at the flip. A MIR-to-CLIF printer is not a deliverable.
- `plan-31a7985b0147f22d34` Complete one Nupp frame/entry/recovery convention across interpreter, calls and later compiled tiers. Current entry installs context, frame, dispatch/import state and arena spill base in the reserved roles.
- `plan-cbb318abc5c33d5780` Write the ARM64 target description and encoders, with golden data. Isolated S0: 748 assembler cases and 62 invalid operands pass. (recorded complete)
- `plan-7e8d88f3619220b8cb` Write linear scan, edge moves and the allocation checker. Spill slots are frame slots in the arena-backed frame, sized per compiled frame. All eight frozen corpora pass, including irreducible allocation and paired results. (recorded complete)
- `plan-f075ef0d1596815569` Write ARM64 selection for the54 scalar machine IR operations, including direct/closed-target indirect calls and tail calls, with arena spill-base transport. All54 have explicit native fixtures;42 numeric operations have three-way coverage. General unknown indirect extents still refuse. (recorded complete)
- `plan-9e57a04b58f48da2f9` Do the ARM64 machine-level work: immediate/producer selection, rematerialization, RPO layout, compare/branch fusion, empty-target bypass, paired copies and constant sequences. Composed proof passes16,036 native and552 Cranelift executions; retained ARM64 code reaches 2,200/2,200 after parallel-call transport. (recorded complete)
- `plan-06752b8a6515e7f99a` Load results into executable memory through the bridge. Scalar/control tests and the full 105-export runtime provider execute on owned ARM64. (recorded complete)
- `plan-fbd151a96b32c5a9d7` Execute first checked integer programs and bounded control flow with normal/forced spills, work/cancellation failures, C ABI and arena guards. (recorded complete)
- `plan-c789c64ae5fafcc734` Carry every required handler and Nupp service into the standalone core; execute the six workloads, generated reference subset comparisons, full suite/stress, platforms and compiler in the runtime plan's ladder order.
- `plan-3336b6291d0d1104b0` Lower remaining64-bit multiply, shifts, division/remainder, negation and bitwise not directly through shared Nupp semantics and existing machine operations. Preserve exact numeric/error/evaluation and cold-bootstrap contracts; avoid another interpreter implementation.
- `plan-5cb9f7151993679386` Remove per-function hot closures and reuse per-function arrays with explicit ownership/reset rules. Replace the comparator sort with stable bounded ordering, and remove repeated per-use assertions where construction proves their contracts. Keep invariant checks at the verified boundary.
- `plan-8ef3479d912584debb` Make shifts, count-trailing-zeros and population count directly selectable on the target, with target-feature/expansion facts recorded. Only then start allocator/liveness bitsets. No bitset work while these still call wide helpers.
- `plan-8a99dff2e848a450c7` Replace the allocator's per-value register scan and the selector's 96-entry occupied/used arrays with per-class 64-bit masks (Decision 3): candidates, hints, call constraints, victim narrowing and spill-slot first fit. Verify with the allocation checker and byte-identical output across rebuilds; measure compile time against the scan.
- `plan-d07d6778c9a2da9c3c` Try block liveness as bitsets on the corpus, including the two largest handlers. Adopt them only where they measure faster than the current single-pass liveness.
- `plan-92d77a7addab87ca93` Write the Mach-O writer: sections, symbols, and relocations for helper calls and data.
- `plan-5773ec0046d52078fb` Build runtime.o with the owned backend and link the installed compiler
- `plan-bf9c57b76b14608839` Write the x86-64 target, encoders with golden data, and selection, including its machine-level work.
- `plan-d7cb329ef91875b82b` Add SysV and Win64 boundaries, including Win64 shadow space and its saved vector registers. Native stack frames exist only at these boundaries.
- `plan-2451a54861f853130a` Write the ELF and COFF writers.
- `plan-c62dfeb32cc44f1bf8` Point the runtime plan's derived baseline and optimizing tiers at machine IR directly.
- `plan-db57e0a9d60d21e2a8` Add exits with recovery maps in register locations and a generic exit stub that resumes in the instruction's handler.
- `plan-47bd4510eed9ebaa59` Add patch sites of fixed length, with alignment and cache flushing, for inline caches and call targets.
- `plan-ad45c2cc5f4e236171` Select NEON and SSE/AVX for the vector family, and move `simd_jit.rs`'s remaining work onto machine IR.
- `plan-59ed2f9d02c39fd481` Delete the CLIF printer, the Cranelift crates and `cranelift-reader`, and the Cranelift portions of `native_glue.rs`, `native_jit.rs`, `jit_glue.rs`, `jit.rs`, `simd_jit.rs` and `main.rs`.
- `plan-aa4694103ff6fbbff7` Recount Decision 2's Rust lines and crates.
