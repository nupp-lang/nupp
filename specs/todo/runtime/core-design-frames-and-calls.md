---
repo: nupp
category: Runtime
---

# Core frames and calling convention

## Design

The shipped core executes calls, returns and suspended frames. The [admission boundary](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/core/chunkadmission.nupp) checks instruction operands and register windows. The following phase notes record prototype evidence. The current tasks concern admission coverage and native transfer contracts.

Choice, October 28: each task owns stable, segmented bump arenas for logical
frames and a small fixed set of data stacks. These live over mapped pages,
outside the collected guest heap and off the native stack. Reserving address
space and committing on demand is preferred where supported; extending a stack
adds a stable segment and never relocates a live frame. Bounds and guard gaps
are explicit. Only the page primitive belongs to the bridge.

A logical frame describes its predecessor, function/code identity, resumable
PC, result destination, window extents and root map, cleanup cursor, and saved
arena marks. Regions reserve tagged, integer, floating and vector windows,
frame-resident objects, and compiled spill slots. Layouts are Nupp definitions;
unused roles in the first milestone remain explicit rather than being reused
as anonymous scratch. Raw integer/floating windows are not roots. A frame or
task root range traces managed fields and owner-bearing views.

One Nupp convention serves interpreter and future compiled tiers. Keep the
owned backend's reserved roles: x19 context, x20 frame, x21 dispatch table,
x22 foreign imports, and x23 spill base. The outer C boundary preserves the
platform's callee-saved registers. Handler tail transfers restore their arena
base before the next handler, so dispatch count does not grow the native stack
or consume a spill frame per instruction. Ordinary guest calls allocate the
next logical frame after checking stack/work budgets; return restores saved
marks only after results and cleanups no longer refer into the region.

Calls carry a hidden result destination: caller frame, task stack, or heap.
Unknown/foreign callers choose the heap. A callee retaining its own result
uses a lifetime-safe allocation instead of trusting the offered destination.
Destination choice cannot change identity or expose partially initialized
objects. One growable value at a data stack's top can grow by bumping; an older
value grows by copying/moving to a permitted longer-lived destination.

Rejected alternatives: native-stack guest frames complicate suspension,
callbacks and snapshots. Putting every frame in the collected heap adds
allocation/barrier traffic to calls. A single reallocating vector invalidates
pointers. Separate interpreter/JIT frame formats multiply recovery machinery.
Goose's whole-program stack restrictions do not apply: unproved lifetimes
fall back to the heap rather than rejecting ordinary programs.

Performance reasoning: scoped reclaim is a bump reset; raw windows and frame
spills avoid boxing; stable segments avoid copying on growth. These choices
reserve the native-shape path without adding optimizing tiers now. The first
program milestone uses one bounded frame and spill arena. Test normal and
forced spills, high-water extent, repeated dispatch without growth, C
callee-save preservation, exact output, and mapping failure. Calls, result
destinations, suspension and stack growth remain later correctness milestones.

Source of requirements: runtime Decisions 19 and 21, Memory/frames/bridge,
allocation elimination A6, and the owned backend's register convention.

### First loop context

The Nupp-owned context's first five words are remaining back-edge work (offset0),
cancellation flag (8), completion status (16), bytecode base (24), and error PC
in instruction units (32). All-ones remaining work means unlimited and skips
counter stores; zero refuses the next taken back edge. Cancellation wins over
budget exhaustion. Status0 succeeds,2 exhausts work, and3 cancels. Before failure,
Nupp publishes the logical PC; the entry returns the status without publishing
an output. No Rust layout or provider participates.

The fixture transport optionally supplies raw `[budget, cancellationFlag]` words;
empty input means unlimited/uncancelled. This is an internal test/entry descriptor,
not the language's public task API. Branch verification belongs to Nupp. A reachable
nonterminating CFG is valid; finite work or cancellation stops it at a back edge.

### Bounded frame reservations

The first arena service reserves aligned spans in one caller-supplied stable
segment. Its descriptor and marks are Nupp-owned layouts; the service makes no
OS call and changes no bridge import.

