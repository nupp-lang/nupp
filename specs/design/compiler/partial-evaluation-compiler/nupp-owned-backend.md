---
repo: nupp
category: Compiler
---

# Nupp-owned machine backend

## Design

The owned backend is the one route from a native graph to machine code.
It serves code generated while a program runs: the
[compiled tier](../../../done/compiler/partial-evaluation-compiler.md#graph-stage), its exits
into the interpreter and the patchable code its inline caches need. It also
serves code built ahead of time: guest functions compiled into their bundle,
and then the runtime itself. Generated C, which the
[native runtime validation](../../../done/runtime/native-core-landing.md#native-runtime-landing)
delivered, stays the runtime's build and this backend's comparison until
`owned-runtime` passes its gate, and is then deleted.

Nupp owns the machine IR, instruction selection, register allocation and
encoding, and writes the encoded bytes straight into executable memory. It
does not write object files.

### Purpose

Generate native code ahead of time and at run time from the same graph,
fast enough to compile a function the moment it gets hot and good enough
that nothing needs a C compiler behind it. Use one calling convention for
interpreter handlers and compiled code.

The eventual target is `clang -O2` on the same graph, and no work waits on it: generated C is to be retired, so
no other path is left to match an optimizing C compiler. The backend aims for it without becoming an
optimizing compiler: what a C compiler found by analysis is done once, in
the graph stage's passes, and the backend adds only the machine-level work
below. Whole-program work beyond `-O2` on one graph stays out of scope.

What owning the backend buys:

- **Compile latency.** Direct machine IR, with no textual emission and no
  external process, at a few microseconds per instruction. The September
  spike measured 1 to 6 us.
- **One calling convention for Nupp code.** Interpreter handlers, compiled
  functions and calls between them share pinned registers for the context,
  frame and dispatch table. Platform conventions apply only at C boundaries.
  Tier crossings stop spilling through the heap frame.
- **Exits into the interpreter.** A failed guard jumps to the handler for its
  instruction after a generic stub restores the slots its exit map names, with
  no exit-word protocol.
- **Recovery from register locations,** instead of spilling every live value at
  every safepoint.
- **Patchable code** for inline caches and call targets.
- **Parity with clang.** On the same graph the owned backend's code is no
  slower than `clang -O2`'s: the graph stage's measurement holds each
  workload to that, and a workload that falls behind is a defect to fix,
  in the graph where the difference is one the graph can see. Clang
  compiles a C rendering of the graph that `clang-comparison` in
  [owned-backend-x86-64](../../../done/compiler/owned-backend-x86-64.md#tasks) keeps as a test tool outside
  `compiler/cemit/`, with the clang version pinned, so the comparison does
  not depend on generated C.

### Non-goals

- **Object writers.** No Mach-O, ELF or COFF writers. Ahead-of-time runtime
  code is emitted as assembler data (bytes, symbols and relocations) for the
  platform assembler and linker, which the bridge and the bundled C
  libraries need anyway. Guest code lives in its bundle and the loader maps
  it.
- **Semantic optimization in the backend.** That belongs to the graph (see
  "Small" below).

What Nupp's design already removes from the usual cost of a backend:

- **Unwind tables.** Raises never unwind native frames (contracts 6.4a), and
  the collector finds roots in logical arena frames. Unwind data matters only
  to debuggers and profilers, so it is optional and comes late.
- **Legalization.** The operation set is chosen to be legal on both
  architectures. Narrow integers exist only as load and store widths.
- **A native stack frame.** Frame stacks live in bump arenas over mapped pages,
  so the active frame is contiguous, hot and outside the collected heap, and a
  spill there is a plain store with no barrier. The frame is every guest
  value's home, and by default the allocator adds spill slots for temporaries
  at the end of each compiled frame (see the call-cost risk below). Compiled
  Nupp code needs no native stack frame except at C calls: no prologue beyond
  the frame protocol, nothing to save at suspension, and no stack probes.
- **A large operation set.** The frozen ABI28 runtime corpus has 438 functions
  using 54 canonical scalar machine operations, including memory, control
  flow, calls and tail calls.
- **A separate correctness oracle.** Compiled code is derived from handlers
  that the interpreter also runs, so differential runs check the backend
  directly.

### Prior evidence

A September spike lowered Nupp's old AOT IR straight to ARM64 in Rust
(branch `spike-direct-backend`, head `f37f0a754`, `spike/README.md`), using
`regalloc2`, a hand-written encoder checked against the system assembler, and
a 42-line loader. On five `bench/simd11` kernels it compiled in 0.1-0.3 ms per
kernel (1 to 6 us per machine instruction) and matched clang `-O3` on explicit
SIMD. Getting to parity took hoisted constants, rotated loops, fused compares,
pointer induction variables and tail masks. The plan was dropped on 2026-10-15
when its AOT tier was deleted. Its encoder and selection patterns were ported
to Nupp as E0 and E1 below.

The Nupp port lives in `src/nupp/compiler/backend/`: machine IR, its interpreter
oracle, linear scan with an allocation checker, and ARM64 and Win64 x86-64
selection. The core's guest artifacts use it today. Later iteration on it was
slow mostly because every edit paid for a long build and compile cycle. The
build baseline work has since shortened that cycle.

### Decisions

1. **One machine IR, below the semantic graph.** The Nupp graph stays the only
   place for semantic optimization. The machine IR is what the graph lowers
   to: typed virtual registers, blocks with arguments, explicit memory widths,
   calls with a named convention, tail calls, exits with recovery maps, and
   patch sites. Only the machine-level work below is done on it.
2. **One machine IR boundary.** The derived interpreter handlers and the
   graph stage's compiled functions lower the shared semantic graph directly
   to machine IR, at run time and ahead of time. There is no fallback
   backend.
3. **One register allocator.** Linear scan over SSA, in block order, with
   intervals that have no holes at first and splitting at uses only when a
   measured function needs it. It serves the handlers, the compiled tier and
   ahead-of-time code. A second allocator needs a measured reason. The
   trace-style backward allocator LuaJIT uses does not fit control flow graphs
   with merges, which every Nupp tier has.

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
   language. This is what keeps compile latency in microseconds.
5. **Targets are data.** Each architecture provides a register file, its
   conventions (Nupp, SysV, AAPCS64 with Apple's variadic rule, Win64), its
   scratch registers, and one encoding function per instruction form named
   after its manual mnemonic. Selection is one hand-written switch over machine
   IR operations per architecture.
6. **Two backends.** ARM64 and x86-64. Linux, macOS and Windows share each one
   and differ only in their C-boundary conventions. The browser target is Wasm
   and does not use this backend. RISC-V is out of scope until a target needs
   it.
7. **The bridge grows by one export.** Executable memory, the macOS JIT write
   toggle and instruction cache flushes stay in the bridge, behind a single
   code-publication export (map, write-protect, flush, free) that the
   [partial-evaluation compiler](../../../done/compiler/partial-evaluation-compiler.md#design)'s
   Decision 12 adds. Encoding, relocation and patching policy are Nupp.
8. **Pulled by the partial-evaluation compiler's tasks.** Backend work beyond what exists lands when a
   task of the
   [partial-evaluation compiler or the specs split from it](../../../done/compiler/partial-evaluation-compiler.md#tasks)
   needs it: the graph stage's compiled functions, `guest-aot`,
   `owned-x86-64`, `graph-vectorize` and `owned-runtime`. The baseline
   prototype answered the earlier question: stitched templates ran no
   faster than the interpreter, so the compiled tier is the graph stage's.
   `graph-function-compile` is the gate now: E4, the owned runtime, the
   vector work and the tiers that run its code wait until that code beats
   the interpreter.

### Small

Each component has a line budget. Exceeding one triggers a design review before
more code lands, not an increase. Budgets count maintained Nupp lines,
excluding tests and golden data.

| Component | Budget |
| --- | --- |
| Machine IR, builder and printer | 800 |
| Machine IR interpreter, the test oracle | 400 |
| Liveness, linear scan, edge moves | 1,200 |
| Allocation checker | 300 |
| ARM64 target, selection and encoding | 2,200 |
| x86-64 target, selection and encoding | 3,200 |
| Exits, recovery maps and patch sites | 800 |
| SIMD selection for both architectures | 2,000 |
| Total | about 10,900 |

The allocator (`allocate.nupp`, about 2,000 lines) and ARM64 selection
(`select.nupp` and `arm64.nupp`, about 2,900) are already past their budgets.
Review them before either grows: the mask work under "Deferred compiler
performance work" is expected to shrink the allocator.

Rules that keep it there:

- **No generality without a consumer.** An operation, addressing mode or
  instruction form exists because emitted code uses it. A coverage test lists
  forms nothing selects and fails on them.
- **Only machine-level optimization in the backend.** Anything the graph can
  express belongs to the graph: folding, redundancy removal, loop-invariant
  motion, dead code and strength reduction. The backend does the work that
  only exists once instructions and registers do, listed under "Machine-level
  work". Scheduling is excluded, because out-of-order cores leave it little to
  win.
- **No unwind, debug-info or profiler formats until a named need.** The first
  is a Linux perf map file, about 30 lines, so profilers can name JIT code.

### Machine-level work

Existing patterns stay. Additions need a measurement that shows the win: a
hot function in compiled code, or a workload where the owned backend's code
is slower than `clang -O2`'s on the same graph. They belong in selection or
allocation.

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

### Fast

Compile speed is a primary goal, because a JIT pays it on every hot function
while the program waits, and an ahead-of-time build pays it on every
function of the compiler and the runtime.

- **Flat storage.** Keep machine IR in numeric arrays and reuse them between
  functions with explicit reset rules.
- **Opcode dispatch.** Use switches for selection and emission; dense switches
  must reach table dispatch through the compiler.
- **Bounded passes.** Every pass is linear in the function's instructions, or
  states its bound. Measure the largest handlers.
- **Report the parts separately:** selection, liveness, allocation, encoding,
  installation, memory, and per-instruction cost.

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
  every compilation in tests and on demand in the product, and catches
  allocator bugs at the function that has them rather than in a later
  miscompile.
- **Random program testing.** Generate valid machine IR functions, run them in
  the machine IR interpreter and through owned native code, and compare
  results. A failure shrinks to a minimal function and is committed as a
  regression case.
- **Differential tier testing.** Every compiled tier runs against the
  interpreter on the same programs, including forced exits at every guard.

### Stages

E0 to E2 built the backend on the standalone core and are kept as history and
as the starting point. E3 (an owned AOT `runtime.o` and object writers) was
dropped while generated C built all ahead-of-time code.
Ahead-of-time code has since come back to this backend without object
writers: guest code in its bundle (`guest-aot`) and
the runtime as assembler data (`owned-runtime`), now planned by the
[core rewrite](../../../todo/planning/rewrite-core.md#phases). The live
work is E5, pulled by the [graph stage](../../../done/compiler/graph-stage.md#tasks).
E4 is `owned-x86-64` in
[owned-backend-x86-64](../../../done/compiler/owned-backend-x86-64.md#tasks),
and E6 is `graph-vectorize`, `vector-x86-64`, `vector-loop-shapes` and
`simd-native-route` in
[vectorization](../../../todo/compiler/vectorization.md#tasks).

#### E0: Machine IR boundary for the standalone core

- [x] Define the scalar machine IR, builder/interpreter, owned allocator and
      ARM64 selector/encoder; retain their source and operation proofs.
- [x] Lower the bounded checked Nupp handler graph directly to machine IR.
      Integer arithmetic, comparisons and multiple blocks/edges now execute
      with arena spills on the standalone core.
- [x] Extend direct lowering to raw F64 slots, arithmetic, comparisons, bitcasts
      and conversions; 44 cases / 88 normal-spill native executions pass.
- [ ] Extend checked artifacts for float results/F32 and boxed values,
      constants, logical calls/results, closures, heap services and the shared
      graph operations the graph stage's handler graphs use. Preserve the
      semantic graph as authority.
- [ ] Complete one Nupp frame/entry/recovery convention across interpreter,
      calls and compiled tiers. Current entry installs context, frame,
      dispatch/import state and arena spill base in the reserved roles.

Exit: the handler graphs that `graph-function-compile`'s corpus composes
execute through graph→MIR→owned code.

#### E1: ARM64 encoding and execution

- [x] Write the ARM64 target description and encoders, with golden data.
      Isolated S0: 748 assembler cases and 62 invalid operands pass.
- [x] Write linear scan, edge moves and the allocation checker. Spill slots are
      frame slots in the arena-backed frame, sized per compiled frame. All eight
      frozen corpora pass, including irreducible allocation and paired results.
- [x] Write ARM64 selection for the 54 scalar machine IR operations, including
      direct/closed-target indirect calls and tail calls, with arena spill-base
      transport. All 54 have explicit native fixtures; 42 numeric operations
      have three-way coverage. General unknown indirect extents still refuse.
- [x] Do the ARM64 machine-level work: immediate/producer selection,
      rematerialization, RPO layout, compare/branch fusion, empty-target bypass,
      paired copies and constant sequences. The composed proof passes 16,036
      native executions.
- [x] Load results into executable memory through the bridge. Scalar/control
      tests and the full 105-export runtime provider execute on owned ARM64.

Exit: per-operation tests and random program tests pass against the
interpreter.

#### E2: Standalone interpreter correctness

- [x] Execute first checked integer programs and bounded control flow with
      normal/forced spills, work/cancellation failures, C ABI and arena guards.

The rest of the standalone-core ladder is carried by generated C until
`owned-runtime` builds the runtime here. Owned-code execution of further
handlers is pulled in by E0 and E5 as the graph stage needs them.

#### Deferred compiler performance work

These shorten compile latency and bring the allocator back toward its budget.

- [ ] Lower remaining 64-bit multiply, shifts, division/remainder, negation and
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

#### E5: Compiled tiers on the owned backend

- [x] Lower the per-opcode templates of the stitched baseline to machine IR
      (`baseline-stitch`). The tree no longer holds them.
- [ ] Lower the graph stage's composed function graphs to machine IR
      (`graph-function-compile`).
- [ ] Add exits with recovery maps in register locations and a generic exit stub
      that resumes in the instruction's handler.
- [ ] Add patch sites of fixed length, with alignment and cache flushing, for
      inline caches and call targets.
- [ ] Write a Linux perf map for compiled code.

Exit: the compiled tier's differential and recovery tests pass on ARM64, with
compile latency and run time reported against the interpreter and against
`clang -O2` on the same graph.

#### E4: x86-64

- [ ] Write the x86-64 target, encoders with golden data, and selection for
      the operations the compiled tiers use, including its machine-level work.
      The Win64 leaf and stack selection already in `backend/x64/` (`win64leaf.nupp`,
      `win64stack.nupp`) is the starting point.
- [ ] Add SysV and Win64 C boundaries, including Win64 shadow space and its
      saved vector registers. Native stack frames exist only at these
      boundaries.

Exit: E1 and E5's tests pass under Rosetta and on the Linux and Windows CI
legs.

#### E6: SIMD

- [ ] Select and test the graph stage's native-only vector operations:
      NEON on ARM64 (`graph-vectorize`) and SSE2 on x86-64
      (`vector-x86-64`) first, AVX when a measured workload needs it.
- [ ] Select float lanes and vector stores (`opt-slp`), narrower integer lanes
      (`vector-loop-shapes`), and the operations explicit `nupp.simd` values need (`simd-native-route`).

Exit: the SIMD correctness matrix passes on both target architectures.

### Measurement

Report, per workload:

- Compile latency per function and per machine instruction, split by pass.
- Run time on the interpreter, on the owned backend's code, and on the same
  graph through a pinned `clang -O2`. Clang compiles the C rendering of
  the graph that `clang-comparison` keeps as a test tool, and
  `cemit.handlergraph` until that task lands. Owned code should sit well
  clear of the interpreter and be no slower than clang's.
- Total time including compilation, which decides whether a tier pays.
- Comparison with the JIT's [performance goals](../../../done/compiler/partial-evaluation-compiler.md#performance-goals)
  where the runtime plan names a workload.

Use paired, interleaved runs with serialized builds and the runtime plan's
practical margins.

### Risks

- **The compiled tier may not pay.** The stitched baseline did not. If
  graph-stage code does not beat the interpreter on product workloads once
  its compile cost is counted, `graph-function-compile` does not pass and
  the work after it does not start. Decision 8 is there so this is learned
  before E4 and the owned runtime are built.
- **Parity can pull optimization into the backend.** A workload behind clang
  is fixed in the graph wherever the graph can see the difference, and in
  selection or allocation only when it cannot. The line budgets hold.
- **The parity measurement must not depend on generated C.**
  `cemit.handlergraph` is how the same graph reaches clang, and
  `delete-cemit` removes it. `clang-comparison` lands in an earlier spec than
  `delete-cemit` and keeps the C rendering as a test tool with a pinned
  clang, and `delete-cemit` is accepted only with the clang column still
  reported.
- **Missing machine patterns can add instructions.** Profile hot compiled code
  and inspect owned output before choosing a tuning change.
- **Linear scan without splitting may spill too much in large handlers.**
  Measure it. The possible remedy is splitting at uses within the allocator's
  budget.
- **x86-64 encoding is where the size goes.** Variable-length forms, REX and VEX
  prefixes. Keep the form list driven by selection's needs, and add vector
  forms only in E6.
- **Apple's ARM64 convention differs from AAPCS64** for variadic calls and small
  stack arguments. Only C boundaries see it, and golden tests should cover a
  variadic helper call.
- **Frames off the native stack cost memory traffic at calls and can cost
  return prediction.** LuaJIT shows the remedy: its Lua stack is heap memory,
  but traces inline calls and write slots back only at exits, and its spills go
  to the native stack. Nupp's equivalent, settled in E5 with the runtime plan's
  frame promotion: the arena frame is the logical frame, and compiled code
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

This spec provides design context. Its implementation work is tracked in the
[partial-evaluation compiler](../../../done/compiler/partial-evaluation-compiler.md#tasks)
and the five specs its Tasks section names.
