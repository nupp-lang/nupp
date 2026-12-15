---
category: Standard library
projected: true
---

# Compression

## Design

The public [bytes API](https://github.com/nupp-lang/nupp/blob/core-dev/src/bytes/init.nupp)
exposes `bytes.compress`, `bytes.formats("compression")`, and
`bytes.CompressionFormat`.
On the core, the [native provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/provider/nativecompression.nupp)
steps gzip, zlib and raw DEFLATE over the repository-pinned zlib.
It reads and writes bounded spans and owns each encoder or decoder
until finish or close.

Keep the established public behavior for streaming Reader and Writer
ownership, explicit finish, EOF, expansion bounds, invalid input,
concatenation and trailing data. Test input and output chunk boundaries
against independent vectors and the public adapters. Retain clear
provider and format discovery. A portable or browser implementation
must pass the same contract before selection.

Package only the required formats and libraries. Record the complete
artifact delta and link behavior for compression alone and together
with HTTP. Use the published native seed and existing toolchain pins
for offline checks. Measure public API latency, throughput, allocation
and retained memory with the same workloads and options for each
candidate. The current native provider supplies the comparison.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_codec_baseline["codec-baseline Prepare codec correctness and performance controls"]
    codec_differential_coverage["codec-differential-coverage Extend differential codec coverage"]
    codec_throughput["codec-throughput Measure codec throughput, copies and footprint"]
  end
  subgraph phase_codec_delivery_options["codec-delivery-options Evaluate codec alternatives"]
    codec_portable_provider["codec-portable-provider Evaluate a portable Nupp provider"]
    codec_zstd["codec-zstd Add zstd if the shared codec contract supports it"]
  end
  subgraph phase_codec_browser["codec-browser Deliver codecs in the browser"]
    codec_browser_start["codec-browser-start Confirm a browser runtime has landed"]
    codec_browser_delivery["codec-browser-delivery Evaluate browser delivery"]
  end
  codec_differential_coverage --> codec_portable_provider
  codec_throughput --> codec_portable_provider
  codec_portable_provider --> codec_zstd
  codec_zstd --> codec_browser_start
  codec_browser_start --> codec_browser_delivery
```
<!-- /task-graph -->

## Tasks

- [ ] `codec-baseline` Prepare codec correctness and performance controls (**PARALLEL**) (**PHASE**)
  - [x] `codec-differential-coverage` Extend differential codec coverage
    - Run independent vectors against the facade, native provider and any candidate at partial chunk sizes, including finish, abort, limits, trailers and errors.
  - [x] `codec-throughput` Measure codec throughput, copies and footprint
    - Measure both directions on small and large values, compressible and incompressible data, and real stream chunking. Record package closure, the offline build and notices.
- [ ] `codec-delivery-options` Evaluate codec alternatives (**PHASE**)
  - [ ] `codec-portable-and-browser` Evaluate a portable provider
    - [ ] `codec-portable-provider` Evaluate a portable Nupp provider
      - A portable decoder is added to `PROVIDERS` in `tests/stdlib/bytes/compressiondifferentialtest.lua` and passes every check there with the existing format and ownership behavior. An encoder is added only when the throughput record shows a measured benefit.
      - `bench/compression/README.md` records a run of `bench/compression/throughput.nupp` that compares the portable provider with the native provider on the same workloads.
  - [ ] `codec-zstd` Add zstd if the shared codec contract supports it
    - Door: one-way: adds the `zstd` format name and its options key to `bytes.compress`, `bytes.formats("compression")` and `bytes.CompressionFormat` in `src/bytes/init.nupp`; user programs that select a format by name, such as HTTP content coding the design measures with compression, depend on it once released.
    - Preserve the DEFLATE contract. Add independent zstd fixtures, resource limits, package closure and optional-format behavior.
- [ ] `codec-browser` Deliver codecs in the browser (**PHASE**)
  - [ ] `codec-browser-start` Confirm a browser runtime has landed (**MANUAL**)
    - `core-dev` builds a browser program that runs the native core, and a person confirms on the phase PR that the browser work may start.
  - [ ] `codec-browser-delivery` Evaluate browser delivery
    - Test a real browser program. Compare a bounded host pump with the portable provider and report target availability and failure behavior.