`initialize(segment, base, bytes)` accepts only a fresh zeroed descriptor and a
nonempty, nonwrapping region disjoint from that descriptor. The descriptor's
mapping remains live throughout every reservation and mark. It owns the base,
limit, cursor, monotonically issued serial, and current top serial. Reinitializing
a live or previously initialized descriptor is refused. Attaching and growing
segments remain a separate requirement for general call/task stacks. A bounded
call or recursive fixture may use proven sufficient capacity with checked
exhaustion refusal; it need not force growth. The arena probe alone does not
establish calls, closures, or numeric services needed by recursive workloads.

`reserve(segment, bytes, alignment, mark)` rejects empty spans, zero or non-power-
of-two alignment, arithmetic overflow, insufficient space, and serial exhaustion.
It proves the alignment padding and payload fit before adding addresses. The
caller exclusively lends writable, aligned output mark storage that contains no
live mark. That last condition is a caller precondition, not a runtime rejection.
Storage is disjoint from the descriptor and either outside the segment or wholly
inside its already-live prefix below the saved cursor. A parent frame header can
therefore retain a child's mark. A mark overlapping the unreserved tail, straddling
the segment boundary, or aliasing the descriptor is refused before any write. A successful
mark records its owner, issued serial, prior top serial, saved cursor, aligned
payload, payload size, and end. All checks precede changes to either descriptor
or mark. Failure leaves both byte-identical.

`release(segment, mark)` accepts only the current top reservation, exact owner
and end, and consistent saved extents. It restores the saved cursor and prior
top serial but never rewinds the issuance counter. A copied old mark therefore
cannot release a later reservation at the same address. Out-of-order, repeated,
foreign-owner, and stale releases leave descriptor and mark unchanged. Marks are
trusted runtime metadata, not unforgeable capabilities for arbitrary user bytes.

`canRelease(segment, mark)` performs the same read-only validation used by
`release`. It does not reserve a later release or prove borrow/root liveness.
A scalar return may validate, copy its result, and release only while retaining
exclusive ownership of the segment and mark, without a safepoint, callback, or
intervening mutation. The release operation validates again through the same
routine before its stores. Native call binding and the whole-call-chain spill
bound must include this additional resolved Nupp leaf.

`reset(segment)` succeeds only with no active reservation and preserves the
issuance counter. Release and reset require every result copy, cleanup, live
borrow, and root into the discarded span to have finished; the top-token check
cannot establish that lifetime proof. Suspending a frame retains its mark and
segment. Reused payload bytes are not promised to be zero: Nupp initializes all
live fields before publication. A resident mark must remain below the cursor that
release restores; its parent storage stays live until the child has been released.

Correctness probes must cover exact fits, padding, zero/invalid alignment,
address and size overflow, serial exhaustion, failure atomicity including the
output mark, non-LIFO and stale copied marks, payload reuse, reset with live
reservations, and pointers remaining stable while nested reservations exist.
The service is accepted only after its checked graph runs through the owned
backend on guarded native storage. Frozen compiler execution is a build step,
not the service oracle. This bounded service does not claim calls, segment growth,
suspension, or collector integration.

### Entry helper capacity

The standalone entry keeps a 64 KiB default scratch capacity. Producers may
request an explicit bounded capacity in 64 KiB units, up to 1 MiB, before
selection publication. The emitted entry checks that exact advertised capacity,
and the linker proves the complete helper chain fits after the entry regions.
The frame-service stress probe requests 128 KiB because its zero-register
allocation needs 59,744 helper bytes plus the entry regions. This is fixture
capacity, not guest segment growth or a change to the production default.
Undersized mappings, invalid capacity requests and over-budget chains refuse;
Nupp metadata remains the authority for every extent.

### Logical call preparation

The next call implementation keeps frame metadata, windows and spills in one
stable arena reservation. A frame retains predecessor, checked function/body
identity, resumable PC, closure root, typed window extents/root descriptor,
caller result destination, cleanup state, and saved frame/data/spill marks.
Counts are checked before size arithmetic; tagged slots start as NIL before
publication, and raw windows are excluded from tracing.

The parent retains its child's reservation mark in already-live metadata.
The bounded segment API therefore permits mark storage wholly below the current
cursor, while rejecting overlap with the new reservation or descriptor. Marks
carry monotonically issued tokens; reset does not rewind issuance. Active mark
storage requires an exclusive borrow. Token validation detects bad order,
double release and stale replay, but cannot replace lifetime proof for roots,
results, borrows or cleanups. Segment growth/attachment remains separate work;
a bounded reservation is not acceptance of recursive workloads.

