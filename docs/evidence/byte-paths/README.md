# Native byte-path baseline

Run the benchmark from the repository root with the native core available.

```sh
mkdir -p build/byte-paths
python3 bench/byte-paths/run.py build/byte-paths/native-linux-arm64.tsv
```

The [driver](../../../bench/byte-paths/run.py) starts a fresh Nupp process for each
path, route, fixture size, and fork. It shuffles routes within each fork and
alternates fixture order. Each process verifies its output before timing four
operations. The file and pipe read the same fixture, Python serves it over loopback
TCP and HTTP, gzip decoding uses a Python-produced fixture, and both scalar routes
check an independent little-endian sum. Wall time includes opening and closing the
endpoint for each transfer. The timed span route reuses one caller-owned
destination, allocated before timing. The quiet-pipe route opens its child before
timing and times 256 immediate polls per operation.

Use `--forks 1 --rounds 1` to check the workload and output on a local POSIX host.

## Measurements

The [Linux ARM64 run](https://github.com/nupp-lang/nupp/actions/runs/50516037940)
uses the compiled native core and compiler from
`049294046665f73dcb97ec212e65d720ff0f975e`, with the benchmark at
`ee143235d6ace88c7b0c2cc0c6dc8de27360b585`. The [machine and binary
receipt](machine.txt) records their identities. The [raw
samples](native-linux-arm64.tsv) record every process. The table reports the median
of three process samples at each size and the minimum and maximum counts of positive
short reads per operation across those samples. The pipe poll rows are per group of
256 polls.

Guest heap growth comes from one additional operation with collection paused.
Retained delta compares the guest heap after collection to the warmed, collected
heap before timing. Absolute post-collection totals are in the raw samples.
Destination capacity is reported separately because the destination is already live
in both heap snapshots. The measurements cover guest-accounted storage and exclude
native allocator RSS, libcurl and codec allocations, child memory, and kernel
buffers. Timing on this hosted runner is descriptive. Use a matched rerun to compare
an implementation change.

| Path | Route | Fixture KiB | Wall ms | Guest growth KiB | Retained delta KiB | Destination KiB | Short reads |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| File | `read` | 16 | 0.185 | 78.18 | -0.15 | 0 | 0 |
| File | `read` | 256 | 1.386 | 918.75 | -0.15 | 0 | 0 |
| File | `readspan` | 16 | 0.215 | 81.29 | +0.01 | 2 | 0 |
| File | `readspan` | 256 | 1.552 | 924.24 | +0.01 | 16 | 0 |
| Process | `read` | 16 | 0.936 | 41.75 | -0.12 | 0 | 0 |
| Process | `read` | 256 | 1.287 | 357.71 | -0.12 | 0 | 0 |
| Process | `readspan` | 16 | 9.486 | 46.96 | -0.12 | 2 | 0 |
| Process | `readspan` | 256 | 133.796 | 366.81 | -0.12 | 16 | 0 |
| TCP | `read` | 16 | 0.457 | 36.95 | -0.35 | 0 | 0 |
| TCP | `read` | 256 | 1.002 | 382.77 | -0.25 | 0 | 2 |
| TCP | `readspan` | 16 | 8.915 | 43.80 | +0.76 | 2 | 0 |
| TCP | `readspan` | 256 | 134.468 | 395.74 | +0.71 | 16 | 2 |
| HTTP | `read` | 16 | 0.989 | 52.27 | -0.16 | 0 | 0 |
| HTTP | `read` | 256 | 1.324 | 374.64 | -0.27 | 0 | 0 |
| HTTP | `readspan` | 16 | 9.464 | 53.99 | -0.16 | 2 | 0 |
| HTTP | `readspan` | 256 | 133.240 | 377.18 | +0.80 | 16 | 0 |
| Gzip decode | `read` | 16 | 0.196 | 38.22 | -0.15 | 0 | 0 |
| Gzip decode | `read` | 256 | 0.588 | 360.28 | -0.15 | 0 | 0 |
| Gzip decode | `readspan` | 16 | 0.172 | 20.39 | -0.15 | 2 | 0 |
| Gzip decode | `readspan` | 256 | 0.338 | 35.51 | -0.15 | 16 | 0 |
| Scalar | `readbytes` | 16 | 16.816 | 3075.16 | -0.49 | 0 | 0 |
| Scalar | `readbytes` | 256 | 269.844 | 49178.44 | -0.49 | 0 | 0 |
| Scalar | `readuint32` | 16 | 14.500 | 131.16 | -0.49 | 0 | 0 |
| Scalar | `readuint32` | 256 | 233.198 | 2074.44 | -0.49 | 0 | 0 |
| Quiet pipe | `poll(2048, 0)` | — | 0.596 | 164.00 | -0.85 | 0 | 0 |
| Quiet pipe | `poll(16384, 0)` | — | 0.690 | 172.00 | -0.85 | 0 | 0 |

At 256 KiB the process, TCP, and HTTP span fallbacks took 133–134 ms, with
1.0–1.3 ms for their string routes. Gzip span reads took 0.338 ms and grew the
guest heap by 36 KiB, compared with 0.588 ms and 360 KiB for string reads. The
quiet pipe grew the guest heap by 164–172 KiB across 256 no-progress calls.

## Copies and no-progress behavior

The table counts payload bytes copied by the checked-in paths per completed
transfer. `B` is the uncompressed payload size and `C` is the compressed input size.
Each multiple describes bytes moved, regardless of how many calls divide the
transfer. Kernel transfers, peer-side copies, and codec internals are outside this
accounting.

| Path | String or `readbytes` route | Span or `readuint32` route | No-progress and partial reads |
| --- | --- | --- | --- |
| File | At least `4B`. The descriptor read fills a guest builder, which is copied into an immutable string. `readcount` slices the buffered text and `table.concat` copies through its builder into the returned string. Builder growth can add copies. | At least `5B`. The file view adds one copy into the destination. | The regular-file fixture fills each request and then reports EOF. Both routes use the buffered Lua file view. [Stream](../../../src/nupp/runtime/luastreams.nupp), [descriptor](../../../src/nupp/runtime/core/guestio.nupp), [concat](../../../src/nupp/runtime/core/guesttables.nupp), [view](../../../src/io/internal/fileviews.nupp). |
| Process | `B`. POSIX reads directly into a guest string builder, then copies to the returned string. | `2B`. The measured provider exposes string reads and the stream copies those bytes into the destination. | A blocking read awaits progress. On the open, quiet pipe, each of the 256 explicit polls returns `nil, false`; the descriptor call prepares a guest builder before the syscall reports pending. A closed pipe produces EOF. [Reader](../../../src/io/internal/process/init.nupp), [POSIX provider](../../../src/nupp/runtime/provider/coreprocesshost.nupp), [descriptor](../../../src/nupp/runtime/core/guestio.nupp). |
| TCP | `2B`. The 16 KiB libuv inbound buffer is copied into a guest builder, then into the returned string. | `3B`. The native provider supplies string reads and the connection copies them into the destination. | The native call reserves a builder before checking progress. TCP waits on readiness when the provider reports pending and only returns an empty string at EOF. Pending attempt counts are internal and absent from the benchmark. [Bridge](../../../native/corebridge/streamio.c), [capacity](../../../native/corebridge/streamio.h), [guest call](../../../src/nupp/runtime/core/guestnet.nupp), [connection](../../../src/nupp/io/net/init.nupp). |
| Libcurl HTTP body | `3B`. The curl callback copies into the 1 MiB response ring, the ring drains into a guest builder, and the builder copies into the returned string. | `4B`. The body reader copies the guest string into the destination. | A read allocates its guest builder before checking the ring, then waits if the ring is empty and the transfer is still live. Pending attempt counts are internal and absent from the benchmark. [Transport](../../../native/httpcurl/transport.c), [ring](../../../native/httpcurl/ringbuffer.h), [guest call](../../../src/nupp/runtime/core/guesthttp.nupp), [body](../../../src/nupp/runtime/provider/nativehttp.nupp). |
| Gzip decode | `C + B`. The string source copies compressed input into the decoder's reusable workspace. The decoded output goes into a per-read workspace, then copies to a returned string. | `C`. The input still goes through the decoder workspace. The codec writes output directly into the destination. | The input is already in memory. The decoder refills or finishes internally and reports an error if the provider makes no progress. [Reader](../../../src/nupp/compression.nupp), [decoder](../../../src/nupp/runtime/provider/nativecompression.nupp). |
| In-memory unsigned 32-bit values | Both routes obtain four-byte strings through the same `readbytes` path. Each string construction copies four bytes on an intern miss. Hits reuse the stored bytes. The fixture repeats 64 distinct values, so there is no fixed physical copy total without counting intern hits. | Uses the same string path and decodes with `decodeUint32`; the raw route decodes via four `string.byte` calls. | The in-memory cursor reports `remaining()` and stops at zero. [Scalar adapter](../../../src/nupp/io/internal/scalars.nupp), [typed reader](../../../src/nupp/io/internal/bytes.nupp), [interning](../../../src/nupp/runtime/core/corestrings.nupp). |

Guest heap growth on a quiet pipe includes the polling machinery as well as the
descriptor read attempt. The source establishes that the builder is prepared on
every attempt. The measurement does not give an allocation count or peak bytes per
pending attempt.

## Libcurl response destinations

The body owns the transport ring while a read waits. `readspan` copies the
landed chunk into its checked destination. `readinto` opens its destination
lease after a chunk arrives and reserves only its length. `transferto`
retains the chunk through any short writes, then releases it. The ring
continues to bound data received ahead of the consumer.

The `httpnativetest` loopback cases use all three methods on one response
cursor and check EOF, redirects, cancellation, and transfer to a file. A
small response requested with a 1 MiB upper bound leaves the destination
capacity below 1 MiB.

## Quiet process polls

On macOS, a standalone guest polled the same open, quiet pipe 256 times
with no wait and compared its allocation counters with a zero-poll control.
Each poll returned `nil, false` at both requested sizes. Moving the waiting
callback into the timed path removed 512 captured-variable allocations at
2 KiB and 16 KiB. A separate descriptor-read builder now holds at most
64 KiB per guest heap. It is reused after a successful read or while a pipe
is pending. Only initialized bytes enter the returned string.

Comparing one poll with 256 polls on the same guest bundle and runtime
showed zero additional storage objects, capture cells, or external growth
at either size. The first poll prepared one storage object. The longer run
allocated one extra string in the process support module at both sizes.
The 32-poll and 256-poll controls had identical allocation counts.

## Codec output

The [gzip output comparison](codec-output.md) measures reused spans against a
fresh destination lease per read at 2 KiB and 16 KiB. The codec transfer keeps
its reusable workspace.

## Digest input

The [digest input comparison](digest-input.md) records the allocation change
for strings and the span control.

## Destination bounds and retained storage

The reader commits only the count it receives from the provider. A failed
read drops its lease. A closed pipe or TCP peer at EOF commits zero. Successful
short reads leave the destination's unread bytes outside the committed range
untouched. The direct core calls accept only a live writable byte allocation
or a view of an active lease. The host borrows its address for one synchronous
call. A foreign pointer uses the checked string-copy path.

| Endpoint | Storage kept while the reader or transfer is live | Destination route |
| --- | --- | --- |
| File | The view anchors the file and shares its cursor. Lua's file keeps unread text for mixed format reads. The native asynchronous read owns worker storage until completion, including after cancellation. | Keep both string boundaries. The Lua file view preserves buffered text, and the worker can finish after the calling task releases its destination. The native provider copies the landed bytes in one bounded operation. [File view](../../../src/io/internal/fileviews.nupp), [native provider](../../../src/nupp/runtime/provider/nativefiles.nupp), [reactor](../../../src/nupp/runtime/reactor.nupp). |
| Process | The endpoint owns its child reference and any unread pending text. A waiting operation keeps its destination borrow until it returns. | The core descriptor writes straight to a managed range. Buffered pending text and frozen providers still copy. On Windows, the pipe bridge drains its own inbound storage directly into the destination. [Reader](../../../src/io/internal/process/init.nupp), [core provider](../../../src/nupp/runtime/provider/coreprocesshost.nupp), [Windows pipe](../../../native/corebridge/winpipe.c). |
| TCP | The connection owns libuv's inbound window. The read operation holds its borrow while waiting for readiness. | The core drains the inbound window into a managed destination without creating a guest string. The frozen host still copies a string. [Reader](../../../src/nupp/io/net/init.nupp), [core provider](../../../src/nupp/runtime/provider/corenethost.nupp), [inbound buffer](../../../native/corebridge/streamio.c). |
| HTTP | The response body owns libcurl's ring. Transfer holds only the current landed string across short writes. | Reads copy the arrived chunk. A buffer lease is acquired after progress and covers only the landed bytes. [Body reader](../../../src/nupp/runtime/provider/nativehttp.nupp). |
| Codec | The decoder owns its source and reusable compressed-input workspace. Transfer also owns one reusable output workspace. | A codec step writes directly into its output span and clears the native pointers after the call. [Decoder](../../../src/nupp/compression.nupp), [native step](../../../src/nupp/runtime/core/compressioncodec.nupp). |

Buffer readers still borrow the source, and retained span readers root their
source storage. The endpoint changes preserve these lifetimes and the bytes
already visible through snapshots. [In-memory readers](../../../src/nupp/io/internal/bytes.nupp).

A scoped macOS ARM64 run compared verified payloads from the same candidate
using one fresh process per route. Figures show guest heap growth for one
transfer with collection paused.

| Path | Fixture | Chunk | String KiB | Managed span KiB |
| --- | ---: | ---: | ---: | ---: |
| Process | 16 KiB | 2 KiB | 41.90 | 27.16 |
| Process | 256 KiB | 16 KiB | 549.27 | 39.65 |
| TCP | 16 KiB | 2 KiB | 36.95 | 24.20 |
| TCP | 256 KiB | 16 KiB | 574.45 | 65.93 |

Reproduce the scoped comparison with
`python3 bench/byte-paths/run.py build/byte-paths/direct-read.tsv --only process --only network --forks 1 --rounds 1`.
