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
    add.checked.i64 %n, 1 -> ok(result), overflow()
  ok(%value: i64):
    return %value
  overflow:
    panic IntegerOverflow
```

This is a schematic dump. `result` exists only on the success edge.
Both executors take the same panic edge on overflow. See the
[worked examples](../../compiler/portable-ir-examples.md) for a complete
ownership check, an encoded function section and a suspended call.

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

| Representation | Purpose | What can change |
| --- | --- | --- |
| In-memory typed IR | Build, verify, transform and interpret functions | Table layout, arenas, indices and cached analyses |
| Serialized typed IR | Exchange the same functions between tools and hosts | Encoding under a declared version and feature set |
| Machine IR | Select instructions and allocate registers | Target, ABI, lowering strategy and compiler revision |

The first two obey one operation contract. Decode once into the working
graph. Compile or interpret that graph without a second portable
instruction set. Machine IR is disposable. A native application can omit
both portable bodies and interpreter dispatch.

### Instruction words

A function is a set of flat tables. A block names its parameters, a range
of operations and its terminator. An operation names its kind, operand
range, result types, source location and successors. Lists of operands,
edge arguments and switch arms use counted ranges. A branch binds all
destination parameters simultaneously, including on loop back edges.

The operation number names a meaning in the wire registry. A local
operation ID identifies one occurrence within a function. A block
parameter is an SSA definition. Each incoming edge supplies the same
arity, types and ownership conventions. Read all sources before binding
destinations. A loop edge `next(%b, %a)` swaps two parameters.

Use dense private IDs and side tables for construction and analysis.
Serialize canonical declaration and graph order independently of hash
iteration, worker scheduling, allocator addresses and native structure
padding. Remap references consistently. A wire ID never indexes a
different module or a process-global table implicitly.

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
owner, claim, move, drop, poll and suspension. An operation that can panic
names its unwind successor. A trap, cleanup or cancellation cannot be
reordered past an observable action.

Keep checked and wrapping arithmetic distinct. Specify conversion, shift,
floating-point and vector semantics before selection. A target missing a
machine instruction uses an equivalent sequence or a runtime helper.
See [operation semantics](handlers-and-staging.md#handler-rules).

Each operation declares reads, writes and affected places, allocation,
retention and aliases, suspension, panic and external observations.
Summarize these facts per function, including effects through callbacks.
Validate each consumed fact against the imported revision. An unknown
effect cannot license an optimization. See [effects](language-core.md#effects).

Preserve source evaluation order for observable operations, including
the first failure and ordered cleanup. An expected error is a typed
result. A panic unwinds. Cancellation has its own edge. Reject reads
of uninitialized storage, including inactive result fields. Preserve
specified collection iteration order and weak observations.

Use [numeric semantics](language-core.md#arithmetic-and-conversion) and
[float rules](language-core.md#floats) at every width. Check shift
counts, conversions, zero divisors and overflow against the declaration
of the operation. Preserve stored float bits, including signed zero and
NaN payloads. Specify observable arithmetic results, including NaNs,
before admitting an operation to deterministic replay. For a permitted
relaxation, pin the required behavior or declare replay unavailable.
Record external inputs and any nondeterministic scheduling choices.
See [exact replay](../../runtime/portable-snapshots.md#rewind-and-replay).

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

Track obligations separately from physical storage. A move consumes
one obligation and creates its successor. A borrow creates a limited
use of a live owner. A claim gives an independent holder its own
release obligation. A transfer may need no instructions. Only an
independently shared boundary needs runtime reference counting. The
typed graph carries the operations. No claim opcodes are added to the
legacy VM.

Elaborate drops after inferring lifetimes. Track initialized field paths
and moved projections. Guard cleanup with an initialization flag only
when control flow leaves it uncertain. The verifier checks every successor
separately. At runtime only the selected edge transfers values to block
parameters. Each owned obligation ends exactly once by transfer or
destruction on each path leaving its scope. A suspended frame holds
its obligations until resume or cancellation. Verify the loop header
again when a back edge changes an incoming fact. Reject uses after a
move and borrows that outlive their backing owners.

Check strong stores against [owner order](placement-and-collector.md#cycles).
A balanced reference count cannot prove acyclicity. Refuse an unproved
cross-owner cycle. See [ownership verification][ownership] for a worked
example.

[ownership]: ../../compiler/portable-ir-examples.md#ownership-verification

### Suspension

Infer suspension through calls without function coloring. Give each suspending
call, wait or yield an explicit continuation. Keep separate successors for
success, failure and cancellation. A poll is not a suspension point: it can
cancel, or pause a task in place for a debugger or a reload, and needs no
portable schema. A snapshot request waits for a [capture
point](../../runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#capture-points)
the program calls. A foreign frame must finish or use a supported boundary
before suspension.

### Canonical suspended frame

```text
function  processDocument    semantic revision  42
resume    afterRead          schema             3
values    document = object 7, index = i64(183)
pending   finish result 2, release claim 5 on exit
```

Identify each point by function instance, semantic revision, continuation
ID and schema version. Include owner and field paths for live borrows,
the initialized subset of pending results, committed actions and the
remaining ordered drops. Verify coverage of success, panic and cancellation
before generating a native resume entry. A register map stays with its
artifact. Store only logical identities and values in a durable save.

Assign continuation and live-value IDs before target optimization. Match
them within the program revision and schema, independently of inlining,
block numbering and instruction offsets. Native code and the interpreter
can each restore directly. See the
[portable snapshot contract](../../runtime/portable-snapshots.md) and
[worked continuation](../../compiler/portable-ir-examples.md#continuations).
An edited body needs compatible future calls or explicit migration.
[Patched replay](../../runtime/patched-replay.md) first restores the
recorded revision and branches at a safe point.

### Constants and source positions

Encode integers by declared width, floats by bits, text as UTF-8 and
binary data as counted bytes. Name functions, fields, types and frozen
objects by portable identity. A build can strip source paths and optional
debug names. It must retain the identities used by calls and restoration.

### Image format

The manifest names the format version, required semantic features,
imports, schemas, function revisions and content digests. A directory
of independently addressable function sections enables selective loading.
Use fixed-width little-endian scalars, bounded indices, length-delimited
sections and explicit encodings for optional data. Define every field
width and tag in the writer and reader registry. Never recycle a tag
with a new meaning. See [the binary example][wire] for byte order,
table ranges and rejection cases.

[wire]: ../../compiler/portable-ir-examples.md#binary-encoding

| Identity | Determined by | Used for |
| --- | --- | --- |
| Declaration | Package, module and stable declaration key | Finding the same definition after an edit |
| Semantic revision | Definition, instance arguments and consumed semantic facts | Code compatibility, invalidation and exact replay |
| Continuation schema | Point, live types, destinations, owners and cleanup contract | Validating a frame within its revision |
| Encoding | Wire version, features and canonical bytes | Admission, integrity and cache reuse |
| Native artifact | Semantic inputs, target, ABI, CPU features, profile and backend revision | Linking and local reuse |

A format-only rewrite can change bytes without changing program
semantics. A body edit can preserve a signature and still invalidate a
caller or save. A different target can implement the same revision.
Do not derive semantic identity from debug paths or native layout.
For recursive dependencies, hash a canonical group with local references
and the external facts it consumes. Derive each member revision from
the group and its stable key. Never hash a cycle of unfinished revisions.

Use a new major version for an incompatible envelope. Within a supported
major, accept a newer minor only when every required feature and section
is understood. Skip unknown optional sections by validated length only
when omitting them cannot affect execution, verification or restore.
Unknown operations, ownership rules and required schema semantics fail
admission. Keep a reader for each supported older version, including
the pinned seed, until its support obligation ends. Decode old encodings
under their original rules or reject before publication. Changing the
module reader never migrates a saved frame implicitly.

A portable module carries the IR. A native package can omit function
bodies when it needs no interpretation or later compilation. Retain the
resume schemas and native entries required for restore. A native artifact
has a separate key for target, ABI, CPU features, build options and backend
revision. It never supplies the portable program identity.

A snapshot references compatible code. It does not grant permission to
execute embedded machine code or silently fetch a missing plugin.

### Verification and trust

Decode each selected section once in forward order. Resolve forward
references against the tables after decoding. Verification can revisit
the graph. Aim for near-linear work on ordinary functions. Bound
adversarial work even for well-formed input.

1. Check the envelope, required features and directory. Validate sizes,
   counts, offsets, table products and disjoint ranges with checked
   arithmetic before allocation. Bound nesting and total decoded bytes.
2. For each function verify definitions, dominance, simultaneous edge
   arguments, terminators, types, signatures, logical layouts and all
   successors. Check imported contracts against their providers.
3. Propagate initialization, ownership, borrows, effects and cleanup
   through joins and back edges until stable. Check resume schemas
   against derived live obligations. Recompute untrusted proof facts
   or reject them. A file cannot certify itself.
4. Resolve capabilities and foreign bindings under host policy. Publish
   only after the entire admitted unit passes, including dependencies
   and recursive groups. A lazy body must pass before becoming callable.
   No initializer can observe a partially admitted unit.

Enforce per-function and aggregate limits on records, memory, traversal
and dataflow work. Charge each revisit to a finite budget. On exhaustion
discard the partial result. Distinguish a limit from malformed input.
Report the section and byte offset or the function, block, operation and
failing edge when available.

Use the same verifier for compiled, cached and loaded IR. A corrupt cache
entry triggers a rebuild. Invalid external input fails before execution.
Native artifacts require a separate trust decision.

### Rejected alternatives

A second compact instruction stream would require a second operation
contract and another conversion of ownership and continuation facts.
An interpreter can precompute indices into the graph privately. Such a
cache is disposable and has no serialized format or independent semantics.

### Sources

See [IR and interpretation](../../../todo/compiler/core-interpreter.md)
and [native code](../../../todo/compiler/native-code.md) for the
implementation steps.

## Design lineage

These references explain the choices above. The Nupp contract governs
where the models disagree.

| Source | What Nupp borrows | Where Nupp differs and why |
| --- | --- | --- |
| [Swift SIL ownership][sil] | Distinguish borrowing uses from uses that end an owned SSA value's lifetime. Check all paths. | Verify logical claims across region boundaries, suspension and cancellation. Internal edges can disappear entirely when their owner keeps them alive. |
| [Rust MIR drop elaboration][mir] | Track places, moves, initialized fields and conditional drops on exits. | Infer storage and borrow relationships from ordinary Nupp declarations. Pending partial results must also survive a portable save. |
| [Cranelift IR][clif] and [entity tables][entities] | Typed block parameters and dense handles for fast construction and lookup. | Keep logical types, ownership and suspension through serialization so a new target can recompile the same graph. Private indices may change. |
| [MLIR language reference][mlir] | Simultaneous block argument binding and a declared contract for each operation. | Require one understood executable operation set. An unknown executable extension could hide a drop, effect or suspension. |
| [WebAssembly validation][wasm] | Decode a portable instruction representation in one forward pass with explicit validation before execution. | SSA dominance and ownership at loop joins require graph analysis. Bound revisits separately from decoding. |
| [JVM stack map frames][jvm] | Check expected local and operand types at selected control-flow points. | Nupp checks typed block parameters and continuation schemas. Verification types alone cannot tell a loader which objects, results and cleanups to restore. |
| [LLVM stack maps][maps] | Map runtime-required values to physical locations at selected native instructions. | Keep these locations in the target artifact. Portable saves name logical values so the destination can assign different locations. This is a design reference only. |
| [Dart Kernel format][dart] and [reader][dart-reader] | Give the binary an explicit format version and check it on entry. | The Kernel reader checks an expected version. Nupp must also load supported older modules and the pinned bootstrap seed. |
| [MLIR bytecode format][mlir-wire] | Separate the version of the container from changes to operation and type meanings. | Track semantic features and frame schemas explicitly. Decoding old bytes does not by itself authorize execution or a changed continuation. |
| [Multi-V-VM][mvvm] | Stop at compiler-designated points and resume with a compatible ahead-of-time build on another architecture. | MVVM can express pointers as offsets in linear memory. Nupp uses object IDs and logical projections because native layouts, owners and storage classes can change between builds. |

[sil]: https://github.com/swiftlang/swift/blob/main/docs/SIL/Ownership.md
[mir]: https://rustc-dev-guide.rust-lang.org/mir/drop-elaboration.html
[clif]: https://github.com/bytecodealliance/wasmtime/blob/main/cranelift/docs/ir.md
[entities]: https://docs.rs/cranelift-entity/latest/cranelift_entity/
[mlir]: https://mlir.llvm.org/docs/LangRef/
[wasm]: https://webassembly.github.io/spec/core/appendix/algorithm.html
[jvm]: https://docs.oracle.com/javase/specs/jvms/se22/html/jvms-4.html#jvms-4.7.4
[maps]: https://llvm.org/docs/StackMaps.html
[dart]: https://github.com/dart-lang/sdk/blob/main/pkg/kernel/binary.md
[dart-reader]: https://github.com/dart-lang/sdk/blob/main/pkg/kernel/lib/binary/ast_from_binary.dart
[mlir-wire]: https://mlir.llvm.org/docs/BytecodeFormat/
[mvvm]: https://multi-v-vm.github.io/architecture/
