# Checked loops against Apple Clang

Run from the repository root on an Apple Silicon Mac with Xcode, Python 3.9
or newer, and Rosetta.

```sh
python3 bench/first-edit/clangcompare/scoreboard.py --pilot
python3 bench/first-edit/clangcompare/scoreboard.py
```

The runner uses the installed Nupp core compiler to execute
[build.nupp](build.nupp), which loads the unified backend from this checkout.
Set up the core compiler before running if the checkout does not have one.
Apple Clang is an independent reference. Both compilers run natively on the
host and emit ARM64 and x86-64 code. The latter executables run under Rosetta.
Build products live in a temporary directory under `.nupp`. Preparing the
Nupp driver can take several minutes with a frozen core compiler and happens
before the timed samples.

The inputs are [loops.nupp](../edition/loops.nupp) and
[weights.nupp](../edition/weights.nupp), translated directly into
[loops.c](loops.c) and [weights.c](weights.c). Both keep the helper separate.
The C build uses Apple Clang at `-O2` with separate translation units and no LTO.
Both preserve signed 64-bit overflow at each sum and Fibonacci addition.
Clang uses `__builtin_add_overflow` and returns a distinct site for each checked
expression. The native Nupp probe checks the corresponding source offset and
failure status. The unit induction steps are safe under their loop guards.
The two return conventions differ. The C reference returns two words through
the C ABI, and the Nupp probes use the backend's task-frame protocol.

The tests cover nonpositive trip counts, a match at the last index, no match,
both reachable overflow sites of the frequent-call test, and Fibonacci at the
last accepted input and the first rejected one. The corresponding edit changes
`i == k` to `i <= k`. A matched case observes the result change from 36 to 43.
The harness checks both original and edited executables before timing.

- **Compile.** A clean Nupp sample opens a fresh, single-worker workspace and
  compiles both modules from captured source text. The next sample applies
  the edit, and the third repeats that same text to test a no-op. The Clang
  samples time a serial Make invocation that builds two fresh objects,
  recompiles the changed translation unit, or finds both objects current.
  The edit passes the changed path to Make with `-W` so its timestamp
  resolution does not miss edits made within the same second.
  These timings describe the two workflows. Clang includes Make and Clang
  process startup, file reads, and object writes. Nupp starts with in-memory
  source, returns in-memory fragments, and includes workspace construction in
  the clean sample. Both exclude source edit I/O, the link step and signing.
- **Bytes.** Nupp reports each emitted fragment's bytes before slot padding or
  linking. Clang reports each function's Mach-O object symbol span, including
  any alignment before the next function. Both exclude the probe, object
  headers, unwind tables and linked executable overhead.
- **Execution.** Each measured process runs one call with the same input. The
  runner warms each binary once and alternates the pair order. Each timed
  process is checked against the closed-form result. User CPU and wall time
  include process startup and probe overhead. The C probe parses the trip
  count from argv. The Nupp probe hardcodes the same input at the call site
  outside the compiled loop function. `total` calls the helper
  once at index 7. `frequent` calls it on every iteration. The earlier
  [ARM64 comparison](../../../specs/design/planning/rewrite-core/unified-backend.md#evidence-from-the-loop)
  used hand-written native code and a longer rare-call loop. This run compiles
  the adopted sources and uses that same rare-call shape alongside frequent
  calls. The two studies have different ABIs, inputs and timing boundaries.

The pilot uses four samples and one million trips per process. The default
uses 12 samples and eight million trips. Medians characterize these fixtures
on this host. A compiler-wide performance claim would require broader workloads.

## Pilot on Apple M5 Pro

Base `6fb7ebf33`, Nupp core `0.0.14-dev`, Apple Clang 21.0.0, macOS
26.6 and macOS 27.3 SDK. Both architectures passed the original and edited
probes, including the three overflow sites.

| Target | Loop | Nupp bytes | Clang bytes | Nupp user ms | Clang user ms |
| --- | --- | ---: | ---: | ---: | ---: |
| ARM64 | Rare call | 176 | 152 | 1.265 | 1.050 |
| ARM64 | Every trip | 164 | 148 | 1.614 | 1.689 |
| x86-64 under Rosetta | Rare call | 178 | 128 | 4.083 | 3.708 |
| x86-64 under Rosetta | Every trip | 171 | 112 | 4.464 | 4.355 |

| Target | Compile workflow | Clean ms | Edit ms | No-op ms |
| --- | --- | ---: | ---: | ---: |
| ARM64 | Nupp workspace | 4.862 | 2.845 | 0.003 |
| ARM64 | Clang through Make | 45.397 | 29.777 | 9.749 |
| x86-64 | Nupp workspace | 5.112 | 3.206 | 0.004 |
| x86-64 | Clang through Make | 45.510 | 29.889 | 10.799 |

The rare-call loop used more CPU time with Nupp on both targets. The
every-trip ARM64 medians were close, and the four-sample pilot gives no
equivalence verdict. The earlier hand-written ARM64 comparison reported a
128-byte Clang loop. This run measures a 152-byte C function span, with
a distinct return code for each failing operation.
