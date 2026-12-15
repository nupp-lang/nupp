---
category: Runtime
projected: true
---

# Core frames and calling convention

## Design

The shipped core executes calls, returns and suspended frames. The
[admission boundary](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/core/chunkadmission.nupp)
checks instruction operands and register windows. The open tasks cover
admission capacities, native derivation and agreement between admission
and execution.

### Frames and arenas

Each task owns stable, segmented bump arenas for logical frames and a small
fixed set of data stacks. These live over mapped pages, outside the
collected guest heap and off the native stack. Extending a stack adds a
stable segment and never relocates a live frame. Bounds and guard gaps are
explicit. Only the page primitive belongs to the bridge.

A logical frame records its predecessor, checked function and body
identity, resumable PC, closure root, caller result destination, typed
window extents and root map, cleanup state, and saved frame, data and spill
marks. Regions reserve tagged, integer, floating and vector windows,
frame-resident objects and compiled spill slots. Layouts are Nupp
definitions. Raw integer and floating windows are not roots. A frame or
task root range traces managed fields and owner-bearing views.

The arena service reserves aligned spans in a stable segment. A mark
records its owner, a monotonically issued serial, the prior top serial,
the saved cursor and the payload extent. `release` accepts only the
current top reservation and never rewinds the issuance counter, so a
copied old mark cannot release a later reservation at the same address.
Every check precedes changes to the descriptor or mark, and a refusal
leaves both byte-identical. Token checks detect bad order, double release
and stale replay. They do not prove that roots, results, borrows or
cleanups into a span have finished; release and reset require that proof
from the caller.

### Calling convention

