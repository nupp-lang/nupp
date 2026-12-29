---
repo: nupp
category: Compiler
---

# Handlers and staging

Each opcode of the [typed bytecode](typed-bytecode.md) has one handler,
written once in Nupp, and that handler is the definition of the operation.
The interpreter, specialized opcodes, native code and comptime are all derived
from the handlers, so no second implementation of the language exists. There is
no JIT.

## Design

This contract supersedes the design in the
[partial-evaluation compiler](../../../done/compiler/partial-evaluation-compiler.md#design)
and absorbs the recovery and partial escape contracts of allocation
elimination. The [rewrite plan](../../../todo/planning/rewrite-core.md#phases)
builds it across `core-interpreter` and `native-code`.

### Decisions kept and changed

From the partial-evaluation compiler:

| Decision | Status |
| --- | --- |
| D1, the definitional interpreter is canonical | Kept. The handlers are that interpreter |
| D2, the core form is input to an evaluator | Changed. No core-form evaluator exists. The checker lowers to typed bytecode, and every later stage reads bytecode |
| D3, the evaluator does not optimize | Kept for builder functions. Optimization stays in graph passes |
| D5, D6 and D7, profiles, speculation and guards that exit to a lower tier | Dropped with the JIT. Inlined calls stay observable |
| D8, comptime keeps the all-known evaluator | Changed. Comptime runs on the interpreter, as [Comptime](#comptime) |
| D10 to D13 and D15, a compiled tier at run time, its publication and what it speculates on | Dropped. Native code is made ahead of time only, as [Ahead-of-time code](#ahead-of-time-code) says |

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
    const target = methods(receiver.typeId).method(pc.methodSlot)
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

Static values come from two places only:

- **The bytecode:** the opcode, its operands, its successor positions and
  its constant pool entries.
- **Static types:** a nominal record's layout, type id and method table, and
  a struct's field offsets.

A runtime value never becomes static. Nothing is guessed from a profile, so
compiled code has no guard that can fail and nothing to recover from.

### Specialization keys and termination

A function is compiled by one walk over its bytecode, and each instruction is
built once for each state of the frames of what is inlined around it. A loop
over dynamic data is never unrolled, and a loop over static data must range
over a finite static set, which the handler lint checks. These rules make
termination structural and bound code size by function size times handler size.

### Frames virtualize by construction

Handlers index slots only by static operands, and the bytecode has no
operand stack. While specializing, `frame.raw(static i)` is an SSA variable.
The frame is written back only at a safepoint, an exit, or a call that reads
the frame, so the optimizer never sees the interpreter's frame as memory to
clean up.

### Builder functions

The build compiles each handler a second time into a builder function. Its
static parts run immediately, and each dynamic operation appends a node to
the graph under construction. Building a graph is one linear walk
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
- a static loop ranges over a finite static set.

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
  table and builder registry. Its output is closed: a dense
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
| Interpreter | Treating every value as dynamic, with operands decoded at run time | Comptime, debugging, plugins and all other code loaded at run time |
| Specialized opcodes | Specializing a handler on facts a site observed, ahead of time | The interpreter, at the sites that saw them |
| Ahead-of-time code | Running builder functions over a function's bytecode, with facts from types alone | Release binaries and consoles |
| Comptime | The interpreter on the build host | Compile-time evaluation |

#### Specialized opcodes

The interpreter still specializes. When a site such as `CALLI` or
`ANYCAST` keeps observing the same receiver type, the interpreter runs a
specialized handler there: the generic handler specialized on the observed
fact, generated ahead of time with its guard inside. A miss goes back to the
generic one. The choice lives in the site's profile record, beside the
bytecode, because the runtime reads the instruction a frame waits at. Records are data, so consoles and iOS allow it. This is
quickening ([Brunthaler](#sources)), as
Dalvik's quickened field and virtual-call instructions did for statically
typed bytecode. Typed bytecode leaves few such sites: only calls
through an interface the lowering could not resolve, and casts from `any`.

The interpreter runs the bytecode in place, with no translation to an
internal form first. [Titzer](#sources) shows an in-place interpreter over
typed WebAssembly bytecode, guided by side tables the validator computes,
competitive with interpreters that translate first and without their
translation cost at start-up.

#### Ahead-of-time code

Native code is made when a program is built, with types as the only facts, so
it contains no guards and generates none at run time. It leaves for the
interpreter where a call, a wait or a poll does, with the canonical frame
written out. It is stored in the image's native code section, by function id and
for one runtime and backend version.

Most calls in a typed program have one target the compiler can prove: a
generic function is compiled per instantiation, and a typed call names its
function. A small target is built into its caller behind one test of which
closure the call has and which body that function has now, so hot reload needs
no invalidation. Where the test fails, the ordinary call is made.

LLVM is to make this code. [Native code](../../../todo/compiler/native-code.md#design)
says what makes it until then.

#### Comptime

A `comptime` block, an `@comptime` function and a static parameter's
specialization run on the interpreter on the build host.
Budgets count calls and back edges, never time, so results are
deterministic. A result enters the program through the image's frozen region
in the snapshot's typed encoding. That replaces quoting through source
literals and lifts its refusals of sharing, cycles and NaN. A runtime
function with a static parameter is specialized by its builders, with
results cached by the hash of the static argument values and a fuel limit
reported as a diagnostic. Comptime then shares the one implementation, and
the evaluator of calls with all their arguments known is gone.

### Tiers by platform

| Platform | Code built ahead of time | Code loaded at run time |
| --- | --- | --- |
| Desktop and server | Native code in release builds, and the interpreter in dev builds | The interpreter |
| Consoles and iOS | Native code | The interpreter |
| Wasm | Wasm | The interpreter |

### Debugging and profiling

Breakpoints and stepping run in the interpreter, whose dispatch table sends an
instruction with a breakpoint to a handler that stops first. A function with a
breakpoint loses its compiled code until it has none. A sampling profiler walks
canonical frames through the frame layout tables.

### Deleted

The rewrite deletes, as `core-interpreter` and `native-code` land:

- `pe/interpret.nupp`, the all-known evaluator;
- the per-construct rules of `pe/evaluate.nupp` and the core form
  (`pe/coreform.nupp`, `pe/coreformtypes.nupp`);
- the unroll and inline heuristics of `pe/policy.nupp`;
- the route from core form to graph;
- generated C (`compiler/cemit/`) and `__core-c`;
- the step function and tag-dispatching guest operations it calls;
- both JIT tiers: stencils and their stitcher, and the optimizing tier with its
  profiles, guards and recovery.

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
- **A JIT.** Stencils were stitched on a hot call and an optimizing tier
  compiled behind them. The cost of profiles, guards, recovery and publishing
  code on every platform was too high for what dynamic code gained. Stencils
  come back only if a profile of real plugins calls for them.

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
- Brunthaler, "Inline Caching Meets Quickening", ECOOP 2010.
- Titzer, "A Fast In-Place Interpreter for WebAssembly", *PACMPL* 6
  (OOPSLA 2022).
- Braun, Buchwald, Hack et al., "Simple and Efficient Construction of
  Static Single Assignment Form", CC 2013.
