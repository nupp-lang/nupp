# Native allocation sites

Set `NUPP_ALLOCATION_SITES=1` on a native guest to get the existing allocation
totals and a breakdown by operation. `NUPP_ALLOCATION_STATS=1` retains its
kind-only output. Run with one build worker to keep a single compiler guest's
standard error together.

Each site line has these fields, separated by spaces.

```text
allocsite function body pc opcode line kind objects requested rounded source
```

`function` is the logical function ID in that catalog. `body` is the physical
function ID the frame executes, which may change after replacement. `pc` is
the zero-based instruction index in that body. `opcode` is the canonical byte
opcode. `line` is the mapped source line, or zero if none is present.
`source` is the catalog's source name encoded as hexadecimal bytes, or `-`
if no source is present. An empty source name leaves the final field empty.
Site rows are unordered.

The remaining fields use the [baseline allocation accounting](metrics.md#scope).
A successful heap-slot allocation increments its site and kind once. A fast
path that refuses the operation adds no allocation. A fallback that creates
an object accounts that object at the operation that created it.

The extra `gc sites`, `gc outside`, and `gc dropped` lines give the number
of distinct recorded rows, allocations made outside a guest instruction,
and allocations omitted because the diagnostic ledger reached its capacity
or could not grow. The sum of site counts and these last two counters equals
`gc alloc`. Backing bytes remain covered by the baseline external-capacity
counters.

The catalog interpreter and the owned AArch64 guest runtime use the same
admitted instruction and allocation accounting. Site tracing selects a
separate dispatch table at entry. Direct dispatch and kind-only diagnostics
keep their ordinary handling. The legacy Rust VM has a separate runtime.
The proposed derived tiers are outside this trace's coverage.

Run the focused wide-integer regression from an installed native-core
compiler on macOS ARM64.

```sh
cd tests/core/guests
NUPP_GUEST_QUICK=1 NUPP_GUEST_SHARDS=1 NUPP_GUEST_MODES=normal \
  ../../../bin/nupp run run.lua integersWide
```

The test runs the same admitted program in the AArch64 bundle and in the
generated-C catalog runtime. Both emitted the same 547 rows for 589
allocations, with zero dropped records. The first wide multiplication
allocated one 32-byte boxed integer at function and body 33, instruction
128, line 3. The fixture's result matched byte-for-byte with tracing
off and in both diagnostic modes.

A generated-C run of the compiler's `--help` reported 25,229 distinct
sites and 128,161 allocations, with no dropped records. Standard output
matched across the disabled, kind-only, and site modes.
