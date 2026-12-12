---
category: Runtime
projected: true
---

# Core collector

## Design

The [shipped collector](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/vm/collector.nupp) implements generational minor collections and remembered cards. The early service cuts below are historical. Keep deterministic roots, retirement and weak-mode fixtures as current follow-ups.

Choice, October 28: begin with the existing Nupp nonmoving mark/sweep allocator
and collector pieces, using Nupp-owned object descriptors and visitor logic.
Generational collection is decided (owner, October 28) and is designed in
from the start, because it shapes the write barrier: non-moving, as Lua 5.4's
generational mode is, with age bits in object headers marking young and old.
Minor collections trace young objects plus the recorded old-to-young edges.
Large old tables carry a side card bitset (one bit per card of slots, over the
array part and the hash bucket array) set by the same barrier, so minor
collections rescan only dirty cards. Frozen tables are permanently old and
need no barrier. No copying nursery and no moving policy. Correctness comes
first: full collections and collect-at-every-allocation pass before minor
collections are enabled; tuning follows allocation elimination's
measurements. Reference width stays a layout detail so 32-bit compressed
references can be evaluated in the performance phase. The first raw-integer programs have
no guest heap and do not claim collector acceptance.

The collector enumerates roots from live task/frame ranges, module and code
owners, scheduler queues, closure cells, pending operations, and explicit
foreign handles. Descriptors distinguish tagged fields and owner-bearing views
from raw numeric bytes. Frame and task arenas are roots, not individually
collected objects. Frame stores require no heap barrier: rescan their roots
before completing marking. Heap mutations use the existing Nupp shading/
barrier discipline so a new black-to-white edge cannot escape the cycle.

Marking, weak-key/weak-value handling, ephemeron reachability, finalization and
sweeping retain their required ordering. Object layout visitors are shared
with transfer and snapshot traversal while each operation applies its own
resource policy. Payload storage has a clear owner; a view retains that owner.
Unmapping/resetting scoped memory is forbidden while a root, borrow, cleanup,
or pending operation may still reference it. The native bridge releases its
scratch mapping when a call returns, including failure. Heap entry metadata,
root registrations, service scopes, helper storage and retained descriptor
bytes therefore belong to an independently owned mapping. A failed entry
retains that mapping intact. Final release runs with status output and helper
storage outside the mapping being released. Accounting distinguishes live
managed bytes, committed arena pages, executable mappings, and process RSS.

Workers have isolated heaps. A worker transfer reconstructs identity/sharing
within the destination heap; it does not create cross-heap raw pointers.
Foreign borrowing pins the owner's lifetime and cannot silently allow growth,
release or reset beneath the borrowed region. Typed storage remains nonmoving.
Allocation failure returns through Nupp's defined error path, with partially
initialized objects unreachable or safely traceable before publication.

Rejected alternatives: a copying nursery would require pointer,
interior-reference, FFI and persistence audits; the non-moving generational
design avoids all of them.
Reference counting alone cannot preserve cycles/ephemerons. A Rust collector
hidden behind an opaque handle retains the policy being removed. Treating all
64-bit words as conservative roots retains integers as false pointers and loses
precise lifetime control.

Performance reasoning: carry tested Nupp algorithms forward, keep typed bytes
out of the trace, and reclaim scoped objects without collecting them. A
nonmoving policy avoids relocation traffic and stabilizes borrowed storage;
its fragmentation/pause tradeoff remains measurable after the flip. Before
claiming heap correctness, run collect-at-every-allocation, cycles/weak tables,
barrier mutation, cancellation roots, shared views, allocation failures,
worker transfers, and bounded-retention tests. Smoke timings gate nothing.

Source of requirements: runtime contracts 4, allocation elimination A6-A7, and the existing Nupp heap/collector/weak/visitor modules.

### Cell and closure heap gates

