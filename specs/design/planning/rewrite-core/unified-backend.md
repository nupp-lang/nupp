---
repo: nupp
category: Compiler
---

# One code generation path for the new Nupp compiler

Revised proposal · December 30, 2026 · Reviewed against [`c977a4612`](https://github.com/nupp-lang/nupp/tree/c977a4612/src/compiler/edit)

## Decision

Build one native path for both ARM64 and x64. Select target instructions over virtual registers, allocate physical locations, check the allocation independently, then encode. Start with backward selection inside blocks. Keep that choice reversible.

**Use dominating definitions.** A value may be read wherever its definition dominates the use. Pass arguments on edges where values merge. Write this rule into the verifier before implementing the selectors.

**Keep each checked operation and its failure branch together.** The allocator sees a single instruction with a normal result and an exceptional successor. Only the encoder expands it. This keeps overflow flags private to that instruction.

**Prove suspension with the simple allocator.** Fix the logical resume schema first. Test restoration and cancellation across targets before adding a whole-function allocator. A broken continuation contract costs more to replace than a slow allocation strategy.

The loop studies below predate the implementation. They compare standalone assembly with C on the MacBook Pro. Keep their timings separate from measurements of compiler output.

## What changes

The [portable IR design](https://github.com/nupp-lang/nupp/blob/84da62ad6/specs/design/planning/rewrite-core/typed-bytecode.md#L43-L56) already distinguishes typed IR from disposable machine IR. Both targets implement one portable operation contract. Machine instructions are private to the function being compiled. No allocator state, machine instruction or register number enters the portable image.

Before milestone 1, [selection](https://github.com/nupp-lang/nupp/blob/c977a4612/src/compiler/edit/selection.nupp) chose between two encoders. The decision path knows how to share tails and reuse flags. The framed path handles checked arithmetic, local ownership, bounds failures, and one suspension. The next step is to let one function use all these capabilities together.

| Stage | Output | Required property |
| --- | --- | --- |
| Verify typed IR | Control flow, dominance, edge bindings, effects and ownership | Every normal, failure, cancellation and resume edge has defined semantics |
| Define continuations | Logical resume schemas and source sites | IDs survive target optimization and allocation |
| Reduce eligible regions | Equivalent typed graph and value mappings | Preserve effects, first failure, order of destruction and recovery of saved values |
| Select | Target instructions with virtual operands and explicit successors | All uses and constraints are visible to allocation |
| Allocate | Real operands, moves, spills, frame requirements and recovery maps | All transfers preserve simultaneously live values |
| Check | Independently verified allocation and location coverage | Reject bad operands, transfers, stack state or reconstruction |
| Encode and link | Native fragment, data, relocations and private metadata | Check final branch ranges, relocation targets and total bytes |

The compiler owns selection, register allocation and encoding. Clang is only an independent reference in the experiments.

## Contract 1 · Values and joins

A parameter is defined at block entry. An operation result is available after its definition on the normal path. Every use must be dominated by its definition, including a use as an outgoing edge argument. A checked result is unavailable on the failure edge. Treat a resume entry as a new root whose restored values are explicit definitions.

For each successor, check argument count, types, ownership and source availability. Read all sources before binding any destinations. This matters on a swap such as `next(b, a)`. Represent the bindings as a parallel copy until physical locations are known. Remove identity moves, break cycles with a legal scratch location or temporary spill, and split an edge when its moves cannot safely execute at either endpoint.

Revisit loop headers until liveness and ownership facts stabilize. Include values used only by exceptional paths. Don't drop a definition because its ordinary result has no readers if the operation can still fail or has other effects.

### Worked loop

Assume `weight` takes and returns an `i64` and cannot fail or suspend in this example. The general call contract also describes failure and suspension.

```nupp
export function total(n: i64, k: i64): i64
    local sum = 0
    local i = 0
    while i < n do
        if i == k then
            sum = sum + weight(i)
        else
            sum = sum + i
        end
        i = i + 1
    end
    return sum
end
```

```text
b0(n, k)    zero = const 0
            jump b1(zero, zero)

b1(sum, i)  more = lt i, n
            branch more, b2, b6

b2          special = eq i, k
            branch special, b3, b4

b3          w = call weight(i)
            s1 = checked.add sum, w    fail site1
            jump b5(s1)

b4          s2 = checked.add sum, i    fail site2
            jump b5(s2)

b5(s)       one = const 1
            i2 = checked.add i, one    fail site3
            jump b1(s, i2)

b6          return sum
```

`b0` dominates the entire function. The header `b1` dominates both arms, `b5` and `b6`. That makes `i` available in `b5` and `sum` available in `b6`. Neither arm dominates the join, so `b5` needs its parameter `s`. A verifier test should replace `s` with `s1` in the back edge and require rejection. A second test should swap the arguments on a separate back edge and check the resulting values.

## Contract 2 · Machine instructions

Use dense instruction and operand columns, with ranges for variable-length inputs and outputs. Specify opcode, immediate or relocation, successors, source site and any exit reference. Each operand names its virtual value, register class, use or definition, timing, fixed location or tie to another operand, and legal register or memory forms. List implicit clobbers, reserved registers and temporary requirements. A target description supplies these facts and the ABI.

A distinct SSA result can be tied to an input register. For an x64 two-operand add, an old input that remains live on **either** successor must survive that overwrite. Copy it first when necessary. For a multi-instruction expansion, declare scratch registers and inputs that must remain available after the first write. See [operand timing and constraints](https://docs.rs/regalloc2/latest/regalloc2/struct.Operand.html).

### Checked operations and flags

```text
machine IR       checked.add dst, a, b -> normal, overflow(site, cleanup)
ARM64 expansion  adds dst, a, b
                 b.vs failure
x64 expansion    add dst, b       (dst tied to a)
                 jo failure
```

Keep this unit intact through register allocation, move insertion, scheduling and layout. No inserted instruction may separate its flag producer from its conditional branch. A long-branch expansion must preserve the same condition and successors. Use a corresponding unit for checked multiplication even when its expansion needs a high-half product and a comparison.

Only intentional compare reuse needs a flag value tracked across instruction boundaries. At each join, require the same compatible comparison on every incoming edge. Invalidate it on a write or clobber, including calls, arithmetic and an x64 zeroing XOR. A checked unit consumes its own condition internally and clobbers the old comparison.

### Selection and allocation

Walk operations backward within each block. Start from terminators, effects, failure edges and continuation requirements. Use verified def-use facts or a bounded demand analysis to account for cross-block uses. A reverse walk alone cannot establish single use or solve loop liveness. [Cranelift computes use state](https://github.com/bytecodealliance/wasmtime/blob/85de7f208d80ddbce37ae7457bd836ed88af250c/cranelift/codegen/src/machinst/lower.rs#L465) even with backward lowering.

Fold a legal immediate directly. A constant used twice may be cheap to materialize twice. Keep the overflow check on a dead checked result and omit its unnecessary store. Prefer placing site materialization on the cold edge when the measured layout supports it. Give different sites distinct identities even when they reach the same cleanup tail.

The first allocator assigns homes to values live across blocks, reuses registers inside each block, and handles calls and parallel copies. The independent checker tracks which logical values each location can contain at each program point. Check every use, clobber, return, spill, reload, stack alignment and callee-save restoration. Test the checker by deliberately corrupting allocations. A live register can still contain the wrong value.

## Contract 3 · Calls, failures and suspension

| Event | What the compiler must preserve |
| --- | --- |
| Call | The callee ABI, arguments, results, clobbers and normal, failure or suspension continuations |
| Failure | The original operation and source position, ordered cleanup and every value needed to execute it |
| Yield or suspended call | The semantic function revision, continuation ID, schema version, typed live values, pending results, handlers, owner paths, initialized fields, committed work and remaining drops |
| Resume or cancel | Restore the required logical facts exactly once and continue at the correct entry without repeating a wait or a committed effect |

Assign logical IDs before target-specific rewrites. After allocation, each artifact maps the relevant IDs to locations or safe reconstruction recipes. Use fixed frame slots initially. A value that survives a yield may stay in a register until the save. A resume block defines fresh values from the restored state. Test a restore with different physical layouts and without the original artifact’s location map. See the [logical frame contract](https://github.com/nupp-lang/nupp/blob/84da62ad6/specs/design/planning/rewrite-core/typed-bytecode.md#L149-L155) and [native recovery maps](https://github.com/nupp-lang/nupp/blob/84da62ad6/specs/todo/compiler/native-code.md#L74-L102).

A failure edge exists even when the function has no owners. The current [cleanup planner](https://github.com/nupp-lang/nupp/blob/c977a4612/src/compiler/edit/cleanup.nupp#L112-L124) can return no plan. Treat the three-byte counter record as one encoding for promoted integer aggregates. A managed field can require actual destruction. Intern ordered tails using the existing exact-key implementation. Merge actions only when the observable obligations and continuation agree.

### Logical resume schema, version 1

A suspension point has a static description and a saved instance. Resolve
the description by exact identity before allocating any restored owners.
IDs refer to logical declarations and values in that revision. The order
of a list is part of its meaning.

| Static field | Meaning |
| --- | --- |
| Key | Semantic function revision, continuation ID and schema version |
| Entry | Source site, yield or suspended call, normal and cancellation entries, and failure destination |
| Live values | Ordered value IDs and portable types, including values used only for cleanup |
| Pending results | Destination value IDs, result types and owner paths |
| Handlers and drops | Active handler IDs and ordered actions with their owner paths and field dependencies |

A saved frame carries that key, a link to its logical caller, typed values
in schema order, the outstanding wait or child call, initialized fields
per result, the committed effects and the remaining cleanup actions. Use
logical object IDs to preserve aliases. Do not serialize register numbers,
native addresses, return PCs or bytes from a native stack.

Reject mismatched types, missing values, impossible initialization masks
and invalid cleanup order before running the continuation. Resume and
cancel compete to consume the same saved instance once. A restore binds
fresh definitions from the saved values. It may not repeat a committed
effect or restart an outstanding call. This is the logical contract for
milestone 2. The first encoding is private to the experiment. Schema migration remains open.

## Sharing and incremental builds

Keep the BDD for pure, movable tests and the e-graph for eligible checked expressions. Rebuild regions as typed blocks. Do not carry a single mutable field map through a join. If two arms write different values, pass a joined value or keep the storage. Recompute facts per incoming edge, including for partial construction. Restrict existing straight-line optimizations to proved regions until their general forms are verified.

A job owns one function. Record every consumed callee summary, including effects, result layouts and calling conventions. Key native output by the semantic input, consumed dependencies, target, ABI, CPU features, profile and backend revision. Keep symbolic relocations separate. An old suspended frame keeps its matching revision unless a verified migration exists. Follow the [native build contract](https://github.com/nupp-lang/nupp/blob/84da62ad6/specs/todo/compiler/native-code.md#L151-L158).

Use stable tie breaks for block order, physical register preferences and spill choices. Compare one and four workers byte for byte. Bound per-function work and keep a verified fallback. Price the entire fragment after branch relaxation, including constants, helpers, veneers, exit data and alignment. The development slot is currently 1,024 bytes. Define a checked overflow strategy before larger functions depend on it.

## Backend milestones

### 1. Prove ordinary control flow and measure compiler cost

Write the three contracts, including the resume schema. Start with hand-built typed IR so that a parser gap cannot mask a backend bug. Implement the instruction printer, selectors, simple block allocator, independent checker and encoders for both targets.

Require the worked loop, a cyclic parallel copy with no spare register, a critical edge, and a loop calling a non-inlined function **every** iteration. Keep values live across that call and force spills. Compare against the IR evaluator and independent expected values. Reject a non-dominating use, a missing copy, an illegal tied overwrite and a call-clobbered live value.

Measure compile time here. Record selection, allocation, checking, encoding, linking and total edit-to-run time separately. Use matched inputs and cache states. Compare the existing and new paths for supported functions. For loops the current compiler rejects, report absolute compile cost. Flag a doubling of code generation time or more than 25 ms on a one-function edit for investigation. Neither threshold identifies the cause.

### 2. Prove suspension and ordered cleanup

Keep the simple allocator. Start with fixed slots. Add a suspendable call and a yield inside a loop, a value live only for cancellation, and a partially initialized result. Exercise normal return, failure, cancellation and resume. Require actual saved files in both directions between ARM64 and x64. Use different physical locations in a second test. Compare logical state, observable effects, error site and destruction order. Never rely on copying a native stack. Record Rosetta separately from native x64 hardware.

Do this before tuning the allocator. A new obligation discovered here can change instruction operands, liveness, clobber sets and recovery maps.

### 3. Allocate across the whole function and judge code quality

Keep the block allocator as a reference using the same interface and checker. Coalesce compatible edge moves, choose which values to preserve across calls and measure spills, reloads, moves, hot branches, bytes, build latency and execution. Evaluate loop rotation, redundant-check elimination and block placement independently. Do not credit the allocator for a changed loop shape.

Switch over after verifying semantics, bounded work and deterministic output on current fixtures and the new acceptance cases. Investigate any size regression with the instruction trace. Retain the prior smaller encoding during migration where needed. Delete duplicated selection logic once the common path meets the agreed requirements. Avoid a third encoder.

### 4. Compile source loops through the workspace

Lower scalar source to the same graph. Check nested scopes, join arguments
and overflow locations. Compare a clean compile with a one-declaration
edit and undo. Measure both loop workloads from files.

## Milestone 1 measurements

The [driver](../../../../bench/first-edit/machine.nupp) exercises the new
selector on hand-built typed loops and on one function lowered from source.
The source frontend still cannot compile these loops. Keep the existing
decision and frame paths available until the remaining milestones pass.

Run `./bin/nupp run bench/first-edit/machine.nupp` from the root on a Mac
with Rosetta and the command-line developer tools. Set `PILOT=1` for a
short correctness run. Measurements here use [450edd44a](https://github.com/nupp-lang/nupp/commit/450edd44a99ab13729950069c2aa21f65cadd157)
on an Apple M5 Pro running macOS 26.6 with core seed 0.0.15-core-seed.15.
The host compiler runs natively for both targets. Only the x64 executables
run under Rosetta.

| Target | Function | Compile µs | Bytes | Run ms |
| --- | --- | ---: | ---: | ---: |
| ARM64 | Worked loop | 233.3 | 248 | 27.88 |
| ARM64 | Critical edge with swap | 161.1 | 176 | 30.96 |
| ARM64 | Call every trip | 163.8 | 212 | 49.08 |
| ARM64 | Checked increment | 33.5 | 44 | 31.96 |
| ARM64 | Increment through frame encoder | 30.4 | 92 | 47.27 |
| x64 | Worked loop | 235.3 | 263 | 48.89 |
| x64 | Critical edge with swap | 155.4 | 193 | 36.10 |
| x64 | Call every trip | 163.4 | 219 | 60.42 |
| x64 | Checked increment | 32.6 | 43 | 48.21 |
| x64 | Increment through frame encoder | 32.1 | 142 | 64.22 |

Each compile sample averages 25 fresh jobs over the same input in a warm
process with no fragment cache. Times include verification. One and four
workers produced identical bytes on the four new jobs. Timings use one
worker. Sizes include exits before slot padding and exclude the separate
`weight` leaf (20 ARM64 bytes or 16 x64 bytes). Each two-slot development
executable stayed at 51,344 or 26,768 bytes respectively.

Run times include process launch and output. Each launch executes 20
million loop trips or 20 million full increment calls with the same
caller frame setup on both increment paths. The worked loop calls
`weight` only at 7. The frequent loop adds 7 to the running sum before
each call and keeps that sum live across the call. Here `weight(7)` is
14 and other inputs return unchanged. The earlier assembly study used a
different helper and harness. Only the increment has a matched baseline.

After one warm-up, alternate forward and reverse order for 24 groups.
Report medians. Paired changes use the median of per-group ratios and a
95% percentile interval from 10,000 bootstrap resamples of groups.
For the increment, ARM64 compile time rose 10.7% (8.8% to 12.5%) and
execution time fell 32.3% (32.1% to 32.6%). The x64 compile change
was −3.4% (−5.5% to −1.5%), inconclusive against a 5% margin. Execution
time under Rosetta fell 25.0% (24.8% to 25.2%). Neither comparison
establishes a compiler-wide change.

### Where the time goes

| Worked loop, µs | Verify | Select | Allocate | Check allocation | Encode |
| --- | ---: | ---: | ---: | ---: | ---: |
| ARM64 | 50.3 | 11.1 | 16.7 | 89.7 | 55.8 |
| x64 | 50.6 | 10.7 | 16.8 | 90.4 | 63.0 |

The independent checker was the largest stage. Keep it enabled as
suspension changes liveness. The ARM64 ordinary path still stores and
reloads a checked result before copying it to a block parameter. Preserve
this baseline for the whole-function allocator.

For the edit test, alternate the source between `x + 1` and `x + 2`.
Parse and lower that declaration, compile it, patch its slot, sign,
verify and launch the new executable, then check the output. The driver
supplies the changed declaration directly and reuses the helper. This
excludes project discovery and editor work. Stage medians need not sum
to the median total.

| Target | Cold link ms¹ | Patch ms | Sign and verify ms | Launch ms | Edit median ms | Edit p95 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| ARM64 | 39.3 | 5.0 | 18.6 | 91.5 | 115.8 | 119.6 |
| x64 | 33.6 | 4.3 | 14.6 | 201.6 | 220.6 | 231.5 |

¹ The cold link is a single full link of the increment timing harness,
separate from the 24 edits. It excludes signing. The edit totals exceed
the proposal's 25 ms investigation threshold. First launch after
replacement accounts for most of the time. Against the frame encoder,
the paired edit change was +0.6% on ARM64 (−1.2% to +1.4%) and +0.3% on
x64 (−0.5% to +1.0%). Both are within the 5% margin.

## Milestone 2 measurements

Run `./bin/nupp run bench/first-edit/resume.nupp` on the MBP. The
[driver](../../../../bench/first-edit/resume.nupp) builds two linked
fragments from typed IR. Each loop trip yields, then calls a child
that yields before a checked increment. The parent adds the induction
variable to the result. A zero-trip loop returns immediately.

The file tests make 20 transfers between separate processes. Each
direction runs once with matching layouts and again with reversed
destination slots. The host writes the logical save, reopens it, checks
the revisions and materializes the receiving frame with the destination
maps. The driver links this input into the receiving harness and calls
the already compiled fragment with poisoned entry arguments. Only the
logical save crosses targets. A yield needs 176 bytes and a suspended
call needs 232. Equivalent saves from ARM64 and x64 matched byte for byte.

The checks cover the second loop trip, cancellation at either depth,
two distinct overflow sites, cleanup order and the count of committed
operations. A child is cancelled before its parent. The parent discards
its initialized field before releasing the rollback token. The test
uses promoted scalar ownership and records the two actions in order.
A successful resume commits the partial result. A consumed ticket cannot
be reused. Independent runs fork the same fixture to exercise alternative
outcomes. This does not provide process-wide replay protection.

### Cost of two linked functions

On the same MBP and seed as milestone 1, [eff0e6b1c](https://github.com/nupp-lang/nupp/commit/eff0e6b1c3cbe73e553b52528057a4225c16d0f1)
produced the following medians. Intervals are 95% percentile intervals
from 10,000 bootstrap resamples of 24 warm runs.

| Target | Compile both, ms | Parent + child bytes | Execution, ms |
| --- | ---: | ---: | ---: |
| ARM64 | 2.82 (2.80–2.84) | 624 + 236 | 21.16 (21.10–21.32) |
| x64 under Rosetta | 2.88 (2.86–2.90) | 684 + 233 | 31.60 (31.40–31.88) |

Each sample compiles both functions on one native worker with no fragment
cache. Recovery maps and semantic revision keys took 2.41 and 2.42 ms
respectively. Allocation took 21 and 22 µs. The ordinary milestone 1
loop still occupied 248 and 263 bytes and compiled in 231 and 235 µs.

Execution includes launch and output for two million trips with **four
million in-memory suspensions**. The caller re-enters after each native
stack unwinds. File I/O for migration, compilation, linking and signing
are separate. The full harness links took 38.9 and 32.0 ms before signing
(single samples). The code sizes exclude the harness and slot padding.
These workloads first became executable in milestone 2.

This first implementation admits one suspended child, eight live i64
values per frame, one initialized field and one rollback owner. It uses
fixed slots and a synchronous host driver. General managed fields, deeper
call chains, handlers and concurrent resume or cancellation remain open.

## Milestone 3 measurements

For the typed graph path, assign homes across blocks using interference
masks. Coalesce a block argument with its destination when they cannot
be live together. Keep values live across calls in preserved registers
or stack words. Pin suspension transfers to their checked fixed homes.
The independent checker invalidates volatile registers on calls and
checks tied inputs, simultaneous edge copies and resume coverage.

During migration the selector keeps the smaller fragment, preferring
the block allocator on ties. Encoding and checking both alternatives
initially cost about twice the reference compile time on the worked
loop. The selector now counts a lower bound on mandatory reference
instructions. If even that bound exceeds the whole-function size,
skip the reference encoding. Always check the selected plan.

Run both drivers from the repository root.

```sh
ALLOCATE=1 ./bin/nupp run bench/first-edit/machine.nupp
ALLOCATE=1 ./bin/nupp run bench/first-edit/resume.nupp
```

### Paired allocator comparison

[81cbc81ab](https://github.com/nupp-lang/nupp/commit/81cbc81ab1e70761815c49d3666b760940ac4874)
on the same MBP and seed. These are the repeat measurements after the
other local validation jobs finished. Each pair below gives block
allocation first and whole-function allocation alone second.

| Target | Loop | Compile µs | Bytes | Execution ms | Paired change in execution, 95% interval |
| --- | --- | ---: | ---: | ---: | ---: |
| ARM64 | Worked | 240 → 300 | 248 → 176 | 26.67 → 12.94 | −51.5% (−52.2 to −51.0%) |
| ARM64 | Swap | 169 → 205 | 176 → 112 | 29.15 → 12.77 | −56.1% (−57.4 to −55.7%) |
| ARM64 | Frequent call | 179 → 218 | 212 → 164 | 45.90 → 17.08 | −62.6% (−64.5 to −61.0%) |
| x64 | Worked | 252 → 297 | 263 → 178 | 42.41 → 18.65 | −56.7% (−58.9 to −53.7%) |
| x64 | Swap | 167 → 203 | 193 → 98 | 34.05 → 18.44 | −46.0% (−46.3 to −45.6%) |
| x64 | Frequent call | 176 → 225 | 219 → 171 | 57.73 → 26.82 | −53.5% (−54.2 to −53.1%) |

Use the milestone 1 method with 24 groups, rotating the start of each
pair of mirrored rounds to distribute periodic host pauses. The compiler
runs on ARM64 for both targets. The x64 programs run under Rosetta.
Compile samples average 25 jobs per function. Execution includes launch,
20 million trips and output. One and four workers agreed byte for byte.

Including the size comparison, the default compiled the worked loop in
325 µs for both targets. Its paired compile changes were +35.1% on ARM64
(+26.8 to +38.9%) and +28.8% on x64 (+23.3 to +32.4%). It chose the
same whole-function fragments shown above. The default ran in 12.85
and 18.64 ms, down 51.8% and 56.0%. With concurrent local validation
the corresponding decreases were 57.7% and 52.3%.

The edit driver alternated equality and less-than on the second test
of the typed loop, then patched, signed, launched and checked the
result. Median edit times were 111.46 and 215.83 ms with p95 of 117.29
and 227.16 ms. Paired changes of −0.5% (−1.0 to +0.7%) and −1.1%
(−1.7 to +0.5%) were within the 5% margin.

### What changed inside a trip

Counts follow a continuing path without overflow in the linked code.
Count calls as branches and exclude the callee body. Loads and stores
are stack accesses. The remaining load on a frequent call restores
the frame pointer.

| Loop | Instructions | Loads | Stores | Register moves | Branches |
| --- | ---: | ---: | ---: | ---: | ---: |
| Worked, ordinary arm | 24 → 9 | 10 → 0 | 5 → 0 | 0 → 0 | 5 → 5 |
| Swap | 20 → 10 | 8 → 0 | 5 → 0 | 0 → 3 | 4 → 4 |
| Frequent call, ARM64 | 27 → 13 | 11 → 1 | 6 → 0 | 0 → 2 | 6 → 6 |
| Frequent call, x64 | 28 → 14 | 11 → 1 | 6 → 0 | 1 → 3 | 6 → 6 |

Restricting the allocator to two preserved registers instead of four
brought back eight loads and five stores per frequent-call trip. It
took 40.38 ms on ARM64 and 58.35 ms under Rosetta. Keeping the frame
pointer alive and moving values through calls still deserve measurement.

Rotation alone reduced the worked loop to eight instructions but grew
the fragments to 204 and 202 bytes. Rotation alone changed median time
by −1.3% and −0.3%. Ordinary-arm fall-through alone changed it by −5.5%
and +2.4%. Combining them changed it by −18.9% on ARM64 (−20.0 to
−17.0%) and +3.5% on x64 (+2.6 to +4.3%). Under competing load the
combined ARM64 change was only −1.7% (−7.7 to +0.3%). Keep the loop
shape experimental.

In a separate fixture-only experiment the guard `i < n` proves the unit
increment safe. Replacing just its overflow branch with equal-width
padding changed time by −4.2% (−18.8 to +0.3%) and −0.2% (−1.3 to
+1.2%). This holds layout fixed and leaves the cold stub in place.
Milestone 3 kept the original checks. Milestone 5 applies proofs to
source loops with variable indexing.

All 20 file transfers passed again. With the size check, the two
suspending fragments used 604 + 236 ARM64 bytes and 657 + 233 x64 bytes.
The reference child stayed smaller on both targets. Compiling both jobs
took 3.20 and 3.36 ms. The two-million-trip suspension run took 21.56
and 30.10 ms. These are absolute measurements. The graph fixtures
still precede general frontend support and the old source paths remain
in service for operations outside the graph subset.

## Milestone 4 measurements

The [source driver](../../../../bench/first-edit/sourceloops.nupp) reads
[two loop workloads and Fibonacci](../../../../bench/first-edit/edition/loops.nupp)
and an [imported helper](../../../../bench/first-edit/edition/weights.nupp).
It passes both files to the rewrite workspace. The frontend resolves the
import, checks the helper's calling convention and builds the typed graph
from the source. No benchmark code supplies blocks, edges or link slots.

```sh
./bin/nupp run bench/first-edit/sourceloops.nupp
```

Use [93bb529bb](https://github.com/nupp-lang/nupp/commit/93bb529bba26e37e4c868c449b3e793ce9dc9fde)
on the same MBP and pinned seed as milestone 3. The compiler runs on
ARM64 for both targets. The x64 programs run under Rosetta. After a warmup,
take the median of 24 rounds. Each compile sample averages eight fresh
workspaces with one worker. Input buffers are already in memory. The timer
covers opening the workspace, resolving both files and producing all four
native fragments. Linking, signing and execution are separate.

| Target | Empty fragment cache, ms | One declaration edited, ms | Undo, ms |
| --- | ---: | ---: | ---: |
| ARM64 | 4.56 (4.50–4.60) | 3.86 (3.83–3.89) | 3.48 (3.48–3.50) |
| x64 | 4.43 (4.39–4.48) | 3.86 (3.85–3.87) | 3.49 (3.48–3.50) |

Both timing tables report 95% percentile intervals from 10,000 bootstrap
resamples of the 24 rounds after rebuilding the compiler.

The edit changes `i == k` to `i <= k`. Only `total` is selected and
patched. Undo reuses every fragment. Both edits still parse the files,
resolve names and compute declaration keys. Those steps deserve a profile
before another allocator experiment. Milestone 3 timed a single job
starting at a hand-built graph, so its compile time has a different scope.

| Declaration | ARM64 bytes | x64 bytes |
| --- | ---: | ---: |
| Imported helper | 20 | 16 |
| Weighted loop | 176 | 178 |
| Call on every trip | 164 | 171 |
| Fibonacci | 104 | 94 |
| Total | 464 | 459 |

Counts exclude the probe and unused space in each 1,024-byte slot. The
signed executables occupied 51,344 and 30,896 bytes. Both timed loops
matched the milestone 3 fragment sizes. The ordinary path through
`total` still has nine instructions and no stack accesses on either target.

| Workload | ARM64, ms | x64 under Rosetta, ms |
| --- | ---: | ---: |
| One helper call per run | 13.67 (13.27–13.98) | 19.25 (18.40–19.68) |
| One helper call per iteration | 18.29 (17.93–18.59) | 26.86 (26.65–27.34) |

Each execution sample includes launch and output for 20 million iterations.
The driver alternates the order of the two launches, checks the results
and compares the code from one and four workers. A separate native run
checks the original output, the patched output and undo. Fibonacci succeeds
at 92 and reports the original addition at 93. Checked subtraction reports
the correct arm even at the signed limits.

### Source coverage

The current graph path handles scalar `i64` locals, assignments, nested
`while` loops, signed comparisons, branch joins, checked addition and
subtraction, calls to unframed unary helpers and a final scalar return.
A loop carries only bindings assigned in its body. At a branch join, names
with the same ordered pair of incoming definitions share a block parameter.
A helper body edit can reuse callers at unchanged slots. A changed signature
or frame requirement is checked before a cache hit.

The existing selectors still handle return trees and straight-line ownership.
Milestone 4 stopped at scalar loops. Suspension across a source loop
remains open.

## Milestone 5 measurements

The [indexing driver](../../../../bench/first-edit/indexing.nupp) builds
eight functions on the MacBook Pro. Its timed function writes each index
into an eight-element local array and reads it back. Both targets keep
the loop condition. The optimized loop has no bounds branch on either
access and no overflow branch on the increment.

```sh
INDEX_TIMINGS=1 ./bin/nupp run bench/first-edit/indexing.nupp
```

| Target and mode | Fresh (ms) | Edit (ms) | Undo (ms) | All code (bytes) | Loop function (bytes) | Run (ms) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| ARM64 checked | 8.67 | 6.82 | 5.95 | 1,220 | 292 | 14.00 |
| ARM64 optimized | 8.87 | 6.84 | 5.91 | 1,124 | 220 | 11.34 |
| x64 checked | 8.70 | 6.72 | 5.99 | 1,184 | 276 | 21.41 |
| x64 optimized | 8.18 | 6.47 | 5.89 | 1,092 | 207 | 19.38 |

Times are medians of five samples after one warmup on December 31, 2026.
Compilation starts with source in memory and one worker. A fresh build
checks eight functions, an initializer edit checks one and undo checks
none. Both modes compute facts for effects, so the difference measures
the cost of applying proofs along with normal timing variation. The
experiment does not isolate the cost of analysis. Code sizes exclude
slot padding, the caller and signing.

Each execution includes launch, two million calls and output. The driver
alternates launch order. Elapsed time fell 19% on ARM64 and 9.5% on x64
under Rosetta. These results cover this small loop on one machine.
The 18 probes per mode and target check results, status and source sites,
including a clear through an alias between the loop condition and load.

### What proves an access

Every subscript produces a guard. For [source loops](compiler-reset.md#bounds-checks-and-proofs)
each guard reads the current length of the array shared by all its aliases.
The [analysis](../../../../src/compiler/edit/bounds.nupp) tracks signed
ranges and comparisons with that length. A clear invalidates those
relations for the owner. Calls conservatively invalidate them for every
array. A saved integer length still describes the value read earlier.

Every incoming edge must support a fact at a join. A growing interval
widens at a back edge. Reduction starts after convergence and records
the original guard, index, owner, length and evidence for each bound.
Effects and the storage verifier use those results. The
[certificate checker](../../../../tests/compiler/ir/boundscheck.nupp)
checks block entries against every predecessor and checks each proposed
removal against the original operations. Exceeding 8,192 work units
discards partial results. Unproved accesses retain their runtime checks.
A possible failure in an `@noraise` function produces a diagnostic.

The current slice supports local `Array<i64>` literals with fixed
capacity, aliases, indexed reads and writes, length and `clear()`.
Straight-line ownership uses the same range test with literal widths
and keeps the original cleanup order. Array parameters, growth and
proofs across suspension or function boundaries remain open.

## Evidence from the loop

### What the original listings establish

The supplied listings contain 128 ARM64 bytes in 32 instructions and 96 x64 bytes in 36 instructions. All nine local branch offsets in each listing resolve to the printed destinations. Calls still require relocations. The examples use a test exit routine. They do not encode Nupp’s full cleanup or suspension contract.

For the new ARM64 measurements, the non-leaf prologue links the saved frame record with `mov x29, sp`. That adds four bytes to the original listing. See [Apple’s ARM64 register rules](https://developer.apple.com/documentation/xcode/writing-arm64-code-for-apple-platforms#Respect-the-purpose-of-specific-CPU-registers). The original x64 results were collected under Rosetta. The new timing studies below are ARM64 only.

The earlier hand-built comparison reported 29 common-path instructions with stack slots, 18 with per-block allocation and nine with whole-function allocation. These are useful targets for the first allocator experiment. No production selector generated those numbers. They cannot establish whether a forward or backward selector compiles faster.

### Why nine instructions become seven

The signed body guard proves `i < n <= i64.max`, so `i <= i64.max - 1`. The value tested is the value incremented, and the unit increment cannot underflow. Remove only the overflow check on that increment. Preserve the checked sum on both arms. The proof must hold on every path, including any resume edge. Require a new proof for another step size or a changed induction value.

Retain the entry guard so zero and negative trip counts execute no body. Use the bottom comparison as the back edge. That removes one common-path jump. Rotation may duplicate a test or increase code size. Check that the test can be placed safely and measure the layout.

```text
entry       if i >= n, return sum
body        if i == k, branch special
            sum = checked.add sum, i       fail site2
step        i = add i, 1                   proved safe
            if i < n, branch body
            return sum
special     w = call weight(i)
            sum = checked.add sum, w       fail site1
            jump step
```

### Study 1 · Fixed allocation, two independent changes

On an Apple M5 Pro, hold the saved registers, accumulator, induction variable, helper and input fixed. Change the increment proof and rotation independently. Compare Apple Clang 21.0.0 at `-O2` on equivalent C checked additions. The sizes below count only the function’s object-file `__text`.

| ARM64 version | Bytes | Common-path instructions | Median user time, ms |
| --- | ---: | ---: | ---: |
| Checked increment, top test | 132 | 9 | 132.05 |
| Remove increment check | 120 | 8 | 123.93 |
| Rotate only | 136 | 8 | 130.26 |
| Both changes | 124 | 7 | 104.40 |
| Clang reference | 128 | 7 | 79.61 |

Across 20 paired groups, the combined change reduced user time by **21.2%** against the original layout (95% bootstrap interval 15.5% to 24.9%). The Clang reference used **25.0% less** than the combined version (20.8% to 29.5%). Matching the instruction count left a substantial timing gap. The reference in this rerun is 128 bytes. The original pitch reported 132 for its own C build.

### Study 2 · Keep the seven instructions and change layout

In the first combined version the ordinary arm is reached by a taken branch around the call. In the alternate layout, invert that branch, move the call arm out of line and let the ordinary arm fall through. The ordinary path now takes only the loop back edge on a continuing iteration without overflow.

| ARM64 version | Bytes | Common-path instructions | Median user time, ms |
| --- | ---: | ---: | ---: |
| Both changes, branch to ordinary arm | 124 | 7 | 105.93 |
| Both changes, fall through to ordinary arm | 124 | 7 | 76.22 |
| Clang reference | 128 | 7 | 74.51 |

Across 24 paired groups, the alternate layout used **26.0% less** user time (95% interval 22.4% to 32.0%). The paired Clang change relative to fall-through was −2.9% (−8.6% to +4.5%). That interval crosses zero and extends beyond a 5% equivalence margin. The result supports measuring layout independently. It neither proves a tie nor isolates one microarchitectural cause.

### Method and limits

Each process called `total(300000000, 7)` with `weight(i) = 2 * i`. This makes exactly one helper call in 300 million iterations. The common path is unusually predictable. Test frequent calls separately before generalizing. Validate zero and negative inputs, equality at the ends of the range, no match, and both reachable overflow sites. Site 3 is unreachable in this function.

Warm each executable once, then balance order by rotating shuffled groups. Measure child user CPU time including startup. Report medians and paired percentage changes computed from individual ratios. Use 10,000 bootstrap resamples of paired groups for percentile intervals. Compare variants within each study. The two sessions have different baselines. The C reference and assembly are experiments outside the compiler.
