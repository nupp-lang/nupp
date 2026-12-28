---
category: Compiler
---

# Core interpreter

The checker lowers to typed bytecode, one handler per opcode defines what each
instruction does, and the interpreter is generated from those handlers. This
spec builds that core beside today's route, runs the conformance suite and
comptime on it, and deletes the all-known evaluator comptime runs on today.
It is phase 3 of the [core rewrite](../planning/rewrite-core.md#phases), and
it builds what [typed bytecode](../../design/planning/rewrite-core/typed-bytecode.md),
[handlers and staging](../../design/planning/rewrite-core/handlers-and-staging.md)
and [placement and collector](../../design/planning/rewrite-core/placement-and-collector.md)
fix for the interpreter.

```text
checked module
  lower            typed bytecode, frame layout tables, placement operands
  verify           one linear pass per function
  interpret        generated dispatch over src/nupp/core/handlers/*.nupp
```

## Requirements

- R1. Every opcode has one handler, written once in Nupp, and the interpreter
  is generated from the handlers. Nothing else defines what an opcode does.
- R2. Typed values carry no tags. Only `any` is boxed, and no handler outside
  the dynamic-edge family reads a type tag.
- R3. An instruction is added by editing its family file, the numbering list
  and its tests, and nothing else by hand. The generated decoder, verifier
  table, `nupp bc` names, dispatch and completeness test follow from the
  declaration, and the structure costs nothing at run time.
- R4. The lowering records each allocation's storage class in its opcode, and
  the interpreter honors it.
- R5. The loader verifies every image by one linear pass per function before
  any of it runs.
- R6. Every conformance case passes on the new interpreter, or is `pending`
  on a later member spec that its section names.
- R7. Comptime runs on the new interpreter in-process, and its results enter
  the program as frozen heap data in the image, with sharing, cycles and
  non-finite floats kept.
- R8. The Are We Fast Yet fixture runs on the new interpreter, so its speed can
  be measured against today's guest interpreter's.
- R9. The all-known evaluator, the comptime evaluator built on
  it and the quoting of comptime results through source literals are deleted.
- R10. The handlers and everything this spec adds to `src/` use only what the
  pinned seed understands, as [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler)
  requires.

## Design

### Baseline

Today's lowering runs from the checker through a program catalog, the core
form and the partial evaluator into a graph whose values are all of the boxed
class `v`, then into fixed 16-byte instructions
([`vm/corebytecode.nupp`](../../../src/nupp/compiler/vm/corebytecode.nupp)).
The checker's types choose operations while the graph is built and are gone
after it: `Add`, `Lt` and `GetIdx` dispatch on tags at run time.

[`runtime/core/gueststep.nupp`](../../../src/nupp/runtime/core/gueststep.nupp),
2,913 lines, is the step function, an `if` chain over opcode constants that
calls the tag-dispatching guest operations. Nothing calls it.
[`pe/handlers.nupp`](../../../src/nupp/compiler/pe/handlers.nupp) evaluates it
with the opcode known, and each result is lowered to native code by either
generated C (`cemit/handlergraph.nupp`) or the owned backend (`compiler/backend/`),
as a handler that tail-calls the next through a 256-entry table. There is no
interpreter loop in C.

Comptime runs in the compiler's process. `comptime/render.nupp` writes a checked
body as a chunk and `comptime/execute.nupp` runs it, holding its budget and
diagnostics ([`comptime/init.nupp`](../../../src/nupp/compiler/comptime/init.nupp)).
`quote` writes a result as Lua source, and
`taggedprofile.comptime` loads it back. Quoting refuses a table reachable by
two paths, NaN and the infinities (`NUPP2413`).

| Directory | Lines |
| --- | ---: |
| `src/nupp/compiler/vm/` | 49,606 |
| `src/nupp/compiler/pe/` | 20,553 |
| `src/nupp/runtime/core/` | 40,673 |
| `src/nupp/compiler/comptime/` | 6,916 |

### Where the core lives

| Directory | Holds |
| --- | --- |
| `src/nupp/runtime/typed/handlers/` | One file per opcode family: its declarations and handlers, and `opcodes.list` |
| `src/nupp/runtime/typed/` | The loader, the verifier, the typed boundary and comptime's entry: runtime code, built into the runtime as `runtime/core` is |
| `src/nupp/core/bytecode/` | The compiler's opcode table, which the generator writes and a test holds to it, and later the image encoder, the frame layout tables and the `nupp bc` listing |
| `src/nupp/core/lower/` | The lowering from checked declarations to typed bytecode |
| `src/nupp/build/declarations/` | The generator |
| `build/generated/nupp/` | The typed step function, which the runtime build generates and never checks in |

The old route keeps running beside it. The compiler is built and run by
today's core until phase 4 of the core rewrite, and `nupp run --core typed`
and `nupp build --core typed` run a program on the new one. The option is
removed once the new core builds the compiler.

### Declarations and handlers

A family file declares each instruction and holds its handler. A handler has
the handler ABI today's step function has, `(pc, regs, ints, floats, ctx,
frame)`, and ends in `native.dispatch` to the next instruction, so it needs no
syntax the pinned seed lacks:

```nupp
const declare = require("nupp.runtime.typed.declare")

export const ADD = declare.family({
    name = "ADD",
    types = {"I32", "I64", "U32", "U64", "F32", "F64"},
    operands = {a = "out t", b = "t", c = "t"},
    allocates = false,
    suspends = false,
})

export function add_i64(pc: Static<voidptr>, regs: voidptr, ints: voidptr, floats: voidptr, ctx: voidptr, frame: voidptr): uint64
    local sum, overflow = native.addChecked(machine.int(ints, word.b(pc)), machine.int(ints, word.c(pc)))
    if overflow then
        return machine.panic(ctx, frame, pc, machine.OVERFLOW)
    end
    machine.setInt(ints, word.a(pc), sum)

    return native.dispatch(word.next(pc), regs, ints, floats, ctx, frame)
