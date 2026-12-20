# Compression codec measurements

Throughput, guest allocation and retained memory of the public
`bytes.compress` API, and what a program that uses it carries.

## Throughput

    nupp run bench/compression/throughput.nupp [gzip|zlib|deflate-raw|zstd] [TRIALS]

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

### Zstandard on macOS ARM64

A single level 6 trial per format with other builds running gave the
following rates in MiB/s. Both commands checked every decoded value.
These numbers describe the whole-value API on this machine. They do
not establish a performance threshold.

| Input | gzip encode | zstd encode | gzip decode | zstd decode |
|---|---:|---:|---:|---:|
| 256 B text | 2.5 | 1.9 | 2.4 | 2.0 |
| 256 B random | 2.2 | 2.2 | 2.6 | 2.6 |
| 4 MiB text | 228.0 | 2087.1 | 1072.8 | 1052.3 |
| 4 MiB random | 44.9 | 724.6 | 571.5 | 601.1 |

With 16 KiB chunks, Zstandard encoded the large text at 1141.2 MiB/s
and decoded it at 548.7 MiB/s. Its frame occupied 1,392 bytes compared
with gzip's 31,558. Both formats expanded the random data slightly.
Zstandard writes a checksum and enforces an 8 MiB decoder window limit.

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

Builds three fixtures in fresh directories. The first prints hello. The second
round-trips gzip and zstd. The third round-trips gzip and creates an HTTP
client. The command lists every file and size, the compression modules the
bundle names and the notices staged beside it.

### Native format catalog on macOS ARM64

| Fixture | Bundle bytes | Total bytes | Zstandard library and notice |
|---|---:|---:|---|
| hello | 26,032 | 15,306,766 | absent |
| compression | 3,691,136 | 19,880,535 | present |
| http | 5,093,672 | 21,283,071 | present |

The compression package added 4,573,769 bytes over hello. Adding HTTP
cost another 1,402,536 bytes. Both compression programs carry the native
format catalog because callers can select formats by name at runtime.
That includes the 647,216-byte `lib/libzstd.dylib` and the 1,549-byte
`notices/zstd-LICENSE.txt` even in the HTTP fixture that only calls gzip.
The host runtime itself does not link Zstandard.

### Linux x64 baseline before Zstandard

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