A call validates target/signature, argument/result bounds, frame budget and
capacity before changing the active frame. It saves the caller continuation,
initializes the unpublished child, copies arguments/nil-fills, then publishes
callee/root extents together. Refusal leaves the caller active. A scalar return
captures the result before retiring the callee, writes the caller-owned result
destination, restores marks and resumes its saved PC. Cleanups, protected errors,
varargs and result packs retain explicit state; the first fixed-arity slice must
refuse unsupported forms rather than claim them.

The bounded service proof uses an entry-lifetime helper spill region disjoint
from the logical reservations it retires. Its actual extent comes from owned
code generation and the complete helper call chain. A return/abort helper must
not release memory containing its own live spills or return control. Binding
the real entry, canonical Call/Ret, collector maps and future compiled-frame
spills remains explicit integration work; a service fixture does not close it.

The original recursive local fib has a captured cell, not a proven static raw
call target. Preserve Nil → cell → closure capturing the cell → SetCell. Resolve
the actual callee value at a dynamic call; a CallK function-id hint is not enough
to ignore that value. Heap objects and root publication are required before this
source counts as a passing workload.

### Root entry and frame transport

The final handler convention carries six actual source arguments: PC, tagged
window, integer window, float window, context, and logical Frame. The dispatch
table is an explicit immutable Nupp context field, independent of the frame.
Tail dispatch forwards all six arguments and derives the table from context.
Do not infer a frame by subtracting a fixed header size from its value window.
Accepted `d2ebf5fd0` composes six-argument shim/machine/tail transport and passes
native output, C ABI, forced-spill, shared and pinned fixpoint checks. The old
diagnostic header stays separate from its value window. The dedicated root-entry
path constructs the actual Nupp Frame and never reinterprets prototype bytes.

Ordinary internal helpers may clobber allocatable registers. Frame/context
values needed afterward use the owned allocator's liveness and spill contract;
no protocol trusts x5 or a private extra argument to survive a helper call.
The reserved x19–x23 roles remain unchanged. The C boundary alone uses native
stack storage; guest call depth is represented by logical arena reservations.

Bounded scalar root entry and completion pass normal/forced-spill native proofs
at `d2ebf5fd0`. Checked whole-program loader binding and managed-root publication
remain pending. Root metadata,
result storage and reservation marks must outlive the root reservation; refusal
must precede active publication. All mutable entry storage, helper spills and
logical frame regions must remain disjoint from immutable code and checked
metadata. Entry must bind actual code/window extents, publish initialized root
ranges last, synchronize CODE_START with every active frame transition, and
retain a completed tagged result as a root before retiring its frame. The bridge
continues to transport opaque input/output; these policies belong to Nupp.

The entry sequence uses State.active as the sole current-frame authority:

1. `beginRoot` validates disjoint metadata/code, control/result storage, logical
   pool and actual helper spans; initializes the entry-owned result to NIL,
   count zero and incomplete; reserves through an entry-resident mark; uses the
   shared frame initializer; publishes depth one and active last.
2. `bindActive` derives code, PC and windows from that active Frame and updates
   CODE_START before tail transfer. Publish/return, binding and tail transfer
   form one no-safepoint sequence. A reserved register is not an independent
   source of frame identity.
3. Canonical Ret selects the result once. `finishRoot` validates the active root,
   reservation and result destination before copying to entry-owned rooted
   storage and setting an explicit completion flag. Status zero alone does not
   mean a guest program completed.
4. `retireRoot` releases the entry-resident root mark after result handoff is
   safe. Root and completed result remain roots until that explicit handoff.

The bounded root service sequence has native acceptance at `d2ebf5fd0`;
canonical guest Call/Ret, checked loader binding and managed-root publication
remain pending. Unsupported parameter/result forms remain refused in the first
bounded slice. The old physical Call/Ret services are factored/replaced behind
canonical opcode selection; no separate CoreCall/CoreRet decoder is introduced.

### Persistent graph and bounded loader

