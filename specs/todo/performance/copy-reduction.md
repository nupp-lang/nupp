---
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
are current audit starting points. The [byte types spec](../../design/runtime/nupp-native-runtime/byte-types.md#design)
owns public span, value and snapshot semantics. Reuse the existing
provider interfaces. Measure representative buffer sizes and partial
progress against independent correctness controls.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_byte_path_baseline["byte-path-baseline Measure current native byte paths"]
    byte_path_baseline["byte-path-baseline Measure current native byte paths"]
  end
  subgraph phase_byte_path_improvements["byte-path-improvements Improve the byte paths and audit retention"]
    byte_path_no_progress_allocations["byte-path-no-progress-allocations Remove measured no-progress allocations"]
    byte_path_destination_leases["byte-path-destination-leases Use direct destination leases on supported read paths"]
    byte_path_http_bodies["byte-path-http-bodies Verify direct HTTP body transfer paths"]
    byte_path_codec_output["byte-path-codec-output Measure direct codec output"]
    byte_path_digest_copies["byte-path-digest-copies Remove measured copies in digest updates"]
    byte_path_retention_audit["byte-path-retention-audit Audit transfer and view retention across concrete endpoints"]
  end
  spec_landing_stage_2[["spec landing-stage-2"]]
  byte_path_baseline --> byte_path_no_progress_allocations
  byte_path_no_progress_allocations --> byte_path_destination_leases
  byte_path_baseline --> byte_path_http_bodies
  byte_path_baseline --> byte_path_codec_output
  byte_path_baseline --> byte_path_digest_copies
  byte_path_destination_leases --> byte_path_retention_audit
  byte_path_http_bodies --> byte_path_retention_audit
  byte_path_codec_output --> byte_path_retention_audit
  byte_path_digest_copies --> byte_path_retention_audit
  spec_landing_stage_2 --> byte_path_baseline
```
<!-- /task-graph -->

## Tasks

- [ ] `byte-path-baseline` Measure current native byte paths (**PHASE**)
  - Depends on spec: `landing-stage-2`
  - Use independent processes and interleaved benchmarks for file, process, network, HTTP, compression and scalar I/O. Record wall time, copies, temporary bytes, no-progress behavior and retained memory.
  - `docs/evidence/byte-paths/README.md` records, for each path, wall time, copies, temporary bytes, no-progress behavior and retained memory, with the benchmark command.
- [ ] `byte-path-improvements` Improve the byte paths and audit retention (**PHASE**)
  - [ ] `byte-path-providers` Improve independent byte paths (**PARALLEL**)
    - [ ] `byte-path-read-leases` Improve read polling and destination storage
      - [ ] `byte-path-no-progress-allocations` Remove measured no-progress allocations
        - Start from reproduced pending and partial operations. Keep cancellation, readiness, EOF and stall deadlines correct.
        - The baseline's pending and partial-read benchmarks allocate nothing per no-progress poll, and the cancellation, EOF and stall-deadline tests still pass.
      - [ ] `byte-path-destination-leases` Use direct destination leases on supported read paths
        - Prove bounds and lifetime for the file (`src/nupp/runtime/provider/nativefiles.nupp`), process (`src/nupp/runtime/provider/nativeprocess.nupp`) and network (`src/nupp/runtime/provider/nativenet.nupp`) providers where they accept caller-owned storage. Cover partial progress and failure before commit.
        - Tests for each of those three providers cover partial progress and a failed read that publishes no destination bytes, and `docs/evidence/byte-paths/README.md` names any of them that keeps a copy and why.
    - [ ] `byte-path-http-bodies` Verify direct HTTP body transfer paths
      - Exercise the current libcurl transport with readSpan, readInto and transferTo. Preserve retry ownership, redirect semantics and bounded buffering.
    - [ ] `byte-path-codec-output` Measure direct codec output
      - Compare the existing span-stepping provider with lease output on representative chunks. Preserve expansion limits, flush and trailer semantics.
      - `docs/evidence/byte-paths/codec-output.md` records span-stepping vs lease output for each chunk size, and lease output is used only where it wins.
    - [ ] `byte-path-digest-copies` Remove measured copies in digest updates
      - Compare string and span inputs, preserve output width and avoid retaining caller storage.
  - [ ] `byte-path-retention-audit` Audit transfer and view retention across concrete endpoints
    - Optimize only measured hot paths. Preserve public snapshot semantics for retained buffer views and readers.
    - `docs/evidence/byte-paths/README.md` lists, for the file, process, network, HTTP and codec readers, each retained buffer view and any fix made.