end
```

An operand names its field and what the field holds: `a`, `b` and `c` are
bytes, `d` is 32 signed bits and `w` 64 bits; a register of class `i`, `f` or
`v`, or `t` for the class of the opcode's type, with `out` on the one it
defines; `j` a jump's displacement, `n` a number or `k` a constant's index.
`flow` says where execution goes after it (`next`, `jump`, `branch` or
`stop`). A family module is read by the generator and never built itself. `Static<T>`
is a transparent alias of `T`, so today's checker accepts it, and the
generator checks it: it refuses a dynamic value flowing into a `Static<T>`
position and holds each handler to the
[handler rules](../../design/planning/rewrite-core/handlers-and-staging.md#handler-rules).
The stencil tier is the first output that reads binding times, and it uses the
same check. A language-level `static` parameter is a later edition's syntax for
the same mechanism.

The families are those of [typed opcodes](../../design/planning/rewrite-core/typed-bytecode.md#typed-opcodes),
plus `control` for moves, constants, jumps and returns:

| File | Family |
| --- | --- |
| `control.nupp` | `MOV.*`, `K.*`, `JMP`, `RET`, `EXT`, `WIDE` |
| `arith.nupp` | Integer and float arithmetic, wrapping and saturating forms |
| `bits.nupp` | Bitwise operations and shifts on integers |
| `compare.nupp` | Fused compare and branch |
| `convert.nupp` | Width and integer-float conversions |
| `vector.nupp` | Vector arithmetic, loads, shuffles, masks and reductions |
| `field.nupp` | Field loads and stores by storage class |
| `element.nupp` | Span element access with a bounds check or a fact citation |
| `list.nupp` | `LISTLEN`, `LISTGET.*` and `LISTSET.*`, a list's length and elements |
| `liststruct.nupp` | `LOADE.*` and `STOREE.*`, a number in a struct an array holds |
| `call.nupp` | `CALL`, `CALLI`, `CALLF`, `CALLIMPORT`, `CALLC` |
| `alloc.nupp` | `NEW.FRAME`, `NEW.REGION`, `NEW.HELD`, `NEW.OWNED`, `NEW.GC`, `NEWTABLE.*`, `NEWCLOSURE.FRAME`, `NEWCELL.FRAME` |
| `suspend.nupp` | `YIELD`, `AWAIT` |
| `failure.nupp` | `PANIC` |
| `dynamic.nupp` | `ANYBOX`, `ANYCAST` |

### The generator

`src/nupp/build/declarations/` parses the family files and writes two
modules. The typed step function holds every handler under its opcode's arm,
in the shape of
[`runtime/core/gueststep.nupp`](../../../src/nupp/runtime/core/gueststep.nupp):
each handler's body is copied into its arm, with the family's helpers beside
it, so the C compiler and the owned backend see one module and inline across
it. The runtime build (`core/guestbuild.nupp`) generates it into
`build/generated/` and adds that root for it alone, so neither `nupp.lua` nor
the build scripts carry a step for it.

The compiler's table, `src/nupp/core/bytecode/opcodes.nupp`, gives each
opcode's number, flow and encoded fields. The encoder
(`vm/corebytecode.nupp`) takes its recipes from it, and admission's shapes
(`runtime/core/chunkopcodes.nupp`) are generated from the encoder's recipes as
today's are. It is checked in, formatted as `nupp fmt` writes it, so the
pinned seed builds the compiler from its sources alone, and
`declarationstest` fails when it differs from what the generator writes. `nupp
run src/nupp/build/declarations/main.nupp` rewrites it after a family changes.

The [incremental core](incremental-core.md) declares its query kinds and syntax
productions through the same generator. Whichever spec's task reaches it first
builds it, and the other adds its declaration kind.

`src/nupp/runtime/typed/handlers/opcodes.list` fixes each opcode's number,
one opcode a line, the primary space first and then the extended space after
`EXT`. A new opcode appends a line. The list's header names the image format
version and a digest of the lines that version sealed, and the generator
refuses a list whose sealed lines changed.

### Frames and dispatch

A typed function runs in today's frame (`runtime/core/frames.nupp`), whose
window plan already splits a frame by kind: `ref.*` and `box` slots are its
value window, which the collector scans, `raw` integer and float slots are its
integer and float windows, and `vec` slots its vector window. A slot operand
indexes the window its opcode's kind names, so the lowering numbers slots per
kind and the frame layout table is the window plan with its safepoint bitsets.

Each opcode's handler is derived from the typed step function with its opcode
byte known, by the same evaluation that derives today's handlers
([`pe/handlers.nupp`](../../../src/nupp/compiler/pe/handlers.nupp)), and lowered
by either the generated-C or the owned backend into the one 256-entry dispatch
table today's handlers fill. The typed opcodes take the ids today's opcodes
leave free: `opcodes.list`'s `reserved` line names today's ids, and the
numbering skips them. So a function can hold both kinds of instruction, and
typed coverage grows a function at a time while today's instructions carry
what has no typed form yet.

Copies, constants, captured variables, truth and nil tests, indexing and equality
have typed forms on value slots (`handlers/value.nupp` and `handlers/index.nupp`),
which `compiler/vm/typedvalues.nupp` picks. Each means what today's instruction
does. A string constant is an entry of the function's typed pool, and `GETKEY.V`
and `SETKEY.V` index by one directly. `JT.V` and `JF.V` only jump forward, which
`load` and the verifier hold them to, since a jump back is where the budget is
charged and a cancelled program stops. Today's jumps stay for that.

Indexing and equality share one copy of what they do with today's handlers
(`runtime/core/guestindex.nupp`). It answers a value, or that the program failed or
that a metamethod's call started, whose result lands in the instruction's slot.
None of these instructions takes a typed object, since a table, a cell or a
metamethod could keep it. A task paused inside a metamethod one of them called has
no callsite for a checkpoint to record, so the checkpoint is refused, as it is for
today's.

A list is a table, so its length can change and its elements can be kept another way
than its type says. `LISTLEN`, `LISTGET.*` and `LISTSET.*` (`handlers/list.nupp`) do
the plain case: a table with no metatable, whose elements are kept as its type says,
and an index it holds. They keep the index and the number in typed slots, and jump
forward past the instructions above for the same access, which the lowering still
emits and which run in every other case. So a list instruction never raises,
allocates or calls. An instruction that takes an index has a constant to add to it,
so the `i + 1` of an array's `a[i]` takes no instruction, and a bit of `LISTSET.*`
says that the element must be there. `LOADE.*` and `STOREE.*`
(`handlers/liststruct.nupp`) read and write a number in a struct an array keeps
beside its others, and name the field by its byte offset and kind. Span instructions wait for the new edition's `Array<T>`, whose
length is fixed.

While both kinds share a function, a typed instruction takes the 16 bytes
today's instructions do: the opcode is byte 0, the byte `native.dispatch`
indexes by, registers are bytes 1 to 3, `d` is the signed word at 4 and `w`
the 64 bits at 8. Jumps, call sites, resume points and line tables keep
counting 16-byte instructions. The 32-bit word form follows once today's
instructions are deleted. A typed function's first instruction, `ENTER`,
gives its integer and float window sizes, which admission checks every typed
register against and the catalog plans the frame by.

A call into the interpreter from today's core, and a call out of it, cross at a
typed boundary: arguments and results are converted once by their declared
types. Until calls have typed forms, the boundary is every call: arguments and
results travel in value slots, a typed function unboxes its typed parameters
after `ENTER`, and a typed value is boxed where an instruction without a typed
form reads it. The conformance runner and comptime enter through it while the compiler
still runs on today's core.

### Typed calls and returns

A typed function has one body and two entries. Today's calls enter it at
instruction 0 with its arguments in value slots, and the code after `ENTER`
unboxes them. A typed call enters it at its **typed entry**, the first
instruction after that code, with each argument already in the window its
type names. Both entries run in the same frame, with the same windows.

`ENTER` states the whole signature, so admission, the catalog and a compiled
tier read it from one place:

| Field | Holds |
| --- | --- |
| `a`, `b`, `c` | The integer, float and vector slot counts, as today |
| `d` | The typed entry's instruction index, or 0 for a function only today's calls enter |
| `w`, bytes 0 to 3 | How many parameters are values, integers, floats and vectors, a byte each |
| `w`, bytes 4 to 7 | The results in order: their number in the low 4 bits, then 2 bits each, 0 value, 1 integer, 2 float, 3 vector; at most 14 |

The catalog copies the parameter counts into `FunctionInfo.parameterClass`
and the result word into `FunctionInfo.resultClass`.

**The frame.** The windows are one block after the frame's header: values, then
integers, then floats, then vectors at the next multiple of 16. So
`ints = regs + 8 * values` and `floats = ints + 8 * integers` hold in every
frame, and compiled code may reach all three from `regs`. `frames.describe`
plans them so and refuses a plan that says otherwise. The frame is the only
interface between tiers: at a call and at a return every live slot is in it.

**Arguments.** Parameters are numbered per class in declaration order. The first
integer parameter arrives in integer slot 0, the first float in float slot 0
and the first vector in vector slot 0. The first value parameter arrives in
value slot 1, where today's calls put it: slot 0 of a frame's values is never a
parameter. `CALLT` names function `w`. Value slot `a` holds the callee's
closure, whose captures the callee reads, and its value arguments follow from
`a + 1`. `b`, `c` and the low byte of `d` are the caller's first integer, float
and vector argument slots. Arguments of a class are consecutive there, and the
call copies each run into the callee's window. Value slots past the arguments
start as nil, and raw slots past them hold nothing a function may read.

**The callee.** A function's `FunctionInfo` is row `id` of the catalog's
`infos`, with no lookup by name. A row's address may be kept as a constant: a
load that outgrows the array copies it and leaves the earlier mapping in
place. A reload gives a function a new body under another id
(`guestreload.body`), so a call reads the body's id first, and a caller that
keeps an address drops it when the program reloads.

`FunctionInfo.compiledEntry` holds the address of the function's compiled typed
entry, or 0 when it has none. A code tier publishes it in the catalog's current
row, so a replacement body, which has a row of its own, starts at 0. An address
kept from before the array grew names a row nothing publishes to.

**Results.** `RET.I`, `RET.F`, `RET.V` and `RET.X` return the slot `a` names,
`RET.0` returns nothing (the lowering answers nil with `RET.V` instead, since a call
takes one result), and `RET.N` returns several: `a`, `b`, `c` and the low
byte of `d` are its first value, integer, float and vector result slots, and
the results of a class are consecutive there. Entered by `CALLT`, the frame's
result kind is `TYPED_DESTINATION`, and the results of each class land in the
caller's window of that class, from the slot `CALLT` named for its arguments, so values
land from `a + 1`. Entered by
any other call, the instruction goes on to the next one, where the lowering
boxes the same results and gives them to today's return. So only a function that
takes or answers a typed object is compiled twice
([objects in a signature](#objects-in-a-signature)), and only today's returns know
every way a boxed result is taken (`pcall`, a coroutine's end, a required module, a
metamethod). A vector has no
boxed form, so a function with one in its signature is called by `CALLT` alone,
and using it as a value is refused when it is lowered.

**What is checked.** Admission holds the typed entry inside the function, the
parameter counts to the windows, every typed return to the declared results, and
each `CALLT`'s argument and result runs to the caller's windows and its callee
to one with a typed entry. Today's returns refuse a frame a typed
call made. A typed call has a call-site row, as today's calls do, so tracebacks
and checkpoints read it the same way. The handlers then check nothing about the signature. `CALLT`
checks that the closure in slot `a` is of function `w` or a reload of it, as
today's calls check their hint, and a reload refuses a replacement whose
parameter counts or result word differ, or whose objects do
(`guestreload.sameConvention`).
A function declared with `...` has no typed entry, and one with an entry is
refused: it reads its extra arguments from a table only today's calls make.

**What does not change.** `Frame`, the window order and the resume point stay
as they are, so the collector, tracebacks, snapshots and suspension walk a
frame a typed call made as they walk any other. Calls through a function value,
an interface, `pcall` and a coroutine's start stay boxed: the callee is not
known, so its signature is not either.

### Calls through a function value

A cast from `any` to a function type proves nothing about the function, so a call
through a function value trusts neither side's signature:

- It takes the untyped entry, which checks each number as it unboxes it. A wrong
  one raises.
- It reads references as tables, with the checks today's accesses make.
- No pass or tier treats the declared result as proven. One that drops a check
  drops it because of a guard or a check that ran, never because of the
  signature. Otherwise a wrong cast would become a memory fault once a tier
  removes checks.

A reference of the wrong type raises where it is used, not at the call. That is
deliberate, and matches today's interpreter: neither a function nor a call through
a function value can tell whether a cast was involved, so an earlier error would
cost every such call a check.

### Objects in a signature

A record is a table to everything but a field access, so a function that takes or
answers one as a typed object has two bodies in one code array. Today's calls enter
the first at the top, which takes and answers tables. Typed calls enter the second at
the typed entry, and it ends in a typed return. Neither body jumps into the other.
Both run in the frame `ENTER` describes, so its slot counts cover the larger window,
and call sites stay in instruction order across both. A call is typed only when its
function has an object for every parameter that takes one, and uses the result as
one. Any other is one of today's calls.

An object travels in an ordinary value slot. `ENTER`'s word says which slots hold
one:

| Bits | Holds |
| --- | --- |
| 0 to 31 | How many parameters are values, integers, floats and vectors, a byte each |
| 32 to 35 | The number of results |
| 36 to 63 | With two results or more, the class of each, two bits apiece |
| 36 to 37 | With one, its class |
| 40 | The one result is an object |
| 41 to 45, 46 to 50 | That object's references and raw words |
| 51 to 63 | With one result or none, a flag for each of the first 13 value parameters that is an object |

The function's typed pool starts with a pair of entries for each object the word
names, the result's first and then each parameter's in order:

1. A `type` entry whose symbol is the record's run-time key and each field's name,
   word and offset. A reload compares it whole, since a caller left as it was reads
   each field at the word it had.
2. An `i64` entry with the object's size: its references in bits 0 to 7 and its raw
   words in bits 8 to 15. Bit 16 is for a value whose ownership moves with it, which
   `load` refuses, since no signature moves an object ([owned records](#owned-records)).

**A parameter that is an object.** The callee reads and writes the caller's object
where it is, in any storage, and may pass it to another typed call. It never returns
it or stores it, so the caller may keep it in its frame or a loop's region. The
callee can't know which, so its stores of references take the collected heap's
barrier. Two parameters may be the same object. The promise covers the object alone:
a reference the callee loads from a field may be stored anywhere, so an object stored
in a field of an argument counts as escaping at the call.

**An object result** is built where the call asks
([caller-chosen storage](nogc.md#caller-chosen-storage)).

The compiler works out which functions have objects over the whole program
(`objectsignatures.nupp`), and only where the allocations that saves are worth more
than the calls that lose their typed form.

### Typed sections in today's catalog

Until the 32-bit word form replaces today's instructions, a catalog carries
the typed image's tables beside its own, and a typed function carries its
typed pool and frame layout table beside today's constants. Catalog
descriptor version 5 (`DescriptorV5`) keeps every DescriptorV4 field and adds
one `typed` offset to a block of:

- **the C signature table:** a row per C signature id, holding the descriptor
  today's foreign calls read (argument and result kinds, then library and
  symbol) as a string of today's string pool, by its `STRING_CONSTANT`
  offset, and the parameter and result classes the verifier checks. The
  runtime resolves a row's symbol the first time a call uses it and keeps it,
  per scope. The block adds no string table of its own: it lasts only until
  the word form does.
- **the type-id table:** a row per type id, every type id of the image in one
  table, holding its kind: one of today's heap kinds for `string`, `table`,
  `function`, `thread` and storage, `record` or `struct`. A record or a struct
  row also holds its identity: its module's interface digest and its symbol,
  as the identity rows of DescriptorV4 name functions. A record class records
  its type id when its module makes it, from the row with its identity, and a
  struct's bytes carry theirs beside them. An instance's type id is its
  class's, and any other reference's is its heap kind's row.
- **by function id**, the function's typed pool, as `kind` and `value` words
  for each entry (`nupp.core.bytecode.pool`'s kinds), and its frame layout
  table in `nupp.core.bytecode.layout`'s words, or zero for a function with no
  typed instructions.

A typed instruction's pool operand indexes its function's typed pool, never
today's constant table, and admission checks the index against the pool and
the entry's kind against the opcode's `pool`. Today's instructions keep their
constant table. A layout's slots are numbered window by window: value-window
slots first (`ref.*` and `box`), then integer, float and vector, each in its
window's order, so a cleanup record's `slot` is a value-window slot.

`ANYCAST.REF` is one family: it reads the row its type id names, and its
check follows the row's kind, so `ANYCAST` stays the only handler that reads
a type id.

A cleanup record is live while its slot holds a value. The lowering clears an
`affine` slot when it moves or releases the value, and a `defer` slot is empty
until its `defer` runs. Releasing an `affine` slot calls its type's cleanup
(`__close`) with the value. A `defer` slot holds the deferred closure, which
is called with no arguments. A typed `PANIC` runs the live records of each
typed frame it leaves, in release order, as `nupp.core.bytecode.unwind` pins.
On meeting today's frames it raises as today's errors do, so their landings
run, and the scheduler's protected call at the task's base is the boundary
that reports it. A cleanup that fails keeps its failure under the panic's
(`"\ncleanup: "`), and the rest run.

Version 4 and earlier keep decoding as they do today, by the stage-zero rule.
In such a catalog a typed instruction with a pool operand is refused at
admission.

### Lowering

While today's route runs, the first lowering is a pass of today's executable
derivation (`vm/coregraphexecutable.nupp`): `vm/coretyping.nupp` gives each
value of a function's graph a class from the checked kinds of its parameters
and its callees' results, its constants and its arithmetic, and the derivation
emits a typed instruction wherever its operands have one, boxing elsewhere.
It runs only for a runtime whose dispatch names every typed opcode.

The lowering reads checked declarations and writes typed bytecode. It keeps
everything the checker proved: slot kinds from types, struct ranges from
layouts, bounds facts as citations on element access, the may-suspend flag from
[`check/nosuspend.nupp`](../../../src/nupp/compiler/check/nosuspend.nupp), and
placement from the effect facts in
[`compiler/escapeeffects.nupp`](../../../src/nupp/compiler/escapeeffects.nupp).

- **Placement.** A site takes the first class its proof admits, in the order
  [storage classes](../../design/planning/rewrite-core/placement-and-collector.md#storage-classes)
  gives, and an unproven site takes `NEW.GC`. Today's frame arrays
  (`vm/framearrays.nupp`) and local record decisions (`vm/localrecord.nupp`)
  are the first proofs it reads.
- **Generics.** Each instantiation is lowered once per build and shared across
  instantiations of the same layout, and a cold one takes the dictionary
  variant, as
  [generic instantiations](../../design/planning/rewrite-core/typed-bytecode.md#generic-instantiations)
  says.
- **Protocol operators** lower to `CALL` of the method the checker bound.

### Generic versions

A generic's ordinary body holds each value of a type parameter boxed, so it runs
for any type argument. It is the dictionary variant of the
[design](../../design/planning/rewrite-core/typed-bytecode.md#generic-instantiations):
its values carry their types, so it takes no dictionary. A **version**
(`vm/genericversions.nupp`) is the generic's graph derived again with a kind,
`int64` or `float64`, given to its type parameters, whose values it then holds
unboxed. No source is lowered twice.

A version is named by its generic and those kinds, as `sums:total[T=int64]`, never
by the types, so every call with the same kinds runs the one version, whichever
module it is in. A call asks for one when its callee takes or gives a value of a
type parameter bound to such a kind. Structs, records and vectors stay boxed: an
object is passed in registers only within a module, and never to a version.

A module makes the versions of its own generics, for every kind a type parameter
bounded by a number type can have, without knowing who calls them. Its piece
(`vm/corepiece.nupp`) holds them and publishes what other modules may ask for, so
a change to a caller builds nothing of the generic's module again. A link keeps
the versions the program's functions reach and leaves out the rest, and refuses a
piece built against a version its module doesn't offer. Two limits hold:

- a generic has at most 8 versions (`PER_GENERIC`);
- a module's versions hold at most 8,192 graph operations together
  (`PER_MODULE`).

A call runs a version only when both of these hold:

- the version's body, or that of a version it calls, has arithmetic or a
  comparison that becomes typed;
- the call may run more than once, so it isn't in the straight line of a module's
  chunk, or the version's own body loops.

Any other call runs the ordinary body, and so does a call through a function value
or `any`, a protected call, and a call that can only fail. A generic that is
inside another function or makes a closure has no versions, and neither has any generic of a
program whose functions may be replaced as it runs (`nupp run --watch`).

In the catalog a version is a function record of kind 2 whose parent is its
generic. Only a typed call names one. The call's callee is the value its caller
read, normally the generic's own closure, which the runtime checks against that
parent. A program can put another value in a module's export through `any`. The
typed call then starts the version at its second instruction, which calls that
value as any function value is called and unboxes its answer. An answer of the
wrong kind is an error.

Loading refuses a version whose parent is not an ordinary function, one whose
signature is not its parent's, one that reads a variable its parent's closure
doesn't capture, and one that takes or gives a typed object.

### Images and verification

An image holds the sections [image format](../../design/planning/rewrite-core/typed-bytecode.md#image-format)
lists. The runtime keeps today's decoder until the pin moves past this format.
The loader runs the verifier over every function before running any, and an
image from an untrusted source is always verified. `nupp bc --core typed`
prints typed bytecode beside its source lines, and `nupp lsp artifact --kind
bytecode` shows it when the file is built with the new core.

### Checking objects

`LOADF` and `STOREF` trust the object they are given, so `load` admits a chunk
only when each one reaches an object made in the same function or lent to it by a
typed call, inside its words. `runtime/core/objectadmission.nupp` follows what every value slot holds
through each function that uses one: a plain value, an object of one layout
and class, or either, which nothing may read. It follows branches until what
they keep stops changing. Nothing is trusted for where it came from: a program
can replace the compiler's own functions while it runs, so a list of the
chunks this process compiled would admit forged ones.

What each opcode may do is a row in `core/bytecode/objectrules.nupp`, which
`runtime/core/chunkopcodes.nupp` is generated from. An opcode with a value
operand and no row stops the build. To let an opcode take, answer or keep an
object:

1. Change its row, or give it a new kind of rule there.
2. For a new kind, give it a code in `core/chunkopcodesgen.nupp`, and say in
   `objectadmission.follows` what it needs and what it leaves in its slots.
3. Add a program that keeps the rule, and the one change that breaks it, to
   `tests/core/typed/objectadmissiontest.nupp`.

`load` holds both sides to a signature that [names objects](#objects-in-a-signature):

- **The callee:** its typed entry starts with an object of the pool's size in each
  slot the signature flags. Its typed return gives an object `NEW.RESULT` made, of
  the signature's size, and never one it was lent. No path from its typed entry
  reaches one of today's returns first, so a typed call never gets the table.
- **The caller:** a `CALLT` passes an object of the callee's size, of any class, for
  each flagged parameter, and a plain value for every other. What it answers has the
  callee's size and the class of the storage the call names. Both functions are in
  the chunk, so the caller has no second account of a size that could differ.
- **The pool:** a function without a pair for each object is refused, so a reload
  always has both to compare. A signature with a flag past its value parameters is
  refused too.

A table `NEWTABLE.FRAME` or `NEWTABLE.REGION` makes is followed the same way, though
its words are not known. The instructions that read, write or measure a table take
one as their table, except `LISTGET.V`, which may leave it in the slot it defines, and a library call marked `borrows` in `vm/corelibrary.nupp` takes
one as its first argument. Nothing else does.

A closure `NEWCLOSURE.FRAME` makes may only be copied and called. A cell
`NEWCELL.FRAME` makes may only be read and written through, and captured by such a
closure that ends no later. Every closure of a function has to give the same framed
cells, so `load` keeps them by function, checks a function after its maker, and
reads its captures by them.

A function that owns affine values goes on after an instruction that raised, to
destroy them (`runtime/core/guestlanding.nupp`). That instruction left its slots as they
were, so there:

- a slot that held an object and would now hold a value holds either, which nothing
  may read. The lowering gives objects slots of their own;
- a call answers no object, so a callee that would give one is called for its table;
- no check for an error follows an instruction that makes an object, or opens or closes
  a region.

Only the size is checked at a call, not the record, so two parameters of different
records may still be one object.

An opcode that reads value slots its operands don't name, as `RET.*` and
`NEW.RESULT` do, must be declared allocating or be added to `reachesFrame` in
`core/stencils/variants.nupp`. The first compiled tier otherwise keeps those slots in
registers across it.

A close frees every region object made since its region opened, so the check
numbers the open regions from the outermost. It keeps, for each value slot, how
many regions its object is in, and for each integer slot, which region's start
it holds. `REGION.CLOSE` takes only a slot that holds one: it takes away the
objects in that region or one inside it and the starts of the regions inside
it. Its own region stays open, since a loop closes it every pass. Where paths
meet, only as many regions as the path with the fewest has stay known. An
integer slot any other opcode writes holds no start, so the generated table
names the integer slots each opcode writes (`RULE_INTEGERS_SHIFT`), and a typed
call's results are taken to fill every one from their first.

Spans are refused until they have such rules, and so is owned storage, which the
lowering never uses. Typed code does not become the default before
`interp-hostile-images` is done.

### Records that outlive their function

A record a table, a field, an `any` or an unknown call may hold stays a table on
today's heap, since whatever reads it there reads a table. `NEW.GC` makes a typed
object only where nothing but field accesses and typed calls see it and neither a
frame nor a region can hold it. Giving the others a typed layout is the record part of
`interp-typed-references`, which waits for tier 2 and a measurement.

### Owned records

An owned record needs no storage class of its own. One that stays in its function
lives in its frame or a loop's region, one its function returns is built where the
caller asks, and its cleanup is called with the object once. One that outlives its
function, as a field of another object does, is a table on the collected heap like any
other record that does, and its cleanup still runs once. The fallback report gives the
reason, so `@nogc` refuses it.

`NEW.OWNED`, `STOREF.*.OWNED` and `DROP` keep their numbers, and `load` refuses them.
A block of its own would spare the collector such a record and let `@nogc` accept it,
but the block holds numbers alone and no reference, `load` would need a rule that
follows its one release, and a snapshot can't save it.

### Frozen data

Comptime results and assets enter the image's frozen region in the typed
encoding that [`snapshot-typed-encoding`](../runtime/snapshot-policies.md#tasks)
uses for saves. Whichever of the two lands first builds the encoder and
decoder, and the other uses them. The encoding keeps identity, so a table
reached by two paths stays one object and a cycle is written once.
`src/nupp/core/bytecode/frozen.nupp` is the encoder and decoder: a graph of
scalars, tables and sets as bytes, read back frozen. Each `comptime` block's
result is a region of its own among the image's string constants, which the
program decodes once, where it first reads the block. A block's table is
therefore frozen, and every evaluation answers the same one. Records join the
encoding with their type ids.

### Comptime

A `comptime` block, an `@comptime` function and a `const` parameter's
evaluation lower like any other code and run on the interpreter in the
compiler's process, through the same entry the conformance runner uses. Their
budgets count calls and back edges, never time, so a result is the same on
every machine. The environment stays the one the reference describes: no
`io`, `os`, `require`, clock or randomness. A panic inside a block becomes the
block's diagnostic, so isolating a block needs no worker process or JSON
protocol.

Today's partial evaluator (`pe/evaluate.nupp`) also folds calls whose arguments
are all known. Until the core-form route is deleted in phase 5, those calls go
through the comptime entry too, by `comptime/fold.nupp`. A call folds only to
what it answers at run time: one that raises, runs past the step limit, returns
several values, computes on `uint64` words or uses `pairs` is left to the program.

### Specialized opcodes

What a `CALLI` or `ANYCAST` site sees is recorded beside the bytecode, in the
records [tier 2 profiles](optimizing-tier.md) keep, never by rewriting the
instruction: the runtime reads the instruction a waiting frame stopped at, and
stitched code was made from it. A site that keeps seeing one receiver type runs
the specialized form with its guard inside, and a miss goes back to the generic
one, as
[specialized opcodes](../../design/planning/rewrite-core/handlers-and-staging.md#specialized-opcodes)
says.

### Measurement

`bench/gates/fixtures/awfy/run` takes `AWFY_NUPP_CORE=typed`, which builds the
Nupp side with `--core typed`. The ratio of the new interpreter to today's guest
interpreter, with `NUPP_CORE_JIT` unset on both, is recorded by
[performance tuning](../performance/performance-tuning.md#tasks)'s
`interp-measured`. No task here waits on it.

### Deleted

The last phase deletes:

- `quote` and the `comptime` hook of `vm/taggedprofile.nupp`, with
  `NUPP2413`'s refusals of sharing, cycles and non-finite floats.

The step function and the untyped bytecode stay until the new core builds the
compiler, as the [deletion schedule](../planning/rewrite-core.md#deletion-schedule)
says.

### Rejected alternatives

- **A `handler` declaration form and a `static` keyword now.** Both need a
  seed release before the handlers could use them, and the interpreter ignores
  binding times anyway. `Static<T>` and ordinary functions carry the same
  information with no seed.
- **Generating the compiler's table at build time.** The pinned seed builds
  the compiler from its sources alone and has no step that runs the
  generator first, and it could gain one only a release later
  ([R10](#requirements)). The checked-in table is the generator's output,
  rewritten by it and held to it by `declarationstest`, so it cannot drift
  from the declarations and no one edits it by hand. The typed step, which
  only the runtime build reads, is still generated and never checked in.
- **An interpreter loop in C.** It would be a second implementation of every
  opcode, and the native lowering already builds tail-calling handlers.
- **Keeping the comptime worker process.** The interpreter is memory safe and
  budgeted, so a process boundary costs start-up and a codec for no isolation
  it does not already have.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_interp_declarations["interp-declarations Declare the opcodes and generate their tables"]
    interp_generator["interp-generator Generate closed tables from declaration files (R3, R10)"]
    interp_binding_times["interp-binding-times Check binding times in the generator (R1)"]
    interp_format["interp-format Encode instruction words, pools and frame layout tables (R2)"]
  end
  subgraph phase_interp_lowering["interp-lowering Lower checked code to typed bytecode"]
    interp_lower_core["interp-lower-core Lower functions, slots, constants and control flow (R2)"]
    interp_lower_placement["interp-lower-placement Record placement in the allocation opcodes (R4)"]
    interp_lower_generics["interp-lower-generics Lower generic instantiations once per build"]
    interp_verifier["interp-verifier Verify images by one linear pass (R5)"]
  end
  subgraph phase_interp_handlers["interp-handlers Write the handlers and generate the interpreter"]
    interp_handlers_scalar["interp-handlers-scalar Write the control, arithmetic, compare and convert handlers (R1, R2)"]
    interp_handlers_memory["interp-handlers-memory Write the field, element and allocation handlers (R4)"]
    interp_handlers_calls["interp-handlers-calls Write the call, failure and dynamic-edge handlers (R2)"]
    interp_handlers_suspend["interp-handlers-suspend Write the suspension handlers"]
    interp_handlers_vector["interp-handlers-vector Write the vector handlers"]
    interp_typed_calls["interp-typed-calls Pass arguments and results in typed slots (R2)"]
    interp_dispatch["interp-dispatch Generate the interpreter and its typed boundary (R1)"]
    interp_new_instruction["interp-new-instruction Add POPCNT through its family file alone (R3)"]
  end
  subgraph phase_interp_conformance["interp-conformance Pass the conformance suite on the new interpreter"]
    interp_conformance_run["interp-conformance-run Run every case on the new core (R6)"]
    interp_random_programs["interp-random-programs Check the interpreter on generated programs (R6)"]
    interp_hostile_images["interp-hostile-images Check the verifier on altered images (R5)"]
  end
  subgraph phase_interp_comptime["interp-comptime Run comptime on the new interpreter"]
    interp_comptime_entry["interp-comptime-entry Evaluate comptime in-process (R7)"]
    interp_frozen_encoding["interp-frozen-encoding Write comptime results into the frozen region (R7)"]
    interp_queries["interp-queries Add the lowering, instantiation and comptime query kinds"]
  end
  subgraph phase_interp_deletions["interp-deletions Delete the all-known evaluator"]
    interp_delete_interpret["interp-delete-interpret Delete pe/interpret.nupp and the comptime evaluator (R9)"]
  end
  subgraph phase_interp_references["interp-references Hold typed objects behind any and interfaces"]
    interp_typed_references["interp-typed-references Give an any and an interface value typed objects"]
    interp_specialized["interp-specialized Rewrite monomorphic sites to specialized opcodes"]
  end
  interp_generator --> interp_binding_times
  interp_binding_times --> interp_format
  interp_format --> interp_lower_core
  interp_lower_core --> interp_lower_placement
  interp_lower_placement --> interp_lower_generics
  interp_lower_generics --> interp_verifier
  interp_verifier --> interp_handlers_scalar
  interp_verifier --> interp_handlers_memory
  interp_verifier --> interp_handlers_calls
  interp_verifier --> interp_handlers_suspend
  interp_verifier --> interp_handlers_vector
  interp_verifier --> interp_typed_calls
  interp_verifier --> interp_dispatch
  interp_verifier --> interp_new_instruction
  interp_handlers_scalar --> interp_conformance_run
  interp_handlers_memory --> interp_conformance_run
  interp_handlers_calls --> interp_conformance_run
  interp_handlers_suspend --> interp_conformance_run
  interp_handlers_vector --> interp_conformance_run
  interp_typed_calls --> interp_conformance_run
  interp_dispatch --> interp_conformance_run
  interp_new_instruction --> interp_conformance_run
  interp_conformance_run --> interp_random_programs
  interp_random_programs --> interp_hostile_images
  interp_hostile_images --> interp_comptime_entry
  interp_comptime_entry --> interp_frozen_encoding
  interp_frozen_encoding --> interp_queries
  interp_queries --> interp_delete_interpret
  interp_delete_interpret --> interp_typed_references
  interp_typed_references --> interp_specialized
```
<!-- /task-graph -->