Choice, October 28: retain one semantic graph and one checked-source frontend.
The first native loader uses bounded raw sections and scratch storage before
general managed metadata tables exist. Its physical verifier and derivation
share generated canonical operation/signature contracts with the compiler graph;
this does not create another IR or CST lowering. Checked source evidence stays
with compilation. Persist semantic owner, signature and effect references, never
checker objects or invented checker identities.
A nil result type is not a void ABI. Preserve `return` with no produced value
separately from `return nil` with one tagged NIL, even when a fixed caller pads
both to a single NIL destination. Return arity remains explicit in the graph.

The initial profile is the source-derived acyclic initializer creating a genuine
zero-capture function handle and invoking it with Boolean/NIL values.
Its first executable admission requires `term.value` on every reachable return,
including the initializer: exactly one value is produced. Host persistence still
retains absent-value returns, but native execution must initially refuse RetNil.
`Frame.resultCount` describes the wanted destination; `State.lastResultCount`
records produced count only with successful return context, and
`RootControl.count` is coupled with completion phase. Supporting zero-produced
success later needs separate padding/count and completed-zero retirement/handoff
contracts; neither returnScalar(NIL) nor abortActive substitutes for it. Retain the
complete immutable catalog and graph for the run; this is not code-owner
reclamation acceptance. Zero-capture creation retains fresh evaluation identity,
using a distinct instance handle rather than the logical target ID (see `values.md`). Reject unsupported operations/capabilities, captures,
physical pointers, foreign/protected/suspending calls, unknown effects and
variadic signatures before publication. Literal/const refinements in owner
signatures must be retained or refused, never widened silently to Boolean/NIL.
Recompute effects for admitted operations
and acyclic calls instead of trusting serialized flags.

The raw verifier checks bounded extents/work, unique SSA definitions, closed-block
availability, value classes, slot occupancy, edge arguments and dedicated invoke
continuations. Loader-derived bytecode is authoritative. Cached bytecode may be
omitted initially; if present, compare its complete bytes, slot and PC mappings
with fresh derivation before publication. Derived-JIT consumers receive the same
validated immutable graph/catalog owner used by execution.

Rejected alternatives: first rewriting all graph algorithms behind accessor
views would change heterogeneous table indexing, closures, sorting, mutation and
result construction across native and guest profiles. First implementing managed
metadata tables needs strings, table execution, generic calls and roots in
addition to allocation, expanding the dependency chain before the first real
call. Neither is required now. The explicit execution-order adjustment is bounded
raw metadata loading before general managed tables/heap.

The cost is two physical implementations of admitted verification and derivation
rules. Generate immutable descriptors from canonical definitions, not image
claims or a second handwritten opcode list. Require exact compiler/native
agreement for every admitted operation and CFG case, including parallel-copy
cycles, malformed graph mutations and rejected capabilities. New invoke
derivation needs its explicit final-core contract because current `graph.lower`
refuses it. These are pending acceptance gates, not an implemented loader.

- [x] Normalize persistent semantic contracts while preserving checked-source
  authentication at compilation (`98fbecef1`, 85 unique focused cases). Complete
  detached graph/catalog data and generated descriptors only; no encoded wire or
  runtime authority is established. Composed shared/fixpoint acceptance passes at `62574fad3` (2,248 tests, zero skips).
- [x] Encode/decode the versioned full-graph Boolean/NIL acyclic profile at
  `96ec261f1` (102 focused cases, including 17 codec cases). Numeric contracts
  remain separate from checker objects. Complete semantic round trips and bounded
  malformed section/extent/contract refusals pass. Composed shared/cold-fixpoint
  acceptance passes at `cc9cdad74` (2,265 tests, zero skips).
- [x] Native-prove raw header/directory admission at `341565cd1`: 348 native cases,
  six ABI/canary replays and ten short-region refusals pass in normal/spill modes.
  Generated canonical descriptors, exact borrowed lengths, byte-safe unpadded
  tails and phase-last 480-byte publication are proved; all 33 codec/contract
  cases pass and fixture bytes are unchanged. Receipt
  `native/core/receipts/raw-header-2026-10-29.json`. This establishes directory
  admission only, before full raw semantics and byte derivation.
- [x] Generate canonical physical roles at `bb69b2512`: owned singleton/span
  roles, shared strings, optional NONE references and canonical enum sources.
  Operation identities still come from canonical graph signatures.
