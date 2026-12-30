---
category: Compiler
---

# Portable IR and direct interpretation

The compiler writes portable typed IR as indexed binary tables. The
optional interpreter can execute verified records in a read-only mapping.

```text
entry(%a: i64, %b: i64)
    jump swapped(%b, %a)
swapped(%x: i64, %y: i64)
    return %x, %y
```

## Requirements

- R1. Define each operation once, including faults and observable effects.
- R2. Use one [portable typed IR](../../design/planning/rewrite-core/typed-bytecode.md)
  with no separate instruction format for the interpreter.
- R3. Require a declaration, verification and execution tests per operation.
- R4. Preserve inferred placement, transfers and drops on every edge.
- R5. Reject malformed input before either consumer uses it.
- R6. Provide reference results for native conformance checks.
- R7. Evaluate comptime under a deterministic budget on the build host.
- R8. Native-only programs have no dependency on interpreter dispatch.
- R9. Isolate legacy decoding until the seed and image obligations end.
- R10. Preserve the [bootstrap rules](../../../AGENTS.md#the-stage-zero-compiler).
- R11. Check each selected section's framing in one forward pass.
  Bound graph verification per function and per admitted unit.
- R12. Separate wire compatibility from semantic, continuation and target
  compatibility. Preserve deterministic encodings across supported hosts.
- R13. Use dense, scoped integer IDs and direct table indexing for every
  entity reference. Resolve external identities once per binding.
- R14. Require read-only memory mapping and zero-copy loading on compatible
  hosts. Both consumers read the verified bytes without reconstructing the
  graph or allocating an object per operation.
- R15. Support selective admission and keep unused functions and cold
  debug data out of the load path. Pin immutable backing for live views.
- R16. Measure the binary layouts before fixing the production stride.

## Design

### Lowering

Use the checked graph and flat tables as the input to the serializer,
interpreter and native backend. Declare types, operand counts, block
parameters, exceptional edges and effects in the operation schema.
Represent result destinations and suspension explicitly. Record source
maps by stable function and local operation IDs. Validate a round trip
without generating an executable or starting a VM.

### Encoding and admission

Keep the operation registry independent of private table layouts. Give
each operation a stable tag, operand and result rules, effects and
feature requirements. Specify the directory, counts, field widths,
canonical ordering, required features and supported version matrix with
the first writer. Keep these encodings private until [migration][cutover]
measures the compiler and server on the native path. See the
[wire contract][wire] and [test registry][example].

[cutover]: stencil-tier.md#migration

Assign dense local IDs after canonical ordering. Represent repeated
types, signatures, constants and names once. Use table-relative ranges
for operand lists and variable-length records. Reject references outside
the expected scope. Never trust a host pointer or compiler interning ID.

Precompute section extents with checked arithmetic. Write directly into
the canonical ranges, including zero padding. A streaming writer can
stage lengths or seek back to a private directory before publication.
Keep publication atomic. Test byte equality for both writing strategies.

[wire]: ../../design/planning/rewrite-core/typed-bytecode.md#image-format
[example]: ../../design/compiler/portable-ir-examples.md#binary-encoding

### Mapped access

Open a stable, uncompressed, addressable module through the platform's
read-only mapping facility. Use the same immutable table interface for a
mapping, a bounded input buffer and a graph under construction once sealed.
Read specified fields at checked offsets. Native structure padding and
alignment never determine the bytes. The interpreter fetches records
directly. The backend can select from the same view. Scratch arrays for
verification and mutable tables for optimization have separate lifetimes.

Pin each generation from validation through the last frame, task,
compiler query, borrowed string or plugin that can still read it. Replace
a file by publishing a different immutable generation. A read-only view
of a file another writer can truncate is insufficient. Require stable
backing or take a bounded private copy before validating untrusted bytes.
If stability cannot be established, refuse the load. Never resume using
a stale raw address.

Use bounded buffering for streams, unavailable mappings and incompatible
representations. Reject invalid sizes before staging. A byte-swapping
accessor can still read in place. Count any copied bytes and the reason.
The fallback must enforce the same semantics, budgets and rejection
rules. No fallback retries an invalid module under weaker checks.

### Selective verification

Check directory bounds, alignment, overlap and declared features before
building views. Index types and functions without scanning their bodies.
Separate manifest integrity from per-section checks so opening one
export need not read every payload. Verify the selected dependency
closure before exposing an entry. Include initializers, imported
assumptions, reachable indirect targets and recursive groups. A later
request for an unrelated body runs its own admission first. Never let a
deferred failure expose a partial group or rerun committed initializers.

Resolve references through the checked views. Verify control flow and
dominance, then solve flow facts with a bounded worklist. Revisit
successors when inputs change. Join possible escapes conservatively.
Require initialization and ownership on every edge that uses them.
Charge each visit to local and aggregate budgets. Key validation reuse
by immutable bytes, verifier revision, capabilities and all consumed
facts. A file cannot mark itself trusted.

### Frames and dispatch

A private value array maps IDs to values for each activation. Execute
operations by walking blocks. At a branch, read the selected edge's
arguments before replacing any parameter. A loop can swap two parameters
without a temporary in the serialized graph. Return through a recorded
destination. Use the logical point and live IDs for capture and restore.

### Typed calls and returns

Check argument types, result destinations, ownership effects and cleanup
edges against the callee. Reject missing results and incompatible calls
before execution. The old decoder checks the equivalent slot rules
while it remains in use.

### Objects in a signature

A signature identifies concrete types or bounded arguments and the
ownership effects of each result. Validate imported contracts at load.
An alias uses the original owner. A new aggregate may initialize caller
storage. Interface dispatch resolves a verified entry and preserves
the concrete value's copy semantics.

### Checking objects

The [verifier](../../design/planning/rewrite-core/typed-bytecode.md#verification-and-trust)
validates definitions, dominance, types, bounds, layouts and claims,
including partially initialized aggregates and cleanup on every exit.
A loaded unit cannot assert an unchecked lifetime or resume point.

### Typed sections in today's catalog

Keep a separate reader for supported catalog and bytecode versions. It
must preserve the old calling convention for the pinned seed. Never use
it as the producer of new portable functions. See [migration](stencil-tier.md).

### Comptime

The build host interprets IR with explicit target inputs. A native binary
using a frozen result needs only the result. A program that accepts source
at run time needs a front end and the interpreter. A host that provides
neither can still call trusted prebuilt native modules.

### Measurement

Use the [layout benchmarks][bench] to compare the control with 12-,
16- and 20-byte records on identical inputs. Count operand pools and
all auxiliary tables. Record payload copies, allocation counts and
bytes touched separately from virtual mapping size, resident pages and
verifier scratch. Report startup through first result, serialization,
interpretation, traversal and native consumption. Record worklist visits
and pathological joins independently. Checked tasks describe the old VM.

[bench]: ../../design/compiler/portable-ir-layout.md

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_interp_declarations["interp-declarations Declare the opcodes and generate their tables"]
    interp_generator["interp-generator Generate closed tables from declaration files (R3, R10)"]
    interp_binding_times["interp-binding-times Check binding times in the generator (R1)"]
    interp_format["interp-format Encode instruction words, pools and frame layout tables (R2)"]
  end
  subgraph phase_interp_lowering["interp-lowering Build the portable typed graph"]
    interp_lower_core["interp-lower-core Lower checked declarations directly to IR (R2)"]
    interp_index["interp-index Assign dense IDs and write indexed tables (R13)"]
    interp_map["interp-map Load verified views of mapped and buffered IR (R11, R14, R15)"]
    interp_layout["interp-layout Benchmark the candidate encodings (R16)"]
    interp_wire["interp-wire Build a versioned writer and reader (R2, R11, R12)"]
    interp_wire_versions["interp-wire-versions Hold readers and writers to the version policy (R9, R10, R12)"]
    interp_ir_verify["interp-ir-verify Verify portable graphs (R4, R5, R11, R15)"]
    interp_lower_placement["interp-lower-placement Record placement in the allocation opcodes (R4)"]
    interp_lower_generics["interp-lower-generics Lower generic instantiations once per build"]
    interp_verifier["interp-verifier Verify images by one linear pass (R5)"]
  end
  subgraph phase_interp_handlers["interp-handlers Interpret IR directly"]
    interp_handlers_scalar["interp-handlers-scalar Write the control, arithmetic, compare and convert handlers (R1, R2)"]
    interp_handlers_memory["interp-handlers-memory Write the field, element and allocation handlers (R4)"]
    interp_handlers_calls["interp-handlers-calls Run calls and exceptional edges (R2)"]
    interp_handlers_suspend["interp-handlers-suspend Write the suspension handlers"]
    interp_handlers_vector["interp-handlers-vector Write the vector handlers"]
    interp_typed_calls["interp-typed-calls Pass arguments and results in typed slots (R2)"]
    interp_dispatch["interp-dispatch Make the interpreter optional (R1, R8)"]
    interp_new_instruction["interp-new-instruction Add POPCNT through its family file alone (R3)"]
  end
  subgraph phase_interp_conformance["interp-conformance Test the shared semantics"]
    interp_conformance_run["interp-conformance-run Move the conformance cases to IR (R6)"]
    interp_random_programs["interp-random-programs Check the interpreter on generated programs (R6)"]
    interp_hostile_images["interp-hostile-images Check the verifier on altered images (R5)"]
  end
  subgraph phase_interp_comptime["interp-comptime Build constants from IR"]
    interp_comptime_entry["interp-comptime-entry Evaluate comptime in-process (R7)"]
    interp_frozen_encoding["interp-frozen-encoding Write comptime results into the frozen region (R7)"]
    interp_queries["interp-queries Key lowering, instantiation and comptime queries"]
  end
  subgraph phase_interp_deletions["interp-deletions Delete the all-known evaluator"]
    interp_delete_interpret["interp-delete-interpret Delete pe/interpret.nupp and the comptime evaluator (R9)"]
  end
  subgraph phase_interp_references["interp-references Preserve dynamic values and identity"]
    interp_typed_references["interp-typed-references Check dynamic calls and values"]
  end
  interp_generator --> interp_binding_times
  interp_binding_times --> interp_format
  interp_format --> interp_lower_core
  interp_lower_core --> interp_index
  interp_index --> interp_map
  interp_map --> interp_layout
  interp_layout --> interp_wire
  interp_wire --> interp_wire_versions
  interp_wire_versions --> interp_ir_verify
  interp_ir_verify --> interp_lower_placement
  interp_lower_placement --> interp_lower_generics
  interp_lower_generics --> interp_verifier
  interp_verifier --> interp_handlers_scalar
  interp_handlers_scalar --> interp_handlers_memory
  interp_handlers_memory --> interp_handlers_calls
  interp_handlers_calls --> interp_handlers_suspend
  interp_handlers_suspend --> interp_handlers_vector
  interp_handlers_vector --> interp_typed_calls
  interp_typed_calls --> interp_dispatch
  interp_dispatch --> interp_new_instruction
  interp_new_instruction --> interp_conformance_run
  interp_conformance_run --> interp_random_programs
  interp_random_programs --> interp_hostile_images
  interp_hostile_images --> interp_comptime_entry
  interp_comptime_entry --> interp_frozen_encoding
  interp_frozen_encoding --> interp_queries
  interp_queries --> interp_delete_interpret
  interp_delete_interpret --> interp_typed_references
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
- [ ] `interp-lowering` Build the portable typed graph (**PHASE**)
  - [ ] `interp-lower-core` Lower checked declarations directly to IR (R2)
    - Round trip typed blocks, loops with simultaneous argument swaps, imported calls, generics and initialized result prefixes. Verify deterministic encodings across worker counts.
  - [ ] `interp-index` Assign dense IDs and write indexed tables (R13)
    - Check [direct lookup](../../design/compiler/portable-ir-examples.md#indexed-lookup), repeated and recursive types, forward references and empty ranges. Reject out-of-scope IDs, an index at the count, overflow and misalignment. Show that lookup reads no preceding rows.
    - With perturbed intern IDs, worker counts and output chunk sizes, emit identical bytes. Check the chosen sizing or backpatch strategy against the declared extents. Check that source paths and optional debug rows can be omitted without changing executable IDs.
  - [ ] `interp-map` Load verified views of mapped and buffered IR (R11, R14, R15)
    - Exercise each provisional layout through the same table accessors used by verification and direct interpretation. On supported file mappings require zero copied payload bytes, no per-operation heap objects and no reconstructed graph. Account for temporary verification storage separately.
    - Compare mapped and buffered results and errors. Cover short reads, unaligned buffers, wrong byte order, size limits, replaced and truncated files, cancellation and a failed mapping. Reject unstable backing or stabilize it before checking. Never let an invalid input fall through to a less strict path.
    - Hold a frame, borrowed constant and compiler reader across replacement, then release them in different orders. Each observes its own generation. Count mappings before and after the last release, including failure paths.
  - [ ] `interp-layout` Benchmark the candidate encodings (R16)
    - Implement the [candidate layouts](../../design/compiler/portable-ir-layout.md#candidate-records) in the harness. Verify the exact size cases, round trips, mapped reads and copy counts. Record provisional results for the writer and reader. Keep tags and strides private until `execution-layout`.
  - [ ] `interp-wire` Build a versioned writer and reader (R2, R11, R12)
    - Document the provisional registry and generate golden sections. Independently exercise the [example registry](../../design/compiler/portable-ir-examples.md#binary-encoding) through the same decoding rules. Re-encode all 108 bytes exactly. Evaluate the loaded subtraction on 1 and 3 and obtain 4294967294.
    - Reject each [bad section](../../design/compiler/portable-ir-examples.md#rejected-bytes), every truncated prefix, a wrapped range and overlapping sections before publication. Verify the failing byte offset or operation. Test a forward-only reader with split input buffers.
  - [ ] `interp-wire-versions` Hold readers and writers to the version policy (R9, R10, R12)
    - Read a supported older version and a newer minor with optional metadata. Reject unknown required sections, unsupported majors, unknown operation tags and missing ownership semantics. Verify the pinned seed still loads through its own reader.
    - Encode the same module with different worker counts, private IDs and target layouts. Require identical bytes for identical semantic inputs. A debug-only re-encoding preserves semantic revision and resume compatibility.
  - [ ] `interp-ir-verify` Verify portable graphs (R4, R5, R11, R15)
    - Open one entry of a 20,000-function fixture. Trace logical reads. No unrelated body or optional debug row is read. Corrupt an unused body and refuse it on first request. A corrupt dependency or initializer rejects the selected group before any effects. Exercise recursive and dynamic calls.
    - Refuse malformed ranges, non-dominating operands, stale imports, wrong edge types, unsupported versions, illegal ownership transfers and forged continuations. Both consumers use the same verdict.
    - Verify independent functions, recursive imports, loops carrying a moved value, conditional initialization and cancellation. Test a corrupt proof summary and a recursive group with one bad member. No initializer runs on rejection.
    - Count reads, allocations and worklist visits on scaled straight-line graphs, nested loops and dense joins. Test each limit at and beyond its bound, including many individually valid functions over the aggregate budget. Distinguish budget exhaustion from malformed input.
  - [x] `interp-lower-placement` Record placement in the allocation opcodes (R4)
    - Each allocation site's opcode names its storage class, an in-process test checks one site per class against the proof that admitted it, except the region class, whose sites arrive with [`Region<T>`](../runtime/regions.md#tasks), and the verifier refuses a store of a `ref.frame`, `ref.region` or `ref.owned` slot into a collected object.
    - A frame object a loop builds follows [allocation in a loop](nogc.md#allocation-in-a-loop): in-process tests run a loop of 10,000,000 iterations that builds one an iteration, and check the reason given for one that outlives its iteration.
  - [x] `interp-lower-generics` Lower generic instantiations once per build
    - An instantiation is lowered once per build and shared across same-layout type arguments, and a cold one takes the dictionary variant, each shown by an in-process test.
  - [x] `interp-verifier` Verify images by one linear pass (R5)
    - The verifier checks every rule in [verification and trust](../../design/planning/rewrite-core/typed-bytecode.md#verification-and-trust), and an in-process test feeds it one image breaking each rule.
- [ ] `interp-handlers` Interpret IR directly (**PHASE**)
  - [x] `interp-handlers-scalar` Write the control, arithmetic, compare and convert handlers (R1, R2)
    - Every declaration in those families has a handler and a conformance case, and integer forms trap on overflow where `WADD` and `SADD` wrap and saturate.
  - [x] `interp-handlers-memory` Write the field, element and allocation handlers (R4)
    - Each storage class allocates in its own storage, the collector finds roots through frame layout tables at every safepoint, and an in-process test collects during a frame that holds every reference kind.
  - [ ] `interp-handlers-calls` Run calls and exceptional edges (R2)
    - Compare nested calls, a caught error, a cancelled waiter and a failed import against the language rules. Verify cleanup order and no repeated side effects.
  - [x] `interp-handlers-suspend` Write the suspension handlers
    - A suspended frame is written in the canonical form, resumed by the scheduler, and walked by a snapshot, each in an in-process test.
  - [x] `interp-handlers-vector` Write the vector handlers
    - Every vector declaration has a handler and a conformance case at each width, with masked tails.
  - [x] `interp-typed-calls` Pass arguments and results in typed slots (R2)
    - A recursive integer function called through `CALLT` boxes nothing between its calls, an in-process test calls one body from typed and untyped code with the same results, and admission refuses a chunk breaking each rule of [typed calls and returns](#typed-calls-and-returns).
  - [ ] `interp-dispatch` Make the interpreter optional (R1, R8)
    - A standalone IR host executes serialized graphs without emitting bytecode or allocating executable pages. The component links separately from the native runtime.
  - [x] `interp-new-instruction` Add `POPCNT` through its family file alone (R3)
    - The diff adds `POPCNT.I32` and `POPCNT.I64` to `arith.nupp`, two lines to `opcodes.list` and their conformance cases, and touches no other file by hand; the generator rewrites the compiler's table.
- [ ] `interp-conformance` Test the shared semantics (**PHASE**)
  - [ ] `interp-conformance-run` Move the conformance cases to IR (R6)
    - Replace VM opcode counts and source presence checks with graph assertions, verifier negatives and behavioral cases. Keep legacy decoder fixtures. Retire JIT-specific expectations with their implementation.
    - Run generated and hand-written programs directly on verified mapped and buffered views. Retain expected results independent of either executor.
    - Cover checked and wrapping operations, shifts at width boundaries, float conversions, signed zero, NaN storage, evaluation order, iteration, weak observations and cleanup. Replay refuses unsupported nondeterminism. Test both direct and callback effects.
  - [x] `interp-random-programs` Check the interpreter on generated programs (R6)
    - The check generates programs with records that own and log their `close` in blocks, loops, early returns, `break`, moves and a call's second or later result, `uint64` values and literals above the largest `int64`, and native units with 8 to 64 bit signed and unsigned fields written from more than one width, and runs each on the new interpreter against results it derives independently: each exit closes the remaining owners once in reverse order, and unsigned order, division and text match integer fixtures.
    - It also generates functions that call each other by name, through a variable and through a cast that names the wrong signature, call themselves, C and an interface's method, take and answer records, lists, strings and `any` values, yield, raise and catch, and the same programs run on stitched code with `NUPP_CORE_JIT=1`.
    - A fault inside the compiler fails, a refusal fails unless its construct is listed as refused, a run takes the committed corpus, then seeds 1 to 60, then seeds from the head commit, the first of which it prints, and a failure is shrunk and printed as a corpus file.
    - It is a file under `tests/compiler/checks/` that stops at 60 s and fails below its floor, as [test-suite-reset](../testing/test-suite-reset.md#review-checks) says, and the PR body gives its time and case count in three CI runs, each at most 60 s.
  - [x] `interp-hostile-images` Check the verifier on altered images (R5)
    - `load` runs the verifier over a typed function of a chunk it is given. Its objects are [checked](#checking-objects) too.
    - The check reads the admitted opcodes from the generated tables, loads images that between them hold every one, and fails by name on an opcode no image holds.
    - One past each bound the verifier checks is refused before execution, and an image at the bound loads and finishes, raises or ends as an invalid program, with the guard patterns around its stacks and arrays unchanged, on Linux.
    - It is a file under `tests/compiler/checks/` that stops at 60 s and fails below its floor, as [test-suite-reset](../testing/test-suite-reset.md#review-checks) says, and three timed runs, at least one of them on Linux arm64, each take at most 60 s.
- [ ] `interp-comptime` Build constants from IR (**PHASE**)
  - [x] `interp-comptime-entry` Evaluate comptime in-process (R7)
    - `comptime` blocks, `@comptime` functions and `const` parameters run on the new interpreter in the compiler's process, every comptime test passes, and a block that loops forever reports its budget as a diagnostic on every machine at the same count.
    - A body is compiled as a chunk (`comptime/render.nupp`, `vm/corechunk.nupp`) and runs in-process on the interpreter chunks run on, which is today's until the typed one is the default.
  - [x] `interp-frozen-encoding` Write comptime results into the frozen region (R7)
    - A comptime result holding a shared table, a cycle, NaN and both infinities reaches the program with its identity and values, read from the image's frozen region.
  - [ ] `interp-queries` Key lowering, instantiation and comptime queries
    - Key results by definition and consumed facts, including explicit target inputs. An unchanged summary stops rechecking callers.
- [x] `interp-deletions` Delete the all-known evaluator (**PHASE**)
  - [x] `interp-delete-interpret` Delete `pe/interpret.nupp` and the comptime evaluator (R9)
    - No evaluator of core form besides `pe/evaluate.nupp` exists, it folds through the comptime entry, a comptime result reaches the program from its frozen region, and `nupp fixpoint --runtime core` passes.
    - Generated programs are checked by `interp-random-programs`'s leg, which `.github/review.md` names, and by no job of their own.
- [ ] `interp-references` Preserve dynamic values and identity (**PHASE**)
  - [ ] `interp-typed-references` Check dynamic calls and values
    - Exercise shared record aliases and independent struct copies through `any`, generic calls, closures and interfaces. Verify exactly one drop per claim on every exit.
