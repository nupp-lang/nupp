---
repo: nupp
category: Standard library
---

# Explicit allocation policy

A real library operation lets its caller choose the backing storage for the
variable-sized buffers it creates. Existing calls keep the system allocator.

## Design

### When this work is worth doing

Start when a real library operation needs to create variable-sized buffers
internally and its caller needs control over their backing storage. A mesh
builder using scratch storage is an example consumer, not a demonstrated
Nupp performance problem.

First compare the actual workload with allocating once and reusing arrays,
or accepting caller-provided writable spans. If those suffice, this plan has
no consumer. Otherwise establish the required benefit: reduced backing
allocation, a memory budget, or allocation accounting. Measure rather than
assume a speedup.

This is an optional capability that can be added later while preserving existing
calls. It is independent of the coherence work and requires no language redesign
as a prerequisite.

### Growable buffer backing

[`bytes.Buffer:put`](../../../src/nupp/io/internal/bytes.nupp) is the first
consumer. A stream can append into an owned buffer before its final size is
known. A set of concurrent streams can share a backing budget while keeping
their buffers and writers independent. The experiment uses a 512 KiB backing
budget across batches and retains every completed buffer until its batch ends.

A native Core experiment at `e1c677c6a` interleaved sixteen buffers in
512-byte writes. Fifteen streams produced 512 bytes and one produced 128 KiB
in each of sixteen batches. The large stream rotated each batch. The native
buffer experiment measured capacity with `capacity()` and checked every
result against its source bytes.

| Storage | Peak capacity or backing | Result |
| --- | ---: | --- |
| Fresh buffers for each batch | 138,752 bytes of final buffer capacity | Repeats backing allocation on growth |
| Reset and reuse one buffer per stream | 2,097,152 bytes of buffer capacity | Each buffer retains its largest capacity |
| Writable span assigned to each stream before input | 2,097,152 bytes to admit any stream as the large one | Each span needs room for a 128 KiB result |
| One reusable backing block with variable-size leases | 524,288 bytes of backing | Fits the budget |

The shared backing experiment ran the portable
[buffer growth code](../../../src/nupp/io/internal/bufferstate.nupp) on Core
with a prototype allocation callback. It used one backing allocation across
all sixteen batches. Its cursor peaked at 269,312 bytes, including every
superseded block in the current batch. It reset after all buffers closed and
produced byte-identical results. The span row is the capacity bound for fixed
assignments. A caller that supplies new disjoint spans as existing buffers grow
needs the variable-size allocation and lifetime policy this design provides.

### Existing implementation

