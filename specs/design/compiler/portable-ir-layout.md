---
repo: nupp
category: Compiler
---

# Portable IR layout benchmarks

Choose the operation width using total bytes and time to useful work.
Count the operand pool even when an operation record looks small.

```text
mixed fixture, one million operations
12-byte rows    12.0 MB rows + 8.8 MB operands = 20.8 MB
16-byte rows    16.0 MB rows + 3.6 MB operands = 19.6 MB
20-byte rows    20.0 MB rows + 2.4 MB operands = 22.4 MB
```

The [IR contract][ir] requires direct mapped access at every width.
Use the same verified input for each writer. The test registry and
candidate tags are private to the experiment. Publish one canonical
layout per wire version.

[ir]: ../planning/rewrite-core/typed-bytecode.md#image-format

## Candidate records

The candidates keep the same logical operations, value types, block
ranges, effects and continuations. All rows have a four-byte stride
alignment. Offsets in an operand pool count `u32` entries from the
start of that function's pool. A value ID is local to its function.

| Variant | Fixed fields | Operand storage |
| --- | --- | --- |
| Control | Five `u32` fields from the [binary example](portable-ir-examples.md#binary-encoding) | All operands in the pool with an explicit start and count |
| 12 bytes | `u16 kind, u16 flags, u32 result, u32 start` | Fixed arity comes from the kind. Variadic lists start with a count in the pool. |
| 16 bytes | `u16 kind, u16 flags, u32 result, u32 x, u32 y` | Up to two fixed operands inline. Otherwise `x, y` give start and count. |
| 20 bytes | The 16-byte fields plus `u32 z` | Up to three fixed operands inline. Otherwise use the same range and zero `z`. |

The operation declaration decides whether a row uses a pool. All
variadic calls use it, including empty calls. Zero unused words. For
the three candidates the result word names the first result. The kind
specifies zero, one or a fixed tuple of consecutive results. Variable
result arity uses a checked side entry. Never reserve value zero for
absence. Count every side entry, escape, alignment byte and index.

For the subtraction in the example, the 16-byte row holds kind 17,
flags 0, result 2 and operands 0 and 1. Its little-endian bytes are

```text
11 00 00 00  02 00 00 00  00 00 00 00  01 00 00 00
```

The example's 108-byte section keeps its original control encoding.
A prototype may also try parallel columns or compact integer encoding.
Include all restart points and lookup tables in its cost. Reject any
variant that needs a scan to find a row or a second operation stream
before execution.

## Reproducible size cases

Repeat each sequence of operand counts 100 times per function in 1,000
functions. Counts 0 through 3 are fixed. Count 6 is a variadic call.
Each operation has one result. Isolate operation and operand bytes here.
Report full module size separately on real graphs.

| Mix | Operand counts in order | Control | 12 bytes | 16 bytes | 20 bytes |
| --- | --- | --- | --- | --- | --- |
| Mixed | `2 0 2 1 6 2 3 2 1 2` | 28.4 | 20.8 | 19.6 | 22.4 |
| Wide | `6 0 6 1 6 2 3 6 2 2` | 33.6 | 27.2 | 26.8 | 29.6 |

Figures are bytes per operation. Ten mixed operations have 21 operands.
The 12-byte form adds one count, the 16-byte form spills nine operands,
and the 20-byte form spills six. Test the empty and maximum length cases
separately. Check counts and byte ranges before reading any operand.

### Local pilot

A standalone C++17 probe ran these two mixes on an Apple M1 with
macOS 15.3.2, 16 KiB pages and Apple Clang 17 at `-O3`. Each of 24
fresh processes rotated through the four layouts. The table gives
medians in nanoseconds per operation. Encoding wrote a preallocated
buffer. Both reads used a warm, read-only file mapping.

| Mix | Variant | Encode | Sequential scan | Random lookup |
| --- | --- | --- | --- | --- |
| Mixed | Control | 2.57 | 2.60 | 21.55 |
| Mixed | 12 | 2.51 | 3.36 | 20.29 |
| Mixed | 16 | 1.83 | 2.87 | 16.70 |
| Mixed | 20 | 2.08 | 2.40 | 16.58 |
| Wide | Control | 2.85 | 3.19 | 29.42 |
| Wide | 12 | 3.06 | 4.39 | 27.30 |
| Wide | 16 | 2.82 | 3.93 | 24.85 |
| Wide | 20 | 2.77 | 3.07 | 23.49 |

Each process seeded `std::mt19937` with 42, shuffled the lookup order
once with `std::shuffle` and generated the mixed rows followed by the
wide rows. Result IDs start at 8 in each function. Each operand is the
next random word modulo the result ID. Each read checked a checksum of
the result, count and operands against the source rows.

Resample paired process ratios 5,000 times to estimate the interval for
the median. For mixed inputs the paired 20/16 scan time ratio was
0.836 with a 95% bootstrap interval of 0.827 to 0.840. For random lookup
it was 0.996 with an interval of 0.976 to 1.003.

The 16-byte form used the fewest bytes in both cases. The 20-byte form
scanned faster here. These synthetic rows omit directories, verification,
interpreter dispatch and native lowering. These timings cannot decide
the production width.

## Workloads for the production writer

Build a fixed corpus at one revision. Save each input's digest, semantic
manifest, entry IDs, operation and operand counts and expected results.
Keep the revision, inputs, feature set and work performed identical
across variants. Give each candidate a fresh artifact.

| Fixture | Work |
| --- | --- |
| Compiler and language server | Serialize all checked functions. Map the result, run a full cold check, then open, edit, query and close the same documents. Compare diagnostics and replies. |
| Plugin | Load a small plugin and a large one with many unused functions. Invoke one export, a second sharing imports, then all exports. Repeat with debug data present and stripped. |
| Selective load | Generate 20,000 functions. Read IDs 0, 819 and 19,999 individually and in a seeded permutation. Give 819 a small known dependency closure. Add a recursive group and an indirect call. |
| Native build | Lower one selected function, then the whole corpus in development and release. Measure copies for mutation separately from mapped reads. Compare native results against direct interpretation. |
| Incremental edit | Change one private body, then a signature, then insert a type that shifts dense IDs. Hold an old frame across publication. Compare each generation with a clean build. |
| Suspension | Save and resume the [index builder](portable-ir-examples.md#continuations) across different ID assignments and targets. Check owner identity, pending drops and all outcomes. |

## Measurement boundaries

Measure the mapped path against a bounded buffered reader of the same
bytes and an eager copy into working tables. Use the same verifier and
admission set. Report full eager loading as a separate baseline. Compare
the control and each candidate with mapping enabled to isolate row width.

| Measurement | Boundaries and counters |
| --- | --- |
| Serialization | Checked graph to canonical bytes, then durable publication separately. Count sizing, ID remapping, encoding and directory work. Report operations/s, MiB/s, elapsed time and peak scratch bytes. |
| Mapping | Open to bounded directory view. Report elapsed time, mapped address space, resident pages, minor and major faults, and bytes read. |
| Admission | Directory view to callable export, including dependency discovery, integrity checks, binding and graph verification. Report each stage, verified functions, touched sections and peak scratch. |
| First result | Open through first checked result, including lazy work. Report p50 and p95, first and subsequent calls, interpreted operations/s and native compile time. |
| Access | Sequential traversal, seeded random value and function reads, and wide calls. Record ns/operation and ns/lookup with result checksums. |
| Memory | Report peak RSS, private and mapped resident bytes, heap bytes, allocation count, bytes copied by stage and bytes retained after unload. Track old generations until the last reader exits. |
| Space and reuse | Split bytes by table, padding, side data, debug data and total. Report complete bytes/operation, bytes rewritten, sections shared and invalidations per edit. |

Run with a cold file cache when the host can establish one, a fresh
mapping over warm files, and repeated reads of an existing mapping.
State how the cache state was established. Label uncontrolled cache
state explicitly. Separate transport decompression, page faults and
verification from record traversal. Always report end-to-end latency.

## Choosing the layout

1. Require identical decoded operations, effects, ownership, results,
   failure edges and continuations. Test malformed input on every path.
   Require zero loader payload copies and zero per-operation allocations
   on compatible mappings. Count loader reads to prove that unrelated
   bodies and debug rows stayed untouched. Page read-ahead is separate.
2. Use the [gate hosts][hosts] and [statistics][stats]. Pair variants
   within randomized runs. Use a variance pilot to size fresh processes.
   Record toolchain, host, page size, filesystem, build flags, sample
   counts, corpus hashes, raw observations and 95% confidence intervals.
3. Use 16 bytes as a comparison baseline. Prioritize time from open to
   first plugin result and total compiler and server workload time.
   Compare each host separately. Set practical margins for latency,
   serialization throughput, memory and artifact size before timing.
4. Eliminate candidates outside those budgets. Prefer the smallest total
   module among candidates with equivalent primary times. If the data
   cannot distinguish a tradeoff, record it and collect more samples
   before committing a public width. Record the chosen width, rejected
   options and supporting measurements with the production registry.

[hosts]: ../../todo/performance/performance-gates.md#machine-control
[stats]: ../../todo/performance/performance-gates.md#statistics