The first heap integration reuses the existing Nupp allocator, cell/closure
constructors, child visitor, shading/barrier and mark/sweep algorithms. Where
retained, `nupp.runtime.vm.heap.Header` remains the single physical definition:
size and offsets come from Nupp `sizeof`/`fieldOffset`, never a duplicate header
created to match Rust. Existing kind, color, size-class, epoch, bounded size,
function identity and payload-pointer/count fields have concrete runtime roles;
those roles and their limits must be checked in the final core.

These gates remain open:

- Validate the mapped object-address extent against the 48-bit tagged payload
  before publication, including every possible object start. The current
  `heap.objectValue` merely ORs the address into the tag; that is insufficient.
- Replace the old collector frame-root adapter, which decodes a 32-byte header
  and packed caller/vararg words, with the final Nupp frame/window descriptors.
  Trace tagged ranges, closure/cell owners, module/code owners and handles;
  exclude raw numeric windows and arena spills. Retain the rescan before sweep.
- Add generic checked physical-field access and the pointer/boolean/nil service
  signatures needed by the existing Nupp heap and collector. Resolved scalar
  internal calls alone do not make these modules lowerable. Do not add copied
  guest opcode semantics or bind the old Rust allocation/barrier helpers.
- Run a real cell-to-closure cycle on the owned backend with collection at every
  allocation. Keep it rooted across calls, mutate a black cell to a white child,
  then drop roots and prove exact reclamation and reuse. Test constructor input
  roots, partially initialized object safety, allocation failure and gray/root
  backing growth failure. Explicit collection runs the collector; it is never
  a placeholder that reports success without doing the work.
- Before backed object kinds are accepted, replace the current released-object
  host teardown with Nupp-owned backing release/finalization actions. Keep weak
  propagation/clearing and sweep ordering intact.

Map, unmap and page size are the existing bridge primitives needed here. The
old arena reset's page-advice call is not a requirement for first heap correctness
and must not silently introduce another bridge import. A bounded recursive
fixture may use sufficient frame capacity with checked exhaustion; general task
stacks still require stable growth. The heap probe alone does not establish
calls, closure invocation, numeric services or the six workload results.

### Final Frame range publication

The source-only adapter uses the existing collector's registered `(base, words)`
pairs in `Heap.ranges`. It does not register final frames as legacy `Task`
records or decode packed frame headers. Publication requires `Heap.tasks.count`
to be zero and retains its descriptor identity. The allocating-service scope
exclusively forbids legacy task registration; closing rechecks this invariant.
The unchanged collector must never enter its packed task walker for this core.
The source adapter is composed in the integration branch and passes the
combined source check. It has no production caller yet; combined cell/closure
collection-at-every-allocation acceptance remains pending.

The entry owner provisions root-vector capacity before guest execution. A
publication refuses insufficient capacity without growing the vector or
collecting. It validates final `State`/`Frame` links and the original
`RootControl` reservation serial, fills only spare descriptor words, then
publishes the vector count last. Existing caller registrations remain intact.
Each scope retains the exact heap/vector identity, prior and published counts,
and a nonwrapping serial; closing requires its current token and exact top
count. Nested scopes restore the caller's count. A failed close retains every
registration and its backing lifetime.

The frame service emits ranges for each initialized tagged window and each
`closureRoot`, including the active frame, waiting ancestors and a fully
prepared child. A pending root result lives in `RootControl.value`, outside the
retired pool, and remains a root after retirement until entry transfers it.
Raw integer, float and vector windows, frame metadata, and helper spills are
not scanned. Traversal is bounded by the supplied descriptor capacity, State
depth, and checked reservation links. Partial frame initialization is still a
no-safepoint interval and cannot be published.

Constructor inputs use a separate caller-retained tagged range, initialized
before publication. A retained `Result` contains one initially NIL root slot,
an exact zero-or-one produced count, and a completion flag. Zero produced
values remain distinct from one produced NIL. Inputs stay rooted across
allocation; the returned object is stored in the registered result slot before
any subsequent safepoint. Result storage is outside the retiring frame pool
and helper spills and transfers into another registered root before closing
and any later collection. A refusal leaves the prior roots active and does not authorize an
allocation retry without roots. Allocation failure and cancellation unwind
only after successful LIFO unpublication; failure preserves backing storage.