- [x] Generate numeric-reference and catalog/contract relationship metadata at
  `4e2d3857e`; phase-4 scalar/provenance policy follows at `877ecbe64`.
- [x] Native-prove fixed-row zero/high-limb checks, bounded global references,
  exhaustive owned spans and exact string partition/uniqueness at `bb69b2512`: all
  45 focused tests, 101 host fixtures, 200 native cases, six ABI/canary replays and
  ten short-region refusals pass. Receipt `native/core/receipts/raw-shape-2026-10-29.json`.
  Bound workspace before writes: a used-bit map over at most one million rows
  and two uint64 string-ID arrays. Use aligned 64-bit stores for both the map
  and IDs within the current owned sink: at most 656 bytes of fixed storage,
  128 KiB of map and 16 MiB of ID arrays. Narrow-store lowering is not a
  prerequisite for admission. Preserve separate raw-record and decoded
  expansion budgets; charge every string reference's length, including repeated
  references to the same interned bytes, against decoded string expansion.
  Keep scratch disjoint from borrowed input, output and actual helper storage.
  A deterministic bottom-up string merge sort
  needs explicit byte-comparison and index-work bounds, not unbounded probing.
  This gate grants row-view validity only, never executable authority.
- [x] Native-prove catalog/graph/signature identity at `4e2d3857e`, initializer and lexical
  ownership, invoke-contract membership/targets, recomputed conservative effects
  and catalog call acyclicity. Compare against an extracted host pre-SSA boundary;
  shared signatures remain valid, while unused signatures and reused contracts
  refuse. Positional owner/graph IDs avoid maps. Bound contract/callsite bitmaps,
  256-owner adjacency, indegrees and queue to 274,464 bytes plus descriptor/control,
  with linear row traversal and at most 65,536 DAG adjacency checks. This is
  metadata validity only; intentionally invalid SSA may still pass this stage.
  Catalog diagnostics run through bounded raw shape/decoding and relation checks.
  Host semantic admission retains its decoded tree/text gate; native phase 4
  charges the same schema/key/enum/repeated-text costs at `877ecbe64`. Row-claim
  and raw string-reference limits remain separate.
- [x] Implement local SSA/slot/continuation validation and scalar/callee provenance
  at `877ecbe64`, with the detailed acceptance below.
- [ ] Implement authoritative native byte derivation and encoded operand/window
  capacities; checked-source build-tool derivation remains a separate route.
- [ ] Prove contract/derivation agreement and adversarial refusal cases.
- [x] Bind actual catalog handles, final frame transfers, catalog-aware root
  entry, call charging and nested-failure retirement; execute the source-created
  zero-capture call through canonical guest Call/Ret.

### Raw directory admission boundary

The next native slice validates only the wire header and section directory. It
publishes a 480-byte borrowed descriptor: six uint64 header words (phase, data
address, exact length, entry, section count, reserved), then 18 address/count/byte
triples. Fresh zeroed output is separate from input, logical pool and helper
storage. Mapped storage, immutable input across both passes and exclusive output
are caller preconditions; arithmetic checks cannot establish mapping authority.

The eight-scalar leaf receives data/length, output/length, pool/length and
helper/length. Validate all spans before access, then header, exact directory,
aggregate limits, schema-policy row and alignment padding before any store.
A no-fail second pass publishes retained spans and writes phase last. The final
bytes section is unpadded: use byte loads at tails, never round a borrowed length
up to page size. Signed load32 becomes uint32 through word conversion and mask.
No graph references, SSA, callee, bytecode or execution authority follows.

Generate native constants/lookup policy from the exact `coregraphschema.wire()`
value and check that generated Nupp source. Do not maintain another opcode or
section-policy table. A dedicated test-only C shim passes the bridge packet's
actual data address/length, establishes the helper arena and preserves the C ABI;
leave the existing diagnostic shim's program-data format unchanged. Audit its
short-region guard expectations explicitly rather than assuming identical
transport/result refusal behavior. No new Rust support is required.

### Call integration

Use the resolved callee's actual owner, body and signature for frame
entry. Bind call and result windows to that identity before dispatch.
Copies, aliases, extra arguments and missing results preserve the
language's evaluation order and roots across allocation or suspension.

