---
repo: nupp
category: Compiler
---

# Handlers and staging

Each opcode of the [typed bytecode](typed-bytecode.md) has one handler,
written once in Nupp, and that handler is the definition of the operation.
The interpreter, specialized opcodes, stencils, tier 2, ahead-of-time code
and comptime are all derived from the handlers by staging, so no second
implementation of the language exists.

## Design

This contract supersedes the design in the
[partial-evaluation compiler](../../../done/compiler/partial-evaluation-compiler.md#design)
and absorbs the recovery and partial escape contracts of allocation
elimination. The [rewrite plan](../../../todo/planning/rewrite-core.md#phases)
builds it across `core-interpreter`, `stencil-tier` and `optimizing-tier`.

### Decisions kept and changed

From the partial-evaluation compiler:

| Decision | Status |
| --- | --- |
| D1, the definitional interpreter is canonical | Kept. The handlers are that interpreter |
| D2, the core form is input to an evaluator | Changed. No core-form evaluator exists. The checker lowers to typed bytecode, and every later stage reads bytecode |
| D3, the evaluator does not optimize | Kept for builder functions. Optimization stays in graph passes |
| D5, profiles never become verifier facts | Kept |
| D6 and D7, inlined calls stay observable and failed guards exit to a lower tier | Kept, as [Deopt and recovery](#deopt-and-recovery) |
| D8, comptime keeps the all-known evaluator | Changed. Comptime runs on the interpreter, as [Comptime](#comptime) |
| D10 and D11, one compiled tier with no copy-and-patch | Changed. Stencils return as tier 1, as [Stencils](#stencils) says |
| D12 and D13, the bridge publishes code and tier-up follows contracts 5.3 | Kept |
| D15, speculate on code, not on value types | Kept. Types make value speculation unnecessary |

### Handlers define the language

A handler is a Nupp function in the runtime that executes one opcode on a
frame: it reads its operands, computes, writes its results and names its
successor. It replaces today's step function
(`src/nupp/runtime/core/gueststep.nupp`, 2913 lines) and the tag-dispatching
guest operations it calls, such as `guestmeta`. Today's
`src/nupp/compiler/pe/handlers.nupp` already derives a handler by
evaluating the step function with its opcode known and its operands unknown.
This design keeps that idea and gives it typed opcodes and declared
binding times.

The same handlers serve every output:

```nupp
handler ADD.I64(pc: static Pc, frame: Frame)
    const a = frame.raw(pc.b)
    const b = frame.raw(pc.c)
    const sum, overflow = i64.addChecked(a, b)
    if overflow then
        runtime.panicOverflow(pc)
    end
    frame.setRaw(pc.a, sum)
    return next(pc)
end

handler CALLI(pc: static Pc, frame: Frame)
    const receiver = frame.ref(pc.b)
    const ty = assume(receiver.typeId, pc.profile.receiver)
    const target = ty.method(pc.methodSlot)
    frame.setWindow(pc.a, call(target, frame.window(pc.a, pc.argc)))
    return next(pc)
end
```

This sketch shows the shape. Handler syntax is settled with
`core-interpreter`.

### Static and dynamic values

A handler's values are either static, known when compiling, or dynamic,
known only when running. The type `static T` marks a static value. The
checker refuses a dynamic value flowing into a static position, so a
handler that would specialize forever or not at all fails to compile.
Language-level `comptime` and static parameters use the same mechanism, as
[language core](language-core.md) says.

Static values come from three places only:

- **The bytecode:** the opcode, its operands, its successor positions and
  its constant pool entries.
- **Static types:** a nominal record's layout, type id and method table, and
  a struct's field offsets.
- **`assume`:** a guarded assumption on a runtime value.

`assume(value, profile)` is the only way a runtime value becomes static.
In the interpreter and in stencils it returns `value` unchanged, and the
interpreter records what it observed in the site's profile. In tier 2 it
emits a guard against the profile's answer, and the continuation treats
the value as static. A failed guard exits with the frame state at that
bytecode position.

### Specialization keys and termination

Tier 2 specializes a function by walking its bytecode. Each point is keyed
by the bytecode position and the set of facts assumed on the way there. A
position takes at most a fixed number of fact sets, four by default. Past
that cap it generalizes: it drops the assumed facts and takes the generic
path. A loop over dynamic data is never unrolled, and a loop over static
data must range over a finite static set, which the handler lint checks.
These rules make termination structural and bound code size by function
size times handler size. No unroll or inline budget decides them.

### Frames virtualize by construction

Handlers index slots only by static operands, and the bytecode has no
operand stack. While specializing, `frame.raw(static i)` is an SSA variable.
The frame is written back only at a safepoint, an exit, or a call that reads
the frame, so the optimizer never sees the interpreter's frame as memory to
clean up.

### Builder functions

The build compiles each handler a second time into a builder function. Its
static parts run immediately, and each dynamic operation appends a node to
the graph under construction. Building a tier 2 graph is one linear walk
over a function's bytecode, calling the builder of each instruction in
native code. It is never an interpretation of the interpreter, so it costs
what a hand-written lowering pass costs. The graph builder keeps its
on-demand SSA construction ([Braun et al.](#sources)). Staged interpreters built this way
are the practical form of the second Futamura projection
([Amin and Rompf](#sources), [Rompf and Odersky](#sources)).

### Slow paths

A call into the runtime module is opaque to builders. It is called, never
inlined. Growing storage, collection, raising a panic and generic `any`
fallbacks live there. That structural rule replaces Truffle's
`@TruffleBoundary` annotations.

### Handler rules

A lint enforced in the runtime holds handler code to the form the stages
need:

- slot operands are static;
- the fast path is straight-line code with bounded branches;
- allocation on the fast path is only the opcode's own allocation;
- slow paths are runtime calls;
- no handler calls the evaluator or another handler recursively;
- a static loop ranges over a finite static set;
- `assume` applies only to an operand with a profile site.

### Source layout and extension

The core grows by adding files, not by editing shared ones, and the
structure that makes that possible costs nothing at run time.

- **One declaration per instruction.** An instruction is declared once,
  beside its handler: its name, operand formats and kinds, result kinds,
  whether it may suspend or allocate, and its verifier rule. A family that
  varies only by type, such as `ADD` over every integer and float width,
  is one declaration over a static set of types.
- **One file per family.** Declarations live in
  `src/nupp/core/handlers/<family>.nupp`, one file for each family in
  [Typed opcodes](typed-bytecode.md#typed-opcodes). A family that grows past
  the repository's thousand-line limit splits into files along its
  sub-families.
- **Generated, never written by hand.** A generator in `src/` collects the
  declarations at build time and writes the opcode numbering, decoder,
  verifier table, `nupp bc` names, interpreter dispatch, specialized-opcode
  table, stencil list and builder registry. Its output is closed: a dense
  `switch` and constant tables, the code someone would write by hand, with
  no registration or lookup by name at run time. The generator follows the
  stage-zero rules like the rest of `src/`, and its output is not checked
  in.
- **Stable numbering.** A checked-in list fixes each opcode's number. A new
  instruction appends to it, and the generator refuses to renumber an
  existing one within an image format version, so adding an instruction
  never invalidates images by accident.
- **Every backend works on day one.** A backend that has no selection of
  its own for an instruction lowers it as a call to the instruction's
  handler, so a new instruction is correct everywhere as soon as it lands
  and a backend selects it inline when a measurement asks for that.
- **Backends are closed records.** A backend is one directory implementing
  the `Backend` record: target description, registers and calling
  conventions, selection rules per graph operation family, register
  allocator, encoder and object writer. The build picks backends at build
  time, so no call goes through a backend table per instruction. Adding a
  target adds its directory and one entry in the backend list.
- **Completeness is a test.** A test enumerates the declarations and fails
  when an instruction lacks a verifier rule, a disassembly name or a
  conformance case, or when a backend leaves a graph operation without a
  selection or a handler call.

Adding an instruction therefore changes its family file, the numbering
list and its tests. Adding a handler variant changes its family file.
Adding a backend adds a directory.

### Outputs

| Output | Built from the handlers by | Runs |
| --- | --- | --- |
| Interpreter | Treating every value as dynamic, with operands decoded at run time | Comptime, debugging, code loaded at run time where no JIT is allowed |
| Specialized opcodes | Specializing a handler on facts a site observed, ahead of time | The interpreter rewriting sites in place on platforms without a JIT |
| Stencils | Specializing each handler on its opcode, operand locations and types, with holes for values | Cold code on JIT platforms and dev builds |
| Tier 2 | Running builder functions over a function's bytecode | Hot JIT code |
| Release AOT | Tier 2 with facts from types alone | Release binaries and consoles |
| Profile-guided AOT | Tier 2 with facts from recorded profiles | Release binaries with no warm-up |
| Comptime | The interpreter, or stencils on the build host | Compile-time evaluation |

#### Specialized opcodes

A JIT-free platform still specializes. When a site such as `CALLI` or
`ANYCAST` keeps observing the same receiver type, the interpreter runs a
specialized handler there: the generic handler specialized on the observed
fact, generated ahead of time with its guard inside. A miss goes back to the
generic one. The choice lives in the site's profile record, beside the
bytecode, because the runtime and stitched code both read the instruction a
frame waits at. Records are data, so consoles and iOS allow it. This is
quickening ([Brunthaler](#sources)), as
Dalvik's quickened field and virtual-call instructions did for statically
typed bytecode. Typed bytecode leaves few such sites: only calls
through an interface the lowering could not resolve, and casts from `any`.

The interpreter runs the bytecode in place, with no translation to an
internal form first. [Titzer](#sources) shows an in-place interpreter over
typed WebAssembly bytecode, guided by side tables the validator computes,
competitive with interpreters that translate first and without their
translation cost at start-up.

#### Stencils

A stencil is a handler specialized on its opcode and operand locations,
compiled once to machine code with relocations left where operands,
constants and jump targets go. Compiling a function is copying its
instructions' stencils and patching their holes, as copy-and-patch does
([Xu and Kjolstad](#sources)):

- **Values stay in registers between stencils.** A fixed register
  convention passes recently defined slots in registers, and variants exist
  for operands in a register, a slot or a constant.
- **Variants are capped.** A set of variants per opcode is generated, and
  operand combinations outside it use a generic stencil that reads the
  frame.
- **No stencil is written by hand.** A slow stencil is fixed by changing
  its handler or the generator.
- **Stencils are rebuilt from the handlers on every build.** Where they
  are cached, CI regenerates them and compares the bytes.
- **Clang builds the first stencils** from a C rendering of each handler's
  graph, the same rendering `clang-comparison` keeps outside generated C.
  The owned backend replaces it once it emits relocatable stencils.

Stencil boundaries are bytecode boundaries, and tiers 0 and 1 share the
canonical frame layout. Moving between them at a deopt or an on-stack
replacement is a jump.

**Prior evidence.** Baseline compilers for statically typed bytecode, such
as V8's Liftoff and Wasmtime's Winch for WebAssembly and HotSpot's C1 for
Java, show what one fast pass over typed code reaches, and
[Xu and Kjolstad](#sources) measured copy-and-patch on WebAssembly against
Liftoff. The partial-evaluation compiler built a stitched
baseline (`baseline-stitch`) and measured it no faster than the interpreter
(`baseline-measure`, Decision 11). Its templates read and wrote every operand
through the frame windows, on untyped opcodes whose handlers dispatch on
tags, so stitching removed only dispatch. This tier differs in what that
measurement lacked: typed opcodes with no tag checks, operand-location
variants, and values kept in registers across stencils.

**Target.** Stencil code runs at least twice as fast as the interpreter by
geometric mean on the workload suite, and stitching a dev build meets the
[rebuild gate](../../../todo/planning/rewrite-core.md#gates). Both are eventual
targets. The tier lands once it is correct, and is then
[tuned](../../../todo/performance/performance-tuning.md#design).

#### Tier 2

Tier 2 runs the builder functions over a function's bytecode, with facts
from types and from the profiles tiers 0 and 1 recorded. It produces a graph
for the graph stage, which the owned backend lowers. The graph stage keeps
its design: a typed closed-block control-flow graph whose blocks take
parameters (`src/nupp/compiler/vm/graph.nupp`). Its storage moves from
tables to flat arrays, as
[incremental compiler](incremental-compiler.md) requires, and parameters
default to typed classes instead of the boxed `v` class.

To reach the [throughput targets](../../../todo/planning/rewrite-core.md#gates), tier
2 carries:

- devirtualization from the function a call names first and from profiles
  second, as [Devirtualization](#devirtualization) says, with inlining through
  every resolved call;
- global value numbering and code motion ([Click](#sources));
- hoisting of loop-invariant code;
- range-check elimination where refinements leave a check
  ([Bodík et al.](#sources));
- partial escape analysis and scalar replacement ([Stadler et al.](#sources)),
  placing more objects than the bytecode's static placement does;
- superword-level vectorization ([Larsen and Amarasinghe](#sources)) beside
  the explicit SIMD the source writes;
- linear scan register allocation on SSA form ([Wimmer and Franz](#sources))
  for code compiled at run time, and a stronger allocator for release AOT,
  whose eventual target is the owned backend's,
  [`clang -O2` on the same graph](../../compiler/partial-evaluation-compiler/nupp-owned-backend.md#purpose).

Speculation follows Graal's model of guards with frame states
([Duboscq et al.](#sources)).

#### Devirtualization

Most calls in a typed program have one target the compiler can prove. A
generic function is compiled per instantiation, so a call on a type
parameter's method is direct. A typed call names its function. Every other call
takes one from a value or a method table.

The types a program constructs don't settle those calls. A cast through `any`, a
replaced method and code loaded at run time can each bring a receiver that no
analysis of the program's types saw. So neither rapid type analysis
([Bacon and Sweeney](#sources)) nor class hierarchy analysis
([Dean et al.](#sources)) resolves a call without a test.

A profile covers them instead. Tier 2 builds in the few functions a call usually
runs. Ahead of each copy, one test holds which closure the call has and which
body that function has now, so hot reload and plugins need no invalidation.
Where every test fails, the ordinary call is made.

#### Ahead-of-time code

Release AOT is tier 2 with types as the only facts, so it contains no
guards. Profile-guided AOT feeds tier 2 profiles recorded from earlier tier 1
and tier 2 runs, so a release binary speculates without warming up. Android's
ART compiles statically typed bytecode the same way, ahead of time from
profiles recorded on earlier runs, on devices where code generated at run
time is restricted. Its
guards exit to the interpreter or to stencils. Exits run existing code and
generate none, so profile-guided AOT works on consoles. AOT code is stored
in the image's native code section, by function id and for one runtime and
backend version, and entered like code compiled at run time.

#### Comptime

A `comptime` block, an `@comptime` function and a static parameter's
specialization run on the interpreter, or on stencils on the build host.
Budgets count calls and back edges, never time, so results are
deterministic. A result enters the program through the image's frozen region
in the snapshot's typed encoding. That replaces quoting through source
literals and lifts its refusals of sharing, cycles and NaN. A runtime
function with a static parameter is specialized by its builders, with
results cached by the hash of the static argument values and a fuel limit
reported as a diagnostic. Comptime then shares the one implementation, and
the evaluator of calls with all their arguments known is gone.

### Tiers by platform

| Platform | Code built ahead of time | Code loaded at run time | Deopt target |
| --- | --- | --- | --- |
| Desktop with JIT | Release or profile-guided AOT. Dev builds stitch stencils at build time | Stitched on first call, compiled by tier 2 when hot | A tier 1 frame |
| Consoles and iOS | Release or profile-guided AOT | Interpreter with specialized opcodes | The interpreter |
| Wasm | AOT to Wasm | Interpreter with specialized opcodes | The interpreter |

On Wasm only functions flagged as suspending compile as resumable state
machines. Browsers can compile and instantiate Wasm modules at run time,
so a run-time tier there is a later option and is not part of this plan.

### Tier-up

Counters on function entry and loop headers in tiers 0 and 1 request
compilation. A background worker compiles each request
(built in `optimizing-tier`), and the bridge publishes the code
(Decision 12). A long-running loop moves into tier 2 at its header by
on-stack replacement ([Fink and Qian](#sources)).

### Deopt and recovery

The JIT remains optional. Every handler implements the verified
[storage plan](placement-and-collector.md#placement-in-bytecode), including
the interpreter on hosts that forbid executable mappings. Specialization
can remove operations only with a proof that preserves ownership on every
exit. The profiler never decides how long a reference is valid.

A failed guard writes the canonical frame and resumes at its bytecode
position in tier 1, or in the interpreter where no tier 1 exists. After a
fixed number of failures at one guard, tier 2 recompiles the function
without that assumption and marks the site so it is not assumed again. It
never recompiles in a loop.

The recovery contracts carry over from allocation elimination:

- **Exit placement.** An exit sits only at a guarded operation, which
  decides before any store, barrier, call or allocation, so resuming repeats
  nothing.
- **Recipes by slot kind.** Each live value is written to its canonical
  slot by kind.
- **Transfer ownership once.** Recovery keeps each backing owner live
  through materialization. Record completed moves, releases and drops
  before changing tiers. A retry cannot repeat a cleanup or a history mark.
- **Materialization keeps identity.** A virtual object is allocated once and
  every alias refers to it.
- **Inlined bodies recover every logical frame,** innermost to outermost.
- **Conditional escape allocates only where it escapes.**

Deoptimization rebuilds frames as in [Hölzle et al.](#sources), and escape
analysis rematerializes objects at exits as in
[Kotzmann and Mössenböck](#sources).

### Debugging and profiling

Stencil boundaries are bytecode boundaries, so breakpoints and stepping
map one to one in tier 1. A tier 2 frame being debugged deoptimizes to tier 1
first. A sampling profiler walks canonical frames through the frame layout
tables. On Linux compiled code is published to `perf` through its map and
jitdump interfaces, and on other platforms through their JIT symbol
interfaces.

### Deleted

The rewrite deletes, as `core-interpreter`, `stencil-tier` and
`optimizing-tier` land:

- `pe/interpret.nupp`, the all-known evaluator;
- the per-construct rules of `pe/evaluate.nupp` and the core form
  (`pe/coreform.nupp`, `pe/coreformtypes.nupp`);
- the unroll and inline heuristics of `pe/policy.nupp`;
- the route from core form to graph;
- generated C (`compiler/cemit/`) and `__core-c`;
- the step function and tag-dispatching guest operations it calls.

### Rejected alternatives

- **Whole-program PE with inferred binding times,** as `pe/evaluate.nupp`
  and `pe/policy.nupp` do today. Termination and code size depend on
  budgets rather than structure, and the policy's own record says a
  default was wrong twice. It unrolls the interpreter over the program, so
  compile time grows with it, and it rediscovers what the type checker
  knew. Truffle reaches peak performance this way
  ([Würthinger et al.](#sources)) at the cost of annotations throughout its
  interpreters.
- **A tracing JIT.** Traces multiply on branchy code, and performance falls
  off cliffs that are hard to explain.
- **A hand-written template JIT or a single-pass baseline compiler.** Each
  is a second implementation of every opcode.
- **One handler file or a hand-written opcode table.** Every new
  instruction would edit the same files, and the dispatch, verifier and
  disassembler would drift from the handlers.
- **Registering handlers or backends at run time.** It moves dispatch
  behind a dynamic lookup the compiler cannot see through.
- **One optimizing compiler with a fast mode.** It either caps the
  ceiling or slows rebuilds.
- **Sea of nodes.** The graph stage is already a control-flow graph in SSA
  form, and V8 is moving from sea of nodes to the same shape in
  Turboshaft.
- **Stitching a whole module at load.** Machine code for cold code costs
  memory and start-up time, which is why V8 added the Ignition interpreter.
  Stitching on first call avoids both.

### Sources

- Futamura, "Partial Evaluation of Computation Process: An Approach to a
  Compiler-Compiler", *Higher-Order and Symbolic Computation* 12(4), 1999.
- Taha and Sheard, "MetaML and Multi-Stage Programming with Explicit
  Annotations", *Theoretical Computer Science* 248, 2000.
- Rompf and Odersky, "Lightweight Modular Staging: A Pragmatic Approach to
  Runtime Code Generation and Compiled DSLs", GPCE 2010.
- Amin and Rompf, "Collapsing Towers of Interpreters", *PACMPL* 2 (POPL
  2018).
- Würthinger, Wimmer, Humer, Wöß et al., "Practical Partial Evaluation for
  High-Performance Dynamic Language Runtimes", PLDI 2017.
- Xu and Kjolstad, "Copy-and-Patch Compilation: A Fast Compilation
  Algorithm for High-Level Languages and Bytecode", *PACMPL* 5 (OOPSLA
  2021).
- Brunthaler, "Inline Caching Meets Quickening", ECOOP 2010.
- Titzer, "A Fast In-Place Interpreter for WebAssembly", *PACMPL* 6
  (OOPSLA 2022).
- Bacon and Sweeney, "Fast Static Analysis of C++ Virtual Function Calls",
  OOPSLA 1996.
- Dean, Grove and Chambers, "Optimization of Object-Oriented Programs Using
  Static Class Hierarchy Analysis", ECOOP 1995.
- Hölzle, Chambers and Ungar, "Debugging Optimized Code with Dynamic
  Deoptimization", PLDI 1992.
- Fink and Qian, "Design, Implementation and Evaluation of Adaptive
  Recompilation with On-Stack Replacement", CGO 2003.
- Kotzmann and Mössenböck, "Escape Analysis in the Context of Dynamic
  Compilation and Deoptimization", VEE 2005.
- Stadler, Würthinger and Mössenböck, "Partial Escape Analysis and Scalar
  Replacement for Java", CGO 2014.
- Click, "Global Code Motion / Global Value Numbering", PLDI 1995.
- Bodík, Gupta and Sarkar, "ABCD: Eliminating Array Bounds Checks on
  Demand", PLDI 2000.
- Larsen and Amarasinghe, "Exploiting Superword Level Parallelism with
  Multimedia Instruction Sets", PLDI 2000.
- Wimmer and Franz, "Linear Scan Register Allocation on SSA Form", CGO
  2010.
- Duboscq, Würthinger, Stadler, Wimmer et al., "An Intermediate
  Representation for Speculative Optimizations in a Dynamic Compiler", VMIL
  2013.
- Braun, Buchwald, Hack et al., "Simple and Efficient Construction of
  Static Single Assignment Form", CC 2013.