Publication, collection, and closing have exclusive access to the root vector
and frame topology. While a scope is active, tagged contents may change but
frames cannot be prepared, published, returned, aborted or retired, nor may
other root APIs grow or replace its vector. Nested adapter scopes are allowed;
all referents and descriptor backing outlive them. Entry performs a fresh
publication at every allocating or collecting boundary. Pointer arithmetic
checks do not establish mappings; callers lend the actual mapped extents and
immutable frame metadata. This adapter grants no borrow or safepoint permission
to compiled helpers by itself.

The bounded run still retains code/catalog owners through entry lifetime.
Scanning `closureRoot` as a tagged word does not add general `TAG_FUNC` owner
tracing; that collector and reclamation contract remains open.

### Physical local cursor storage

The existing collector constructs child, object-walk and weak-clear cursors as
fixed scalar structs, then takes their addresses for borrowed helper calls. The
source-only lowering cut retains these algorithms and their checked nominal
layouts. It adds `NativeLocal` to the same semantic graph, carrying a private
checked construction contract, and uses existing MIR stack slots and
`stack_addr` in the helper spill arena. It does not allocate a heap object or
use the native control stack.

The initial subset admits entry-region construction of fixed scalar fields,
with bounded target size and alignment. Checked `recordFields` determine
initializer evaluation and field order; scalar inputs are evaluated left to
right before the private storage is zeroed and initialized, then the completed
local is bound. Its address cannot be observed during initialization. Managed
fields, embedded aggregate copies, captures, repeated allocation sites and
escaping returns or plain-pointer calls refuse. Exact same-struct address casts
retain private local origin through graph edges. A borrowed call additionally
requires the sealed checked formal-borrow contract; a raw pointer cast or an
unsafe marker does not supply that permission.

Helper storage lives through nested INTERNAL calls and is included in linked
whole-chain arena bounds. It contains no automatically scanned managed roots;
any tagged scalar carried by a cursor follows the allocating-service root
contract separately. Acceptance remains the actual cell/closure collector
vertical cut, including initialized narrow fields and refusal/escape cases.

### Checked collector operations

Keep nullable allocation results, pointee types and ownership facts
through lowering. Check allocation size and page rounding before
changing the heap. A failed mapping or backing-array growth leaves
the old storage readable and owned by the original heap.
Retained parameter and result types grant no borrowed or nullable
access, and a zero-result call never gets a made-up scalar result.
A root or range descriptor becomes visible only after its bounds
and layout are valid.

Trace closure cells and code owners across allocations. Keep tests
for root publication, failure before commit, signed and unsigned
field access, and normal and forced spilling. A bounded leaf proof
alone gives no guarantee about collection during a managed call.

### Managed allocation return interval

Source review, October 29: a borrowed Heap retains allocator metadata, not a
managed Header. Keep the existing refusal for ordinary raw pointer results from
borrowed parameters and the Arena/Pool dependent-return contract. Allocation
needs a distinct compiler-issued contract for the actual checked allocator
owners, Header declaration, call occurrence and Heap operand.

The returned Header may cross `heap.allocRaw` and `collector.allocate` only
through a verified interval with no intervening collection, allocation,
callback or ownership teardown. `allocate` collects before `allocRaw`; the
latter does not collect. Extend the existing graph return-tail proof rather
than treating every Header pointer as safe. Preserve exact source rows,
alias/edge transport, failure nonconsumption and verification after pruning.

The caller publishes frame/input ranges and a fresh NIL Result before entering
the allocating service. The returned object must be initialized and placed in
that exact registered result slot before the next safepoint. Bind the scope,
serial and Heap identity; helper spills and retiring frames cannot hold this
root. `frameroots.storeResult` stores a tagged word but does not establish its
allocation provenance. Refusal retains existing roots and backing owners.

