---
repo: nupp
category: Standard library
---

# Explicit allocation policy

## Design

Deferred pending a real consumer and measurements on the core. The
initial audit used `5ccfdee9` on 2026-09-19. Allocation and worker
cleanup paths were rechecked at `926e83ee`.

### When this work is worth doing

Start when a real library operation needs to create variable-sized buffers
internally and its caller needs control over their backing storage. A mesh
builder using scratch storage is an illustrative consumer, not a demonstrated
Nupp performance problem.

First compare the actual workload with allocating once and reusing arrays,
or accepting caller-provided writable spans. If those suffice, leave this plan
deferred. Otherwise establish the required benefit: reduced backing allocation,
a memory budget, or allocation accounting. Measure rather than assume a speedup.

This is an optional capability that can be added later while preserving existing
calls. It is independent of the coherence work and requires no language redesign
as a prerequisite. The owner/borrow signatures still need implementation checks.

### Existing implementation

- [heap.allocate](https://github.com/nupp-lang/nupp/blob/635de296307e2b07f5c0290cf39c0f463e16afd0/src/nupp/mem/heap.nupp) calls `malloc`; its owner
  cleanup calls `free`.
- [soa.allocate / soa._allocate](https://github.com/nupp-lang/nupp/blob/635de296307e2b07f5c0290cf39c0f463e16afd0/src/nupp/mem/soa.nupp) allocate an
  aligned slab through `malloc` and free the original pointer. The public call
  also passes through compiler lowering.
- [arena.Arena<S>](https://github.com/nupp-lang/nupp/blob/635de296307e2b07f5c0290cf39c0f463e16afd0/src/nupp/mem/arena.nupp) allocates pages of one struct
  type through [runtime storage](https://github.com/nupp-lang/nupp/blob/635de296307e2b07f5c0290cf39c0f463e16afd0/src/nupp/runtime/storage.nupp), caches
  row references, zeroes acquired rows, and refuses reset with live leases.
  It does not provide arbitrary sized, aligned byte blocks.
- Heap worker attachments currently carry a pointer, element count and layout
  tag. Both [heap transport hooks](https://github.com/nupp-lang/nupp/blob/635de296307e2b07f5c0290cf39c0f463e16afd0/src/nupp/mem/heap.nupp) and
  [native attachment cleanup](https://github.com/nupp-lang/nupp/blob/635de296307e2b07f5c0290cf39c0f463e16afd0/native/crates/host/src/worker_adapter.rs)
  assume the pointer can be released with `free`.

An arena created by a caller cannot currently redirect a library's heap/SoA
allocations. The missing capability alone does not justify implementing it.

### Decisions from the discussion

- Allocation policy is explicit and optional. Omission preserves the existing
  system allocation behavior. No ambient or coroutine-local allocator setting.
- Allocating libraries opt in by accepting and forwarding the argument.
- Container ownership and checked span access remain the normal caller API.
  Cleanup must retain the matching allocation provenance and required state.
- Lua/Nupp implementations are allowed. Ordinary allocation does not imply that
  allocator state or its allocations can cross workers.
- Policy applies to participating buffer/container backing storage. Lua tables,
  strings, owner wrappers, VM allocations and unrelated foreign libraries do
  not automatically use it.
- General byte allocation and the existing typed row arena are distinct roles.
  Preserve the row API and its backend, zeroing and cached-reference behavior.
  Giving it an optional page allocator is separate from providing a byte arena.

### Proposed public surface

These names and signatures are sketches, not existing APIs or a settled ABI.
The working design returns an owned block whose cleanup travels with it.

```nupp
-- Proposed nupp.mem.allocator declarations; span is nupp.mem.span.
export affine interface Block is nupp.Closeable
    readonly size: integer
    readonly alignment: integer

    read: function(borrows self: Block):
        span.ByteSpan borrows (self)

    write: function(exclusive self: Block):
        span.Writable<uint8> borrows (self)
end

export interface Allocator
    allocate: nosuspend function(
        self: Allocator,
        bytes: integer,
        alignment: integer
    ): Block
end
```

`allocator.system` supplies the default implementation. Containers take ownership
of the block; their destruction closes it. A block privately retains the base
address, backing owner, allocator state or lease token needed for its cleanup.
An aligned user pointer need not equal the address that must be freed.

Illustrative caller code, with the usual module bindings:

```nupp
local values = heap.allocate(ffi.typeof<float>(), 1024)
local scratch = arena.bytes(pageSize = 65536)

do
    local xs = heap.allocate(
        ffi.typeof<float>(), 1024, allocator = scratch
    )
    local ys = heap.allocate(
        ffi.typeof<float>(), 1024, allocator = scratch
    )
    -- Use the existing read/write span APIs.
end -- Array cleanup ends both leases.

scratch:reset()
```

`soa.allocate(..., allocator = scratch)` follows the same convention.
`arena.bytes(..., allocator = backing)` selects the allocator for its pages.
A custom request-size limiter can reject oversized requests and return
`backing:allocate(bytes, alignment)` directly, retaining the backing block's
cleanup without adding a wrapper. Plain Lua implementations need declarations
or a checked adapter for the public contract.

### Lifecycle and cost decisions to validate

- Fixed-size blocks first; resize is not required by the current heap/SoA
  constructors. Reset remains an arena operation.
- Working failure policy: invalid size/alignment, overflow or exhaustion raises,
  consistent with existing constructors. Define zero-size behavior and alignment
  guarantees; valid block cleanup must neither suspend nor fail.
- Working arena policy: block cleanup ends a lease; reset refuses while blocks
  remain live. Blocks keep backing pages alive. Closing an arena prevents new
  allocation and releases retained storage after the last block is released.
  Validate the retention mechanism and its cost before settling this policy.
- Keeping one block or its views alive must permit additional disjoint
  allocations from the same arena. An exclusive borrow held over the entire
  arena for each block would defeat that use case.
- Preserve bounds, aliasing and lifetime checks. Ordinary span access should
  not need allocator dispatch. Do not require a fresh Lua table or closure per
  tiny allocation without measuring it; assess whether cleanup metadata can be
  held in the existing container owner.
- Allocator implementations still need a trusted storage/FFI boundary. The
  interface alone does not prove that a custom allocator returns valid,
  nonoverlapping storage or obeys its cleanup contract.

### Worker transfer is a separate extension

Initially preserve existing system-backed moves and reject unsupported custom
allocations before taking ownership from the sender. Never pass an arena interior
pointer to the current unconditional `free` path or silently substitute a copy.

If a concrete workload needs arena blocks to cross native workers, one possible
extension transfers exclusive buffer access while retaining its backing page.
Worker cleanup returns a release notification to the originating Lua state,
which performs the allocator's release. Failed sends, discarded messages,
cancellation and shutdown must release each lease exactly once, and the source
state must survive until releases drain. No worker calls another state's Lua
closure directly. This protocol needs runtime support but does not require the
allocation policy itself to be written in native code.

Transfer support is not required to deliver the basic allocator API. Do not
assume a native transfer design applies to browser workers.

### Implementation sequence and acceptance

- [ ] Identify the consumer and record the comparison with buffer reuse or
  caller-supplied spans. Keep this work deferred without a justified consumer.
- [ ] Prototype the smallest contract and ownership representation against that
  consumer. Confirm that Lua/Nupp implementations and repeated allocations work.
- [ ] Preserve existing calls; add optional arguments to heap/SoA and update
  SoA's compiler lowering. Forward the argument through the chosen consumer.
- [ ] Demonstrate system and byte-arena implementations plus a policy wrapper.
  Verify matching cleanup, allocation failures, zero counts, alignment, partial
  construction failure and no double release on explicit drop or scope exit.
- [ ] Test multiple live blocks, live views, reset refusal, page reuse, and
  allocator lifetime. Preserve typed-row arena behavior on supported backends.
- [ ] Keep ordinary worker moves working and cover rejection of unsupported
  allocation provenance, including cancellation and failed-message cleanup.
- [ ] Measure backing allocation counts, retained memory, guest wrapper allocation
  and elapsed time against the baseline. State which benefit was demonstrated.
- [ ] Run focused tests and the repository's required formatting, fixpoint and
  diff checks for affected compiler/runtime code. Report target coverage rather
  than assuming native results establish Wasm/browser support.

Completion means a real consumer uses the implemented API with verified lifetime
and cleanup behavior. The sketches above are not evidence of landed support.

## Tasks

- [ ] `plan-86795130c4a2eefc41` Identify the consumer and record the comparison with buffer reuse or caller-supplied spans
  - Identify the consumer and record the comparison with buffer reuse or caller-supplied spans. Keep this work deferred without a justified consumer.
- [ ] `plan-bbb798d75d36c1f4fb` Prototype the smallest contract and ownership representation against that consumer
  - Prototype the smallest contract and ownership representation against that consumer. Confirm that Lua/Nupp implementations and repeated allocations work.
- [ ] `allocator-implementation-tracks` Implement allocator implementations and their call sites (**PARALLEL**)
  - [ ] `plan-26a1a4f3ab0dd9fea2` Preserve existing calls; add optional arguments to heap/SoA and update SoA's compiler lowering
    - Preserve existing calls; add optional arguments to heap/SoA and update SoA's compiler lowering. Forward the argument through the chosen consumer.
  - [ ] `plan-8d9dc0290e50e30033` Demonstrate system and byte-arena implementations plus a policy wrapper
    - Demonstrate system and byte-arena implementations plus a policy wrapper. Verify matching cleanup, allocation failures, zero counts, alignment, partial construction failure and no double release on explicit drop or scope exit.
- [ ] `allocator-lifetime-checks` Verify independent allocator ownership boundaries (**PARALLEL**)
  - [ ] `plan-40d59f210bf9a86501` Test multiple live blocks, live views, reset refusal, page reuse, and allocator lifetime
    - Test multiple live blocks, live views, reset refusal, page reuse, and allocator lifetime. Preserve typed-row arena behavior on supported backends.
  - [ ] `plan-285a7fa7a4a0cf5df1` Keep ordinary worker moves working and cover rejection of unsupported
    - Keep ordinary worker moves working and cover rejection of unsupported allocation provenance, including cancellation and failed-message cleanup.
  - [ ] `plan-f5f652e4bc798f5281` Measure backing allocation counts, retained memory, guest wrapper allocation and elapsed time against the baseline
    - Measure backing allocation counts, retained memory, guest wrapper allocation and elapsed time against the baseline. State which benefit was demonstrated.
- [ ] `plan-c09640c0426c04a2cf` Run focused tests and the repository's required formatting, fixpoint and diff checks for affected compiler/runtime code
  - Run focused tests and the repository's required formatting, fixpoint and diff checks for affected compiler/runtime code. Report target coverage rather than assuming native results establish Wasm/browser support.