One Nupp convention serves the interpreter and compiled code, whether the
graph stage compiled it ahead of time or at run time. On ARM64 the owned
backend reserves x19 for context, x20 for frame, x21 for the dispatch
table, x22 for foreign imports and x23 for the spill base. The outer C
boundary preserves the platform's callee-saved registers and alone uses
native stack storage. Guest call depth is represented by logical arena
reservations. Handler tail transfers restore their arena base before the
next handler, so dispatch count does not grow the native stack. The x86-64
backend (`owned-x86-64` in
[owned-backend-x86-64](../compiler/owned-backend-x86-64.md#tasks))
assigns the same roles to its own registers.

A handler receives six arguments: PC, tagged window, integer window, float
window, context and logical frame. The dispatch table is an immutable
context field. A frame is never inferred from its value window. Ordinary
internal helpers may clobber allocatable registers; values needed
afterward use the owned allocator's liveness and spill contract.

A call validates target, signature, argument and result bounds, frame
budget and capacity before changing the active frame. It saves the caller
continuation, initializes the unpublished child, copies arguments and
nil-fills, then publishes callee and root extents together. A refusal
leaves the caller active. A return captures the result before retiring the
callee, writes the caller-owned result destination, restores marks and
resumes the saved PC.

Calls carry a hidden result destination: caller frame, task stack or heap.
Unknown and foreign callers choose the heap. A callee retaining its own
result uses a lifetime-safe allocation. Destination choice cannot change
identity or expose partly initialized objects.

`State.active` is the only current-frame authority. Root entry validates
disjoint metadata, code, control, result and helper storage, initializes
the entry-owned result, reserves the root frame and publishes it last.
Binding derives code, PC and windows from the active frame. Canonical Ret
selects the result once; the root copies it to entry-owned rooted storage
and sets an explicit completion flag. Status zero alone does not mean a
guest program completed.

### Persistent graph and bounded loader

The core keeps one semantic graph and one checked-source frontend. The
native loader uses bounded raw sections and scratch storage. Its physical
verifier and derivation share generated canonical operation and signature
contracts with the compiler graph, so there is no second IR or opcode
list. Checked source evidence stays with compilation. The graph persists
semantic owner, signature and effect references, never checker objects.

A nil result type is not a void ABI. The graph keeps `return` with no
value separate from `return nil`, and return arity stays explicit.
`Frame.resultCount` describes the wanted destination, and
`State.lastResultCount` records the produced count only on a successful
return. Zero-capture creation keeps a fresh instance handle distinct from
the logical target ID (see [core values](../../done/runtime/core-design-values.md#design)).
The loader refuses unsupported operations and capabilities, physical
pointers, unknown effects and variadic signatures before publication. It
recomputes effects for admitted operations and acyclic calls instead of
trusting serialized flags.

The raw verifier checks bounded extents and work, unique SSA definitions,
block availability, value classes, slot occupancy, edge arguments and
invoke continuations. Loader-derived bytecode is authoritative. Cached
bytecode, when present, must match fresh derivation byte for byte,
including slot and PC mappings, before publication. The graph stage,
at build time and in a running program, receives the same validated
immutable graph and catalog used by execution.

Admission is two physical implementations of the same rules: the compiler
and the native loader. Both are generated from canonical definitions, not
from image claims or a handwritten table. Once the
[partial-evaluation compiler](../compiler/partial-evaluation-compiler.md#design)
derives the lowering, the canonical definitions are its definitional
interpreter. The evaluator stops at the persisted graph; the loader and the
compiler both derive bytecode from it through the one shared
graph-to-bytecode step, so cached bytecode still matches fresh derivation
byte for byte. Compiled code in a bundle is a cache beside that bytecode,
never an input to admission: the loader checks its graph identity and
backend version, and runs the function interpreted when either differs.

### Raw directory admission

The native directory check validates only the wire header and section
directory. It publishes a 480-byte borrowed descriptor: six uint64 header
words, then 18 address, count and byte triples. Output is fresh zeroed
storage separate from input, the logical pool and helper storage. It
validates every span before access, then the header, directory, aggregate
limits, schema policy and alignment padding before any store. A no-fail
second pass publishes the retained spans and writes the phase word last.
The final bytes section is unpadded, so tails use byte loads.

Native constants and lookup policy are generated from
`coregraphschema.wire()`. A test-only C shim passes the bridge packet's
data address and length and keeps the C ABI.

### Call integration

Frame entry uses the resolved callee's actual owner, body and signature.
Call and result windows bind to that identity before dispatch. Copies,
aliases, extra arguments and missing results keep the language's
evaluation order and roots across allocation or suspension.

Root ranges, allowed windows and physical layouts are validated together.
Raw inputs with malformed layout metadata or stale addresses are refused
before results are published. The
[native runtime acceptance](../../done/runtime/native-core-landing.md#native-runtime-landing)
records whole-runtime coverage.

### Scalar cursor bounds

A guard for cursor plus an offset authorizes a span read only when the sum
also fits its checked integer width. The same rule applies to any vector
or masked route that relies on a shared cursor proof.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_frame_admission_boundaries["frame-admission-boundaries Verify independent admission and publication boundaries"]
    frame_instruction_capacities["frame-instruction-capacities Verify raw instruction admission capacities"]
    frame_native_publication["frame-native-publication Validate native derivation and publication"]
  end
  subgraph phase_frame_admission_agreement["frame-admission-agreement Verify agreement between admission and execution"]
    frame_admission_agreement["frame-admission-agreement Verify agreement between admission and execution"]
  end
  spec_landing_stage_1[["spec landing-stage-1"]]
  frame_instruction_capacities --> frame_admission_agreement
  frame_native_publication --> frame_admission_agreement
  spec_landing_stage_1 --> frame_admission_agreement
```
<!-- /task-graph -->

## Tasks

- [ ] `frame-admission-boundaries` Verify independent admission and publication boundaries (**PARALLEL**) (**PHASE**)
  - [x] `frame-instruction-capacities` Verify raw instruction admission capacities
    - Keep trusted checked-source derivation separate from raw loading. Exercise malformed operands, register windows and bounded output before publication.
    - The native loader derives encoded operand and register-window capacities itself.
  - [x] `frame-native-publication` Validate native derivation and publication
    - Keep executable catalog lifetime tied to validated views, exact output size and accepted entry identity.
- [ ] `frame-admission-agreement` Verify agreement between admission and execution (**PHASE**)
  - Depends on spec: `landing-stage-1`
  - Use normal and forced-spill guests for accepted boundaries and adversarial refusals. Cover wrapped offsets in any scalar cursor calculation used to prove a span access. Preserve observable output on a refusal.
  - Compiler and native derivation agree exactly for every admitted operation and CFG case, including parallel-copy cycles, malformed graph mutations and rejected capabilities.