Validate root ranges, allowed windows and physical layouts together.
For raw inputs, refuse malformed layout metadata and stale addresses
before publishing results. Retain normal and forced-spill coverage,
including short output storage, invalid references and a clean
unwind at each failure boundary. The
[native runtime acceptance](../../done/runtime/native-core-landing.md#native-runtime-landing)
records whole-runtime coverage.

### Scalar cursor bounds

A guard for cursor plus an offset can authorize a span read only when
the sum also fits its checked integer width. Use the same requirement
for any vector or masked route that relies on a shared cursor proof.

## Tasks

- [ ] `frame-admission-boundaries` Verify independent admission and publication boundaries (**PARALLEL**)
  - [ ] `plan-f469bfb4e21f9bc196` Verify raw instruction admission capacities
    - Keep trusted checked-source derivation separate from raw loading. Exercise malformed operands, register windows and bounded output before publication.
  - [ ] `plan-4cd59971a5494f3d11` Validate native derivation and publication
    - Keep executable catalog lifetime tied to validated views, exact output size and accepted entry identity.
- [ ] `plan-6bafcbf90870b1c2c4` Verify agreement between admission and execution
  - Use normal and forced-spill guests for accepted boundaries and adversarial refusals. Cover wrapped offsets in any scalar cursor calculation used to prove a span access. Preserve observable output on a refusal.

## Completed work

<details>
<summary>Earlier completion records</summary>

These tasks were marked complete before the toolkit migration. Their IDs
and acceptance criteria are kept with the spec.

- [x] `plan-bf4a7c6b20b48946cf` Normalize persistent semantic contracts while preserving checked-source
  - Normalize persistent semantic contracts while preserving checked-source authentication at compilation (`98fbecef1`, 85 unique focused cases). Complete detached graph/catalog data and generated descriptors only; no encoded wire or runtime authority is established. Composed shared/fixpoint acceptance passes at `62574fad3` (2,248 tests, zero skips).

- [x] `plan-b9b7e24196e6edeb5c` Encode/decode the versioned full-graph Boolean/NIL acyclic profile at
  - Encode/decode the versioned full-graph Boolean/NIL acyclic profile at `96ec261f1` (102 focused cases, including 17 codec cases). Numeric contracts remain separate from checker objects. Complete semantic round trips and bounded malformed section/extent/contract refusals pass. Composed shared/cold-fixpoint acceptance passes at `cc9cdad74` (2,265 tests, zero skips).

- [x] `plan-8303548a263899ec25` Native-prove raw header/directory admission at 341565cd1: 348 native cases,
  - Native-prove raw header/directory admission at `341565cd1`: 348 native cases, six ABI/canary replays and ten short-region refusals pass in normal/spill modes. Generated canonical descriptors, exact borrowed lengths, byte-safe unpadded tails and phase-last 480-byte publication are proved; all 33 codec/contract cases pass and fixture bytes are unchanged. Receipt `native/core/receipts/raw-header-2026-10-29.json`. This establishes directory admission only, before full raw semantics and byte derivation.

- [x] `plan-09f6bb7b7fcd4be6fa` Generate canonical physical roles at bb69b2512: owned singleton/span
- [x] `plan-6708f40302f232bafe` Generate numeric-reference and catalog/contract relationship metadata at
  - Generate numeric-reference and catalog/contract relationship metadata at `4e2d3857e`; phase-4 scalar/provenance policy follows at `877ecbe64`.

- [x] `plan-409b3dfa3f1f543679` Native-prove fixed-row zero/high-limb checks, bounded global references,
- [x] `plan-59735f2bd5ebcc811b` Native-prove catalog/graph/signature identity at 4e2d3857e, initializer and lexical
  - Native-prove catalog/graph/signature identity at `4e2d3857e`, initializer and lexical ownership, invoke-contract membership/targets, recomputed conservative effects and catalog call acyclicity. Compare against an extracted host pre-SSA boundary; shared signatures remain valid, while unused signatures and reused contracts refuse. Positional owner/graph IDs avoid maps. Bound contract/callsite bitmaps, 256-owner adjacency, indegrees and queue to 274,464 bytes plus descriptor/control, with linear row traversal and at most 65,536 DAG adjacency checks. This is metadata validity only; intentionally invalid SSA may still pass this stage. Catalog diagnostics run through bounded raw shape/decoding and relation checks. Host semantic admission retains its decoded tree/text gate; native phase 4 charges the same schema/key/enum/repeated-text costs at `877ecbe64`. Row-claim and raw string-reference limits remain separate.

- [x] `plan-abf18c65d38033921f` Implement local SSA/slot/continuation validation and scalar/callee provenance
  - Implement local SSA/slot/continuation validation and scalar/callee provenance at `877ecbe64`, with the detailed acceptance below.

- [x] `plan-766731e1213f86fe5f` Bind actual catalog handles, final frame transfers, catalog-aware root
  - Bind actual catalog handles, final frame transfers, catalog-aware root entry, call charging and nested-failure retirement; execute the source-created zero-capture call through canonical guest Call/Ret.

- [x] `plan-a3641950f46962c10f` Create the sealed checked-source session at 18f088f05 (154 focused cases,
  - Create the sealed checked-source session at `18f088f05` (154 focused cases, ten new identity/seal cases): one incremental checked unit, retained owner CSTs/signatures and actual export value/type definitions, plus one target context. Re-parsed same-name State/Frame layouts cannot authorize final services. Seal actual checker-used module, declaration-index and external input bytes, including absent inputs; revalidate at graph transaction boundaries. Reject extra issued option keys and metatables. The CST/type objects are trusted immutable borrows, not an authenticated arbitrary mutable syntax graph.

- [x] `plan-5bfc81c1d2e170c110` Compose native header and checked-session changes at 6a2eecfc8:
  - Compose native header and checked-session changes at `6a2eecfc8`: 2,265 shared tests in 137 suites, zero skips, and pinned source-cold three-stage fixpoint pass. Receipt `native/core/receipts/header-session-integration-2026-10-29.json`.

- [x] `plan-5af3a16f8dfa55eb6c` Prove the closed checked-source frame diagnostic at fa6b8675a: canonical
  - Prove the closed checked-source frame diagnostic at `fa6b8675a`: canonical setup/publish/access bodies, guarded success, refreshed windows/PC/CODE_START, exact issuer context and authenticated selection/linking pass normal/spill. All 17 dataflow and 18 provenance refusals pass per mode, including loaded/stale aliases, forged allocator/context and issued-Code downgrade. Two ABI/canary checks and ten short-region refusals pass; high-waters 11,856/28,992 fit 65,536. Receipt `native/core/receipts/final-frame-contract-2026-10-29.json` preserves the exact earlier 209-test scope and final native proof. Identity establishes which reviewed body ran; it is not an automatic store-semantics proof.

- [x] `plan-e68af01e35e85fccbd` Accept physical-row/final-frame composition at 7cff283da (source
  - Accept physical-row/final-frame composition at `7cff283da` (source `fa6b8675a`): 2,277 shared tests in 138 suites, zero skips, and pinned cold three-stage byte-identical fixpoint. All 1,378 source files and installed compiler hashes remain unchanged. Receipt `native/core/receipts/row-frame-integration-2026-10-29.json`.

- [x] `plan-5b9473a054876fca62` Prove the separate closed returnScalar diagnostic at aaad609a9
  - Prove the separate closed returnScalar diagnostic at `aaad609a9` (component `0f8284908`): eight return outputs/ABI checks, 40 short refusals, 16 dataflow/18 provenance refusals per selection. Both guards, arena release, original root/control/code/serial/count0 and State produced count1 are verified. Existing publish bundles remain byte-identical. Root verified 193 artifacts and 1,162 frozen sources. Receipt `native/core/receipts/return-contract-2026-10-29.json`. This is the earlier diagnostic receipt; see the [accepted runtime validation](../../done/runtime/native-core-landing.md#native-runtime-landing) for actual guest execution.

- [x] `plan-0bc7dd03e294a6615b` Accept combined catalog/return composition at abb6c7ef5 (source
  - Accept combined catalog/return composition at `abb6c7ef5` (source `aaad609a9`): 2,288 tests/139 suites/zero skips and pinned cold three-stage byte identity; all 1,393 source hashes and installed compiler unchanged. Receipt `native/core/receipts/catalog-return-integration-2026-10-29.json`.

- [x] `plan-9760be3cfa342a3527` Prove raw catalog relationships at 4e2d3857e: 56 focused cases,
- [x] `plan-5363e957124ffa3c35` Complete bounded native SSA/scalar provenance and exact semantic-tree
  - Complete bounded native SSA/scalar provenance and exact semantic-tree budgets, including absent/discarded results and parameter-slot exceptions. Composed shared/cold acceptance and receipts: [native runtime validation](nupp-native-runtime/nupp-native-runtime.md#post-landing-validation). Persistent admission grants no executable or runtime lifetime authority.

- [x] `plan-0e7f532c5f4d0aed2b` Admit Boolean source branches through the common walker and execute branch/call joins
  - Admit Boolean source branches through the common walker and execute branch/call joins. Track the live implementation and proof in the [execution account](nupp-native-runtime/nupp-native-runtime.md#post-landing-validation).

- [x] `plan-a1e10e74f15f5766a1` Generalize the closed binder to actual canonical entry/CallK/Ret and failure
  - Generalize the closed binder to actual canonical entry/CallK/Ret and failure cleanup, with entry-supplied State/root/serial authority and retained catalog ownership. The diagnostic factory alone does not grant those production facts.

- [x] `plan-2752811149f353285d` Enforce one-produced return admission for the first executable profile;
  - Enforce one-produced return admission for the first executable profile; retain zero-return persistence and defer successful-zero result/padding support.

- [x] `plan-25616ea7faba1b0d9f` Generalize root entry from one FunctionInfo/WindowPlan and depth one to
- [x] `plan-e1dfb7c1cbee2629c6` Define final graph invoke derivation: stage actual callee and evaluated
  - Define final graph invoke derivation: stage actual callee and evaluated arguments into a fresh disjoint tagged window, emit canonical CallK, then use a result/live-through parallel-copy stub for the dedicated continuation. Include discarded result scratch, duplicates, overlap and copy cycles. Bound actual encoded register/window operands, including staging/copy scratch and instruction/PC translation extents, before executable publication. Canonical CallK byte 3 treats 64/128 as append flags, so the first fixed-call profile admits at most 63 arguments and exactly one result. Keep the persistent signature/argument cap 239; executable admission is deliberately narrower. A persisted graph may be semantically valid yet exceed this first bytecode profile's operand capacities; execution admission must explicitly refuse it. Frozen v5 and the old bounded fromBlocks consumer continue refusing invoke.

- [x] `plan-aec30023c25d1201ed` Add checked active-frame transition/access contracts and owner-matched dispatch PC verification
  - Add checked active-frame transition/access contracts and owner-matched dispatch PC verification. Refresh State.active-derived windows, resume PC and CODE_START after transitions; preserve original root/serial independently.

- [x] `plan-161210d4d3d1cdf775` Bind canonical CallK to one charge/cancellation check, actual fresh-instance
  - Bind canonical CallK to one charge/cancellation check, actual fresh-instance lookup and owner/signature/effect/window checks before FunctionInfo access, then prepareFixed/publish. Abort unpublished preparation on failure. Bind Ret to returnScalar or finishRoot with selected result, original root and serial.

- [x] `plan-0d25fdea47ccba5fb5` Native-prove abortActive at e38c66e73: no-result child retirement,
- [x] `plan-240957aca747070d17` Integrate that service into real deepest-first canonical failure unwind before abortRoot
  - Integrate that service into real deepest-first canonical failure unwind before abortRoot. No result writes or returnScalar(NIL); cleanup progresses with exhausted budget/cancel, preserves failing body/PC and retains storage if retirement refuses. Authenticate the actual RootControl state/frame/mark serial against the original entry token before mutating any descendant; a stale completion must leave a newer activation and its children unchanged. Bound traversal by verified depth; never reset silently. A late start refusal can consume fresh catalog/registry/arena storage and World ID ranges; retain that storage and never reset it for retry. A root retired before registry retirement refuses is also retained, with output suppressed.

- [x] `plan-9726aba3e4f5c8f15d` Expand the root shim's current one-word dispatch table
  - Expand the root shim's current one-word dispatch table. Save the original root/serial outside the frame pool before using any active-frame cache; root completion must not accidentally receive the latest child frame.

</details>