## Tasks

- [x] `interp-declarations` Declare the opcodes and generate their tables (**PHASE**)
  - [x] `interp-generator` Generate closed tables from declaration files (R3, R10)
    - `src/nupp/build/declarations/` writes the typed step function into `build/generated/` when the runtime builds, and the compiler's opcode table into `src/nupp/core/bytecode/opcodes.nupp`, which `declarationstest` holds to what it writes.
    - Generating twice from the same declarations gives byte-identical output, and renumbering an opcode in `opcodes.list` is a generator error.
  - [x] `interp-binding-times` Check binding times in the generator (R1)
    - `Static<T>` is a transparent alias, and in-process tests show the generator refusing a dynamic value in a static position and each handler rule broken by a fixture handler.
  - [x] `interp-format` Encode instruction words, pools and frame layout tables (R2)
    - In-process tests round-trip every instruction form, `EXT` and `WIDE`, constant pools and frame layout tables through the encoder and decoder.
- [ ] `interp-lowering` Lower checked code to typed bytecode (**PHASE**)
  - [ ] `interp-lower-core` Lower functions, slots, constants and control flow (R2)
    - The lowering writes every function of the compiler's own sources with slot kinds from types and no tagged slot outside `box`, and `nupp bc --core typed` prints them beside their source lines.
  - [x] `interp-lower-placement` Record placement in the allocation opcodes (R4)
    - Each allocation site's opcode names its storage class, an in-process test checks one site per class against the proof that admitted it, except the region class, whose sites arrive with [`Region<T>`](../runtime/regions.md#tasks), and the verifier refuses a store of a `ref.frame`, `ref.region` or `ref.owned` slot into a collected object.
    - A frame object a loop builds follows [allocation in a loop](nogc.md#allocation-in-a-loop): in-process tests run a loop of 10,000,000 iterations that builds one an iteration, and check the reason given for one that outlives its iteration.
  - [x] `interp-lower-generics` Lower generic instantiations once per build
    - An instantiation is lowered once per build and shared across same-layout type arguments, and a cold one takes the dictionary variant, each shown by an in-process test.
  - [x] `interp-verifier` Verify images by one linear pass (R5)
    - The verifier checks every rule in [verification and trust](../../design/planning/rewrite-core/typed-bytecode.md#verification-and-trust), and an in-process test feeds it one image breaking each rule.
- [ ] `interp-handlers` Write the handlers and generate the interpreter (**PHASE**) (**PARALLEL**)
  - [x] `interp-handlers-scalar` Write the control, arithmetic, compare and convert handlers (R1, R2)
    - Every declaration in those families has a handler and a conformance case, and integer forms trap on overflow where `WADD` and `SADD` wrap and saturate.
  - [ ] `interp-handlers-memory` Write the field, element and allocation handlers (R4)
    - Each storage class allocates in its own storage, the collector finds roots through frame layout tables at every safepoint, and an in-process test collects during a frame that holds every reference kind.
  - [ ] `interp-handlers-calls` Write the call, failure and dynamic-edge handlers (R2)
    - `CALLC` calls C through its signature id, `PANIC` unwinds to the task or worker boundary running cleanup records in order, and `ANYCAST` is the only handler that reads a type id.
  - [ ] `interp-handlers-suspend` Write the suspension handlers
    - A suspended frame is written in the canonical form, resumed by the scheduler, and walked by a snapshot, each in an in-process test.
  - [x] `interp-handlers-vector` Write the vector handlers
    - Every vector declaration has a handler and a conformance case at each width, with masked tails.
  - [x] `interp-typed-calls` Pass arguments and results in typed slots (R2)
    - A recursive integer function called through `CALLT` boxes nothing between its calls, an in-process test calls one body from typed and untyped code with the same results, and admission refuses a chunk breaking each rule of [typed calls and returns](#typed-calls-and-returns).
  - [ ] `interp-dispatch` Generate the interpreter and its typed boundary (R1)
    - `nupp run --core typed` runs a program on the generated interpreter, built by both the generated-C and the owned backends, and a call between today's core and the new one converts each argument once by its declared type.
    - A function cast from `any` to a function type is safe to call with any signature, as [calls through a function value](#calls-through-a-function-value) says. In-process tests call functions through wrong signatures and use the results in typed arithmetic, a record field read and an index. Typed code is not the default before this holds.
  - [x] `interp-new-instruction` Add `POPCNT` through its family file alone (R3)
    - The diff adds `POPCNT.I32` and `POPCNT.I64` to `arith.nupp`, two lines to `opcodes.list` and their conformance cases, and touches no other file by hand; the generator rewrites the compiler's table.
- [ ] `interp-conformance` Pass the conformance suite on the new interpreter (**PHASE**)
  - [ ] `interp-conformance-run` Run every case on the new core (R6)
    - `./bin/nupp test --group=conformance --core typed` compiles each suite with the new lowering and runs it in-process on the new interpreter, and every case passes or is `pending` on a later member spec.
  - [ ] `interp-random-programs` Check the interpreter on generated programs (R6)
    - The check generates programs with records that own and log their `close` in blocks, loops, early returns, `break`, moves and a call's second or later result, `uint64` values and literals above the largest `int64`, and native units with 8 to 64 bit signed and unsigned fields written from more than one width, and runs each on the new interpreter against results it derives independently: each exit closes the remaining owners once in reverse order, and unsigned order, division and text match integer fixtures.
    - It also generates functions that call each other by name, through a variable and through a cast that names the wrong signature, call themselves, C and an interface's method, take and answer records, lists, strings and `any` values, yield, raise and catch, and the same programs run on stitched code with `NUPP_CORE_JIT=1`.
    - A fault inside the compiler fails, a refusal fails unless its construct is listed as refused, a run takes the committed corpus, then seeds 1 to 60, then seeds from the head commit, the first of which it prints, and a failure is shrunk and printed as a corpus file.
    - It is a file under `tests/compiler/checks/` that stops at 60 s and fails below its floor, as [test-suite-reset](../testing/test-suite-reset.md#review-checks) says, and the PR body gives its time and case count in three CI runs, each at most 60 s.
  - [ ] `interp-hostile-images` Check the verifier on altered images (R5)
    - `load` runs the verifier over a typed function of a chunk it is given. Its objects are [checked](#checking-objects) too.
    - The check reads the admitted opcodes from the generated tables, loads images that between them hold every one, and fails by name on an opcode no image holds.
    - One past each bound the verifier checks is refused before execution, and an image at the bound loads and finishes, raises or ends as an invalid program, with the guard patterns around its stacks and arrays unchanged, on Linux.
    - It is a file under `tests/compiler/checks/` that stops at 60 s and fails below its floor, as [test-suite-reset](../testing/test-suite-reset.md#review-checks) says, and three timed runs, at least one of them on Linux arm64, each take at most 60 s.
- [ ] `interp-comptime` Run comptime on the new interpreter (**PHASE**)
  - [ ] `interp-comptime-entry` Evaluate comptime in-process (R7)
    - `comptime` blocks, `@comptime` functions and `const` parameters run on the new interpreter in the compiler's process, every comptime test passes, and a block that loops forever reports its budget as a diagnostic on every machine at the same count.
    - A body is compiled as a chunk (`comptime/render.nupp`, `vm/corechunk.nupp`) and runs in-process on the interpreter chunks run on, which is today's until the typed one is the default. What is left is to run the comptime tests on the typed interpreter.
  - [x] `interp-frozen-encoding` Write comptime results into the frozen region (R7)
    - A comptime result holding a shared table, a cycle, NaN and both infinities reaches the program with its identity and values, read from the image's frozen region.
  - [ ] `interp-queries` Add the lowering, instantiation and comptime query kinds
    - Waits on `incr-query-kinds`, `incr-signatures`, `incr-facts` and `incr-bodies` of [incremental-core](incremental-core.md#tasks), and on none of its other tasks.
    - Each is a query kind file under `src/nupp/compiler/queries/`, and after the private body edit in `bench/compiler-reuse/edits.py` only the edited function's lowering query reruns.
- [ ] `interp-deletions` Delete the all-known evaluator (**PHASE**)
  - [ ] `interp-delete-interpret` Delete `pe/interpret.nupp` and the comptime evaluator (R9)
    - `pe/interpret.nupp`, `quote` and the `comptime` hook of `vm/taggedprofile.nupp` are gone, `pe/evaluate.nupp` folds through the comptime entry, and `nupp fixpoint --runtime core` passes.
    - Done: `pe/interpret.nupp` is gone and `pe/evaluate.nupp` folds through the comptime entry. `quote` and the hook wait on `interp-frozen-encoding`, and the `Differential` job on `interp-random-programs`.
    - The `Differential` job is gone with `pecappeddifferentialtest`, and `.github/review.md` names `interp-random-programs`'s leg in its place.
- [ ] `interp-references` Hold typed objects behind `any` and interfaces (**PHASE**)
  - [ ] `interp-typed-references` Give an `any` and an interface value typed objects
    - An `any` or an interface value may hold a typed object with its type id, and `ANYCAST.REF` narrows one to a record type, refusing another type, each in an in-process test.
    - An interface method called on a typed object is found through the type's method table, by the number `CALLI` names, and a table still answers through its metatable.
    - `ANYCAST` is emitted only where the language already refuses the value, or after a test that proved its type, so no program changes what it does. The `ANYCAST.I64` and `ANYCAST.F64` part is done: a number a type test has proved is narrowed where arithmetic uses it, and the two pending conformance cases pass. The record part waits for tier 2, and for a measurement that shows it is worth it.
  - [ ] `interp-specialized` Rewrite monomorphic sites to specialized opcodes
    - This waits for `interp-typed-references`: until then an interface's value is a table, whose method lookup is already cached, and there is no `ANYCAST.REF`.
    - A `CALLI` and an `ANYCAST` site that see one receiver type run their specialized form, chosen from the profile records tier 2 reads and never by changing the bytecode, and a miss runs the generic one, each in an in-process test.
