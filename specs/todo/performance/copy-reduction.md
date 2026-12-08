---
repo: nupp
category: Performance
projected: true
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

- [ ] `byte-path-baseline` Measure current native byte paths
  - Use independent processes and interleaved benchmarks for file, process, network, HTTP, compression and scalar I/O. Record wall time, copies, temporary bytes, no-progress behavior and retained memory.
- [ ] `byte-path-providers` Improve independent byte paths (**PARALLEL**)
  - [ ] `byte-path-read-leases` Improve read polling and destination storage
    - [ ] `byte-path-no-progress-allocations` Remove measured no-progress allocations
      - Start from reproduced pending and partial operations. Keep cancellation, readiness, EOF and stall deadlines correct.
    - [ ] `byte-path-destination-leases` Use direct destination leases on supported read paths
      - Prove bounds and lifetime for file, process or network providers that accept caller-owned storage. Cover partial progress and failure before commit.
  - [ ] `byte-path-http-bodies` Verify direct HTTP body transfer paths
    - Exercise the current libcurl transport with readSpan, readInto and transferTo. Preserve retry ownership, redirect semantics and bounded buffering.
  - [ ] `byte-path-codec-output` Measure direct codec output
    - Compare the existing span-stepping provider with lease output on representative chunks. Preserve expansion limits, flush and trailer semantics.
  - [ ] `byte-path-digest-copies` Remove measured copies in digest updates
    - Compare string and span inputs, preserve output width and avoid retaining caller storage.
  - [ ] `byte-path-retention-audit` Audit transfer and view retention across concrete endpoints
    - Optimize only measured hot paths. Preserve public snapshot semantics for retained buffer views and readers.
