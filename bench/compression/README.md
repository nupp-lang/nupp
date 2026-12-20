# Compression codec measurements

Throughput, guest allocation and retained memory of the public
`bytes.compress` API, and what a program that uses it carries.

## Throughput

    nupp run bench/compression/throughput.nupp [gzip|zlib|deflate-raw] [TRIALS]

Each row is one workload: direction, value size (256 B or 4 MiB), data
(compressible text or incompressible random bytes) and either the whole-value
API or a stream fed in 1460-byte (TCP segment) or 16384-byte (TLS record)
chunks. Columns:

- `compressed`: size of the compressed value.
- `us_per_op`: median microseconds for one value.
- `mib_per_s`: uncompressed MiB per second.
- `allocated_kib`: guest memory allocated per value. A value near the input
  size is about one copy of it.
- `retained_kib`: growth in live guest memory after a trial; about 0 means the
  codec keeps nothing between values.

Numbers vary by machine; the shape is what matters. Level 6, 3 trials,
Linux x86-64 container, gzip (zlib and deflate-raw differ by under 10%):

| workload (4 MiB) | chunk | us/op | MiB/s | alloc KiB |
|---|---|---|---|---|
| compress compressible | whole | 25204 | 159 | 105 |
| compress compressible | 1460 | 68058 | 59 | 6655 |
| compress compressible | 16384 | 29482 | 136 | 598 |
| decompress compressible | whole | 6798 | 589 | 4300 |
| decompress compressible | 1460 | 69954 | 57 | 7224 |
| decompress compressible | 16384 | 11483 | 348 | 647 |
| compress incompressible | whole | 104445 | 38 | 8364 |
| compress incompressible | 1460 | 202534 | 20 | 13307 |
| compress incompressible | 16384 | 107098 | 37 | 888 |
| decompress incompressible | whole | 11470 | 349 | 12482 |
| decompress incompressible | 1460 | 78684 | 51 | 8042 |
| decompress incompressible | 16384 | 15645 | 256 | 723 |

256-byte values take about 160-200 us per value (1.2-1.7 MiB/s) and allocate
about 15 KiB, so a small value costs a fixed per-stream setup, not per-byte
work.

Findings:

- Whole-value decompression allocates about one output copy (4300 KiB for
  4 MiB). Incompressible decompression allocates about three (12482 KiB):
  the stored blocks are copied through the output buffer and the result.
- Streaming at 1460-byte chunks is 2-6x slower than 16 KiB chunks and
  allocates 11-15x more. The per-call cost dominates, so small chunks are the
  case to optimize first.
- Retained memory is 0 after every workload.

### Portable decoder comparison

    nupp run bench/compression/throughput.nupp gzip 1 compare

Comparison mode checks both providers against the original bytes before
timing the same internally chunked provider steps. The native encoder
supplies the input for both. The sample uses 256-byte and 64 KiB values,
with 1460-byte input and output spans for the chunked 64 KiB rows.

One gzip trial on macOS arm64 (Apple M5 Pro) gave these 64 KiB results.

| Input | Spans | Native ms/op | Portable ms/op |
|---|---|---:|---:|
| Compressible | Whole | 0.33 | 220.05 |
| Compressible | 1460 B | 2.33 | 140.53 |
| Incompressible | Whole | 0.15 | 153.23 |
| Incompressible | 1460 B | 0.62 | 225.19 |

The native provider stays selected for production. The portable decoder
implements these formats for target evaluation. [DEFLATE](https://www.rfc-editor.org/rfc/rfc1951),
[zlib](https://www.rfc-editor.org/rfc/rfc1950), and [gzip](https://www.rfc-editor.org/rfc/rfc1952).

## Package closure, offline build and notices

    bench/compression/closure.sh [OUTPUT_DIRECTORY]

Builds three fixtures as core binaries in fresh copies (hello, compression,
http) and lists every file of the package with its size, the compression
modules the bundle names, and the notices staged beside it.

| fixture | binary.bundle | package total | compression modules in bundle |
|---|---|---|---|
| hello | 24,848 | 20,721,422 | none |
| compression | 4,298,096 | 25,296,850 | nupp.compression, .contracts, nupp.runtime.provider.nativecompression, nupp.runtime.core.compressioncodec |
| http | 5,974,408 | 26,973,066 | the above plus io.http, nupp.io.http |

Using compression adds 4,575,428 bytes over hello: 4,273,248 of bundle, the
149,000-byte `lib/libnupp_crc.so` (ISA-L CRC), `libz.so` (144,608, a copy of the
`libz.so.1` already shipped), and the notices `ISA-L-CRC-LICENSE.txt` and
`ISA-L-LICENSE.txt`. `libz.so.1` and its `zlib-LICENSE.txt` ship in every
package already, so the native codec adds no new codec library.

The same three builds succeeded with networking disabled
(`docker run --network none`) with identical file lists and sizes within
100 bytes (the totals differ by the embedded build path only), so building a
package needs nothing from the network.
