---
repo: nupp
category: Compiler
---

# Portable typed IR

Nupp has one executable intermediate representation (IR). A build can
compile it to native code, save it for another target or run it directly
with the optional interpreter.

```text
function increment(%n: i64) -> i64
  entry:
    add.checked.i64 %n, 1 -> ok(%sum), overflow()
  ok(%value: i64):
    return %value
  overflow:
    raise IntegerOverflow
```

This is a schematic dump. The success edge supplies the sum. Both
executors take the same failure edge on overflow.

## Design

### Format replaced

The compiler lowers checked functions directly to typed control-flow
graphs in static single assignment form. Start from the graph built by
[programgraph](../../../../src/nupp/compiler/vm/programgraph.nupp).
Keep types, control flow and ownership through serialization. The native
backend never reconstructs a graph from interpreter instructions.

There is no separate bytecode language, instruction selector for a VM,
second verifier or bytecode image in a new program. Old filenames and
section anchors identify the contracts and their conformance cases during
migration. The code that reads a supported seed or old image is isolated.
See [migration](../../../todo/compiler/native-code.md#cutover) for its lifetime.

### Instruction words

A function is a set of flat tables. A block names its parameters, a range
of operations and its terminator. An operation names its kind, operand
range, result types, source location and successors. Lists of operands,
edge arguments and switch arms use counted ranges. A branch binds all
destination parameters simultaneously, including on loop back edges.

A stable operation number identifies a typed operation in the wire format.
The serializer writes bounded indices and lengths in a specified byte
order. It never packs values into a host instruction word. Canonical
numbering follows declaration and graph order, independent of hash table
iteration, worker scheduling and allocation addresses.

### Slots and kinds

Values have exact logical types. Scalars specify width and signedness.
Aggregates name schemas with stable field IDs. References name the
referent type and carry a verified ownership relation. A dynamic value
retains its type identity. Distinguish a place that can be written through
from a copy of what it holds.

The interpreter can index a value array by local ID. A backend can select
registers, stack locations and addressing modes. None of those choices
changes the portable graph or a saved frame. Native pointers and handles
require a declared foreign boundary and a capture policy.

### Typed opcodes

The operation declarations specify operands, results, effects, failure
edges and ownership preconditions. Examples include checked arithmetic,
field access by field ID, direct and interface calls, allocation in an
owner, claim, move, drop, poll and suspension. An operation that can fail
names its failing successor. A trap, cleanup or cancellation cannot be
reordered past an observable action.

Keep checked and wrapping arithmetic distinct. Specify conversion, shift,
floating-point and vector semantics before selection. A target missing a
machine instruction uses an equivalent sequence or a runtime helper.
See [operation semantics](handlers-and-staging.md#handler-rules).

### Frame layout table

Each function describes its logical parameters, results, captures and
resume points. A resume point names typed live values, result destinations,
active handlers, initialized fields and outstanding cleanup in order.
The backend derives a private map from those IDs to locations or safe
reconstruction recipes. Only the logical schema crosses targets.

### Generic instantiations

Key an instance by declaration, canonical type arguments and static
values. Resolve concrete layouts on the destination. Sharing one machine
body between compatible instances must preserve each instance's identity,
diagnostics and restore schema. Bound recursive specialization and report
an unbounded chain at its source.

### Placement in the bytecode

The [ownership plan](placement-and-collector.md#placement-in-bytecode)
lives in the graph. A fresh result can name a caller destination. A
returned alias identifies its owner. Every exit accounts for live claims,
including cleanup after partial initialization. Proven internal edges
carry no claim. The old placement opcodes belong to the legacy decoder.

### Suspension

Infer suspension through calls without function coloring. Give each
suspending call, wait, yield or interruptible poll an explicit continuation.
Keep separate successors for success, failure and cancellation. A snapshot
request waits for a declared safe point. A foreign frame must finish or
use a supported boundary before suspension.

### Canonical suspended frame

```text
function  processDocument    semantic revision  42
resume    afterRead          schema             3
values    document = object 7, index = i64(183)
pending   finish result 2, release claim 5 on exit
```

Assign continuation and live-value IDs before target optimization. Match
them within the program revision and schema, independently of inlining,
block numbering and instruction offsets. Native code and the interpreter
can each restore directly. See the
[portable snapshot contract](../../runtime/portable-snapshots.md).

### Constants and source positions

Encode integers by declared width, floats by bits, text as UTF-8 and
binary data as counted bytes. Name functions, fields, types and frozen
objects by portable identity. A build can strip source paths and optional
debug names. It must retain the identities used by calls and restoration.

### Image format

A versioned manifest identifies the program, required semantic features,
imports, schemas, function revisions and content digests. Independently
addressable function sections allow reuse and selective loading. Specify
little-endian fixed-width numbers and length-delimited sections. Reject
unsupported required features. Skip only explicitly optional sections.

A portable module carries the IR. A native package can omit function
bodies when it needs no interpretation or later compilation. Retain the
resume schemas and native entries required for restore. A native artifact
has a separate key for target, ABI, CPU features, build options and backend
revision. It never supplies the portable program identity.

A snapshot references compatible code. It does not grant permission to
execute embedded machine code or silently fetch a missing plugin.

### Verification and trust

1. Check version, feature set, sizes, indices and nonoverlapping ranges
   with bounded arithmetic before allocating from input counts.
2. Validate unique definitions, dominance, block arguments, terminators,
   types, signatures, layouts and every normal and exceptional edge.
3. Verify lifetimes, owner order, initialization, moves, cleanup and
   resume schemas on all paths. Check imported assumptions against the
   actual provider and its revision. Recompute untrusted proof facts or
   reject the unit.
4. Resolve capabilities and foreign bindings under host policy. Publish
   only after the entire unit passes. Report the function and operation
   on failure. Verification alone does not sandbox a plugin.

Use the same verifier for compiled, cached and loaded IR. A corrupt cache
entry triggers a rebuild. Invalid external input fails before execution.
Native artifacts require a separate trust decision.

### Rejected alternatives

A second compact instruction stream would require a second operation
contract and another conversion of ownership and continuation facts.
An interpreter can precompute indices into the graph privately. Such a
cache is disposable and has no serialized format or independent semantics.

### Sources

For implementation steps see [IR and interpretation](../../../todo/compiler/core-interpreter.md)
and [native code](../../../todo/compiler/native-code.md).
