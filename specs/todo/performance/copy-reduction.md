---
repo: nupp
category: Performance
---

# Low-copy byte pipelines

## Design

Reduce avoidable copies and temporary allocation in the Nupp byte
pipelines. Work from the code and benchmarks on the native core.
Previous measurements used the LuaJIT and Rust host. Use the
native core for new evidence.

Use caller-owned spans and bounded destination leases where the
provider can write there synchronously or retain an explicit borrow.
Keep a copy when a queue, retry or redirect needs independent owned
bytes. Document the work at each boundary: initialization, copying,
view creation, allocation, queue ownership and final materialization.
Track pending, EOF, errors, short reads, partial writes and empty
datagrams separately. A failed operation cannot publish unwritten
destination bytes.

The [HTTP transport](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/io/http/internal/transport.nupp)
and [native codec provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/provider/nativecompression.nupp)
are current audit starting points. The [byte types spec](../runtime/nupp-native-runtime/byte-types.md#design)
owns public span, value and snapshot semantics. Reuse the existing
provider interfaces. Measure representative buffer sizes and partial
progress against independent correctness controls.

## Tasks

- [ ] `plan-13202a64103773a3e8` Measure current native byte paths
  - Use independent processes and interleaved benchmarks for file, process, network, HTTP, compression and scalar I/O. Record wall time, copies, temporary bytes, no-progress behavior and retained memory.
- [ ] `byte-path-providers` Improve independent byte paths (**PARALLEL**)
  - [ ] `byte-path-read-leases` Improve read polling and destination storage
    - [ ] `plan-010adefb90896543e6` Remove measured no-progress allocations
      - Start from reproduced pending and partial operations. Keep cancellation, readiness, EOF and stall deadlines correct.
    - [ ] `plan-b8f26fd006c9cc2c84` Use direct destination leases on supported read paths
      - Prove bounds and lifetime for file, process or network providers that accept caller-owned storage. Cover partial progress and failure before commit.
  - [ ] `plan-568b7188c93623ef4e` Verify direct HTTP body transfer paths
    - Exercise the current libcurl transport with readSpan, readInto and transferTo. Preserve retry ownership, redirect semantics and bounded buffering.
  - [ ] `plan-0481c26baf5053afe2` Measure direct codec output
    - Compare the existing span-stepping provider with lease output on representative chunks. Preserve expansion limits, flush and trailer semantics.
  - [ ] `plan-686b17e60e2620ab1f` Remove measured copies in digest updates
    - Compare string and span inputs, preserve output width and avoid retaining caller storage.
  - [ ] `plan-152d44b04fe3afa4d4` Audit transfer and view retention across concrete endpoints
    - Optimize only measured hot paths. Preserve public snapshot semantics for retained buffer views and readers.
