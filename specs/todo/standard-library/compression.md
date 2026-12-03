---
repo: nupp
category: Standard library
---

# Compression

## Design

The checked Nupp [compression facade](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/compression.nupp)
publishes `compress`, `formats`, and the `CompressionFormat` contract.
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

## Tasks

- [ ] `codec-baseline` Prepare codec correctness and performance controls (**PARALLEL**)
  - [ ] `plan-ed520f6130fadfa955` Extend differential codec coverage
    - Run independent vectors against the facade, native provider and any candidate at partial chunk sizes, including finish, abort, limits, trailers and errors.
  - [ ] `plan-d0aff3655dd39337fd` Measure codec throughput, copies and footprint
    - Measure both directions on small and large values, compressible and incompressible data, and real stream chunking. Record package closure, the offline build and notices.
- [ ] `codec-delivery-options` Evaluate independent codec alternatives (**PARALLEL**)
  - [ ] `codec-portable-and-browser` Evaluate a portable provider and browser delivery
    - [ ] `plan-405ba8d7c2acd27e47` Evaluate a portable Nupp provider
      - Start with decoding and extend only when the measured benefit justifies it. Match the existing format and ownership behavior.
    - [ ] `plan-4252f39a32924b54fe` Evaluate browser delivery
      - Test a real browser program. Compare a bounded host pump with the portable provider and report target availability and failure behavior.
  - [ ] `plan-033d40428108390ce9` Add zstd if the shared codec contract supports it
    - Preserve the DEFLATE contract. Add independent zstd fixtures, resource limits, package closure and optional-format behavior.
