---
repo: nupp
category: Compiler
---

# Typed bytecode

Typed bytecode is the one executable form of a Nupp function. The checker's
types survive into it, so every tier, from the interpreter to tier 2, starts
from facts it does not have to rediscover.

## Design

Every tier reads this format, and none of them reads anything else.
[Handlers and staging](handlers-and-staging.md) defines what each opcode
means. [Storage and reclamation](placement-and-collector.md) defines the
storage classes the allocation opcodes name.
[Language core](language-core.md) defines the types the opcodes carry.
The [rewrite plan](../../../todo/planning/rewrite-core.md#phases) builds it
in `core-interpreter`.

### Format replaced

Today's core bytecode (`src/nupp/compiler/vm/corebytecode.nupp` and
`opcodes.nupp`) is shaped like Lua's. Its arithmetic and comparison
opcodes (`Add`, `Sub`, `Lt`, `Eq`) take value registers and dispatch on
tags at run time. It indexes tables with `GetIdx` and `SetIdx`, builds
them with `NewTable`, and protects calls with `PCall`. Its call windows
take flagged varargs counts. Instructions are byte recipes of four or eight
bytes with one-byte register operands, and closure captures are capped at
255 because "Lua 5.5 allows a function as many upvalues". Values are
NaN-boxed 64-bit words
([runtime contracts 1.1](../../runtime/nupp-native-runtime/nupp-runtime-contracts.md#1-values)),
so a typed program still pays tag checks wherever an operation reaches a
value register.

This format replaces it, along with sections 1 and 3 of the runtime
contracts, and [Image format](#image-format) changes section 10's image
framing.

### Instruction words

An instruction is one 32-bit word, plus extension words when its operands
do not fit:

| Form | Fields | Used for |
| --- | --- | --- |
| `ABC` | `op:8 a:8 b:8 c:8` | Three-operand arithmetic, compares, loads and stores at small offsets |
| `ABx` | `op:8 a:8 bx:16` | Constants, field offsets, function and type ids |
| `sJ` | `op:8 sj:24` | Unconditional jumps |
| `AsBx` | `op:8 a:8 sbx:16` | Fused compare-and-branch with a short offset |

Opcode 255 is `EXT`. Its next byte selects one of 256 extended opcodes, and
its operands follow in a second word. The primary space holds what runs
hot: integer and float arithmetic at 32 and 64 bits, compares, moves,
branches, loads and stores, calls and returns. The extended space holds
the rest: saturating forms, narrow widths, conversions, vector and atomic
operations. The `WIDE` prefix gives the next instruction 16-bit slot
operands, for functions with more than 256 slots.

Fixed words let the interpreter decode by masking. They also put every
stencil hole at a field boundary, which the
[stencil tier](handlers-and-staging.md#stencils) patches without decoding.

### Slots and kinds

A frame is one array of 64-bit slots. Each slot has one kind for the whole
function:

| Kind | Holds | Obligation |
| --- | --- | --- |
| `raw` | Scalar bits | None |
| `vec` | Aligned vector lanes | None |
| `ref.frame` | Frame object | Borrow until frame exit |
| `ref.region` | Iteration object | Borrow until iteration exit |
| `ref.held` | Object in a held region | Borrow under the region handle |
| `ref.param` | Borrowed argument | Keep its backing live through the call |
| `ref.result` | Partial result | Initialize or unwind the destination |
| `ref.owned` | Unique owner or region handle | Transfer or drop once |
| `ref.shared` | Independently shared object | Balance each strong claim |
| `ref.frozen` | Immutable graph | Keep its backing alive |
| `box` | A dynamic payload and type ID | Follow its verified layout |

A struct local occupies a contiguous slot range whose kinds come from the
struct's layout. `T?` of a reference uses the null reference. `T?` of a
scalar or struct takes one extra `raw` slot for presence. Only `any` is
boxed. Typed values never carry tags.

A slot's kind never changes within a function, so the lowering allocates
slots per kind and lifetime maps are static.

### Typed opcodes

The opcode names its operand types, so a handler specializes on the opcode
alone. Representative families:

| Family | Examples |
| --- | --- |
| Arithmetic | `ADD.I64`, `ADD.F64`, `ADD.I32`, `MUL.F32`. Integer forms trap on overflow, and `WADD.*` and `SADD.*` wrap and saturate |
| Compare and branch | `LT.I64.J`, `EQ.F64.J`, `EQ.REF.J` |
| Conversions | `I64.F64`, `F64.I64.CHECKED`, `U32.I64` |
| Vectors | `ADD.F32X4`, `FMA.F64X2`, `SPLAT.I32X4`, `SHUFFLE.I8X16`, `LOADV.F32X8`, `SELECT.MASK`, `REDUCE.ADD.F32X4`, the same families as scalars over each vector type, with masks for tails |
| Field access | `LOADF.I32 a, b, offset`, `STOREF.REF.SHARED a, offset, c` |
| Element access | `LISTLEN`, `LISTGET.I64` and `LISTSET.V` read and write a list, which is a table or what an `Array<T>` keeps its elements in, and `LOADE.I64` and `STOREE.F64` a number in a struct such an array holds. They check the index themselves |
| Calls | `CALL` to a known function, `CALLI` through an interface method table slot, `CALLF` through a function value, `CALLIMPORT`, `CALLC` with a C signature id |
| Allocation | `NEW.FRAME`, `NEW.REGION`, `NEW.OWNED`, `NEW.SHARED`, each with a type id. `NEW.REGION` allocates in the region a loop's pass opens. `NEW.HELD` allocates in a region the program holds, named by its handle or by an object in it, and `NEW.RESULT` where the call says. `NEWTABLE.FRAME` and `NEWTABLE.REGION` make a table with its form and the room to start with. `NEWCLOSURE.FRAME` and `NEWCELL.FRAME` make a closure its maker alone calls and a cell it shares, in the frame or a loop's region. |
| Suspension | Internal suspension operations, permitted only when inferred. Calls keep ordinary syntax |
| Failure | `PANIC`, which unwinds to the task or worker boundary |
| Dynamic edge | `ANYBOX` wraps a typed value with its type id, and `ANYCAST` narrows an `any` to a type, checked against the box's type id. Nothing else reads an `any`, so field access and calls run on the narrowed value |

Each family is declared in its own file beside its handlers, and the opcode
numbering, decoder and verifier table are generated from those
declarations, as
[source layout and extension](handlers-and-staging.md#source-layout-and-extension)
says.

Protocol operators such as `__add` on a record are not opcodes. The checker
resolves them, and the lowering emits `CALL` to the method.

Retired with the old format: tag-dispatched `Add`, `Sub`, `Mul`, `Mod`,
`Lt`, `Le` and `Eq` on values, `NewTable`, table `GetIdx`, `SetIdx` and
`Len`, `PCall` and `XPHandle`, varargs flags (a typed `...T` arrives as a
`Span<T>`), and named library calls such as `MathFloor` and `LibCall`,
which become ordinary calls or intrinsics.

### Frame layout table

Each function carries a frame layout table:

- its slot count and each slot's kind;
- struct ranges and their layout ids;
- the set of live `ref.*` and `box` slots at each safepoint (calls,
  allocations, polls and suspension points), as bitsets the lowering
  computes and the verifier checks;
- cleanup records for `defer` and affine values, in release order;
- whether the function may suspend.

Record live owner slots, borrows and their backing owner, initialized
fields, result destinations and pending drops in the same table.
Recovery uses it to rebuild canonical frames. Snapshots use it to save
suspended tasks. The verifier checks the plan against all incoming paths.

### Generic instantiations

A generic function is compiled once per instantiation, keyed by the
generic and its type arguments and cached across the whole build.
Instantiations share code when their type arguments have the same layout
and the body makes no call whose target depends on the type. A cold
instantiation, or one past the build's code budget, takes the dictionary
variant: one function that receives a dictionary argument holding the
method table and layout descriptors it needs.
[.NET generics](#sources) share code the same way for reference
instantiations.

### Placement in the bytecode

The lowering decides where each allocation site's object lives, from
types, effects and ownership, and the bytecode records the decision in
its opcode. Every tier honors it, including the interpreter running
code loaded at run time. Unboxed values have no opcode, because the
lowering scalar-replaced them. Tier 2 can place more objects than the
bytecode does, by
[partial escape analysis](handlers-and-staging.md#tier-2), but never
fewer.

A function that returns a fresh value takes a result destination, the storage
its caller chose, and the allocations that reach only the result go there.

An independent return uses a unique or shared destination. A borrow
cannot be stored past its owner's lifetime. See the
[pointer-direction rule](placement-and-collector.md#pointer-direction).
Verify imported call summaries and layouts before trusting them. Reject a
use after move, a missing release on an exceptional edge, a double drop,
an uninitialized result or an unbacked borrow, including in a plugin.

`MOVE` transfers a claim, `RETAIN` acquires one, `RELEASE` ends one and
`DROP` runs the layout's destruction plan. These are logical operations.
Emit none for an internal edge with a static lifetime proof. A store
carries the ownership action and, independently, the history action.

Version the new plan and opcodes. Never reinterpret an old `NEW.GC` or
`ref.gc` as a proof. Decode the pinned seed in its old format and derive
a verified plan or use the previous bootstrap path during migration.
Keep supported decoders at cutover, without a collecting execution path.

### Suspension

A function whose may-suspend flag is clear contains no suspending opcode
and calls no function whose flag is set. The checker already infers the
flag (`src/nupp/compiler/check/nosuspend.nupp`), and an exported
function type carries it as `noYield` in the image's interface section,
so a caller in another image is checked against it. A function without
the flag keeps a plain native frame in every tier. Only flagged
functions get the resumable layout, and only they become state machines
on Wasm.

### Canonical suspended frame

A suspended frame, and any frame a snapshot or deopt writes out, is
canonical: the function's identity, a bytecode position, the slot array
in this layout, and the cleanup state. A function's identity is its
module's interface digest and its symbol, not an image-local index. An
exact checkpoint restores into the same build. Hot reload maps frames
across builds through its own migration.

A function's symbol is its definition key, the one a module piece names
it by across builds (`nupp.compiler.vm.corepiece`): its name, `Parser:read`
for a method written in a record's body, and `<function>` for one without a
name; a nested function's has its enclosing function's key and a `/` before
it, as in `parse/step`; and a key that repeats within its module takes
`#2`, `#3` and so on, in discovery order. The module's body has the empty
symbol. A name holds when a function is inserted beside it, where a
position would not. A module whose build records no interface digest, a
chunk Lua's `load` compiles or a stub, has the empty digest until every
module gets one.

Code compiled by tiers 1 and 2 may hold frames in other forms while it
runs. It writes the canonical form at suspension or when a snapshot asks,
as [handlers and staging](handlers-and-staging.md#deopt-and-recovery)
says.

### Constants and source positions

Each function has a constant pool of typed entries: 64-bit integers and
floats, string ids into the image's string table, type ids, function ids
and C signature ids. Source spans live in a side table indexed by
bytecode position, delta-encoded, giving file and 1-based byte line and
column as every Nupp tool reports them. The interpreter never reads it.
Debuggers, profilers and diagnostics do.

### Image format

An image has a header and sections:

| Section | Contents |
| --- | --- |
| Header | Magic, format version, feature flags (vector widths, atomics, suspension, `any`), build identity |
| Code | Each function's words, constant pool and frame layout table |
| Interfaces | Exports, signatures with effect bounds and `noYield`, layouts, type ids, dependency digests |
| Debug | Optional: source spans, symbol names and the [debug rows](../../../todo/runtime/debugger.md#debug-rows) that say where each variable lives |
| Frozen region | The start-up heap: comptime results, assets and state frozen at build time, written in the snapshot's typed encoding |
| Native code | Optional, per target: tier 2 output compiled ahead of time, keyed by function identity and backend version |

Each section names its kind and its length and says whether it is optional. A
reader skips an optional section it doesn't know, and refuses an image with
any other section it doesn't know.

The frozen region uses the encoding that
[`snapshot-typed-encoding`](../../../todo/runtime/snapshot-policies.md#tasks)
defines for saves, so one encoder and decoder serve images, saves and
comptime results. The region is deeply immutable and never traced, and
saves refer to it as their start-up base.

Each `comptime` result is a region of its own, held among the image's string
constants, so a program decodes only the results it reads. A result that fits
one constant, such as a number, is that constant in the code instead.

Bytecode is target-independent. Native code is an optional,
target-specific cache that bytecode remains authoritative over.

The runtime keeps the previous image decoder until the stage-zero pin moves
past this format, as [AGENTS.md](../../../../AGENTS.md#the-stage-zero-compiler)
requires.

### Verification and trust

The loader verifies an image by one linear abstract interpretation over
each function. It checks:

- operand kinds against the frame layout table;
- that every jump lands on an instruction;
- call signatures against callee and import signatures;
- placement provenance on every store;
- suspension flags on calls;
- live-ref bitsets at safepoints;
- that nothing cites a bounds fact, since every element access checks its own
  index. An access that cites one would be re-derived from the bytecode alone, as
  [runtime contracts 3.4](../../runtime/nupp-native-runtime/nupp-runtime-contracts.md#3-bytecode-and-the-verifier)
  says.

Profiles never become verifier facts.

Images from an untrusted source, such as plugins and mods, are always
verified. An image signed by a key the embedder trusts may skip
verification. The embedder decides which keys it trusts, through the
trust system's capability configuration.

### Rejected alternatives

- **Stack-based bytecode,** as in the JVM and Wasm. Register operands map
  directly to stencil holes and to the static slot indices that let tier 2
  turn frames into SSA variables. Register bytecode also executes fewer
  instructions per operation ([Shi et al.](#sources)).
- **Generic opcodes with a type table per register.** A handler would have
  to look up operand types to specialize, so the opcode alone would no
  longer define the operation.
- **NaN boxing as the default representation.** It keeps a tag check on
  every value operation. Typed slots carry raw bits, and only `any` boxes.
- **Register windows per class,** as runtime contracts 3.2 has them. One
  slot array with fixed kinds gives one canonical frame form for deopt,
  snapshots and lifetime maps.
- **Variable-length byte recipes,** as today. Fixed words keep decoding a
  mask and stencil holes at field boundaries.

### Sources

- Kennedy and Syme, "Design and Implementation of Generics for the .NET
  Common Language Runtime", PLDI 2001.
- Leroy, "Java Bytecode Verification: Algorithms and Formalizations",
  *Journal of Automated Reasoning* 30, 2003.
- Haas, Rossberg, Schuff, Titzer et al., "Bringing the Web up to Speed
  with WebAssembly", PLDI 2017.
- Shi, Gregg, Beatty and Ertl, "Virtual Machine Showdown: Stack versus
  Registers", VEE 2005, and its extended version in *ACM TACO* 4(4), 2008.