Start with cell and closure construction. `allocRaw` reuses payload bytes and
sets `auxLen` to zero. The cell/closure visitor sees no children until the
constructor publishes the initialized length; table, record, slice and iterator
visitors can inspect payload even with zero length. Consequently this initial
contract must not grant every object kind traceability. Connect the actual
`collector.initialized` and `collector.barrier` owners to the workload service
catalog, retaining the no-safepoint initialization interval.

The first caller uses the existing sequence: `frameroots.publish`,
`collector.allocate(CELL, sizeof(CellBody))`, `objectconstruct.cellInitialize`,
`collector.initialized`, `heap.objectValue`, then `frameroots.storeResult`.
Build it and the required final-frame/root helpers in the same checked service
unit and graph factory. Initializer writes require proof that their destination
is the fresh object; the conservative root-mutation effect alone grants nothing.
Reuse this contract for closure construction with rooted captures and retained
code identity once the cell case passes.

The CELL input must carry live ownership in the same Heap, not merely a valid
object tag in a registered range. `rootCandidate` tolerates stale or foreign
bits; `initialized` reaches `shadeValue`, which dereferences owned children.
Add dead-slot and foreign-Heap input refusals to the constructor contract.

Gray-stack failure needs an explicit transaction rule before this caller runs.
`marking.shadeValue` currently colors a child GRAY before `heap.grayPush`, whose
pool growth can fail before enqueueing it. Keeping roots and mappings alive
does not repair that missing gray entry. Make enqueue/color publication
failure-atomic in the actual Nupp algorithm. That alone does not permit resume:
`markSome` may already have popped a parent before scanning its children fails.
For the first constructor, every collector-service error leaves the Heap terminal
until teardown unless the entire interrupted scan is recovered. Do not resume
collection with either half-published state.
Test an input with a child, force gray growth failure during the preallocation
safepoint and during `initialized`, and require recovery or refusal of resumed
execution. This is pending implementation and native failure-path validation.

At executable publication, raw allocator entries must remain internal to that
verified constructor closure. `buildHeapServices` currently exposes
`collector.allocate` in its entries; standalone selection/export must refuse
once managed results are admitted, or callers could bypass publication proof.
Only the verified rooted constructor may expose the managed result. Add this
refusal to the factory/selection tests, not merely to graph-local return tests.

Pending acceptance includes wrong Heap/call/type/contract refusals, a second
allocation before publication, a branch bypassing initialization, stale result
scope/serial, premature close and failure cleanup. The native workload must
then prove the cell/closure cycle, barrier mutation, root removal, reclamation
and reuse under collect-at-every-allocation, normal and forced-spill modes.
This review adds no managed-result implementation or native acceptance.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_collector_independent_boundaries["collector-independent-boundaries Verify independent collector boundaries"]
    collector_header_ops["collector-header-ops Add checked writes, Header uint8/uint32 loads/stores and their exact loaded representation"]
    collector_typed_pointers["collector-typed-pointers Preserve typed pointer results across lowering"]
    collector_safepoint_effects["collector-safepoint-effects Define final-core allocation/safepoint effects and root publication/recovery"]
    collector_closure_ownership["collector-closure-ownership Bind closure function identity to retained, traced code/image ownership."]
    collector_page_mapping["collector-page-mapping Validate page mapping and collector backing growth"]
    collector_linked_session["collector-linked-session Add one checked project session for the native linked unit before imported borrowed calls"]
    collector_target_context["collector-target-context Share one validated physical target context among linked physical leaf graphs"]
    collector_word_access["collector-word-access Prove unchanged wordAt/setWordAt through a closed checked caller in normal"]
    collector_borrowed_fields["collector-borrowed-fields Extend permissions to borrowed pointer fields at the checked collector call boundaries"]
  end
  spec_landing_stage_1[["spec landing-stage-1"]]
  collector_header_ops --> collector_typed_pointers
  collector_safepoint_effects --> collector_closure_ownership
  collector_linked_session --> collector_target_context
  collector_target_context --> collector_word_access
  collector_word_access --> collector_borrowed_fields
  spec_landing_stage_1 --> collector_header_ops
  spec_landing_stage_1 --> collector_safepoint_effects
  spec_landing_stage_1 --> collector_page_mapping
  spec_landing_stage_1 --> collector_linked_session