- [`table.Array.alloc`](https://github.com/nupp-lang/nupp/blob/core-dev/docs/learn/runtime/data/structure-of-arrays.md)
  creates owned packed or columnar storage. An allocator argument has to
  reach both allocation paths, including compiler lowering for columnar storage.
- The [earlier typed-row arena](https://github.com/nupp-lang/nupp/blob/635de296307e2b07f5c0290cf39c0f463e16afd0/src/nupp/mem/arena.nupp)
  cached and zeroed rows and refused reset with live leases. A byte arena
  needs arbitrary-sized aligned blocks and explicit cleanup provenance.
- A worker move must preserve the backing allocation's cleanup. The receiving
  worker needs a compatible release operation before accepting a custom block.

### Policy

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

### Public surface

The proposed module is `bytes.allocator`. `own.Closeable` gives each block a
consuming close obligation. The prototype checks the owner and borrow signatures
with both a Lua and a Nupp provider.

```nupp
module bytes.allocator

local span = bytes.span

export interface Block is own.Closeable
    @readonly size: integer
    @readonly alignment: integer

    read: function(borrows self: Block):
        span.Span<uint8> borrows (self)

    write: function(exclusive self: Block):
        span.Writable<uint8> borrows (self)
end

export interface Allocator
    allocate: @nosuspend function(
        self: Allocator,
        bytes: integer,
        alignment: integer
    ): Block
end
```

`bytes.allocator.system` supplies the default implementation. Containers take ownership
of the block; their destruction closes it. A block privately retains the base
address, backing owner, allocator state or lease token needed for its cleanup.
An aligned user pointer need not equal the address that must be freed.

Caller code, with the usual module bindings:

```nupp
local values = table.Array.alloc(ffi.typeof<float>(), 1024)
local scratch = bytes.allocator.arena(pageSize = 65536)

do
    local xs = table.Array.alloc(
        ffi.typeof<float>(), 1024, allocator = scratch
    )
    local ys = table.Array.alloc(
        ffi.typeof<float>(), 1024, allocator = scratch
    )
    -- Use the existing read/write span APIs.
end -- Array cleanup ends both leases.

scratch:reset()
```

`table.Array.alloc(..., "columnar", allocator = scratch)` follows the same convention.
`bytes.allocator.arena(..., allocator = backing)` selects the allocator for its pages.
A custom request-size limiter can reject oversized requests and return
`backing:allocate(bytes, alignment)` directly, retaining the backing block's
cleanup without adding a wrapper. Plain Lua implementations need declarations
or a checked adapter for the public contract.

### Lifecycle and cost

- Blocks have a fixed size. `table.Array.alloc` accepts an element count.
  Reset is an arena operation.
- Invalid size or alignment, overflow and exhaustion raise, as existing
  constructors do. A zero-size request returns a valid empty block. Valid block
  cleanup neither suspends nor fails.
- Block cleanup ends its arena lease, and reset refuses while blocks remain
  live. Blocks keep their backing pages alive. Closing an arena prevents new
  allocation and releases retained storage after the last block is released.
  The prototype measures the cost of this retention.
- Keeping one block or its views alive permits additional disjoint
  allocations from the same arena. An exclusive borrow held over the entire
  arena for each block would defeat that use case.
- Preserve bounds, aliasing and lifetime checks. Ordinary span access does
  not need allocator dispatch. Do not require a fresh Lua table or closure per
  tiny allocation without measuring it; hold cleanup metadata in the existing
  container owner where it fits.
- Allocator implementations still need a trusted storage/FFI boundary. The
  interface alone does not prove that a custom allocator returns valid,
  nonoverlapping storage or obeys its cleanup contract.

### Worker transfer

Existing system-backed moves keep working. A move of a custom allocation is
rejected before the sender gives up ownership. Never pass an arena interior
pointer to the current unconditional `free` path or silently substitute a copy.

Moving arena blocks across native workers is outside this spec. It would
transfer exclusive buffer access while retaining the backing page, with worker
cleanup returning a release notification to the originating Lua state. Failed
sends, discarded messages, cancellation and shutdown would release each lease
exactly once. A native transfer design does not apply to browser workers.

### Scope

Completion means a real consumer uses the implemented API with verified
lifetime and cleanup behavior. Results on native targets do not establish
Wasm or browser support; each task reports the targets it covered.

## Tasks

The steps run in order because each needs the one before: the prototype needs
the consumer, the call sites need the contract, and the checks need both
implementations.

- [ ] `allocator-consumer` Identify the consumer and record the comparison with buffer reuse or caller-supplied spans
  - The Design section names a library operation that creates variable-sized buffers, with measurements showing that buffer reuse and caller-supplied spans do not meet its stated benefit.
- [ ] `allocator-contract-prototype` Prototype the smallest contract and ownership representation against that consumer
  - The `Block` and `Allocator` declarations above check, and a test allocates repeatedly from a Lua and a Nupp implementation for the chosen consumer.
- [ ] `allocator-implementation-tracks` Implement allocator implementations and their call sites (**PARALLEL**)
  - [ ] `allocator-array-alloc` Add an optional allocator to table.Array.alloc
    - Preserve existing calls. Carry the allocator through packed and columnar storage, including compiler lowering, and forward it through the chosen consumer.
  - [ ] `allocator-arena-implementations` Demonstrate system and byte-arena implementations plus a policy wrapper
    - Tests cover matching cleanup, allocation failures, zero counts, alignment, partial construction failure and no double release on explicit drop or scope exit for `bytes.allocator.system`, `bytes.allocator.arena` and a size-limiting wrapper.
- [ ] `allocator-lifetime-checks` Verify independent allocator ownership boundaries (**PARALLEL**)
  - [ ] `allocator-lifetime-tests` Test multiple live blocks, live views, reset refusal, page reuse, and allocator lifetime
    - Tests cover multiple live blocks, live views, reset refusal, page reuse and allocator lifetime. Typed-row arena tests pass unchanged on supported backends.
  - [ ] `allocator-worker-moves` Keep ordinary worker moves working and cover rejection of unsupported allocation provenance
    - Existing worker move tests pass. New tests show a custom allocation is rejected before transfer, including on cancellation and failed-message cleanup.
  - [ ] `allocator-measurements` Measure backing allocation counts, retained memory, guest wrapper allocation and elapsed time against the baseline
    - A benchmark for the chosen consumer reports backing allocation counts, retained memory, guest wrapper allocation and elapsed time against the baseline, and names the benefit it demonstrates.