```
<!-- /task-graph -->

## Tasks

- [ ] `collector-independent-boundaries` Verify independent collector boundaries (**PARALLEL**) (**PHASE**)
  - [ ] `collector-typed-ops` Cover typed header and pointer operations
    - [ ] `collector-header-ops` Add checked writes, Header uint8/uint32 loads/stores and their exact loaded representation
      - Depends on spec: `landing-stage-1`
      - Add checked writes, Header uint8/uint32 loads/stores and their exact loaded representation. Derive layout/width/sign from checked Nupp types; the uint64 raw-local proof does not close these forms.
    - [ ] `collector-typed-pointers` Preserve typed pointer results across lowering
      - Carry pointer-result INTERNAL signatures, retaining checked pointee and nullability contracts through source, graph and owned sink. A machine pointer class alone must not authorize dereferencing a different physical type.
  - [ ] `collector-root-ownership` Check safepoint roots and closure code ownership
    - [ ] `collector-safepoint-effects` Define final-core allocation/safepoint effects and root publication/recovery
      - Depends on spec: `landing-stage-1`
      - A collector unit under `tests/core/units/nupp/core/` publishes roots against the final State/Frame owners, calls an allocating collector service, finds every root after it, and refuses a call whose frame ownership verification fails. Nonallocating INTERNAL leaf proofs do not establish managed-call safety. The existing VM recovery helper contract is not authority for a new core tuple; preserve frame ownership verification instead of bypassing it.
    - [ ] `collector-closure-ownership` Bind closure function identity to retained, traced code/image ownership.
      - Bind closure function identity to retained, traced code/image ownership.
      - A collector unit under `tests/core/units/nupp/core/` drops every root but a closure, collects, and shows the closure's code/image owner retained and traced until the closure itself is reclaimed.
  - [ ] `collector-page-mapping` Validate page mapping and collector backing growth
    - Depends on spec: `landing-stage-1`
    - Bind only map/unmap/page-size through checked Nupp bridge adapters; test the current bridge and collector backing path. Existing allocator and gray/root backing growth need real nullable/failure paths. Audit `pageRound` and `wordsGrow` overflow and failure atomicity before publication.
  - [ ] `collector-linked-borrows` Verify linked borrowed collector operations
    - [ ] `collector-linked-session` Add one checked project session for the native linked unit before imported borrowed calls
      - Depends on spec: `landing-stage-1`
      - Add one checked project session for the native linked unit before imported borrowed calls. Current front.checked reparses modules in separate environments; use project.incremental.checkFile results/exports instead. Bind each call's exported member definition to exports.valueDefs and the exact extracted owner; matching module/member names or nominal keys do not establish identity.
    - [ ] `collector-target-context` Share one validated physical target context among linked physical leaf graphs
      - Share one validated physical target context among linked physical leaf graphs. Keep physical.same strict; target names/fingerprints alone grant no source or borrow authority. Handler/managed admission remains separately gated.
    - [ ] `collector-word-access` Prove unchanged wordAt/setWordAt through a closed checked caller in normal
      - Prove unchanged wordAt/setWordAt through a closed checked caller in normal and forced-spill modes, keeping raw unsafe access separate from borrowed access.
    - [ ] `collector-borrowed-fields` Extend permissions to borrowed pointer fields at the checked collector call boundaries
      - Extend permissions to borrowed pointer fields at the checked collector call boundaries
      - The checked collector callers that read borrowed pointer fields compile, and a refusal test rejects the same field access without the borrowed-field permission.
