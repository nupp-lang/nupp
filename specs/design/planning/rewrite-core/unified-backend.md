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

Run `./bin/nupp run bench/first-edit/resume.nupp` for transfer checks
on the MBP. Set `RESUME_TIMINGS=1` for the full timing loop. The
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
RESUME_TIMINGS=1 ALLOCATE=1 ./bin/nupp run bench/first-edit/resume.nupp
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

### Zero-based iteration

`for i in range(n) do` captures the bound once. The first value is zero
and the last is `n - 1`. A nonpositive bound runs no iterations.
`for i in range(first, stop) do` evaluates `first` and then `stop`,
each once, and never produces `stop`. A third argument is the step. It
is a nonzero integer literal for now. With a negative step the loop
counts down and ends before `stop`. A step other than 1 or -1 ends the
loop instead of trapping when the next value would pass the integer edge.
`for i, value in xs do` captures the initial length of a word array
and reads the element at each index. `for i, value in ipairs(xs) do`
is the same loop. A private counter advances even if the body assigns
to the local `i`. Neither binding escapes the body.

`range` and `ipairs` are recognized in a loop header only. A parameter,
local, function, constant or import with the same name takes the name
away, and the header is then an error. Neither is a value yet, because
the replacement has no function values, methods or inlining. The
[language core](language-core.md#method-protocol) defines
`for a, b in x` through `__iter` and `__next`. `range(...)` becomes a
small struct with those two methods once they exist, and inlining
`__next` must produce these same loops. The header rule must not accept
a program that means something else under that definition.

Both forms use the existing loop graph. Each element read first emits
a bounds operation. The [tests](../../../../tests/compiler/ir/iteration.nupp)
replay the proofs independently. The check disappears in the sum loop.
They also compare each `range` and `ipairs` loop with the `while` loop
a person would write: the two graphs must match operation for operation.
Clearing the array on the first pass invalidates its length fact, so the
next read traps at the loop header. The [binary field writer](../../../../src/compiler/edit/fieldwriter.nupp)
uses the element form after capture discards the seed iterator wrapper.
The seed never exposes its one-based index to the writer.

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

Milestone 5 supported local `Array<i64>` literals with fixed
capacity, aliases, indexed reads and writes, length and `clear()`.
Straight-line ownership uses the same range test with literal widths
and keeps the original cleanup order.

## Milestones 6 through 8

The [growth driver](../../../../bench/first-edit/growth.nupp) builds
eight functions from source. A caller can pass the same array in two
argument positions. A push through one parameter then changes the length
seen through both. With two distinct arrays the same read can fail.

```nupp
export function growAliased(xs: Array<i64>, ys: Array<i64>): i64
    xs:push(42)
    return ys[#xs - 1]
end
```

For two names for the same one-element array, the result is 42. For
distinct one-element arrays, the load fails at the opening bracket.
The compiler keeps that check because the signature permits both calls.

### 6. Array parameters

A borrowed `Array<i64>` uses one argument register. It points to a
descriptor containing length, capacity, element address and a flag
that distinguishes heap storage from inline storage. A local alias
shares the same descriptor. The caller owns the allocation across
both successful and failed calls. Direct tail transfers forward the
leading parameters in order. A cached caller must still agree with
the callee on which arguments are arrays.

### 7. Growth

The first push beyond capacity allocates space and copies the inline
elements. Later expansions use `realloc`. Capacity doubles with a
minimum of four elements and a limit of 2⁶⁰ − 1, keeping the byte count
within signed 64 bits. A failed expansion leaves the original descriptor
intact. The common exit releases heap storage owned by the function.
Arrays that never grow retain the compact frame layout.

The linker includes one pair of [growth and release routines](../../../../src/compiler/edit/arrayruntime.nupp)
if any function pushes. Adding the first push or removing the last
changes the image layout. Editing the pushed value patches one slot.
The driver checks all three edits and launches each result. A separate
link test made the allocator return null on the first or a subsequent
allocation. Both targets preserved the failing push site and the earlier
bounds failure in a separate probe.

### 8. Proofs after mutation

The [analysis](../../../../src/compiler/edit/bounds.nupp) can use a
successful push to prove that the old length indexes the new element.
Growth preserves an existing strict upper bound on an index. Only the
actual target is known to have gained an element. Another parameter may
still have its previous length. A clear loses the old lower bound and
all index relations for every possible alias. A saved integer length
does not track a later mutation.

A nonempty guard proves `xs[#xs - 1]` safe. The independent checker
replays each transfer and rejects a fabricated proof after a clear.
A push can fail even when the following access is proved safe, so
`@noraise` still rejects it.

### Measurements

Run `GROWTH_TIMINGS=1 ./bin/nupp run bench/first-edit/growth.nupp`
on the MBP. This run used an Apple M5 Pro on macOS 26.6 on December 31,
2026, with x64 under Rosetta. The base was `8ef22ad7f` with the changes
in this section. The installed bootstrap compiler bundle had SHA-256
`442df64f1a77905ec4356fc06a6faacae0c01040fd4bfd4244f200c432d0cda3`.

| Target | Proof removal | Workers | Fresh (ms) | Edit (ms) | Undo (ms) |
| --- | --- | ---: | ---: | ---: | ---: |
| ARM64 | Off | 1 | 10.84 | 8.16 | 6.90 |
| ARM64 | On | 1 | 10.36 | 7.91 | 7.00 |
| ARM64 | Off | 4 | 169.25 | 8.42 | 6.95 |
| ARM64 | On | 4 | 171.20 | 8.10 | 6.99 |
| x64 | Off | 1 | 10.58 | 8.23 | 7.05 |
| x64 | On | 1 | 10.18 | 7.60 | 6.73 |
| x64 | Off | 4 | 172.15 | 8.41 | 6.93 |
| x64 | On | 4 | 167.88 | 7.93 | 6.88 |

Each compile time is the median of five runs after a warmup, starting
from in-memory source. A new fragment cache checks eight declarations,
an initializer edit checks one and undo checks none. Both modes compute
facts for effects. Both worker counts produce identical fragments.
The four-worker dispatch costs far more than it saves at this scale.
One worker remains the default.

| Target | Proof removal | Function bytes | Shared bytes | Sum (ms) | Growth (ms) |
| --- | --- | ---: | ---: | ---: | ---: |
| ARM64 | Off | 1,616 | 236 | 11.28 | 65.31 |
| ARM64 | On | 1,272 | 236 | 9.71 | 65.21 |
| x64 | Off | 1,656 | 196 | 18.83 | 91.01 |
| x64 | On | 1,324 | 196 | 18.17 | 91.35 |

Code includes both helpers once and excludes the launch probe, slot
padding, linker stubs and signing. The sum runs a million calls over
eight borrowed elements. Growth runs 200,000 calls, each starting with
one inline element, growing to 65 and freeing the allocation. Each time
includes launch, argument setup and output. The table gives medians of
11 runs per executable after a warmup, alternating launch order.

Taking the median of the paired changes gives a different estimate
from dividing the two medians. The sum took 15.1% less time on ARM64
and 2.5% less on x64. The growth workload showed a small possible
slowdown on ARM64 and no clear change on x64. The 95% bootstrap intervals
for the paired changes were −17.6% to −11.0% and −8.0% to −0.02% for
the sum, +0.1% to +5.3% and −5.2% to +3.2% for growth. These are
measurements of the two loops on one host.

This slice specializes the `i64` operations. The general library
implementation, arrays as results, live spans, inference across calls
and proofs across suspension remain open. The development linker still
reserves 1,024 bytes per function.

## Milestone 9. Compiler modules

The [module driver](../../../../bench/first-edit/realmodule.nupp) compiles
two complete import trees from the checkout. [Worker limits](../../../../src/compiler/edit/limits.nupp)
import three job limits. [Register encoders](../../../../src/compiler/edit/x64fields.nupp)
import two constants to build x64 instruction fields. Both native targets
run all five functions. The x64 scalar and array encoders use the register
helpers in production. The test checks 256 register pairs per helper against
an independent calculation and the host functions.

The [input reader](../../../../bench/realmodules.nupp) changes exported
integer annotations to `i64` in four files. Reversing that edit recovers
the exact files. The compiler requires types on exported constants and
rejects the seed's `integer`. The host still runs the compiler. A rejected
input produces a diagnostic without a fallback.

Scalar graphs support AND, OR, XOR and logical shifts by integer constants
from 0 through 63. Lowering checks the count and the IR verifier checks
the defining constant again. Dynamic counts remain outside this subset.
The native driver covers both shift boundaries and the sign bit.

### Edit work

A cold build parses and binds both files per root. Changing `WORKERS`
from 4 to 3 or `REG_MASK` from 7 to 3 parses the constants file, rebinds
both files and checks and selects one function. Undo reuses every
fragment. A body edit with the same exported names and constant values
lets importers keep their bindings. The session still walks declarations
and checks call contracts. An edit publishes new syntax, bindings, keys,
proofs and fragments together after the last cancellation check.

The editor interns up to 128 complete declaration key inputs of at most
4 KiB each. A hit reuses the digest. Larger inputs still get hashed.
The mapped cache format is unchanged. The selector runs batches of up
to three bodies on the caller even if four workers are available.

| Target | Module | Fresh (ms) | Edit (ms) | Undo (ms) | Fresh with a four-worker limit (ms) |
| --- | --- | ---: | ---: | ---: | ---: |
| ARM64 | `limits` | 1.925 | 0.836 | 0.074 | 1.900 |
| ARM64 | `x64fields` | 3.092 | 0.942 | 0.088 | 3.107 |
| x64 | `limits` | 1.943 | 0.855 | 0.077 | 1.857 |
| x64 | `x64fields` | 3.394 | 1.007 | 0.094 | 3.404 |

The first three columns of times use one worker. Before the dispatch
change, the four-worker limit took 65 to 76 ms for a fresh build. Before
key reuse, one-worker edits took 1.6 to 2.4 ms and undo took 1.6 to 2.3 ms.
That exploratory run also used inferred types on the constants. These
small workloads measure worker startup and repeated hashing. They cannot
predict whole-compiler speed.

### Native output

| Target | Module | Code bytes | Bytes patched on edit or undo | Timed function | Million calls (ms) |
| --- | --- | ---: | ---: | --- | ---: |
| ARM64 | `limits` | 72 | 32 | `workers` | 5.063 |
| ARM64 | `x64fields` | 160 | 52 | `modrm` | 5.850 |
| x64 | `limits` | 58 | 26 | `workers` | 12.878 |
| x64 | `x64fields` | 160 | 48 | `modrm` | 11.982 |

The selector compares both allocators on single-block scalar chains.
It keeps the block plan on a size tie. A final return falls through
to the epilogue if no edge copies, resume code or failures intervene.
Together these changes took the register encoders from 220 to 160 bytes
on ARM64 and from 234 to 160 on x64. The disassembly for `modrm` has no
spills. Comparing plans costs compile time. The earlier one-worker fresh
builds took 2.909 and 2.855 ms respectively. The earlier launches took
6.335 and 13.769 ms. The runs were sequential and include startup, so
the difference cannot isolate the cost of a call.

Code bytes count the whole module before slot padding. Patch bytes count
one function. After each link, the driver checks the executable and the
return values. Timed launches include startup, the fixed-input call loop,
one output record and exit. These numbers include Rosetta on x64.

Run `MODULE_TIMINGS=1 ./bin/nupp run bench/first-edit/realmodule.nupp`.
The MBP used an Apple M5 Pro, macOS 26.6 and the bootstrap bundle above
on December 31, 2026. The change is based on `a20e80046`. Each sample
series drops a warmup. Compile medians use five new workspaces with
in-memory buffers, excluding discovery, migration, linking and signing.
Launch medians use seven runs. For the register encoder, 95% percentile
intervals from 10,000 bootstrap resamples were 0.916 to 0.995 ms for the
one-worker ARM64 edit and 0.989 to 1.078 ms on x64. Launch intervals
for `modrm` were 5.359 to 5.999 ms and 11.837 to 12.896 ms, respectively.
These intervals describe variation within one session.

## Milestone 10. Borrowed calls

[Recovery](../../../../src/compiler/edit/recovery.nupp) uses the
[slot calculators](../../../../src/compiler/edit/resumeslots.nupp) to
assign live values in forward or reverse order. The replacement compiles
both calculators, their [generic helper](../../../../src/compiler/edit/live.nupp)
and the [slot limits](../../../../src/compiler/edit/slots.nupp) from the
checkout. The bootstrap host runs the compiler. The benchmark migrates
the exported parameter and result types and constant annotations in memory.

Each call infers `T = i64` from an `Array<i64>` argument. The resolver
emits one `position<i64>` for both callers and skips unused templates.
The declaration key includes the concrete type and referenced constants.
Caller keys include the target name, signature, array arguments, effects
and relative slot. Changing the limit from 8 to 7 reselects only the
helper. Changing whether it can fail forces a new caller check, even
if another operation in the caller can already fail.

### Borrow and failure contracts

The supported helper takes one `Span<T>`, reads its length synchronously
and returns an `i64`. A template can use the length without inspecting
an element, resizing the array, storing the view, forwarding it or
suspending. The source checker enforces those restrictions before
specialization.

The binder infers `i64` from an `Array<i64>` and `u8` from an
`Array<u8>` or a leading `Span<u8>`. An explicit argument must match.
For example, `size::<u8>(data)` and `size(data)` on the same byte
array share one instance. Demand from cached and edited modules uses
the same qualified name and element type. The resolver emits requested
instances in declaration order, with `i64` before `u8` within a template.
Removing the last caller of one type drops just that instance.

The two representations need distinct call instructions. A word borrow
passes the address of the length word shared by inline arrays and
descriptors. A byte view passes the data pointer and length. The
[span binding tests](../../../../tests/compiler/ir/spanbinding.nupp)
exercise both representations and remove and restore demand on edit.

The call clobbers volatile registers. The caller reloads its frame
pointer and checks the returned status. The length facts used for bounds
proofs remain valid through this read-only call. A call that could
resize the array still invalidates them. The caller checks the helper's
failure effect at `@noraise` boundaries.

A failed borrow reports the slot distance to the helper in the high
word of its failure site. The low word retains the byte offset within
the failing declaration. The caller runs its own cleanup on either exit. The probe can increment a counter after
the heap guard immediately before calling `free`. Normal builds omit it.

| Live values | Forward | Reverse |
| ---: | ---: | ---: |
| 0 | 12 | 19 |
| 7 | 19 | 12 |
| 8 | Helper assertion | Helper assertion |

Both native targets reported the assertion at byte 77 of the helper.
A separate caller started with one inline element and pushed values.
It called `free` zero times at length 1, once on success at length 7
and once on failure at length 8. This counts explicit releases and
excludes storage moved internally by `realloc`.

### Measurements

Run `BORROW_TIMINGS=1 ./bin/nupp run bench/first-edit/borrow.nupp`.
The MBP used the same host and bootstrap bundle as milestone 9 on
December 31, 2026, with base `425d8d975`. The three functions total
320 ARM64 bytes and 294 x64 bytes before padding. The shared helper
accounts for 64 and 68 bytes respectively.

| Target | Fresh (ms) | Edit (ms) | Undo (ms) | Million calls (ms) |
| --- | ---: | ---: | ---: | ---: |
| ARM64 | 3.100 | 0.904 | 0.119 | 10.158 |
| x64 under Rosetta | 3.127 | 0.919 | 0.121 | 18.522 |

Compile medians use five fresh one-worker workspaces after a warmup.
Source is in memory. Discovery, migration, linking and signing are
outside the timer. Undo selected no functions. Launch medians use seven
runs after a warmup. Each includes startup, a million forward assignments
with three elements, frame and argument setup, reporting and exit.
Launches ranged from 9.758 to 10.632 ms on ARM64 and 18.084 to 20.783 ms
on x64. These samples describe this module on one machine.

## Milestone 11. One-buffer edits

[The workspace](../../../../src/compiler/edit/workspace.nupp) accepts
a module path and its complete replacement text. A local body edit
reuses the revision's signatures, slots, array parameter masks, effect
summaries and growth count. The binder checks the edited module against
its imports. If a declaration moves, failure reports follow tail calls
by name to its new position. An older revision keeps its own positions.

A changed signature, import, constant, specialization requirement,
failure or suspension effect, or need for array growth can affect other
functions. In those cases the editor falls back to the complete dependency
walk. Cancellation or a diagnostic discards staged fragments and proofs.

### Work per edit

[The driver](../../../../bench/first-edit/scaling.nupp) changes a private
return value from 11 to 12. Its public wrapper and the root entry point
use tail calls. The root imports *N* other single-function modules.
A full refresh visits *N* + 2 modules and builds *N* + 3 declaration keys.
The local edit visits one module and builds one key at every size.
Both paths parse and bind one module and check and select one body.
Undo selects none.

The driver compares every key and fragment with a clean build, then
compares the native probe and all padded slots. It checks the results
before and after the patch and after undo. It also replaces bytes inside
the slot due to be patched and checks that the linker rejects the copy.

### Measurements

Run `SCALE_TIMINGS=1 ./bin/nupp run bench/first-edit/scaling.nupp`.
The December 31, 2026 run used an Apple M5 Pro MBP, macOS 26.6, the
milestone 9 bootstrap bundle and base `b9b963fb6`. Each pair uses fresh
one-worker workspaces with the initial program compiled before timing.
The order alternates. Each cell gives the median of five measurements
after a warmup. Compile times exclude linking and signing. Launch time
includes startup, a million calls to the root, output and exit.

| Target | N | Refresh (ms) | Local edit (ms) | Local undo (ms) | Code bytes | Launch (ms) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| ARM64 | 1 | 0.675 | 0.657 | 0.099 | 24 | 8.516 |
| ARM64 | 32 | 0.932 | 0.682 | 0.099 | 272 | 8.213 |
| ARM64 | 128 | 2.660 | 0.724 | 0.635 | 1,040 | 8.701 |
| x64 under Rosetta | 1 | 0.753 | 0.734 | 0.106 | 22 | 16.466 |
| x64 under Rosetta | 32 | 0.911 | 0.692 | 0.100 | 208 | 16.142 |
| x64 under Rosetta | 128 | 2.951 | 0.711 | 0.628 | 784 | 16.742 |

At 128 modules the median paired saving was 1.936 ms on ARM64 and
2.219 ms on x64. The 95% percentile intervals from 10,000 paired
bootstrap resamples were 1.815–1.965 and 2.141–2.323 ms. These describe
one session on a synthetic project. The largest project exceeds the
128-entry key input cache. Undo can reuse code but has to hash the
private declaration again. The editor also copies the array of slot
references to preserve the previous revision.

### Native link cost

The linker looks up the requested probes by name. For a patch it checks
the entire cloned image against the saved bytes before writing the
changed slot. It reads the signed result before publication. At 128
modules this reads 365,344 bytes to patch 8 on ARM64 and 325,984 bytes
to patch 6 on x64. These counts exclude reads and writes inside external
tools. Code sizes above exclude padding and probe code.

The single ARM64 patch at this size took 8.52 ms plus 24.93 ms to sign,
verify and publish. On x64 it took 7.72 ms plus 28.70 ms. Avoiding the
declaration walk leaves full-image checks and signing as separate costs.

## Milestone 12. Selection batches

The first launch of a newly signed image costs much more on this MBP
than a subsequent launch. A separate trace at `e1fa747de` changed the
private literal on each edit, then immediately ran the new program
once. It kept the 128 unrelated modules from milestone 11. After one
warmup the five one-worker edits took a median 196.95 ms on ARM64
and 342.46 ms under Rosetta from edit through output check. Launch
through exit accounted for 162.86 and 308.94 ms respectively. The
trace includes shell startup and does not isolate the cause.

The same trace exposed a separate problem. With a four-worker limit,
the first build sent 98 of 131 functions to individual background
tasks. The two cold observations were 3,930 ms on ARM64 and 3,925 ms
on x64. The one-worker observations were 75 and 80 ms.

### What starts a worker

The [selector](../../../../src/compiler/edit/session.nupp) groups up to
128 bodies per lane. A group of lanes needs at least 256 bodies with
control flow, a frame or a structured graph before it starts background
tasks. A single unframed return or tail transfer contributes zero to
that threshold. The caller handles one range and checks cancellation
after joining the others. Serial selection checks after each body.
The editor accepts results in declaration order after selection completes.
An in-process test splits 259 functions across four lanes, checks that
three tasks ran and compares the emitted bytes, cache insertion order
and serialized cache with a serial build.

The cutoff is a tuning choice for this host. Sending 263 simple bodies
to three background tasks and the caller took 285 ms on ARM64 and
274 ms on x64 in a pilot. Serial builds in that run took 150 and
153 ms. The test demonstrates deterministic parallel selection. It
does not establish a speedup on complex bodies.

### Measurements

Run `SCALE_WORKERS=1 ./bin/nupp run bench/first-edit/scaling.nupp`.
The host, seed and date match milestone 11. Workspaces start with
empty caches and source in memory. Each row compares two worker limits
on the same target. Times are medians of five samples in milliseconds
after one warmup, alternating the order of the worker limits.

| Target | Functions | Fresh, limit 1 | Fresh, limit 4 | Edit, limit 4 | Undo, limit 4 |
| --- | ---: | ---: | ---: | ---: | ---: |
| ARM64 | 131 | 89.48 | 89.60 | 0.83 | 0.72 |
| ARM64 | 263 | 179.98 | 178.25 | 0.84 | 0.71 |
| x64 | 131 | 89.39 | 91.15 | 0.85 | 0.71 |
| x64 | 263 | 180.32 | 179.61 | 0.84 | 0.71 |

These fixtures now start zero background tasks. At 131 functions the
four-worker limit produced a 95% bootstrap interval of 87.90–114.53 ms
on ARM64 and 88.44–114.77 ms on x64, using 10,000 resamples of each
series. The earlier single observations cannot establish a precise
speedup. This driver times compilation only and compares every
fragment against a clean one-worker reference.

## Milestone 13. Signed page updates

On Darwin the [development linker](../../../../src/compiler/edit/link.nupp)
clones the live image to a private inode. The
[stage-zero clone boundary](../../../../src/compiler/edit/seedclone.nupp)
opens the source without waiting on a named pipe, checks that the
descriptor refers to a regular file, and holds that descriptor and the
staging directory through the Darwin clone call. APFS creates the staging
entry exclusively, preserving any file or symlink already there. Before
writing, the development linker compares the
entire clone with the last published snapshot, including the bytes about
to change. It sorts the changed slots and pads a shrinking function to
erase its old tail. The [ad hoc signer](../../../../src/compiler/edit/adhoc.nupp)
hashes each affected page once, after all its changes. It recognizes only
the thin development image with a single SHA-256 CodeDirectory version
`0x20400` and the expected identifier and layout. The system signer handles
other layouts and cold links. The system verifier must accept a new image
before publication by rename.

Run the [launch benchmark](../../../../bench/first-edit/README.md#signed-edits-replay-and-bootstrap-coverage)
on the MBP. These observations compare `2e009a465` with the changed
linker and digest implementation on December 31, 2026, on an Apple M5 Pro
running macOS 26.6 with the same bootstrap bundle as milestone 9.
x64 runs under Rosetta. With 128 unrelated modules and one worker,
each sample changes a literal and launches the resulting executable
twice. Each column reports the median of five runs in milliseconds
after warmup. Total starts at the in-memory edit and ends after checking
the first output. It excludes the repeat. Column medians need not add up.

| Target | Build | Compile | Patch | Sign and verify | First launch | Repeat | Total |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| ARM64 | Before | 0.522 | 5.210 | 15.72 | 120.22 | 4.72 | 141.76 |
| ARM64 | After | 0.173 | 0.789 | 9.38 | 143.64 | 8.01 | 153.74 |
| x64 | Before | 0.511 | 5.450 | 15.88 | 232.95 | 11.30 | 254.92 |
| x64 | After | 0.160 | 0.723 | 8.75 | 252.91 | 13.08 | 262.55 |

| Target | Copy slot references | Clone | Check base | Write | Compute page hashes |
| --- | ---: | ---: | ---: | ---: | ---: |
| ARM64 | 0.0031 | 0.153 | 0.428 | 0.168 | 0.235 |
| x64 | 0.0027 | 0.144 | 0.380 | 0.168 | 0.193 |

Page hashing counts toward signing. The linker reads one full image
instead of two, 182,672 bytes on ARM64 and 162,992 on x64, excluding
external tool I/O. It writes 8 and 6 code bytes respectively plus one
32-byte digest. A separate run compares complete signed images with
clean links for single changes, undo and three simultaneous edits. It
also checks rejection of a modified base.

Compilation and linking improved while total time increased in these
separate runs. First launch dominates. It includes process startup and
the output check. The experiment cannot attribute the delay to signing,
the OS or the generated code. Within the second run, 10,000 bootstrap
resamples give 95% intervals of 0.156–0.183 ms and 0.148–0.170 ms for
the median compilation time and 139–167 ms and 245–272 ms for first
launch on ARM64 and x64 respectively. These intervals omit variation
between sessions.

## Milestone 14. Edit correctness

Compare incremental results with clean compilation on each target.
The [in-process cases](../../../../tests/compiler/ir/localedits.nupp)
exercise layout changes, calls, suspension, imported constants used in
bounds proofs, cancellation, undo and cache restoration. Check the
recorded proof against the typed operations independently.

In the [seven-function program](../../../../bench/first-edit/closure.nupp)
a constant edit selected one function. A body or layout edit also selected
one. Changing suspension selected the callee and both callers. Undo
selected none. A second process opened the mapped cache with empty
in-memory state and selected zero functions on open and on repeat.
The results held at worker limits of one and four on both targets.

## Milestone 15. Editor and task lifetimes

A weak handle in the task interpreter holds a frame identity and an
object ID. It cannot retain the object or read through another frame.
Destroying a suspended task runs cancellation cleanup once. These checks
cover straight-line frames with unique allocation IDs. General weak
fields and arbitrary foreign calls remain open.

The [lifetime run](../../../../bench/first-edit/lifetime.nupp) kept
older snapshots live across editor close and checked that released
leases refused access. After ten warmups and two batches of 300 cycles
all 1,223 leases had been released. Each batch reached 108,392 cache
bytes. The collected bootstrap heap ended both batches at 267,365,940
bytes. This measures the guest heap only. Native allocations and
process resident memory need separate measurements.

The [patched replay run](../../../../bench/first-edit/resume.nupp)
crossed from ARM64 to x64 and back in separate cases. Each case made
four signed updates. It resumed a compatible frame, refused a nested
save after the invoked child changed and migrated an earlier checkpoint
before that call. The single-writer journal grew from 32 to 48 bytes
exactly once. This tests one explicit migration policy. Durable replay
for arbitrary programs still requires a runtime contract.

A follow-up on the same MBP sampled the host with Darwin's
`proc_pid_rusage` after collection. The first 300-edit run went from
632,177,600 footprint bytes at edit 200 to 632,144,832 at edit 300.
The second went from 632,210,368 to 632,144,832. Closing the editor
cleared 108,392 cache bytes and lowered physical footprint by 262,144
bytes both times. Resident size ended both cycles at 650,297,344 bytes.
The footprint includes the host and its libraries. It measures neither
a stripped compiler executable nor private bytes attributable to the
editor alone.

## Milestone 16. Compile the branch encoders

The [displacement encoders](../../../../src/compiler/edit/branches.nupp)
check the range and alignment of a transfer. The five [instruction
writers](../../../../src/compiler/edit/branchbytes.nupp) publish the
result as immutable bytes. The ARM64 writers emit four bytes each.
The x64 writers emit five bytes for a jump or call, six for a near
conditional branch and two for a short jump or conditional branch.
The host and the replacement use the same writers.

The [direct cases](../../../../tests/compiler/ir/branchcases.nupp)
cover both displacement limits and the first values outside the
range. The [signed driver](../../../../bench/first-edit/selfhost.nupp)
checks the integer fields and every output byte for 22 cases on each
target. A successful call releases one result. A failed check releases
none and reports the assertion inside the displacement encoder.

The driver installs the emitted jump as the transfer into the integer
encoder in a second executable. With the register writers linked, the ARM64
jump travels −10,240 bytes and the x64 jump travels −8,192 bytes.
The second image runs that jump and emits the same bytes again. The five writers and nine
dependencies occupy 3,168 ARM64 bytes and 3,141 x64 bytes before
linking. The seed still resolves labels, links and signs both images.

On the MBP, emitting 10,000 instructions through the five writers took
the pinned seed a median 26.51 ms. The prior assembly took 25.78 ms.
Six paired runs alternated which implementation ran first and used
2,000 instructions of each kind. The measurement excludes linking.

### Choosing short x64 branches

A short x64 branch measures its displacement from the end of the
two-byte instruction. It reaches a target from 126 bytes before the
instruction to 129 bytes after its start. The
[resolver](../../../../src/compiler/edit/native.nupp) uses its first
layout if every edge fits. ARM64 branches, transfers to fixed slots
and the digest stub already reserve their final widths. While targets
are unresolved, the emitters share one immutable placeholder per
width. A patch replaces the whole part without mutating the placeholder.

When a local branch needs more space, the resolver passes part widths
and triples of source index, target index and long width to the
[layout pass](../../../../src/compiler/edit/branchlayout.nupp).
Each round compares all edges against the same offsets. Widening a
jump to five bytes or a conditional branch to six can move another
target out of range. If four rounds all change the layout, the fifth
widens every remaining short branch. The pass returns one offset per
part and updates widths in place. The resolver emits each instruction
once, including calls whose final position moved during layout.

The [direct tests](../../../../tests/compiler/ir/branchlayoutcases.nupp)
check both range limits, a chain of four dependent changes and the
final displacement of a call to a fixed slot. The
[signed caller](../../../../bench/first-edit/branchlayout.nupp)
checks the offsets against the updated widths and releases the result.
The layout function occupies 760 bytes on ARM64 and 944 bytes on x64.

The MBP comparison used the pinned seed and the instruction writers
at `ee0002f84`. Each run resolved 200 copies of an x64 body. Every
fifth part was a two-byte branch to the matching part counted from
the end. Other parts occupied four bytes. The outputs matched before
timing. The table gives medians of six paired runs in alternating
order.

| Parts | Repeated emission | Emit after layout |
| ---: | ---: | ---: |
| 8 | 0.354 ms | 0.360 ms |
| 32 | 1.632 ms | 1.641 ms |
| 160 | 31.686 ms | 26.649 ms |

### Compiler constant bindings

At the next step the [resolver](../../../../src/compiler/edit/modules.nupp)
binds direct references to integers and known functions in source order.
A public integer constant must state its type. A private function binding
refers to the original declaration, including a generic span helper.
Changing the target affects the caller's dependency key without adding
another function slot. A changed integer propagates to importers through
typed re-exports. An invalid initializer leaves the published revision
intact. Arbitrary function values and computed initializers remain open.

The pinned seed requires `integer` in the replacement's own sources.
All numeric exports now carry explicit annotations. The census maps
them to `i64` at capture time. Adding the [ARM64 memory operand
encoders](../../../../src/compiler/edit/armfields.nupp) brings the editor
and linker to 46 modules and 340 named definitions. Eleven roots now
compile after annotation migration, six with no concrete bodies. The
15 distinct bodies total 1,476 ARM64 bytes and 1,362 x64 bytes.
Both targets ran all 30 encoder cases, including the eight memory
operand cases, then reproduced the jump through a private binding. None of
the roots compiles verbatim. The next 35 first failures include 24 type
declarations. Others involve hexadecimal or computed constants, a string
literal, a map annotation, function signatures and foreign declarations.

### Type declarations and predicate functions

The [resolver](../../../../src/compiler/edit/layouts.nupp) computes word
offsets for imported and local structs and records. It expands aliases
before laying out fields. References break a size cycle. An inline cycle
is an error. A field can describe a callback, collection or optional
without requiring a native operation on that value yet. Each layout key
includes reachable nominal declarations in field order, even across
module boundaries. Expansion stops at 65,536 bytes per field type.

The [type parser](../../../../src/compiler/edit/typesyntax.nupp) keeps
`(function(): i64)?` distinct from `function(): i64?`. The first field
can be empty. The second always holds a callback that can return nil.
A callback can return an empty pack or a fixed list of results. Changing
their order or a referenced record changes the layout key. Grouping a
single type or introducing an alias leaves the key alone.

For a union of string literals the parser decodes escapes, removes
duplicates and sorts the members. It writes each byte as a fixed-width
decimal escape in the key. A quoted `module.Name` cannot introduce an
import dependency, and a quoted bar or zero byte stays inside its member.
An optional `f64` uses a tag and a payload so every NaN remains available.
An optional foreign handle uses one word with a null value for absence.
These rules describe fields. Executing arbitrary callbacks, floating-point
operations and foreign calls requires separate lowering.

The [capture code](../../../../bench/seedtypes.nupp) translates complete
seed annotations on existing records and structs as well as table types.
For the GPU lane it copies the earlier function record's fields before
adding the lane's helpers. Both declarations keep their own identity.
The [graph verifier](../../../../src/compiler/edit/graphinputs.nupp) and
its clients use one record for the graph and its argument layouts.

A declaration-only probe extracted all top-level types, records and
structs from `src/compiler/edit` and kept their type imports. At
`8cec2d79b`, 154 of 171 declarations parsed after capture. After
naming two nested records and removing the seed digest wrapper, all
172 parsed and bound across 76 modules. The probe included the GPU
lane definitions as dependencies. It excluded function bodies.

The separate editor and linker build still accepts 98 of 170 roots
after capture on both targets, including eight without code. Three
compile unchanged. The 350 distinct functions occupy 130,368 bytes
on ARM64 and 135,684 on x64. The two additional builtin names account
for the increases of 116 and 65 bytes in the type classifier.

After capture, the compiler's [IR rows](../../../../src/compiler/edit/rows.nupp)
define four records. Changing `Block` to a struct changes an assignment
from aliasing the original to copying its fields. The native client
returns 42, then 37, then 42 after undo. The client of `Operation`
continues to return 9. Only the first client needs checking. The signed
patch matches a clean build byte for byte, and undo restores the original
image without another selection.

Pure leaf functions can take a flat struct of `i64` fields by value.
The [argument binder](../../../../src/compiler/edit/arguments.nupp)
uses declaration order and includes the nominal layout in the caller
interface. A four-word limit covers all inputs together. The row probe
passes a two-field struct, an integer and a boolean. Changing a callee
to take even a one-word struct invalidates an existing scalar caller.
Passing a record still needs an ABI that preserves its identity.

The [predicate parser](../../../../src/compiler/edit/predicates.nupp)
connects the short-circuit edges of `and` and `or` to shared outcomes.
Pure decisions accept up to four scalar arguments. Booleans travel as
zero or one and keep their own IR type. The compiler's `inRange` and
`bitwise.contains` run through the same decision selector on both
architectures. Framed calls and the portable image retain their existing
signature limits.

The compiler can bind hexadecimal literals, arithmetic on named constants
and the bitwise operator map. [Constant expressions](../../../../src/compiler/edit/consteval.nupp)
share operator precedence with function bodies. Addition, subtraction,
multiplication, AND, OR, XOR and left shifts keep exact values through
256 decimal digits. A typed `i64` use checks the final value. For example,
`(1 << 128) >> 128` evaluates to one. Shift counts cannot be negative.
A logical right shift of a negative value needs a width. This subset
uses 64 bits and rejects negative inputs outside `i64` for that operation.
The evaluator checks the digit budget before allocating for a large shift.

String constants validate UTF-8 after decoding
escapes. A caller that only takes a constant's byte length depends on
the length. Changing its contents to another string of equal length
can reuse the native code.

The [predicate driver](../../../../bench/first-edit/predicates.nupp)
measured `inRange` on the MBP. Medians cover five samples after one
warmup. Compilation runs from a fresh workspace with source in memory.
Execution includes launch, the caller loop, writing the result and exit.
The x64 executable runs under Rosetta.

| Target | Function bytes | Compile | Launch through 250,000 calls |
| --- | ---: | ---: | ---: |
| ARM64 | 40 | 0.657 ms | 8.18 ms |
| x64 | 29 | 0.652 ms | 16.25 ms |

These times cover one predicate. The full compiler still needs a
bootstrap measurement.

The editor and linker reach 54 modules and 382 named definitions.
Fourteen roots compile after capture-time migration, seven with no
emitted functions. The 17 distinct function variants total 1,552 ARM64
bytes and 1,419 x64 bytes. None of the roots compiles verbatim.
The seed runs the driver. Among the 40 remaining roots, 12 first fail
on a string parameter or result. Some functions now reach their body
before the parser rejects them. Seeing an error later in the source
does not mean that the signature passed binding.

### Calling a predicate from another predicate

The [machine selector](../../../../src/compiler/edit/machinekinds.nupp)
asks whether an operation can clobber registers. Its answer depends
on several smaller classifications.

```nupp
export function clobbers(kind: i64): boolean
    return scalarCall(kind) or arrayCall(kind) or kind == opcodes.PUSH or kind == EMPTY_COLUMNS
end
```

A boolean function can call an earlier local predicate or an imported
one. Both functions must consist of total scalar decisions. The call
takes one to four arguments, each a parameter or constant of type
`i64` or `boolean`. Binding checks even arguments the callee ignores.

[Composition](../../../../src/compiler/edit/predicatecalls.nupp)
substitutes the arguments and connects both results to the caller's
continuations. In the example, a true result from `scalarCall` returns
immediately. A false result enters `arrayCall`. Working backward
lets the compiler intern each comparison with its two successor IDs.
Equal successors eliminate a test. Only reachable rows enter the usual
decision selector. This step preserves short-circuit order. The
selector separately considers canonical ordering and checks code size.

The bound decision is part of the caller's cache key. Changing a
private predicate can change an exported one without changing its
signature. The [edit cases](../../../../tests/compiler/ir/predicatecallcases.nupp)
compare incremental output with a fresh build after that edit and its
undo. The [selector cases](../../../../tests/compiler/ir/machinekindcases.nupp)
compare all 11 classifications with the seed on every input from
−1 through 130.

### Testing membership in a small set of integers

The register classifier asks whether one opcode equals any of 34
constants between 79 and 129. The BDD can share their exits, but each
equality is a distinct predicate. Those predicates cannot all be true
at once. The [selector](../../../../src/compiler/edit/selection.nupp)
can exploit that fact with a single word.

The [recognizer](../../../../src/compiler/edit/membership.nupp) walks
the false edges of an equality chain. Every comparison must use the
same parameter, every hit must return one and the final miss must
return zero. Reject calls, optional result tags and other outcomes.
The walk visits each test at most once and uses constant space.

For a set with minimum `low`, set bit `value - low` for each constant.
When an earlier minimum changes, shift the mask to match. The first
implementation requires at least four tests, a minimum in 0 through
127 and a span of at most 63. The minimum fits a signed byte in an x64
addressing mode.

The [machine code](../../../../src/compiler/edit/membershipcode.nupp)
subtracts `low` from the input with wrapping machine arithmetic. An
unsigned difference below 64 selects the corresponding bit. Every
other difference gives zero, including an input below the minimum.
This range check matters because variable shifts can ignore the high
bits of the shift count. The compiler uses this sequence only when
it saves bytes over the shorter of the two branch layouts.

A MacBook Pro probe compiled the
[register classifier](../../../../src/compiler/edit/machinekinds.nupp)
as a closed function and compared its bytes with the equivalent chain
of constant equalities in Apple Clang 21 at `-O2`.

| Target | Branches | Mask | Clang | Branches ns | Mask ns | Clang ns |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| ARM64 | 288 B | 40 B | 44 B | 6.27 | 1.24 | 1.37 |
| x64 under Rosetta | 276 B | 30 B | 47 B | 7.10 | 2.59 | 4.10 |

Times are median nanoseconds per indirect call in one process per
target. Each sample visited −1 through 130 in order 500 times. After
three warmups, 12 samples rotated the three implementations. This
measures a predictable sequence on one machine. It says little about
opcode frequencies in a real compile or performance on an x64 CPU.

Across the classifier module and its dependencies, the same 19 bodies
went from 2,364 to 1,748 bytes on ARM64 and from 1,718 to 1,182 on x64.
The [tests](../../../../tests/compiler/ir/membershipcases.nupp) cover
all four argument positions, changes in the minimum, bit 63, repeated
values and decisions that must keep their branches.

### Borrowed string input

The [arithmetic classifier](../../../../src/compiler/edit/arithmetic.nupp)
is the function the compiler uses to map `+`, `-` and `*` to operation IDs.
It takes a borrowed pointer to UTF-8 bytes and a byte count. The two
words use `x0` and `x1` on ARM64 and `rdi` and `rsi` on x64. This first
calling convention covers one string input and an integer result.

String equality stays one predicate in the decision graph. Its identity
includes the exact bytes. The encoder checks the length before reading
any byte and sends each mismatch to the same successor. A different
length cannot trigger an out-of-bounds read even when the selector
changes the test order.

The [native probes](../../../../bench/first-edit/stringabi.nupp) compare
the new code with the compiler's classifier, replace `+` with `++` and
undo the edit on both targets. Separate inputs cover empty strings,
embedded zeros and multibyte UTF-8. The input resides in the Mach-O
entry slot, separate from the function being tested.

The classifier adds 92 ARM64 bytes and 57 x64 bytes. After extraction
the editor and linker reach 55 modules and 387 named definitions.
Fifteen roots compile after migration, seven without function bodies.
The 18 distinct variants total 1,644 ARM64 bytes and 1,476 x64 bytes.
The editor reaches an optional parameter and the linker still stops
at a foreign declaration. Neither can build the next generation.

### Equality between two borrowed strings

A boolean decision such as `return left == right` accepts two borrowed
strings. The second pointer and byte count occupy `x2` and `x3` on ARM64,
`rdx` and `rcx` on x64. The comparison checks the lengths, accepts equal
empty strings without a load and then compares bytes until a mismatch
or the end. Both inputs remain available to later guards.

Either input can be compared with a literal or a string constant.
The [selector](../../../../src/compiler/edit/decisions.nupp) includes the
argument position in the predicate identity and the ordering key. In
`left == ""`, `left == right` and `right == ""`, the right operand uses
word 1, 2 and 3 respectively. These are the first length, the second
pointer and the second length. All three tests have zero literal bytes
but must remain distinct. Swapping the inputs in a pair comparison uses
the same predicate. Inequality swaps its exits.

The [instruction encoders](../../../../src/compiler/edit/registerbytes.nupp)
take the offset, literal value and base register. A length mismatch
skips all reads. On a match the encoder compares complete four-byte
words and then any remaining bytes, using the selected input throughout.

The direct equality and inequality functions each occupy 64 bytes on
ARM64 and 45 on x64. Adding `or left == ""` to equality produces 76 and
53 bytes, respectively. The [signed probes](../../../../bench/first-edit/stringabi.nupp)
change only the second payload and verify that the linker replaces the
entry data. The probe key includes the length and content of each input.
This entry convention does not yet cover calls forwarding both strings.

### Optional integer results

The classifier now returns `nil` for an unknown operator. A pure
decision can return `i64?` with integer arguments or a borrowed string.
Every integer bit pattern is valid. The decision graph therefore keys
each terminal on both its payload and its presence. The IR checker
rejects a mix of plain and optional returns.

The payload travels in `x0` or `rax`. The callee moves it there before
writing the presence flag to `x1` or `rdx`, which might hold an input.
A present zero returns the pair (0, 1). An absent result returns
(0, 0). An edit from a plain result to an optional one invalidates
callers that assume a plain integer.

The extra flag costs 16 ARM64 bytes and 20 x64 bytes across the four
returns of the [classifier](../../../../src/compiler/edit/arithmetic.nupp).
The 18 emitted variants now total 1,660 ARM64 and 1,496 x64 bytes.
The root count remains 15 of 55 after migration. The literal parser's
optional result parses, but its local bindings and byte operations still
need lowering.

### Checked integer folding

A synchronous scalar graph can also return `i64?`. The frame holds
the presence flag separately from the payload, so an absent result
and a present zero survive the same return sequence. The verifier
checks the tag and requires a zero payload on the absent edge.
A caller expecting a plain integer still rejects the optional result.

The [folder](../../../../src/compiler/edit/arithmetic.nupp) serves
constant binding, the e-graph, bounds analysis and both evaluators.
An overflow returns `nil`. A failed fold leaves the checked operation
at its original source position. Emitters read the status values
from the [ABI](../../../../src/compiler/edit/taskabi.nupp) directly.
Neither the editor nor the linker needs to import the task interpreter.

Addition and subtraction compare against the remaining range before
computing the result. For multiplication, handle zero and one first.
The minimum signed integer has no positive magnitude and every other
factor overflows when multiplied by it. Order the remaining magnitudes
as x ≥ y. If x ≥ 2³² and y ≥ 2³¹, the only product that can fit has
opposite signs and magnitude exactly 2⁶³. Otherwise split x at bit 31
and multiply each part by y. If y fits in 31 bits, either part times
y fits in 63 bits. If y needs 32 bits, the high part of x is one.
Check the high product before adding the carry from the low product.
Only multiply the signed inputs after proving the result fits.

The [scalar cases](../../../../tests/compiler/ir/optionalcases.nupp)
compare both operand orders before and after bounds reduction.
The [native probes](../../../../bench/first-edit/stringabi.nupp)
exercise both targets, including the exact negative boundary and the
first square above the positive limit.

### Native decision construction

The [selector](../../../../src/compiler/edit/selection.nupp) decodes a
pure decision once. The [adapter](../../../../src/compiler/edit/decisions.nupp)
assigns local IDs to exact text values, including call targets and
optional result tags. The empty string has ID zero.

The [atom index](../../../../src/compiler/edit/bddatoms.nupp) interns
integer literals by their full 64-bit payload. Only the resulting dense
ID needs room for a tag distinguishing a literal, parameter or text.
A second index interns a triple of the typed operation with its target
and the two operand IDs. A call stays opaque. An absent result stays
distinct from a present zero or a present empty string.

The first occurrence determines the atom ID. A bottom-up merge sort
ranks the interned atoms before Shannon expansion. Less-than precedes
boolean, integer and text equality, in that order. Equal keys receive
the last rank in their run. Terminals all have the same final rank.

A literal precedes a parameter. To keep the original decimal order
without formatting strings, compare negative magnitudes so the minimum
signed value fits. In a bare operand comparison, a prefix such as
`1` precedes `10`. Inside a predicate, `10:` precedes `1:` because the
separator sorts after every digit. Padding the shorter magnitude with
zeros or nines and breaking a tie in the same direction preserves both
orders. Text keys store each byte plus one so zero can end a key even
when its text contains NUL.

Each block costs at least one unit of work, even on a cache hit. When
the budget cannot cover that minimum, the selector skips interning and
keeps the source order. Otherwise the budget caps the input at 8,192
blocks, so every atom and edge fits a 20-bit field.

The [BDD engine](../../../../src/compiler/edit/bdd.nupp) reads one packed
triple per source block. A triple holds an atom and two successors,
both zero at a terminal. Children precede their parents, so each row can
hold its root once consumed. The original plan stays available for
pricing and fallback. An internal node uses the same format, keeping
the atom and both child IDs in one 64-bit word.

Shannon expansion charges the budget before testing for equal branches
or a memoized result. On a tie the negative child wins over the
positive child and the current test wins over either child. A reusable stack saves the child pair, the least
predicate and the completed positive cofactor. Only a completed expansion
enters the memo table. A final positive-first walk numbers reachable
nodes in postorder and emits the same triple format with final edge
numbers. Discarded cofactors stay out of flag analysis.

Exhaustion returns the source-order plan. Otherwise the selector can
price the same plan against the shared one after branch relaxation and
flag reuse. A tie retains source order. A terminal needs no comparison.

After capture, the atom index and its dependencies compile to 22
functions occupying 7,572 ARM64 bytes and 8,010 x64 bytes. The BDD engine
and its dependencies compile to 28 functions occupying 10,280 ARM64
bytes and 11,565 x64 bytes. Both counts include shared helpers. The seed
still decodes typed operands, assigns text IDs and supplies the bytes
for text comparisons. The atom index owns the comparisons and sorting.

The [native driver](../../../../bench/first-edit/bdd.nupp) distinguishes
integer literals that differ only in bit 63, reuses equal payloads, and
checks that result tags and call targets survive interning. It checks
prefix ordering at the signed minimum and for a trailing NUL in text.
Of ten unique nodes, the same five remain reachable with ordinary hashing
and forced collisions. Construction needs 22 and 67 work units respectively.
One fewer unit in each case reports exhaustion. The driver also runs the
source-order and selected versions of three functions against the same
inputs. Sizes include only the emitted function body.

| Case | ARM64 source | ARM64 selected | x64 source | x64 selected |
| --- | ---: | ---: | ---: | ---: |
| Reordering duplicates a test | 40 B | 40 B | 29 B | 29 B |
| Equal size on ARM64 | 48 B | 48 B | 35 B | 34 B |
| Repeated predicate | 36 B | 24 B | 24 B | 16 B |

### Native equality saturation

The [e-graph](../../../../src/compiler/edit/egraph.nupp) uses positive
node IDs. Each row holds the operation, both ordered operands and a
literal slot. Slot zero means the class has no known value. A separate
array preserves all 64 bits of every literal, including zero and the
minimum integer. The [extractor](../../../../src/compiler/edit/expressions.nupp)
still visits nodes in source order and leaves a possibly failing operation
at its original site.

The graph and its [index](../../../../src/compiler/edit/interning.nupp)
travel together as two borrowed records. Rebuilding clears the previous
bucket heads, reuses storage and inserts each canonical key in order.
A bucket collision still requires comparing the entire key. A merge
during rebuilding can invalidate an earlier parent, so saturation needs
a full round with no changes. Insertion returns zero on exhaustion.
The caller discards partial choices.

After capture, the module and its dependencies compile to 36 functions
with 13,076 bytes of ARM64 code and 13,590 bytes of x64 code.
The [direct cases](../../../../tests/compiler/ir/egraphcases.nupp)
compare the interpreter's result and remaining budget with the host.
The [signed probes](../../../../bench/first-edit/egraph.nupp) force
collisions and check exhaustion, overflow and exact boundary products
on both targets. A separate probe constructs an empty graph, reads its
zero change flag and checks that the owner is released once.

### Constant map lookups

The [bitwise classifier](../../../../src/compiler/edit/bitwise.nupp)
returns an operation ID from a constant `Map<string, i64>`. A miss
returns `nil`. The resolver turns a direct lookup by the sole string
parameter into the same string decisions as an explicit chain of
comparisons. It binds local and imported tables, preserving key order
and recording each key's byte count, bytes and value for invalidation.
A change to an unrelated table leaves the caller's code intact.

A key can be a string literal or a local or imported string constant.
The binder compares the decoded bytes after resolving names. Two aliases
for the same key are a duplicate even if one uses an escape. An edit to
an imported key invalidates the lookup that read the table. The
[test](../../../../tests/compiler/ir/symbolkeys.nupp) changes one key,
checks a hit and a miss in both directions, then undoes the edit.

Only literal maps with no writable alias qualify. A private, nonempty
literal can infer its value type from the first constant. The remaining
values must agree. An empty map and an exported map need a declared type.
Expansion counts one block per key, one per distinct result and one
for the miss. The 129-block budget fits 64 keys with distinct results
or 127 keys with one shared result. The 37 operators in the compiler
use 75 blocks, including a miss. Keys and distinct string results
each have a separate 512-byte budget. Each target still checks its
final slot size.

The [diagnostic dictionary](../../../../src/compiler/edit/removedhints.nupp)
compiles directly from the file the seed reads. Its 35 keys share 19
returns through the same interning code as identifiers. A separate
return for a miss keeps an absent name distinct from an empty hint.
The result strings occupy 438 bytes before alignment, down from 801
when counted once per key.

Both encoders check length first, compare complete four-byte words and
test the last zero to three bytes individually. No read crosses the
end of the input. On the original 30-key dictionary this reduced the
comparison count from 264 to 123. The fragment shrank from 3,724 to
2,408 bytes on ARM64 and from 2,209 to 1,489 on x64. The keyword
classifier went from 2,064 to 1,392 bytes and from 1,144 to 778,
respectively. One fresh dictionary compilation in the seed on the MBP
took 32.2 ms for ARM64 and 32.9 ms for x64. The native probes checked
results without timing the lookups.

The five operators take 196 ARM64 bytes and 133 x64 bytes. The native
probe changes the result of `>>`, checks that only the classifier is
selected and restores the original executable byte for byte. The
editor and linker reach 394 definitions in 55 modules. Fifteen roots
compile after migration, seven without function bodies. The 19 emitted
variants total 1,856 ARM64 bytes and 1,629 x64 bytes.

### Integer literal parser

The [integer parser](../../../../src/compiler/edit/literals.nupp) and its
digit helper compile together. Both the seed and the replacement run the
same decimal and hexadecimal accumulation loop. The capture harness
converts local integer annotations and a restricted byte reader to the
adopted syntax. For example, `assert(text:byte(i + 1))` becomes
`i64(text[i])` on a borrowed `Span<u8>`. The runtime passes a pointer
and a length. The caller retains ownership.

Each load starts with a length read and a bounds check. Range analysis
can remove the check, and a separate checker verifies each removal in
tests. Byte loads produce values from 0 through 255. The graph shares
one dominating definition per integer literal. An early return has no
outgoing edge and contributes no arguments to joins.

The parser accumulates negative values so the minimum signed integer
fits. It rejects an invalid digit or a value outside the signed range by
returning `nil`. The native multiply still checks overflow. On ARM64
the high half must match the low half's sign extension. On x64 the
branch uses the overflow flag from signed multiplication. A trap
identifies the original operator or bracket.

A framed optional result writes its presence to word five of the
existing task header. Both a missing value and a failed access have a
zero payload and a clear presence flag. The task status distinguishes
them. A valid zero has its presence flag set.

The [loop driver](../../../../bench/first-edit/sourceloops.nupp)
compared 22 decimal, hexadecimal and malformed inputs with explicit
answers and the seed. Both functions come from one source file. Compile time is a single fresh workspace
refresh after capture. Code sizes exclude slot padding.

| Target | Compile | Parser | Digit helper | 100,000 parses |
| --- | ---: | ---: | ---: | ---: |
| ARM64 | 10.98 ms | 764 bytes | 104 bytes | 12.23 ms |
| x64 under Rosetta | 10.61 ms | 959 bytes | 96 bytes | 27.02 ms |

The last column is the median of three warm launches. Each executable
parses the minimum and maximum signed decimal integers and the two
values just outside that range 25,000 times each. The time includes
launch, frame setup and the final output. This measures a small native
workload, and the seed still runs the compiler.

### UTF-8 scanner

The [scanner](../../../../src/compiler/edit/utf8scan.nupp) returns the
zero-based start of the first invalid scalar, or the buffer length on
success. The literal decoder maps that offset to its source escape.
The IR verifier and native probe writer can validate bytes without
importing the literal decoder. The scanner uses nested loops and an
`elseif` chain to exclude overlong sequences, surrogates and code points
above U+10FFFF.

The signed probes exercised eight inputs on each target. They include
invalid sequences after valid multibyte text, a truncated scalar and
the highest valid code point. One fresh refresh took 6.49 ms on ARM64
and 6.46 ms for x64. The scanner occupied 372 and 419 bytes respectively.

The editor and linker now reach 401 definitions in 57 modules, including
the scanner and the separate type parser. After capture migration 17
roots compile, seven without bodies. The 22 distinct variants occupy
3,096 ARM64 bytes and 3,103 x64 bytes. Neither the editor nor the linker
compiles. The decoder still needs a map of strings and string construction.

### Static string results

The [simple escape fixture](../../../../bench/escapes.nupp)
maps a string to an optional UTF-8 literal. Constant maps use the
declared value type. The binder tracks the exact decoded bytes and
the identity of every referenced constant. Decision nodes share equal
results only when their types, presence and payloads all match.

A leaf returns the address and byte length in x0 and x1 on ARM64 or
rax and rdx on x64. The bytes live after the return instruction in the
same fragment. A PC-relative address stays valid when the fragment
moves. The caller may borrow the bytes while the executable image
stays live. An empty string has an address. Only a missing optional
result returns a null pointer and zero length.

Both native probes check the range before reading a prefix. They cover
the ten escapes, two misses, an empty value, the literal word `nil`,
embedded zero and multibyte UTF-8. The original lookup used 372 ARM64
bytes and 261 x64 bytes before padding.

The editor and linker reach 410 definitions in 58 modules. Capture
migration accepts 18 roots, seven with no functions. The 23 distinct
variants occupy 3,468 ARM64 bytes and 3,364 x64 bytes. The remaining
decoder needs mixed parameters, construction of byte buffers, multiple
results and conversion to validated strings.

### Testing a lookup result for nil

The [diagnostic dictionary](../../../../src/compiler/edit/removedhints.nupp)
recognizes a retired name by its full name or its module. Both tests call
one copy of the lookup function. An empty suggestion for `warn` still
means that the name was found.

```nupp
export function contains(text: string, head: string): boolean
    return lookup(text) ~= nil or head ~= text and lookup(head) ~= nil
end
```

A string predicate can pass either input to a synchronous decision
that takes one string and returns `string?` or `i64?`. The lookup
must be total and free of effects. The verifier checks the callee
signature and the argument position. A lookup returning a slice
uses a different calling convention and cannot enter this decision.

The BDD identifies each test by the bound callee, the argument
position and the result type. Reversing the two outgoing edges
implements `== nil`. Repeated tests of the same input can share one
node. The [tests](../../../../tests/compiler/ir/lookupcalls.nupp)
also force hash collisions and corrupt the input position.

Both encoders preserve the borrowed inputs across the call. A string
is present if its pointer is nonzero. An integer is present if its
separate tag is set, even when the integer itself is zero. The caller
records a call relocation and depends on the callee's signature.
Changing a dictionary entry leaves the caller's code intact. Switching
the result type changes which register the caller tests.

The caller adds 152 bytes to the 2,808-byte lookup on ARM64 and
91 bytes to the 1,729-byte lookup on x64. Editing a key selects
only the lookup. Undo reuses both functions without checking or
selecting either one. The signed executable returned the expected
answers before the edit, after it and after undo on both targets.

### Borrowing a computed string in a predicate

The [name classifier](../../../../src/compiler/edit/removednames.nupp)
takes a full name and computes its first segment. It can pass both
strings to the same predicate that tests the diagnostic dictionary.

```nupp
export function contains(text: string): boolean
    local head: string = nametext.head(text)
    return removedhints.contains(text, head)
end
```

A direct return and a call in an `if` guard use the same branch.
The predicate must be a total decision over two strings. Its
`TEXT_TEST` operation names two owners and produces one boolean.
The verifier checks that both arguments came from the validated input
or a string producer. Passing an arbitrary byte buffer would skip UTF-8
validation.

The caller keeps the original pointer in its frame. The allocator
keeps its length live through the call that builds the prefix. The
encoder loads the pointer and length of each local from its descriptor.
Two arguments can refer to the same owner. The call borrows them and
leaves cleanup to the caller.

The predicate returns a boolean in `x0` or `rax`. The caller restores
the task frame after the call. Only producing the prefix can fail.
The signed probes counted one release for a nonempty prefix and none
for an empty prefix. The classifier occupies 228 bytes on ARM64 and
233 bytes on x64, excluding its dependencies.

### Joining a name with constant text

The parser and contract binder agree on two names for a parameter.
For `items`, the [name helpers](../../../../src/compiler/edit/nametext.nupp)
build `#items` for its length and `old(items)` for its value at entry.

```nupp
export function oldName(inner: string): string
    return "old(" .. inner .. ")"
end
```

The [binder](../../../../src/compiler/edit/textjoin.nupp) combines
neighboring literals and resolved string constants into runs. Each
gap stands for one copy of the borrowed input. Empty runs preserve
a leading, trailing or repeated input. A change to an imported
constant invalidates the function that reads it.

The typed graph stores one `TEXT_JOIN` at the first `..`. The
verifier checks the input, the validity of each UTF-8 run and the
limits of eight copies and 512 constant bytes. The unary form handles
a single return with one string parameter. The expression can fail
even with a literal prefix because the result may require allocation.

The [encoder](../../../../src/compiler/edit/textjoincode.nupp)
checks the product of input length and copy count, then adds the
constant byte count with overflow checking. An empty result has a zero
descriptor. Otherwise one allocation holds the full result. A failed
allocation or length overflow leaves no partial result to release.
A synchronous caller owns the completed descriptor just as it owns
a string slice. All copies use byte lengths, so a zero byte can occur
anywhere in the string.

Runs of one, two or four bytes go directly into a store. Longer and
three-byte runs use a position-independent pool. ARM64 calls one local
copy loop, and x64 uses `rep movsb`. Neither target reads beyond a run.

On the MBP, direct stores and omitting an unreachable empty path
reduced the two helpers compared with copying every literal from
a pool. The timing columns use the shorter version.

| Target | oldName, bytes | lengthName, bytes | Fresh, ms | Edit, ms | Undo, ms | 10,000 calls, ms |
|---|---:|---:|---:|---:|---:|---:|
| ARM64 | 260 → 212 | 240 → 200 | 79.64 | 0.85 | 0.46 | 4.60 |
| x64 via Rosetta | 221 → 168 | 200 → 158 | 73.95 | 0.79 | 0.41 | 10.37 |

The fresh build covers 16 functions with source in memory and one
worker. Changing `old(` to `pre(` selected only `oldName`. Undo checked
and selected zero functions. These are single observations. The last
column gives the median of five launches after a warmup. It includes
process launch, construction and release, and excludes signing and
linking.

Signed probes on both targets forced allocation failure with a null
allocator and exercised addition and multiplication overflow with a
synthetic length. Each reported the right status and site with no
result to release. A real join with eight copies and 512 literal bytes
produced 528 bytes. Its body fit one 1,024-byte slot on both targets
(960 bytes on ARM64 and 874 on x64).

### Joining two borrowed strings

The [diagnostic helpers](../../../../src/compiler/edit/nametext.nupp)
take the name and its context separately.

```nupp
export function unknownName(kind: string, text: string): string
    return "unknown " .. kind .. " " .. text
end
```

Each gap after a literal run has one bit in the join mask. A zero
copies the first parameter and a one copies the second. The first
gap uses the low bit. The example has mask 2. A missing mask means
the function takes one string. A zero mask means it takes two and
uses only the first. Swapping the arguments changes the code key
even when the literal runs stay the same.

Both strings arrive as a pointer and a byte length. The frame stays
between them in `x2` on ARM64 and `rdx` on x64. The encoder counts
copies of each input and checks both products, their sum and the
addition of the literal bytes before allocating the result.

A reader calls the helper with `TEXT_PAIR_PRODUCER`. Both operands
name string owners. Either can refer to the reader's input or to a
previous result, and both can refer to the same string. The original
length stays live if either operand needs it. Earlier results keep
their lengths in their descriptors. The caller owns the new result
and releases each allocation once.

The MBP compiled 19 functions from the name helpers and their
dependencies with one worker and the sources in memory. Changing
`unknown ` to `missing ` rebuilt only `unknownName`. Undo checked
and selected zero functions.

| Target | Body bytes | unknownName | removedHint | Fresh, ms | Edit, ms | Undo, ms | 10,000 calls, ms |
|---|---:|---:|---:|---:|---:|---:|---:|
| ARM64 | 5,924 | 240 | 252 | 84.96 | 1.03 | 0.59 | 5.02 |
| x64 via Rosetta | 5,828 | 216 | 226 | 87.51 | 0.84 | 0.47 | 11.87 |

The first three time columns are single observations. The last column
is the median of five launches after one warmup, including allocation
and release, excluding linking and signing. The two helper sizes are
included in the total body bytes.

A join with eight alternating inputs and 512 constant bytes used
952 bytes on ARM64 and 912 on x64. Both fit a 1,024-byte slot.

### Returning a diagnostic after an optional lookup

The [name diagnostic](../../../../src/compiler/edit/removed.nupp)
tries the complete name first. For `string.pack` the dictionary
offers a replacement. For `warn` the stored string is empty, so the
message omits the suggestion. Only a missing entry computes the
first component and tries the dictionary again. The method
diagnostic can return nil instead of a message.

The typed graph ends in `TEXT_PATH`. Its
[plan](../../../../src/compiler/edit/textpath.nupp) records each
lookup, local production, test and return in source order. A span
has a definition bit and a presence bit. Both have to hold on every
incoming edge before a call or a length test can use that span.
Testing a pointer for nil establishes presence on the other edge.
Testing a length for zero then distinguishes an empty suggestion.
The verifier repeats the check with resolved call signatures.

Only forward edges are allowed. The encoder interns equal exits by
resolved callee and ordered span IDs with the existing hash-consing
implementation. It leaves the lookups and guards in place. Parameters
and dictionary results are borrowed. One owned temporary may survive
a call. The common exit releases it on success and failure, leaving
the returned string with the caller. Checked calls carry the original
failure site through the same frame convention as other calls.

This first form accepts up to 24 steps and two input strings. Only a
single-input function can return an optional string. The native slot
size still bounds the emitted code.

The MBP compiled 25 functions from the diagnostic module and its
dependencies with one worker and the sources in memory. Giving
`warn` a suggestion rebuilt only the dictionary lookup. Undo checked
and selected zero functions.

| Target | Body bytes | unknown | method | Fresh, ms | Edit, ms | Undo, ms | 10,000 calls, ms |
|---|---:|---:|---:|---:|---:|---:|---:|
| ARM64 | 10,508 | 512 | 184 | 179.81 | 41.35 | 6.51 | 5.38 |
| x64 via Rosetta | 8,995 | 513 | 175 | 175.39 | 38.74 | 8.76 | 11.25 |

The two function sizes are included in total body bytes. Fresh,
edit and undo are single observations. The last column is the
median of five launches after one warmup. Each call misses both
lookups, builds the prefix and the message, and releases both
allocations. The times include launch and exclude signing and linking.

### Borrowed records and wider scalar arguments

A flat record of one to 24 `i64` fields arrives as a pointer to the
first field. A function can take one or two records or a record and
an integer. The caller owns the storage for the duration of a
synchronous call. The signature includes the nominal layout, even if
two records have equal widths. Field offsets are checked against that
layout before encoding. A record pointer cannot escape as an integer.

Reads and writes stay in source order. An earlier read keeps its value
when a later store changes the same field. A new read through an alias
sees that store. Tests pass the same storage twice and also pass
two distinct records. An overflow after a successful store preserves
the first write. The [work budget](../../../../src/compiler/edit/workbudget.nupp)
uses this path to decrement the remaining work.

A synchronous helper can forward its two leading record arguments
in parameter order, followed by up to three integers. The call key
includes both nominal layouts. Changing just the second type invalidates
the caller even if its field offsets stay the same. The checker rejects
a child reference, an owned temporary or a swapped argument in either
position. A live collection borrow must remain valid through the call.

Synchronous graphs with three or four integer arguments keep the frame
pointer in x2 or rdx. Extra inputs arrive in x3 and x4 on ARM64 and
rcx and r9 on x64. The prologue saves the fourth argument first because
the allocator may reuse r9. Pure leaves keep their existing convention.
A tail transfer that would confuse these conventions is rejected.

The [hash-consing key](../../../../src/compiler/edit/nodekey.nupp)
packs three checked 20-bit fields. A collision in the bucket index
still requires equality of all 60 key bits. The independent evaluator
compares packed keys with a radix calculation and verifies that each
out-of-domain input fails at its own assertion.

The signed programs executed both production helpers on ARM64 and
Rosetta x64. The budget update occupied 80 and 84 bytes respectively.
The key occupied 168 and 146 bytes. These measurements exclude slot
padding. The compiler still needs dynamic collections for the index.

The workspace and linker reach 419 definitions in 60 modules. After
capture migration 20 roots compile, seven without bodies. Their 25
distinct variants occupy 3,716 ARM64 bytes and 3,594 x64 bytes. The two
new roots factor out code previously in the index. The number of blocked
roots remains 40. Neither driver compiles.

### Byte offsets and limits

The [literal decoder](../../../../src/compiler/edit/textliteral.nupp)
uses a read-only byte span and zero-based positions to scan raw chunks,
skip escape whitespace, read a hex digit or find the end of a bounded
decimal run. This removes pattern matching and the host number parser
from these operations. Converting between the seed's one-based source
positions and a span offset happens at the call site.

A span takes one logical argument and two entry words. The next two
words can pass an offset and a limit. The call signature and the
probe key distinguish an omitted integer from zero. The optional hex
result distinguishes a missing digit from a zero digit. Each index
lowers to a bounds operation before the refinement pass.

The seed supplied `string.fromcodes` for this measurement. The next
step implements the scalar encoder in Nupp.

The census now finds 422 named definitions. Twenty of 60 migrated roots
compile, seven with no functions. The 29 distinct variants total 4,376
ARM64 bytes and 4,204 x64 bytes. The four added scans account for
660 and 610 bytes respectively. Dynamic construction of UTF-8 and
binary data still blocks the complete decoder and binary writer.

### Two return values

The [Unicode scanner](../../../../src/compiler/edit/literals.nupp)
reads a braced escape from a borrowed byte span. It returns the scalar
and the offset after the closing brace. On failure it returns nil and
the first offending byte or the end of the input. A zero scalar is
present. For example, starting at byte 1 of `x{1g}` gives nil and 3.
The literal decoder translates that offset to the seed's source position.

A synchronous span function may return `(i64, i64)` or `(i64?, i64)`.
Lower the expressions left to right, including checks on the second
operand. A SECOND operation immediately before RETURN saves the second
word in the first unused suspension slot. The frame size stays fixed.
Only a successful return makes that slot readable. No failure can
publish a stale second value. The graph verifier checks the adjacency,
the value use and the declared result shape.

With one or two scalar `i64` parameters the result can be
`(i64, i64)`. The [UTF-8 encoder](../../../../src/compiler/edit/utf8encode.nupp)
returns a word with the first byte in its low bits and a byte count.
A scalar NUL has a count of one. Check the bytes against
`string.fromcodes` at every width transition and either side of
the surrogate range. The seed still assembles the chunks, trims
padding and joins them. A native buffer builder is still needed.

Signed programs on ARM64 and x64 under Rosetta agree on the scalar,
presence, byte offset, encoded bytes and length. The scanner costs
472 ARM64 bytes and 505 x64 bytes before padding. The encoder takes
328 and 329 bytes respectively. The inventory reaches 428 definitions
in 62 modules, including a separate parser for constant maps. Twenty-one
roots compile after capture migration, seven without code. The 31
distinct functions use 5,176 ARM64 bytes and 5,038 x64 bytes. Neither
top-level root compiles yet.

### Calling a two-result helper

A caller can bind both results of a synchronous unary helper in one
statement, as the literal decoder does with `utf8encode.pack`. Resolve
the argument and callee before introducing either local. Lower to
PAIR_CALL and UNPACK in the same block. The verifier rejects an
intervening operation, a mismatched signature or a second read.

The callee returns its first value in the result register. Check the
frame status before loading the second from the saved slot. An unused
second result costs no load. Even if both values are dead the call can
still fail. On failure the caller adds the distance in slots to its
callee to the high half of the site word. The low half retains the
offset in the failing body. A call from slot 8 to 6 to 1 adds 2 and 5,
so the diagnostic looks up slot 8 − 7 in the same revision. The
development image orders callees before callers. Moving both by the
same amount leaves the code valid. A changed relative distance is
already part of the caller's incremental key.

Calls to the same destination share the instruction sequence that
adjusts the site. All these sequences branch to one failure exit for
the function. The extra instructions run only on failure.

Signed ARM64 and Rosetta x64 probes exercise two calls with the first
length still live, both results discarded and a failure two calls deep.
The last case returns the same assertion offset as a direct call.

### Local byte arrays

The [byte array program](../../../../bench/first-edit/edition/bytearrays.nupp)
calls the compiler's encoder. It unpacks the result and appends one
byte at a time to a local `Array<u8>`. For U+1F30D the first byte
is 240 and the fourth is 141. Reading a fifth byte fails at the
subscript. A NUL occupies one byte.

Each element occupies one byte in memory. The frame allocator still
reserves a word per inline element. On growth the allocator requests
one byte per capacity unit and copies the initialized bytes. The
integer and byte push routines fit in the existing 1,024-byte runtime
prefix and share one relocation for `realloc` and the same cleanup
routine. Aliases see the new data pointer after a move.

Literal elements must fit. For a dynamic element the conversion
`u8(value)` checks both limits before the write. Both failed limits
report the conversion position. The verifier rejects a missing
guard. Loads widen with zero extension. The bounds pass and its
independent test checker use the range 0 through 255 on these loads.
A store or load still starts with an explicit bounds operation.

Signed ARM64 and Rosetta x64 probes cover both widths in one program,
growth from inline storage to 140 bytes, checked mutation and a failed
read after clearing the array.

### Borrowed byte arrays and optional span calls

The [byte parameter program](../../../../bench/first-edit/edition/byteparameters.nupp)
passes a packed array and an integer to a synchronous helper. The
caller owns the descriptor. A grow in the callee updates the descriptor
even if the allocation moves. A call invalidates length proofs for
possible aliases. The caller frees a local allocation once on either
exit, including when a helper fails after growing the array. Changing
the element width of a parameter invalidates callers.

The compiler's [hex escape reader](../../../../src/compiler/edit/literals.nupp)
calls the same single-digit reader twice. Each call passes a borrowed
byte span and a zero-based offset and returns an optional integer. An
immediate nil guard exits with the offset of the missing or invalid
digit. A valid zero byte must pass both guards. The verifier checks the
presence test and rejects use of the payload on the absent edge,
including values passed to block parameters.

The in-process tests compare all 256 bytes before and after bounds
reduction. Signed ARM64 and Rosetta x64 probes check the two returned
words and presence separately. After capture migration the editor and
linker closure has 21 accepted roots out of 62, seven without code.
The 32 emitted function variants take 5,516 ARM64 bytes and 5,362 x64
bytes at that point in the migration.

The combined escape reader now calls either the two-digit reader or the
braced Unicode reader. Both return an optional code and an offset.
The caller reads the presence flag and the offset before branching.
An absent code still has a valid offset for the diagnostic. The verifier
checks the two result shapes independently. The full decoder still needs
a validated conversion from a buffer to an owned string. The combined
reader adds 388 ARM64 bytes and 381 x64 bytes to the literals root. The census now counts
33 native function variants after migration, totaling 5,904 ARM64 and
5,744 x64 bytes across 21 accepted roots in the 63-module closure.
Both top-level roots still depend on the seed.

### Validating a byte buffer

The [byte view program](../../../../bench/first-edit/edition/byteviews.nupp)
passes an `Array<u8>` to the compiler's
[UTF-8 validator](../../../../src/compiler/edit/utf8scan.nupp). Its
`Span<u8>` argument borrows the current data pointer and byte count.
A fixed local uses the inline address. A grown array or a borrowed
parameter reads the descriptor at the call, so a prior resize is
visible through aliases. The callee cannot retain or grow the buffer.
Length facts survive this call. The failure effect still comes from
the callee, as for other checked calls.

The native probes check an empty buffer, a NUL, a four-byte scalar,
an unfinished three-byte scalar, aliased arguments and a buffer that
grew to 141 bytes. The validator returns the length of a valid buffer
or the first invalid byte offset. Publishing immutable string storage
is a separate step.

### Nested integer expressions

The parser preserves grouping for checked addition, subtraction,
multiplication, bitwise operations and constant shifts. It writes a
flat sequence in evaluation order. A binary operator follows its two
operands and retains its original byte offset. The binder resolves each
operand against the current imports without changing the cached syntax.
An edit to a constant inside parentheses invalidates the expression in
the same way as an edit to a constant used alone.

For `(x + 1) * (y - 1)` the first possible failure is the addition.
The subtraction can fail even if the left operand evaluated to zero.
Only after both succeed can the product overflow. Signed ARM64 and
Rosetta x64 probes identify all three operators and return the minimum
signed integer for a product of −2³¹ and 2³². Evaluation never regroups
these operations.

### Decoding into a byte array

A synchronous function can read a `Span<u8>` while growing a separate
`Array<u8>`. The input occupies the first two argument words. The
destination descriptor follows the task pointer in x3 on ARM64 and
rcx on x64. A write through the descriptor may move its storage. It
cannot change the borrowed input or its length. Both the bounds pass
and its independent checker retain the input facts across that write.

The [decoder fixture](../../../../bench/first-edit/edition/decoderbuffers.nupp)
reads hex bytes and Unicode escapes, appends them to existing output,
then calls the compiler's UTF-8 validator. A bad escape leaves earlier
bytes in the destination. A second function copies every input byte,
then checks the first input byte again. Signed probes on both targets
count one release after growth, including when the last assertion fails,
and none on empty input. The caller owns the destination throughout.
This exercises the storage and error paths of a decoder. The compiler
still builds the final string using the seed.

### Calling an offset reader

A call on the input span and a byte offset can return an integer, an
optional integer or an optional integer paired with the next offset.
The session checks the full signature after binding. An optional call
needs an immediate nil guard. A plain call has no presence word, so a
comparison such as `if after == 0` is an ordinary following statement.
All three keep the input length live across the call.

The compiler's escape reader calls `skipSpace` for `\z` and consumes
up to three decimal digits for a byte. It returns the first unconsumed
offset on success. For `\256` it points at the 6, the first digit that
made the value exceed 255. The tests cover all 256 decimal byte values
before and after bounds reduction. Native probes check that `\195\z   \169`
produces the two UTF-8 bytes of é in a caller's array.

### Scanning a quoted literal

The lexer calls [quoted.scan](../../../../src/compiler/edit/quoted.nupp)
for a literal containing escapes. The scanner accepts the complete input,
a separate byte destination and a zero-based start. It returns the total
destination length and the offset past the closing quote. A missing
opener, raw line feed, malformed escape or missing closing quote returns
nil and the first offending offset. An error leaves the decoded prefix
in the destination. The start travels in the fourth argument word.

The [escape reader](../../../../src/compiler/edit/literals.nupp) handles
simple escapes, paired line endings, hex and decimal bytes, Unicode
scalars and whitespace skipping. Only Unicode escapes go through
`utf8encode.pack`. A hex escape such as `\xFF` must still produce a
single byte, even though that byte cannot stand alone in a string.

The [capture harness](../../../../bench/realmodules.nupp) marks the
scanner's input as a borrowed byte span and its output as a packed byte
array. The seed represents the latter as an integer array. Capture
translates a one-based byte read to a zero-based index and an assignment
at the end of the array to a checked byte push. It retains the production
loops, calls and branches. The old string-to-string lookup remains an
independent test of static string results.

The seed still materializes and validates the final string. It copies
an unescaped run directly. For escaped runs, it reconstructs source
positions only on invalid UTF-8. A malformed escape later in the same
literal cannot hide an earlier encoding error.

On the MBP a single worker compiled the 15 functions reached by the
scanner after capture. The table excludes linking from refresh time
and padding from code size. The last column is the median of three
warm launches after one warm-up. Each launch scans the same literal
10,000 times, resets the frame, grows and releases the output and
reports the final result. The input begins at offset seven and yields
eight bytes including a four-byte scalar and NUL. Other checks were
running concurrently.

| Target | Refresh | Scanner | All 15 functions | Launch |
| --- | ---: | ---: | ---: | ---: |
| ARM64 | 45.26 ms | 632 B | 5,072 B | 7.60 ms |
| x64 through Rosetta | 64.68 ms | 660 B | 5,225 B | 15.71 ms |

### Hash-consing collision checks

The decision reducer, expression optimizer, cleanup planner and native
edge encoder share the [index implementation](../../../../src/compiler/edit/cons.nupp).
Each chooses its own table and budget. The bucket selector takes three
integer IDs and a boolean that forces collisions in tests. A true flag
returns zero before any hash arithmetic. At a call boundary only zero
and one are legal boolean words. The guard compares a typed boolean
argument with one. Arithmetic, indexing, assignment and integer returns
cannot read the boolean as an integer.

Each bucket alternates packed keys and caller IDs. A key contains three
20-bit fields. Its hash selects the bucket, and only an exact key match
can reuse the first ID. Storing the ID beside its key lets rebuilds keep
sparse IDs without a second table indexed by ID. The edge encoder uses
the number of distinct entries to propose the next dense ID.

The [bucket update fixture](../../../../bench/probe.nupp) takes a
word array, key, proposed ID and remaining work budget. The index
charges one unit before entry. Each key inspected costs another unit.
A hit returns the original ID. A miss appends the key and proposed ID
and returns that ID. The second result carries the remaining budget.
A negative budget means exhaustion, even if the ID is zero. Exhaustion
leaves the bucket and entry count unchanged. The signed probes cover a
key equal to a stored ID, exact and insufficient budgets, and growth
when the new pair exceeds the allocation.

### Generating the byte scanner

The [generator](../../../../scripts/grammar/generate.nupp) projects
`name-char`, `DIGIT` and the supported two-byte operators from
[the grammar](../../../../docs/grammar.abnf). The seed searches for
the first byte outside each run with a string pattern. The native
reader compares bytes directly inside the loop. Both readers keep
the same token boundaries. The parser still handles operators such
as `//` that occupy two tokens.

During [source capture](../../../../bench/realmodules.nupp) the token
arena drops the seed shortcut and its import. The existing call to
`tokenstep.scan` now starts at the supplied byte offset and reads the
trivia itself. The seed keeps the shortcut. Reading every token in
`lexeme`, `tokens` and `infix` through the seed took 66–87% longer
without it on the MBP. These are medians of five alternating runs
after warmup. The native reader compiles on both targets. The full
arena still needs support for its other fields and operations.

The [scanner test](../../../../tests/compiler/ir/grammarcases.nupp)
tries every two-byte input. It compares the token kind and both byte
offsets whenever the seed takes its fast path. Quotes, comments and
hexadecimal prefixes delegate to the same reader. The
[boundary cases](../../../../tests/compiler/ir/lexemes.nupp) exercise
that reader directly and through the IR evaluator.

| Scanner module on the MBP | ARM64 | x64 under Rosetta |
| --- | ---: | ---: |
| Emitted bytes | 1,608 → 1,580 | 1,635 → 1,499 |
| Fresh compile, ms | 26.31 → 28.29 | 27.16 → 29.36 |
| Edit, ms | 5.86 → 6.33 | 6.47 → 6.25 |
| Two long tokens, 8,000 pairs, ms | 8.70 → 5.73 | 15.18 → 12.58 |

The left value uses the handwritten reader. The right value uses the
generated reader. Each compile used a fresh workspace with the same
compiler. Each edit changed one comment delimiter and selected only
`commentEnd`. Undo reused every function and restored the original
bytes. The compile and edit timings are single observations.

The signed executables scanned a 192-byte identifier and a 192-byte
decimal integer, checking both end offsets. Times include launch and
give the median of five alternating pairs after one warmup. Long runs
isolate the cost of calling a classifier on every byte. Typical source
contains many shorter tokens.

### Lexer offsets and larger functions

The [byte scanner](../../../../src/compiler/edit/lexeme.nupp) skips
whitespace, line comments and block comments, then finds the end of
a name, number or operator. The native token loop uses
those byte offsets. The scanner leaves
malformed hexadecimal digits with the prefix so the integer parser
can point at the error. An unterminated block comment reports its
opening delimiter.

After an invalid byte, the [literal reader](../../../../src/compiler/edit/literaloffset.nupp)
replays escapes from the first byte of the literal body. Its caller
passes a span, the body start and the failing decoded offset. The
machine instruction stages the start in x3 or rcx before preparing
the second scalar in x4 or r9. A failing nested call passes the
original source position back through both frames.

A development fragment can occupy several consecutive 1,024-byte
slots. The [session](../../../../src/compiler/edit/session.nupp)
reads the stride directly from the shared [limits](../../../../src/compiler/edit/capacity.nupp).
A workspace that only compiles fragments can skip loading the Mach-O
writer and its runtime emitters. A sequential build emits each body in
dependency order. After
a cache hit or a new emission, the compiler advances the next address
by the body's measured extent. Every callee already has its final address.
This also applies to batches below the parallel dispatch threshold.

A batch large enough for parallel selection uses the last known extents
or one slot for a new function. If a size crosses a boundary, the compiler
places the fragments again using measured extents. External transfers have
fixed widths. The high word of an error site counts declarations,
so moving a function changes the transfer distance without changing
the reported error or its instruction width. The second placement
checks that every code length stayed the same.

The [native test](../../../../bench/first-edit/fragments.nupp) grows a
static string between a checked reader and its caller. It replaces
the string at the same size, shortens it by eight bytes within the
same two slots, then returns to the original single slot. Each build
matches fresh compilation. While the slots stay fixed, the linker
writes through the longer of the old and new bodies. The test checks
that the shortened body ends in eight cleared bytes and that the
previous snapshot still has the original data. The caller reaches
the reader on both targets and reports its assertion after the move.

### Larger graphs and borrowed records

Synchronous functions can now use 256 values, 256 blocks and 1,024
operations. Live sets store dense IDs in immutable 64-bit words and
share unchanged results. A worklist propagates uses to predecessor
blocks. The [spill test](../../../../bench/first-edit/widespills.nupp)
keeps values live across a call beyond the first word. Suspended
functions retain the earlier limits of 62 values, 62 blocks and 128
operations.

The binary writer passes a packed byte destination and an array of
64-bit fields to a helper. A call that can resize either descriptor
invalidates length facts. The [signed test](../../../../bench/first-edit/fieldio.nupp)
reads the emitted bytes back after growth. The two readers and two
writers occupy 1,156 bytes on ARM64 and 1,286 on x64 before padding.
The seed still assembles the immutable output.

A borrowed record can contain a map, an inline struct and a reference
to another record. The binder indexes payloads by qualified name so an
import can use a private field type. It follows inline fields and at
most one nonoptional record reference. The low five bits of a field
path identify the scalar word. The remaining bits are zero for direct
access or the one-based slot of the reference. Both verifiers require
a declared integer leaf. A native load or store follows the reference
in a scratch register, preserving the borrowed base. The caller owns
both payloads throughout the call.

The [inline](../../../../bench/first-edit/mixedrecords.nupp) and
[reference](../../../../bench/first-edit/recordlinks.nupp) tests cover
distinct and aliased arguments, reorder fields in the imported type,
then undo the edit. The update function changes and the unrelated
identity function keeps its code. Optional handles and map contents
remain inaccessible.

### Owned array results

A synchronous producer can return a local `Array<u8>` or `Array<i64>`
that started empty. Every successful exit must transfer the same owner.
Returning borrowed storage or changing the element width fails before
code generation. The initial empty descriptor contains a null data
pointer so the caller can never receive a pointer into a dead frame.

On success the callee moves four descriptor words into the task frame
starting at word 7 and clears its local ownership flag. The caller
takes the descriptor and clears the transfer area before it can fail.
On failure the callee still owns its allocation. Signed probes count
the releases on either side of the transfer, including nested failures.
A call with an array input invalidates bounds facts for storage it can
resize. A scalar input carries no such effect.

The [field encoder](../../../../src/compiler/edit/fieldwriter.nupp)
borrows an array of words and returns the low four bytes of each word
in little-endian order. The three functions `append`, `words` and
`encode` occupied 732 bytes on ARM64 and 723 on x64. A cold workspace
refresh took 6.14 ms and 5.25 ms respectively in one MBP run. For
10,000 calls with eight words each, the median of three launches after
warmup was 11.68 ms on ARM64 and 24.11 ms under Rosetta. Execution
includes process startup and release of the returned storage. Capture,
opening the workspace, linking and signing were outside both timers.
Other checks were running. This measures the writer alone.

The [set constructors](../../../../src/compiler/edit/valuewords.nupp)
build empty, singleton and prefix sets in 64-bit words. The verifier accepts
a variable shift count when a mask proves it lies in 0 through 63.
The [set predicates](../../../../src/compiler/edit/valuepredicates.nupp)
test membership, equality and disjointness. Every return must define
a boolean literal. The verifier checks that the resulting word is zero
or one before either encoder can use it.

A producer can take no arguments. Its caller passes only the frame,
even when the first operation creates a live scalar value. Named
array types can be local, imported or chained. Changing an alias from
`Array<i64>` to `Array<u8>` changes the width of loads and stores.
The resolved type enters the cache key of each affected declaration.
A signed probe compares the edit with a clean build and then undoes it.

### Publishing immutable bytes

The [storage helper](../../../../src/compiler/edit/storage.nupp) returns
`bytes(output)`. This first conversion accepts a single `Array<u8>`
parameter. The copy has its own owner and preserves every byte,
including embedded zeros and invalid UTF-8. The graph initially guards
each load. The loop proves the offset is nonnegative and below the
source length. Growth touches only the destination, so the bounds pass
can remove the guard. The independent proof checker checks the removal.

The pinned seed binds the constructor to its own chunked byte packer.
Capture drops that binding and translates the input and result types.
It keeps the return expression intact. The native ABI distinguishes
`bytes` from mutable `Array<u8>` even though both pass a descriptor.
The caller releases the snapshot. Converting arbitrary bytes into a
string still requires UTF-8 validation.

### Forwarding decoded literals

The [literal scanner](../../../../src/compiler/edit/textliteral.nupp)
takes a byte span and a zero-based opening quote offset. It checks the
opening quote before adding one. The lexer converts the returned offset
back to a one-based position for source diagnostics. A present result
can be empty. A missing result carries the first offending source offset.

Both paths publish an immutable copy of the decoded bytes. The UTF-8
reader borrows the copy and returns the first invalid offset or the
length. An unescaped byte maps directly to the input. The
[escape reader](../../../../src/compiler/edit/escaped.nupp) replays
escapes only on invalid UTF-8. Checking the written prefix before
reporting a missing closing quote or malformed escape preserves the
earliest error. For example, in `"\xFF\q"` the first backslash wins.

A decoder can append bytes and then return nil. The bounds pass
invalidates facts about the destination on either outcome. The caller
may delay the presence test when it uses only the cursor and the flag.
Using the optional payload still requires a guard.

A forwarding return requires the same synchronous signature and only
the borrowed input span. The caller passes on the descriptor, cursor
and presence flag without copying the data again. The failure path
keeps the original site. The [signed probes](../../../../bench/first-edit/escapedcases.nupp)
check that a nonempty decode frees the temporary and the returned
allocation once each. The seed still supplies the host string type.

### Returning source locations

[locate](../../../../src/compiler/edit/locations.nupp) counts newlines
before a zero-based offset. It returns a Position with one-based line and
byte column. CR and LF end a line and terminate a line comment.
CRLF and LFCR each count as one break. An offset between the two
bytes stays on the preceding line. In a multibyte character, each
byte advances the column.
The caller binds fields by name. The two result words follow declaration
order, even when a constructor lists its fields in another order. The
[location probes](../../../../bench/first-edit/locations.nupp) reorder
the declaration and undo the edit. The layout participates in the
caller's cache key.

### Sharing unchanged sets

The [SSA set operations](../../../../src/compiler/edit/valueset.nupp)
use one word per 64 values. The suffix of zero words stays implicit.
An unchanged update returns the input. Union returns the larger input
if it already contains the other set and prefers the left on equal
lengths. Equality now scans the words even for equal references.

A branch can call a synchronous predicate with a word array and an
integer or two word arrays. The arguments can alias. The bounds pass
forgets lengths across the call because a predicate can mutate them.
A changed result transfers the producer's descriptor directly to the
caller. A shared result copies only the input descriptor and clears the
ownership flag on the copy. Its storage lasts as long as the input.
The signature prevents internal calls from treating a possible borrow
as a fresh allocation. The [signed probes](../../../../bench/first-edit/setsharing.nupp)
read the result before releasing the inputs. They count zero releases
for a borrow or empty result and one for a new nonempty result.

The [update helpers](../../../../src/compiler/edit/setupdates.nupp)
and their dependencies compile to seven bodies. A cold refresh took
44.7 ms for 2,372 bytes on ARM64 and 43.3 ms for 2,646 bytes on x64.
Union alone uses 324 and 338 bytes. With eight words on the left and
five on the right, 10,000 unions took 21.4 ms on ARM64 and 23.1 ms
under Rosetta. Each number is the median of three launches after one
warmup and includes startup. Other compiler checks ran concurrently on
the MBP. The timer for compilation excludes capture, opening the
workspace, linking and signing. This measures the allocating helper
before the shared-result wrappers were added.

### Publishing binary fields

The [field encoders](../../../../src/compiler/edit/packedfields.nupp)
emit the low 32 bits, all 64 bits, or a sequence of 32-bit fields in
little-endian order. The encoders, [padding](#padding-binary-output)
and [immediate encoders](#emitting-a-load-for-the-next-image) all
end with `return storage.pack(output)`. Capture preserves that call and
its import. Only [storage](../../../../src/compiler/edit/storage.nupp)
binds the seed byte packer.

The binder checks that the callee takes one `Array<u8>` and does
nothing except convert that input to `bytes`. It can then replace
the call with the conversion. The encoder transfers its initially
empty local buffer at the return. A borrowed array still needs a copy
because its owner can mutate it later.

The conversion is part of the module's public contract. A body edit
can revoke it even when the signature stays the same. The [edit
test](../../../../tests/compiler/ir/paddingcases.nupp) changes the
callee to return a different buffer. The new definition compiles
alone. Rebinding the caller rejects the edit and leaves the previous
revision available.

The [driver](../../../../bench/first-edit/packedfields.nupp) checks the
first byte and later offsets in signed executables. The evaluator
compares every byte, including zeros and values above 127.

### Borrowed records and hash bucket calls

The selector can now pass a record, four integers and the task frame
into a function. A record parameter keeps its identity across calls.
A borrowed child must match the nominal type of the helper's parameter.
The caller includes that layout in its incremental key. Boolean fields
have their own mask. Only normalized values may reach a boolean store
or a branch.

The [five-input probe](../../../../tests/compiler/ir/fiveinputs.nupp)
has the input shape of `cons.intern`. It calls the production triple
encoder and debits a shared budget. It keeps the proposed ID and key
live across the calls. The fourth and fifth arguments
use x4 and x5 on ARM64 and r9 and r8 on x64. The task frame remains
in x2 or rdx. The x64 prologue saves r9 before either extra input
can reuse that register.

| Target | Cold refresh | Four bodies | Probe body | 10,000 calls with launch |
| --- | ---: | ---: | ---: | ---: |
| ARM64 | 9.92 ms | 748 B | 320 B | 9.01 ms |
| x64 under Rosetta | 8.10 ms | 656 B | 276 B | 22.74 ms |

A single worker refreshed an empty workspace on the MBP. Each cold
time is one observation. Capture, workspace creation, linking and
signing are outside the timer. Execution includes setting up each
record and frame. The table gives the median of three runs after one
warmup. Other validation ran concurrently. This measures a caller
with the same signature as the index operation. The full operation
still needs map lookup and insertion, and the seed still drives the build.

A [bucket call](../../../../bench/first-edit/bucketcalls.nupp) passes a
mutable word-array descriptor followed by two or three integers. The
callee returns a pair. The first result arrives in the return register.
The second comes from the task frame on success. A failure propagates
with its original site. A call that might resize the array invalidates
length facts for borrowed aliases.

A [record field](../../../../tests/compiler/ir/recordarrays.nupp) can
hold that descriptor by reference. The caller borrows the descriptor
and reads the current data pointer after growth. An alias of the record
sees the same update. Clearing the array through that alias invalidates
a prior length guard and leaves the bounds check at the indexed read.

A [direct array field](../../../../tests/compiler/ir/fieldindexes.nupp)
and its local aliases use one descriptor per parameter and field slot.
The binder marks the fields a function uses. Lowering assigns them
slots in parameter and field order, independent of the order of uses.
Length, reads, writes, push and clear use the existing array operations.
Every subscript still starts with a bounds check at the bracket. The
proof pass can remove it after a guard on the same field. A clear
through a local alias invalidates that proof. A map's private backing
array is never accessible as a word array.

A [local record](../../../../tests/compiler/ir/arrayrecords.nupp)
returned by a constructor can also lend its word arrays. The binder
marks only the fields the caller uses. Right after construction, the
caller saves a pointer to each of those descriptors in field order.
Growth can change the data address. Each access reads it through the
descriptor. The record remains the sole owner and releases the buffers
on success and failure.

The initial length is unknown. A successful push or a length guard can
prove a later access safe. A clear or a call that may resize the array
invalidates the old proof. The tests replay the proofs and compare the
failure position with the bracket in the source.

### Structured regions

The [parser](../../../../src/compiler/edit/statements.nupp) reserves a
[region row](../../../../src/compiler/edit/regionrows.nupp) before it
descends into a loop or conditional. The row records three action
positions. The header introduces the region. The alternate starts its
second arm. The finish is the first action outside it. A loop has equal
alternate and finish positions. In an `elseif` chain, each new header
starts its parent's alternate arm and all the rows share one finish.

Only declarations with structured regions allocate these columns.
Binding can replace a predicate while retaining its row ID. Local map
narrowing, the binder and graph lowering read the same boundaries.
The [nested control test](../../../../tests/compiler/ir/postordercases.nupp)
checks the columns and executes all three paths.

### Postorder syntax storage

The [parser](../../../../src/compiler/edit/postorder.nupp) stores a token
byte position, packed child count and word, and first subtree row in
three parallel arrays. Each expression has at most 127 rows. The
child count fits in the low byte. The [word reader](../../../../src/compiler/edit/tokens.nupp)
uses the remaining bits to recover the source length or a generated
term. This removes a fourth array of string references. Operators can
be read without constructing a token. The parser still uses the seed
to slice the declaration text.

The constructor takes no arguments. It returns one allocation holding
the record and its empty descriptors. Each array can grow independently.
The [native probe](../../../../bench/first-edit/arrayrecords.nupp)
counts releases for an empty record and for all three grown arrays
plus the record on both normal return and overflow.

For a constructor with only empty word arrays, the
[selector](../../../../src/compiler/edit/machine.nupp) combines the
zero pushes into one allocation. The input verifier checks the layout,
every zero and the common source location. The location checker
requires the same owner and failure site on the combined operation.
The encoder clears the descriptors, installs their addresses and gives
ownership to the caller. Only the allocation can fail. On failure the
caller sees an empty result, so neither path needs a local release.

A development comparison used four columns, two appends and three
lookups. The constructor made one allocation request instead of four.
Growing the columns still took four more. Failing each of the five
remaining requests preserved the status, source site and release count
on both targets. The comparison used the new compiler sources through
a development harness, then linked the emitted objects with the same
timer and a checked C client built by Apple Clang 21 at `-O2` without LTO.

| Target | Constructor bytes before → after | Four bodies before → after | C text bytes | ns per call before → after | C ns per call |
| --- | ---: | ---: | ---: | ---: | ---: |
| ARM64 | 832 → 204 | 2,056 → 1,428 | 1,148 | 761 → 385 | 342 |
| x64 under Rosetta | 900 → 233 | 2,221 → 1,554 | 1,131 | 1,733 → 1,082 | 1,136 |

These are medians of 30 batches of 1,000 calls after warmup, rotating
the order within one process per target. Each batch includes one result
write. The sizes exclude slot padding, the shared Nupp array runtime,
the timer and system libraries. C aborts on invalid input. Nupp reports
the failure to its caller. The comparison covers this client only.
The pinned compiler reproduced the timed objects byte for byte for
one call and 1,000 calls on both targets.

After integrating the scanner changes through `bc374037a`, the same
four bodies occupied 1,412 and 1,540 bytes. Repeating the experiment
with those objects gave 251 → 131 ns against 116 ns for C on ARM64
and 519 → 321 ns against 283 ns for C under Rosetta. All five failure
cases still matched. The constructor improvement held in both runs.
The Rosetta lead over C did not repeat. Even the unchanged controls
moved substantially, so compare timings only within a run.

The [capture step](../../../../bench/realmodules.nupp) translates the
seed declarations and collection operations. Row IDs stay one-based.
Only the subscript that reads a row subtracts one. Appending a parent
walks the roots of the child subtrees before pushing its three columns.
The [differential test](../../../../tests/compiler/ir/postordercases.nupp)
compares every column with the seed after each append, failed edit and
truncation.

Truncation returns `nil`. Falling through, a bare return and an explicit
`return nil` all finish the task without a result. The task ABI clears
the output word. Source callers cannot consume that word as an integer.
Changing a result to `nil` invalidates callers that use its value.

The [parser client](../../../../tests/compiler/ir/recordprocedures.nupp)
calls the constructor, appends nodes, truncates to a saved count and
appends again. Synchronous helpers can take a direct record followed by
zero to four integers. A borrowed input and an owned local both pass
the record address. The caller retains ownership, even if it discards
the result. A scalar call with the same number of arguments has a
different signature. The verifier checks the nominal type, the argument
count and every staged operand.

An array field borrow can remain live across a synchronous call when
the record contains only array descriptors, integers and flags. The
verifier requires disjoint field masks and identical layouts for
arguments that can alias. A scalar or flag store cannot overwrite a
descriptor slot. The descriptor can therefore stay at the same address
while the callee changes its length or reallocates its buffer. A call
drops prior length facts. Both the caller and the callee read the
current buffer through the descriptor. The [signed probe](../../../../bench/first-edit/recordprocedures.nupp)
checks that truncating to zero traps at the original subscript and
that retaining one element returns its value. Records with maps or
child records keep the conservative borrow restriction.

Discarding [`pop()`](../../../../tests/compiler/ir/arraypop.nupp)
from a word array subtracts one from a nonzero length. An empty array
stays empty. The pass updates the target's length range and drops facts
that could have depended on the old length through another descriptor.
The independent verifier replays the change. Using the removed element
as an optional value remains open.

### Parser client census

The [bootstrap driver](../../../../bench/first-edit/bootstrap.nupp)
compiled each reachable root separately and then combined the accepted
roots. In the parser client experiment based on `bc374037a`, one of
117 roots compiled directly and 55 compiled after the capture step.
Seven emitted no bodies. Both top-level roots still required the seed.

A serial build places callees before their callers. As soon as a body
is selected, its size determines the next slot. A large body therefore
does not force a second selection pass. Parallel batches still estimate
addresses and retry if a body outgrows the estimate.

| Target | Functions | Selections | Body bytes | Slot bytes | Bind | Compile |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| ARM64 | 129 | 129 | 42,704 | 139,264 | 484 ms | 566 ms |
| x64 | 129 | 129 | 44,965 | 141,312 | 447 ms | 550 ms |

These are single observations on the MacBook Pro with one worker and
an empty fragment cache per target. The pinned compiler ran the driver.
The times exclude source capture, linking and launch. Compiling roots
separately produced 141 distinct code variants per target because call
distances can differ. Neither count estimates the final compiler size.

On `563ea7f4d`, the same driver found 125 roots. One compiled unchanged
and 62 compiled after translation, including seven without bodies.
The combined build selected 163 functions once each. The comparison
covers a different set of inputs from the earlier experiment.

| Target | Body bytes | Slot bytes | Bind | Compile |
| --- | ---: | ---: | ---: | ---: |
| ARM64 | 57,112 | 177,152 | 658 ms | 811 ms |
| x64 | 59,620 | 179,200 | 682 ms | 813 ms |

A later run on `0e9506e05` with the slot padding change, before
removing the editor's writer import, found 136 roots. One compiled
unchanged. After translation, 74 compiled and eight of those emitted
no bodies. Together they produced 209 functions, totaling 84,760
ARM64 bytes and 89,464 x64 bytes.

To measure progress toward deleting the seed, match the editor and
linker roots by module path against the earlier run. Of the 63 roots
blocked on `563ea7f4d`, 61 still failed. The digest runtime compiled
after translation and the seed padding module left the graph.
All 62 previously accepted roots still compiled. Eleven of the
twelve new roots compiled after translation. Both entry points
remained blocked. Counting newly extracted helpers as previously
blocked roots would overstate progress toward a self-hosted build.

### Returning text in a record

The [parser](../../../../src/compiler/edit/tokens.nupp) and the
[binder](../../../../src/compiler/edit/declarationbinding.nupp) both use
the [index operand constructor](../../../../src/compiler/edit/tokenvalue.nupp).
The capture step translates the seed's table type to a nominal record
and `integer` to `i64`. The function body stays the same.

The index operand constructor takes one string and one integer and returns
both in a two-field record. One allocation holds two field words, a
four-word string descriptor and the UTF-8 bytes. The descriptor borrows
the trailing bytes. Only the outer record owns memory. The input can
change immediately after return. An empty string reads no input.
The copy checks for overflow before adding the 48-byte header.

A caller can borrow the record for a synchronous call. The callee can
read the integer and the string's byte length. The signature identifies
which slot contains the string, so exchanging the two fields changes
the call contract. Neither a scalar write nor a mutable array borrow
can expose the descriptor. The [signed client](../../../../bench/first-edit/recordtext.nupp)
checks release counts on success and overflow, including after a layout
edit. The overflow belongs to the addition in the reader.

For strings of at least 32 bytes the encoder copies the final block
first. The forward loop reads only complete blocks. Its last write
can overlap the saved tail because both writes copy identical bytes
from a separate allocation. Small strings use a byte loop on ARM64
and `rep movsb` on x64. This increased the constructor from 188 to
236 bytes on ARM64 and from 173 to 247 on x64.

| Target | Input bytes | Original ns | Block copy ns | Clang ns |
| --- | ---: | ---: | ---: | ---: |
| ARM64 | 8 | 23.38 | 23.13 | 21.98 |
| ARM64 | 32 | 30.87 | 20.88 | 22.68 |
| ARM64 | 256 | 120.47 | 23.82 | 23.32 |
| ARM64 | 1,024 | 360.57 | 29.77 | 31.05 |
| x64 under Rosetta | 8 | 25.21 | 25.37 | 25.75 |
| x64 under Rosetta | 32 | 33.27 | 22.80 | 27.89 |
| x64 under Rosetta | 256 | 149.23 | 51.77 | 56.82 |
| x64 under Rosetta | 1,024 | 358.00 | 32.34 | 40.82 |

A development harness linked both versions with a C implementation
using `memcpy` built by Apple Clang 21 at `-O2` without LTO. Each time
is the median of 21 batches of 10,000 calls on the MacBook Pro, rotating
the three implementations after warmup. The clock covers allocation,
copy and release. It excludes process startup. The harness checked each
length from 0 through 4,096, overwrote the original buffer, and injected
allocation and size failures. The pinned compiler reproduced the block
copy bytes on both targets. These results describe one constructor.

### Constructing a token arena

The [arena constructor](../../../../src/compiler/edit/arenafactory.nupp)
takes the module text and returns storage for a revision. It calls
`tokenrows.new()` for the token columns and `names.new()` for the
interned name pool. The capture step changes the type annotations.
The body is the one the parser uses.

The [binder](../../../../src/compiler/edit/emptyfields.nupp) checks
each initializer against its field. A child must be a fresh record
of the declared nominal type with empty collections and zero scalar
fields. The array helper must return its sole empty list without
intervening work. Binding records which constructors supplied these
facts. Adding a push to the pool constructor invalidates the proof.
The compiler refuses the unsupported initializer instead of discarding
its effect.

The [layout](../../../../src/compiler/edit/textlayout.nupp) uses
word offsets until the allocation succeeds. The root occupies ten
words. A four-word string descriptor and six empty collection
descriptors follow. The child starts at word 38 and holds four
pointers to its own four descriptors. The copied bytes start at
word 58, or byte 464. The code checks the total size before allocation
and publishes the completed record only after the copy. Only the root
owns the allocation.

The verifier checks that the text, collection and child fields do
not overlap. The terminal also records the layout, so a change that
moves a descriptor to a scalar slot fails verification even if the
header size stays the same. The [tests](../../../../tests/compiler/ir/arenafactorycases.nupp)
also exchange the first two fields, shift the constructor in its file
and reject a child with the same fields but a different nominal type.

On the M5 Pro MBP, one worker compiled 16 functions from the constructor
and its imports with sources in memory. Exchanging the text and
scratch field declarations selected just the arena constructor.
Undo checked and selected zero functions.

| Target | Body bytes | Constructor bytes | Fresh, ms | Edit, ms | Undo, ms | 10,000 calls, ms |
|---|---:|---:|---:|---:|---:|---:|
| ARM64 | 7,116 | 344 | 98.09 | 5.32 | 5.23 | 4.74 |
| x64 via Rosetta | 8,319 | 378 | 171.60 | 7.74 | 7.12 | 11.06 |

The first three times are single observations. The last column
includes launch and gives the median of five runs after one warmup.
Each call copies 64 bytes. The constructor is included in body bytes.
The [tests](../../../../tests/compiler/ir/arenafactorycases.nupp)
exercise the portable evaluator. Separate signed probes checked the
58 header words and eight words of copied text before return.

For a direct comparison a development harness linked the emitted
constructor and a C implementation built with Apple Clang 21 at
`-O2`, without LTO. Both use the same allocator, layout and release.
The Nupp and Clang bodies measured 344 and 344 bytes on ARM64
and 378 and 373 bytes on x64. The table gives nanoseconds
per allocation, initialization, copy and release. Each cell is the
median of 11 batches of 10,000 calls, alternating order after warmup.

| Input bytes | Nupp ARM64 | Clang ARM64 | Nupp Rosetta | Clang Rosetta |
|---:|---:|---:|---:|---:|
| 0 | 21.46 | 20.33 | 61.29 | 55.08 |
| 64 | 24.18 | 23.86 | 63.12 | 60.31 |
| 1024 | 30.78 | 28.48 | 43.11 | 44.14 |
| 4096 | 67.40 | 64.19 | 74.53 | 99.47 |

The ARM64 loop clears four words per iteration with a paired vector
store. The encoder emits up to two more stores for the last zero to
three words. Probes exercised all four remainders. In a separate
alternating comparison on 64-byte inputs, this change took the median
from 35.81 to 23.28 ns and added eight bytes.

Both implementations passed every length from 0 through 4,096, with
the original buffer overwritten before comparing the copy. The harness
also checked failure of the allocation and overflow of the header
addition. These measurements cover construction alone. Filling
the arena and using its string collections are separate work.

### Advancing the parser through token rows

[Lookahead](../../../../src/compiler/edit/tokenlook.nupp) scans until
the requested ordinal, a new name or a terminal row. It can skip
over numbers, punctuation, repeated names and quoted strings.
The cursor saves each new name before scanning on. The loop interns
the decoded bytes before another quote can replace them.
Reads past EOF or a lexical error repeat the terminal row.

The native loop passes the name dictionary a borrowed slice of the
arena's source. A token occupies the half-open interval from `first`
to `stop`. The slice ends at `stop - 1`, inclusive. Both bounds are
checked before the call, even for an empty slice. A bad range reports
the slice site and leaves the dictionary unchanged.

The [typed graph](../../../../src/compiler/edit/graphinputs.nupp)
records which string field supplies the bytes and which mutable word
array receives the insertion. The verifier and location checker
validate both owners. The bounds pass and independent replay forget
lengths of mutable word fields that could alias the writer.
The immutable source length survives the call.

Before the loop handled quotes, the driver compiled 46 functions. Changing the target check selected
only `tokenlook.advance`. Undo checked and selected no functions and
restored every body byte. Times are medians in milliseconds over seven
trials. Each build started with a new workspace after source capture.
Each timed launch ran 1,000 lookaheads on `1 + 2 + x` with fresh rows
and a fresh dictionary. This includes startup, argument setup and
cleanup. The x64 image ran under Rosetta.

| Target | Loop bytes | All body bytes | Fresh | Edit | Undo | Run |
|---|---:|---:|---:|---:|---:|---:|
| ARM64 | 516 | 16,940 | 326.20 | 7.76 | 1.96 | 4.65 |
| x64 | 618 | 18,368 | 329.71 | 7.77 | 1.94 | 11.79 |

An earlier x64 edit took 73.23 ms during validation alongside the
census. Across the seven timing trials x64 edits took 6.86–8.00 ms.
The runs do not isolate the cause of the longer edit.

The seed still materializes substrings. Bypassing the recent-name hint
slowed single-token reads by 22–32% across three compiler files, so
the seed still checks the hint against the actual word. Source capture
drops this shortcut for the native slice. The two readers agreed on
token text, locations, literal values, errors and name IDs.

Median milliseconds over nine alternating trials on the seed follow.
A batch asks for the last ordinal in a single call.

| Source | Tokens including EOF | Single reads before → after | Batch before → after |
|---|---:|---:|---:|
| `lexeme.nupp` | 732 | 4.14 → 3.93 | 3.57 → 2.68 |
| `tokens.nupp` | 5,112 | 36.62 → 36.84 | 32.81 → 29.23 |
| `infix.nupp` | 6,320 | 44.30 → 43.77 | 42.12 → 33.29 |

At the same revision, the workspace and linker reached 203 edit
modules before conversion and
200 through converted imports. The replacement accepts three unchanged
roots with four functions. After conversion it accepts 110 roots on
each target. Compiling those together selects 390 functions totaling
148,744 bytes on ARM64 and 154,295 on x64. Of the 90 remaining roots,
83 depend on the token arena. Those roots can have other blockers too.
The cursor still needs to store strings and return a mix of integers,
strings and optional values.

### Interning decoded literals

The [lookahead loop](../../../../src/compiler/edit/tokenlook.nupp)
passes the scratch buffer as a borrowed byte span to the
[literal dictionary](../../../../src/compiler/edit/literalpool.nupp).
For example, `"a"` and `"\x61"` share a single entry. The parser can
still report the original text of either token. A failed escape
publishes no entry.

The dictionary compares all decoded bytes after a hash match.
It stores the byte length immediately before the packed bytes so
the [scan trailer reader](../../../../src/compiler/edit/scanrows.nupp)
can read a live entry too. The reference counts words from the start
of the insertion log. Growing the slot table moves the log and keeps
that distance constant. The token row holds the negative reference,
leaving positive IDs for names.

The compiler permits a synchronous helper to read an `Array<u8>`
field and update an `Array<i64>` field on the same record. Both
descriptors must match the record layout. The bounds pass forgets
the lengths of other word fields that could alias the destination.
An empty input is valid. The call borrows the descriptor only for
its duration.

The loop now handles quoted strings in one call. It grew from 516 to
588 bytes on ARM64 and from 618 to 706 bytes on x64. The 49 compiled
functions include the dictionary and the scanner. A change to the
target check selected only `tokenlook.advance`. Undo selected and
checked no functions and restored all body bytes.

Times are medians in milliseconds over seven trials. Fresh workspaces
exclude source capture. The plain input is `1 + 2 + x`. The other
input consists of four empty string literals. ARM64 ran 1,000 calls
with fresh storage per launch. The repeated x64 harness exceeded
the development entry slot, so both x64 inputs ran once per launch
under Rosetta. Both rows include startup. The execution columns
cannot be compared across targets.

| Target | Body bytes | Fresh | Edit | Undo | Plain | Quotes |
|---|---:|---:|---:|---:|---:|---:|
| ARM64 | 17,972 | 420.19 | 10.92 | 2.62 | 6.24 | 6.59 |
| x64 | 19,388 | 417.36 | 11.23 | 2.71 | 14.80 | 13.61 |

The seed pays for packing the bytes and returning a string. A fresh
quote can use scratch. Rereading an older token unpacks its dictionary
entry. Across two runs of nine alternating pairs, reading one token at
a time on three compiler files ranged from 10% faster to 9% slower.
A synthetic input with 512 quoted tokens took 32–39% longer. The
previous native loop stopped at the first quote, so its elapsed time
would measure less work.

The workspace and linker now reach 202 editor modules through converted
imports. The new compiler accepts 111 of them on both targets, including
the literal dictionary. Compiled together they select 393 functions
totaling 149,776 bytes on ARM64 and 155,321 on x64. Three roots with
four functions compile unchanged. The token arena remains a dependency
of 84 of the 91 blocked roots. Its name cache and mixed cursor results
still need work.

### Scanning a token with three integer results

The [scanner](../../../../src/compiler/edit/tokenscan.nupp) takes the
token arena and a byte offset. It returns the token kind, the first
byte and the exclusive end. On failure the decoder returns a missing
start. The reader returns zero for the kind and copies the fault
offset to both positions. The caller then distinguishes a bad string
from an unterminated comment. A fault at byte zero remains distinct
from the empty range at the end of a valid file.

The arena owns both the immutable source string and a mutable
`Array<u8>` for decoded bytes. The decoder clears that array before
reading a quote. The [token arena](../../../../src/compiler/edit/tokenarena.nupp)
interns a successful decode before the next scan. Even
a failed decode can change the scratch length. The bounds pass and
independent checker forget lengths of other mutable byte fields that
could alias the destination.

The first integer travels in the usual result register. The next two
use frame offsets 48 and 56. Offset 56 is also used by descriptor
results. The verifier excludes that combination and requires the call
to finish synchronously. The caller reads only the live results.
The location checker verifies each read and write against the typed
operation before encoding.

The seed uses a generated fast path for common tokens. Source capture
removes this shortcut because the native lexer already uses the byte
classes generated from [the grammar](../../../../docs/grammar.abnf).
It also gives the scratch field its packed byte type.

The driver compiled 44 functions from the scanner and its imports.
Editing the test for a zero tag selected only `tokenscan.scan`.
Undo checked and selected no functions and restored every body byte.
Compile times are single observations in milliseconds. The last column
is the median of five launches in milliseconds, each scanning `abc`
10,000 times. It includes process startup. The x64 image ran under
Rosetta.

| Target | Caller bytes | All body bytes | Fresh | Edit | Undo | Run |
|---|---:|---:|---:|---:|---:|---:|
| ARM64 | 232 | 16,188 | 335.01 | 2.30 | 0.79 | 4.98 |
| x64 | 213 | 17,533 | 337.43 | 2.45 | 0.73 | 11.64 |

### Passing record strings to span readers

The [line-break query](../../../../src/compiler/edit/tokengap.nupp)
takes a token ordinal, its columns and the arena that holds the source.
It reads the current start and the previous stop. An empty gap returns
zero. Otherwise it passes the source and both offsets to
[`lineBreak`](../../../../src/compiler/edit/tokenstep.nupp). A newline
inside a comment counts. The first token starts its search at byte zero.

A synchronous helper can borrow a string field as `Span<u8>` with
one or two integer arguments and return an integer. The field supplies
a pointer and byte length for the duration of the call. No string
copy, claim or cleanup is needed. The caller keeps the record live.

The [graph](../../../../src/compiler/edit/control.nupp) keeps the
descriptor owner on each scan. A span parameter already has its
length in the second argument word. A field borrow loads both words
from the descriptor. The [verifier](../../../../src/compiler/edit/graphinputs.nupp)
checks the argument, field slot and immutable byte storage. After
allocation, the [location checker](../../../../src/compiler/edit/locationcheck.nupp)
matches the selected call back to its owner, target and offsets.
On x64, the first offset of a range is already in `rcx` when the
encoder fetches the descriptor. Loading it through `rdi` preserves
that offset.

The [tests](../../../../tests/compiler/ir/fieldspancases.nupp) put a
mutable array next to the string, exchange the fields, corrupt the
descriptor reference and compare the evaluator with the source.
A failed range check inside the helper reports the helper's site.

#### Baseline with a check on each byte

One worker on the M5 Pro MBP compiled 43 functions from the
query and its imports, with the sources in memory. Changing the
empty-gap guard selected one function. Undo selected and checked
none and restored the same bytes.

| Target | All bodies, bytes | Query bytes | Fresh, ms | Edit, ms | Undo, ms | 10,000 calls, ms |
|---|---:|---:|---:|---:|---:|---:|
| ARM64 | 16,076 | 340 | 371.09 | 3.99 | 1.10 | 6.79 |
| x64 via Rosetta | 17,439 | 322 | 360.29 | 3.72 | 1.08 | 15.25 |

Compile times are single observations. The last column includes
process launch and argument setup for eight-byte gaps. It gives the
median of five runs after warmup.

A separate comparison uses prebuilt descriptors and excludes launch.
It runs the emitted query, previous-stop reader and byte scan with
their linked call distances. Their bodies total 680 bytes on ARM64
and 645 bytes on x64. Apple Clang 21 at `-O2` compiled the same
work in one translation unit into 336 and 251 bytes. Clang
could inline the helpers. The driver linked separately without LTO.

Each cell gives median nanoseconds per query over 11 alternating
batches of 10,000 calls after warmup. Nonempty gaps end in LF.

| Gap bytes | Nupp ARM64 | Clang ARM64 | Nupp Rosetta | Clang Rosetta |
|---:|---:|---:|---:|---:|
| 0 | 6.01 | 2.43 | 6.91 | 3.13 |
| 1 | 6.75 | 3.13 | 8.13 | 4.17 |
| 32 | 27.79 | 14.95 | 28.48 | 19.59 |
| 256 | 194.79 | 107.00 | 195.59 | 143.78 |
| 4096 | 2749.12 | 1451.49 | 2717.20 | 1532.43 |

On the 32-byte input the query takes 1.86 times as long as Clang on
ARM64 and 1.46 times as long under Rosetta. The ARM64 scan
still checks the index against the full length on every byte, even
though the entry assertion bounds the stop offset.

#### Proving the scan stays within the string

The entry assertion establishes `stop <= #text`. On the true edge of
`at < stop`, the [bounds pass](../../../../src/compiler/edit/bounds.nupp)
combines those comparisons with `at >= 0` to remove the byte check.
The assertion still runs. A loop using `at <= stop` still checks the
index. The [independent checker](../../../../src/compiler/edit/proofreplay.nupp)
reconstructs the relations using sets of owners. It rejects an upper
bound without evidence from every incoming edge.

Both builds use the same input and compiler settings as above. The
scan column gives its body size before and after removing the guard.
Compile times are single observations in milliseconds for the same
43 functions. The edit still selects only the query. Undo restores
the exact original bytes.

| Target | Scan bytes | All bytes | Fresh | Edit | Undo |
|---|---:|---:|---:|---:|---:|
| ARM64 | 196 → 164 | 16,044 | 335.12 | 3.44 | 1.08 |
| x64 via Rosetta | 178 → 149 | 17,410 | 320.47 | 3.60 | 1.11 |

The driver alternated the two native versions on prebuilt inputs.
Times are median nanoseconds per query over 33 batches of 10,000.
The time saved is the median paired percentage. A separate run
paired the new code with the same Clang reference. The last column
shows the median ratio of Nupp time to Clang time.

The harness preserves the low 12 address bits of each native body.
Moving a loop in memory changed the timing on ARM64. At 32 bytes,
the difference between the two Nupp versions is about 1%. Treat
the larger gains on long scans as specific to this layout.

| Target | Gap bytes | Before | After | Time saved | Relative to Clang |
|---|---:|---:|---:|---:|---:|
| ARM64 | 32 | 19.15 | 18.87 | 1.1% | 1.85× |
| ARM64 | 4,096 | 1953.33 | 1391.97 | 29.2% | 1.38× |
| Rosetta | 32 | 19.62 | 19.39 | 1.2% | 1.50× |
| Rosetta | 4,096 | 1752.62 | 1368.96 | 18.8% | 1.31× |

### Integer map storage

A [local keyed literal](../../../../tests/compiler/ir/maplocals.nupp)
with an expected type of `Map<i64, i64>` or `HashMap<i64, i64>` builds
a hash map. A [borrowed parameter](../../../../tests/compiler/ir/mapinputs.nupp)
requires the concrete type. A different implementation of the interface
could use another layout.

The [runtime](../../../../src/compiler/edit/wordmap.nupp) stores the size,
seed and capacity followed by triples. Each triple holds one insertion
position for a key and value and one independent hash slot. A slot
contains a one-based insertion position or zero. A collision probes
the next slot and compares the entire key. Growth rebuilds the slots
in insertion order. Overwriting a value leaves its position unchanged.
The separate presence result distinguishes a missing key from zero.

A [record field](../../../../tests/compiler/ir/mapfields.nupp) of type
`HashMap<i64, i64>` accepts a key directly. A local that borrows the
field sees writes through the record, including writes that grow the map.

```nupp
local prior = index.buckets[key]
if prior ~= nil then
    return prior
end
index.buckets[key] = index.key
return index.key
```

The guard must immediately follow the lookup. Its single return can
use the value even when it is zero. Only a miss reaches the assignment,
so reading `prior` there is an error. A guard with `== nil` can instead
return on a miss or assign a default to the local.

The resolver adds a dependency on the runtime when the function uses
these operations. The user cannot name the backing array or pass one
as a map. Native test inputs use a zero seed and at most eight entries.
The linker rebuilds the small map and compares its representation
before publishing the executable. This limit applies to the probe
input. Maps can grow beyond it during execution. Removal, other key
and value types and dynamic dispatch through `Map` remain open.

The local map sample inserts 32 keys and reads the last one. Each run
reports the correct result after 1,000 fresh maps. A single workspace
refresh compiled seven bodies, including the runtime. Times exclude
capture, linking and signing. The last column includes launch and gives
the median of three runs after one warmup on the MacBook Pro. Other
checks ran concurrently.

| Target | Refresh | Code bytes | 1,000 calls |
| --- | ---: | ---: | ---: |
| ARM64 | 46.07 ms | 3,516 | 9.40 ms |
| x64 under Rosetta | 49.86 ms | 3,937 | 19.38 ms |

### Iterating integer maps

A [map loop](../../../../tests/compiler/ir/mapiteration.nupp) visits keys
in insertion order. Use a single name for the key or `_` to discard
either part of the pair.

```nupp
local total = 0
for key, value in index.buckets do
    total += key * value
end
return total
```

The loop takes the entry count once, as an array loop takes its length.
It reads the pair at each insertion position when it reaches that
position. If the body updates a later key the loop sees the new value.
An insertion waits for the next traversal. Growth preserves positions,
so the loop can keep an integer counter across a resize. Both names are
read-only inside the loop and go out of scope at its end.

The compiler resolves a record field's type before it chooses the map
helpers. The existing loop header and back edge stay in place. A loop
that discards both names needs only the entry count.

The MBP sample accumulates `total * 7 + key + value` over eight keys
inserted in descending order. One fresh refresh selected seven bodies
including the map runtime. Changing the multiplier selected only the
loop function. Undo selected none and restored the original bytes.
The two compile times exclude capture and linking. Execution includes
launch and reports the median of five runs after one warmup.

| Target | Refresh | Edit | Loop function | All bodies | 5,000 calls |
| --- | ---: | ---: | ---: | ---: | ---: |
| ARM64 | 33.39 ms | 2.13 ms | 284 B | 3,476 B | 4.23 ms |
| x64 under Rosetta | 87.01 ms | 2.35 ms | 241 B | 3,878 B | 10.02 ms |

### Boolean results from map loops

The [singleton check](../../../../src/compiler/edit/emptiness.nupp)
returns true when the requested key is present and there is no other
key. The seed needs a generic table and `pairs`. The [capture step](../../../../bench/realmodules.nupp)
selects integer keys and values and uses direct iteration.

```nupp
export function single(t: HashMap<i64, i64>, key: i64): boolean
    local found = false
    for other in t do
        if other ~= key then
            return false
        end
        found = true
    end
    return found
end
```

The local starts at false. An empty map sends that initial value
straight to the return. A matching key sets it to true for the next
iteration. The loop can return the word directly without testing it
again. The source type belongs to the name in its scope. Two names
can share a word at a join even when only one is a boolean.

The [verifier](../../../../src/compiler/edit/flagresults.nupp) follows
a returned block parameter through every incoming argument. It visits
each parameter once, including those on loop back edges. Every path
must originate in a literal zero or one. The allocation checker uses
the verified set and checks that the selected return still names the
same value. A [negative test](../../../../tests/compiler/ir/mappredicates.nupp)
puts the caller's unrestricted integer key on the back edge. It
dominates that edge but cannot supply a boolean result.

The MBP run compiled the two captured functions and six map helpers.
Changing the comparison in `single` selected only that function and
undo restored all bytes without selecting any function. Refresh and
edit are single observations with one worker, excluding capture and
linking. The last column includes launch and gives the median of five
runs after one warmup on a matching singleton with a zero value.

| Target | Refresh | Edit | `none` | `single` | All bodies | 10,000 calls to `single` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| ARM64 | 35.66 ms | 2.51 ms | 136 B | 236 B | 3,564 B | 4.37 ms |
| x64 under Rosetta | 37.71 ms | 2.45 ms | 118 B | 216 B | 3,971 B | 10.64 ms |

### Compiling the hash-consing index

The [index](../../../../src/compiler/edit/interning.nupp) gives the BDD,
e-graph, cleanup and move planners the same interning algorithm. Each
client owns its table. A concrete integer hash map holds the first
ordinal of each bucket. A flat array stores triples of the packed key,
the caller's proposed ID and the next ordinal. Zero ends a chain.
Ordinals start at one. Node IDs are independent of ordinals and can
be sparse or zero.

A search charges the shared budget once for the operation and once
per comparison. It compares all three parts of the key. A miss appends
at the tail to preserve comparison order, including under forced
collisions. The negative budget signals exhaustion before the next
comparison. The chain stays unchanged, and the existing host wrapper
can abandon the optimization. A successful lookup can also return
zero, so the result alone cannot signal exhaustion.

The caller borrows a map and a word array from the same record.
A missing map lookup may initialize the local on the nil edge before
the paths rejoin. After that assignment, the value on both paths is
an integer. The verifier checks the map field mask, helper identity,
presence of a zero seed and absence of direct array operations on
the hidden storage. A call borrowing the record itself requires
the same nominal layout and no conflicting live array borrow.

The [native probe](../../../../bench/first-edit/interncases.nupp)
queries the second entry of a two-entry bucket under forced collision.
The timing run repeated this query 1,000 times, setting up the index
and budget on each iteration. The closure contains nine functions.
The two x64 fragments above 1,024 bytes required a second placement.
The census verifies that every declaration was selected and counts
each final fragment once.

| Target | Refresh | Index bytes | Closure bytes | 1,000 calls |
| --- | ---: | ---: | ---: | ---: |
| ARM64 | 78.27 ms | 940 | 4,248 | 9.62 ms |
| x64 under Rosetta | 128.63 ms | 1,063 | 4,770 | 23.11 ms |

One refresh per target excludes capture and linking. The seed ran
with typed bytecode selection disabled for this experiment. Native
execution includes launch and reports the median of three runs after
one warmup. Concurrent validation and the different host setting
limit comparisons with earlier refresh timings. A separate host
comparison of flat chains with per-bucket arrays showed overlapping
timings. No end-to-end speedup has been established.

### Padding binary output

The [padding routine](../../../../src/compiler/edit/padding.nupp)
checks the requested size before allocation. It copies a borrowed byte
span into a fresh buffer, appends zeros to the requested size and
publishes immutable bytes. The [digest stub](../../../../src/compiler/edit/digestruntime.nupp)
uses it to fill the slot before the array runtime.
Tests cover empty output, exact fits, embedded zeros, invalid UTF-8
as raw bytes and rejection of sizes below the input length.

The [development linker](../../../../src/compiler/edit/link.nupp)
and [object writer](../../../../src/compiler/edit/macho.nupp)
share one immutable 1,024-byte slot of zeros built by this routine.
They append only the missing suffix. An exact fit keeps the original
bytes. Even a fragment spanning many slots needs at most one slot of
padding. The linker checks this limit before taking the slice.
The frame, literal and image writers only request enough zero bytes
for the alignment gap.

### Owned record results

The [budget constructor](../../../../src/compiler/edit/budgetfactory.nupp)
returns a fresh object. The allocator supplies storage for the integer
fields. The checker keeps the nominal record key and field count beside
the storage descriptor. No array operations are visible through that
record, and no raw array can satisfy a record parameter.

A constructor takes one integer and returns a literal with one
initializer per field. Initializers run in source order. Their values
go into the payload in declaration order. A change to the order or
nominal type invalidates dependent calls. Each field operation must
reference an initialized owner, agree with its layout key and lie
within the constructor's verified width.

A constructor with no parameters may instead initialize owned integer
arrays and integer hash maps to empty and integer fields to zero.
At least one collection is required. Only the collections need backing
descriptors. The encoder clears scalar fields before publishing the
pointers into the same allocation.

A [caller](../../../../tests/compiler/ir/recordclients.nupp) that
binds the result can lend the same payload twice. Each call receives
the address of the fields. Mutation is visible on return. When the
payload uses the heap, the caller releases the descriptor on return
or at the first failure, including an overflow inside the callee.
The [entry probes](../../../../bench/first-edit/recordresults.nupp)
exercise transfer to a native caller. Flat integer payloads are the
first step. Records containing collections or other references need
a plan for each nested lifetime before they can escape.

### Cost of a local budget

On the MacBook Pro, one invocation of the allocating caller took
9.76 ms including launch on ARM64. A thousand took 9.62 ms. Process
startup hid the cost of the work. The table uses 250,000 calls
per launch and the median of seven launches after one warmup.

The [caller](../../../../tests/compiler/ir/recordclients.nupp) starts
with 12, calls the budget helper twice and returns 10. The borrowed
variant starts each iteration with a fresh one-word record in the
probe frame and calls the same helper twice. The scalar variant
subtracts one twice with overflow checks. All three check the last
result and completion status. Caller sizes exclude helpers.

| Target | Variant | Caller bytes | All seven bodies | Compile | Run including launch |
| --- | --- | ---: | ---: | ---: | ---: |
| ARM64 | Allocate and drop | 232 | 1,572 | 9.30 ms | 20.77 ms |
| ARM64 | Borrow | 108 | 1,448 | 10.35 ms | 11.20 ms |
| ARM64 | Scalar | 116 | 1,456 | 7.66 ms | 10.18 ms |
| x64 under Rosetta | Allocate and drop | 222 | 1,558 | 9.37 ms | 31.96 ms |
| x64 under Rosetta | Borrow | 98 | 1,434 | 8.10 ms | 21.01 ms |
| x64 under Rosetta | Scalar | 180 | 1,516 | 8.32 ms | 19.63 ms |

The extra 124 caller bytes cost about 38 ns per call on ARM64 and
44 ns under Rosetta. These differences include the constructor call,
allocation, error paths and cleanup. The small difference between
borrowing and scalar arithmetic is within the observed launch variation.
Compile time covers a fresh workspace refresh for the same seven
functions, with one warmup and five timed samples. It excludes loading
the seed, source capture, linking and signing. The measurements used
the owned-record revision before the wider call was added.

### Caller storage for a local budget

The [constructor proof](../../../../src/compiler/edit/localrecords.nupp)
uses the verified operations. A one-word record constructor must
create the payload, append parameter zero unchanged, read the length
and return. Even a checked operation before that sequence disqualifies
it. The caller evaluates the argument at its original site and stores
the result in one private word. Field operations use the word directly.
Synchronous borrowers receive its address. A managed index that retains
its budget still needs the ordinary constructor and cleanup.

The proof lives with the other declaration facts. Selection workers
receive the proved callee names separately. The location checker rejects
a graph that requests a local slot without the corresponding callee proof.
Editing the constructor to return 11 instead of its argument changes
the proof without changing the signature. This invalidates the four
callers in the extended fixture.
The borrowers keep their code. Undo recovers the old bytes from the cache.
Signed probes on both targets count zero releases for the local budget
and one for the constant constructor, and check overflow locations in
the caller and borrower. The checker rejects a local slot for a captured
budget.

For comparison with the [earlier measurements](#cost-of-a-local-budget),
the table uses the original seven functions. Three callers benefit.
The two-field caller, its constructor, the budget constructor and the
borrower keep their sizes. The externally callable constructor still
returns an owned record. These are body sizes before slot padding.

| Target | Storage | Twice caller | Seven bodies | Compile resolved declarations | 250,000 calls with launch |
| --- | --- | ---: | ---: | ---: | ---: |
| ARM64 | Heap | 232 B | 1,572 B | 5.38 ms | 16.33 ms |
| ARM64 | Caller | 112 B | 1,192 B | 5.09 ms | 9.35 ms |
| x64 under Rosetta | Heap | 222 B | 1,558 B | 4.67 ms | 27.78 ms |
| x64 under Rosetta | Caller | 97 B | 1,164 B | 4.48 ms | 17.70 ms |

The reference disables sharing. Its body sizes match the original heap
run. One worker compiled resolved declarations with fresh caches in
alternating order for eleven timed trials after one warmup. An empty
workspace refresh including resolution produced identical optimized
code in 9.11 ms on ARM64 and 8.38 ms targeting x64. Each signed program
ran once to warm up and nine more times in rotating order. Median
paired savings per call were 26.6 ns on ARM64 and 41.2 ns under Rosetta.
Bootstrap 95% intervals across trials were 24.7 to 33.0 ns and 34.8 to
43.9 ns respectively. The table uses a run with other compiler jobs
idle. In an earlier run alongside validation, paired savings were
23.6 ns and 25.9 ns. Launch and compile times varied between runs.
The x64 compile difference included zero in its paired interval.
Compilation was timed before adding the independent callee proof check.

Five of the six budget creation sites in the compiler pass the budget
into an index, directly or through the expression graph. The remaining
site in bounds analysis still needs support for the arguments to `solve`.
This fixture shows the cost of a short-lived record. It establishes no
speedup on the compiler itself.

### Constructing the sharing index

The [factory](../../../../src/compiler/edit/indexfactory.nupp) takes
a budget reference and a collision flag. Its result owns a map and
an array. The caller must already own the budget and retain it for
the lifetime of the index. Only a synchronous helper can borrow the
index. The native entry probe cannot return its pointer fields.

The five visible words and two empty four-word descriptors occupy
one allocation. The constructor writes the descriptor addresses after
the last possible relocation. The caller releases the backing buffers
before their container and the container before the budget. A failed
constructor leaves no published owner to follow.

The [sharing API](../../../../src/compiler/edit/cons.nupp) returns a
boolean when charging one unit and an optional integer when interning
a node. Zero is a valid ID. A missing result discards the partial
optimization. The decision pass uses the original decisions, the
e-graph preserves the input expression, and bounds analysis retains
the runtime checks. Unrelated invariant failures still propagate.

### Keyword decisions and token ranges

The [keyword predicate](../../../../src/compiler/edit/keywords.nupp)
is the first root that builds from its original source on both targets.
The compiler accepts a single string parameter with a boolean result.
It checks each equality against a literal or a bound string constant,
then connects the short-circuit edges to the shared true and false
returns. The 30 comparisons occupy 2,064 ARM64 bytes and 1,144 x64
bytes. This is the whole predicate, including its literal data.

The lexer checks the identifier lead before testing membership.
It follows the [Nupp keyword list](../../../../docs/grammar.abnf)
for `cdef`, `interface`, `sealed`, `struct` and `switch`.
It permits `const` in name position. Tests distinguish a keyword
from a longer name with that prefix. A signed program changes one
literal, runs the changed decision and restores the original bytes.

The [range reader](../../../../src/compiler/edit/lexeme.nupp)
returns two zero-based offsets. A quote or end of input has an empty
range. A missing start reports the opening offset of an unterminated
block comment. The cursor converts it to a one-based diagnostic.
Token allocation and cursor mutation still run on the seed.

The parser also caches identifier acceptance by the interned word ID
in each token arena. A fresh arena classifies on first use, so an edit
that moves a name to another ID never inherits the old classification.
The scanner's token rows and name IDs retain their layout.

The [keyword cache driver](../../../../bench/first-edit/keywordcache.nupp)
uses eight compiler modules totaling 17,412 source bytes and 1,669 word
tokens. Thirteen in-process batches of five corpus parses had a median
of 570.5 ms at `0ca268a3d` and 526.0 ms with the cache on the M5 Pro.
With old and new checks run in alternating order in the same process,
the cached-row cursor workload took 187.9 ms with the original check
and 123.0 ms with the cache. That pair includes token traversal.

### Import headers

The [header scanner](../../../../src/compiler/edit/importrows.nupp)
stops at the first declaration. It writes the role and half-open byte
range of each token into a caller-owned buffer. Dependency discovery
and module parsing use these same rows. A cold parse interns names in
the token arena as usual. A body edit can reuse the parsed imports
once the unchanged token prefix includes the first token after them.
That extra token matters because a new dot can extend the last path.

The binder checks the [type list](../../../todo/language/imports.md#types-only)
against exported types. A named record constructor follows the type
into scope. A call through the module name still needs a module
import. Name validation, binding and diagnostics run on the seed.

The [signed probe](../../../../bench/first-edit/imports.nupp)
compiles the scanner and lexer after source capture. The nine bodies
occupy 2,724 ARM64 bytes and 2,740 x64 bytes, excluding the probe and
file reader. Both executables checked token positions, distinguished
a missing separator from a missing path component and counted the
12 imports of `control.nupp` on the MacBook Pro. The x64 run used
Rosetta. The one-shot timings include launch and file access.

Eight alternating pairs of 20 body edits took a median 28.91 ms
when the parser reread the imports and 6.20 ms when it reused them.
The input had 12 imports with two types each and a single function
whose return expression changed from `x + 1` to `x + 2`. Both cases
reused the same token prefix. Only the control set the prior body
ordinal past the end of the buffer. This measures parsing on the
bootstrap host and excludes binding, code generation and linking.

### Hashing binary input

The [digest entry](../../../../src/compiler/edit/binary.nupp) takes a
borrowed byte span and returns 32 owned bytes. Capture translates the
seed helper call into a call to the standard SHA-256 provider and
updates the signature. The current lowering requires the
whole span and a single return. The verifier checks the operation,
its input and its result before the encoder emits a tail jump.

| Bytes | ARM64 | x64 |
| --- | ---: | ---: |
| Entry jump | 4 | 5 |
| Shared Darwin code through its return | 168 | 185 |
| Space reserved for that code | 256 | 256 |

The [runtime](../../../../src/compiler/edit/digestruntime.nupp)
checks the 32-bit length limit before allocating. It releases the
allocation on provider failure. Failure site 1 maps to the original
expression. The table excludes the existing array stubs, the system
library and linker metadata. The reserved space includes the routine.

The [stub writers](../../../../src/compiler/edit/digestruntime.nupp)
take the frame's result word offset. They share the task status values,
branch encoders and byte writers with the rest of the compiler. On each
target the native compiler builds 21 functions including dependencies,
occupying 8,848 bytes on ARM64 and 9,400 on x64. The
[direct tests](../../../../tests/compiler/ir/digeststubs.nupp) compare
every output byte with the original instructions and check the limits
of each target's descriptor addressing mode. The
[encoder driver](../../../../bench/first-edit/selfhost.nupp) runs
the compiled writers and checks each 64-byte window and both releases.

In the pinned compiler, building 400 stubs on alternating targets took
32.44 ms of median CPU time, down from 131.49 ms at `314b7ea5e`. Six
paired runs alternated which implementation ran first.

The [signed probes](../../../../bench/first-edit/digestcases.nupp)
verify that linking changes only the two external call fields. They
compare all 32 bytes with the standard API for 12 inputs per target,
including an empty span, embedded zeros, non-UTF-8 data and inputs
on either side of a block boundary. Each successful call releases one
result. Moving the declaration by a comment leaves the executable
unchanged. Switching between full and compact reports changes the
probe key.

### Reading source files

The [Darwin file reader](../../../../src/compiler/edit/fileruntime.nupp)
takes a terminated path and a caller-owned buffer with one extra byte.
It reads through short reads and retries interruptions. The extra byte
distinguishes an exact fit from an oversized input without relying on a
separate file size query. The result is the byte count on success. Open
failure, I/O failure, oversized input and an invalid limit each have a
distinct result. An opened descriptor is closed once on every path.
The caller may use the buffer only on success.

The [signed driver](../../../../bench/first-edit/fileread.nupp) compares
output with the host's read of the branch encoder source. It also tests
binary bytes, empty and missing files, a directory, and capacity limits.
The reader occupies 200 ARM64 bytes and 163 x64 bytes before linking.
The [private edition source entry](../../../../src/compiler/edit/sourceinput.nupp)
borrows the path and returns an owned byte snapshot. Its checked tail
transfer preserves the two span arguments and task frame. The adapter
terminates paths up to 1,023 bytes, rejects embedded zeros, and bounds
snapshots to 1 MiB. A failed read frees unpublished storage and
reports the source-read expression.

The [source snapshot driver](../../../../bench/first-edit/sourcefile.nupp)
loads a module in a signed image, then uses its exact 26 returned bytes
to compile a client that reads the module's constant. The client returns
37 on ARM64 and x64. The read entry emits one 4-byte ARM64 or 5-byte x64
transfer. The seed still supplies the development driver and assembles
the workspace's module map.

The [source scanner](../../../../src/compiler/edit/sourcetokens.nupp)
borrows a file snapshot until it has scanned the entire file. It
appends four words per token to the caller's array. They hold the
kind, zero-based byte start, exclusive byte end and a reference.
Words use a name ID starting at one in first-use order. The name
remains available through the original source range. Quotes use an
offset into the literal data. Other tokens use zero. Whitespace,
comments and EOF add no rows.

On success the scanner returns the token count. The literal data
starts after the last row. Each offset counts words from one and
points to a byte length followed by packed words. The first byte
of a word is its most significant used byte. A final short word
uses the low bytes. The [literal pool](../../../../src/compiler/edit/literalpool.nupp)
uses the same dictionary implementation as names with its own
storage. Only the lengths and payloads survive the scan.
`"a"` and `"a"` share a payload even across a table resize.

On failure the scanner returns `-1 - offset` and leaves the completed
ranges for diagnostics. There is no literal data on this path.
The parser accepts only successful scans.

The scanner reuses the parser's lexer, escape decoder and UTF-8
validator. Only decoded literals need a scratch buffer. For a name,
the scanner passes `text:slice(first, stop - 1)` directly to the name
dictionary. The helper borrows the snapshot for one synchronous call.
Only the first occurrence of a name needs a copy in the dictionary.

The slice has zero-based, inclusive endpoints. For a span of length
`n`, the native call checks `0 <= first <= last + 1 <= n` before
advancing the pointer. The encoder adds one to the last index in a
machine word, then uses two unsigned comparisons. The last index
`-1` produces zero. Adding one to the largest signed index produces
an unsigned value above any valid length. A reversed range is empty
only when `first == last + 1`, including at either end of the span.

A bad range fails at `slice` before the helper can change its output.
A successful call preserves length facts for the source and forgets
them for the separate word array. The verifier checks both indices,
the source position and the destination. The location checker also
checks the first index staged in x3 or rcx against the original IR.

The name table compares all the bytes of a key before reusing its ID.
For invalid literal bytes, the scanner maps the first bad
byte back to the source, even if a later escape also failed.
The [arena comparison](../../../../tests/compiler/ir/sourcetokencases.nupp)
checks each kind, boundary, name ID, decoded value and diagnostic
position. The [signed driver](../../../../bench/first-edit/sourcetokens.nupp)
reads the lexer module from disk, counts its tokens, checks literal
sharing and verifies releases on ARM64 and x64.

On the MBP, replacing the copy loop reduced the scanner from 1,132
to 1,076 bytes on ARM64 and from 1,478 to 1,378 on x64. The 30
functions reachable from the file reader fell from 12,588 to 12,532
bytes and from 13,920 to 13,820. The lexer source has 746 tokens
and no quoted strings. The signed reader released three allocations
instead of four on this input.

Six alternating batches of 150 file reads and scans took a median
12.93 ms before and 12.71 ms after on ARM64, 21.41 and 20.80 ms
under Rosetta. Each batch includes one launch. Across four fresh
stores per version, median resolution and compilation time rose from
357 to 380 ms on ARM64 and fell from 397 to 376 ms on x64. These
small samples establish the size reduction. Timing varied across runs.

`source.parseScanned` builds the same cursor as a fresh parse.
It reads each distinct literal once, recovers names from the snapshot
and adds a single EOF row. The [edit probe](../../../../bench/first-edit/lexedits.nupp)
starts from that arena. It compares an edit with a clean parse and
checks the emitted code after an edit and undo.

The [cursor readers](../../../../src/compiler/edit/scanrows.nupp)
compile for both native targets. A one-based ordinal selects a row
within the scan. Lookahead past the end returns EOF and the starting
offset of the literal data. The readers check source limits separately
from payload limits. The final empty literal can point one word past
the array because no read follows. The signed driver walks every token
of the lexer source and reads a shared literal by its reference.

The same reader module unpacks a literal directly from the original
word array into one owned byte buffer. The stage-zero arena packs that
buffer once per reference and shares the immutable result across
equivalent tokens. The [signed literal probe](../../../../bench/first-edit/literaldecode.nupp)
checks every resulting byte, including empty literals, NUL, UTF-8 and
full or partial final words. The decoder occupies 444 bytes on ARM64
and 473 on x64. Cold reader-module refreshes on the M5 Pro took 36.96 ms
and 33.34 ms, respectively.

In the stage-zero path, importing already-scanned token rows took
4.07 ms before the change and 4.00 ms afterward for `lexeme.nupp`,
which contains no quoted literals. The corresponding medians were
17.09 and 16.68 ms for `tokens.nupp` (78 uses, 40 distinct references)
and 22.38 and 21.06 ms for `infix.nupp` (134 uses, 67 references).
Each run measured eleven batches of twelve arena imports, excluding
scanning. The declaration parser and development driver still run
on the seed.

### Importing packed tokens

The [column builder](../../../../src/compiler/edit/scanindex.nupp)
reads the scanner's packed words once. It checks the row count against
the available words before computing the trailer offset. It checks
ordered byte ranges, consecutive IDs for new names and references into
the literal trailer. Writing EOF after the loop produced smaller code
than sharing the writes with ordinary rows. The loader occupied 1,328
instead of 1,344 bytes on ARM64 and 1,671 instead of 1,759 on x64.

Only the first occurrence of a name and each quoted token enter a list
of rows that need text. The seed interns those names in order and
maps each distinct trailer value to a live literal reference once.
The [import tests](../../../../tests/compiler/ir/scanindexcases.nupp)
compare all four columns with lazy lookahead, check the list and
verify the failure site for malformed rows before and after bounds
elimination.

On the M5 Pro, 37 of 746 rows in `lexeme.nupp` needed text. Median
import time on the seed fell from 4.59 to 2.31 ms. For `scanindex.nupp`
46 of 421 rows needed text and the median fell from 2.90 to 1.50 ms.
Each comparison alternated eight pairs of three imports of the same
scan. These times exclude scanning and parsing.

### Reading one token at a time

The [parser cursor](../../../../src/compiler/edit/tokenarena.nupp)
and file scanner now share [one step](../../../../src/compiler/edit/tokenstep.nupp).
It returns a half-open byte range. An empty range means EOF. A missing
start leaves the first bad byte in the second result, even at byte zero.
The parser identifies the diagnostic on that error path. A quoted token
replaces the scratch bytes. Each consumer saves the decoded value before
the next quoted token.

The four step functions occupied 1,144 bytes on ARM64 and 1,105 on
x64, excluding callees. Twenty-four signed probes per target checked
ranges, token kinds, decoded bytes, failures and line breaks. The
[closed scanner](../../../../bench/first-edit/sourcetokens.nupp)
selected 35 functions totaling 15,592 and 17,240 bytes respectively.
The parser still runs on the seed.

For a line break before a token, inspect only the gap from the previous
token. Adjacent tokens need no read. A leading newline answers before
any indentation. On the MBP, querying every gap in `lexeme.nupp`,
`tokens.nupp` and `infix.nupp` took 0.74, 4.41 and 4.96 ms in the seed,
down from 0.96, 6.09 and 11.85 ms. On a single line of 512 calls the
time fell from 29.54 to 1.61 ms. Reading all tokens into a new arena
without line queries took 2–3% longer on the three files and 13% longer
on the single line. These medians of twelve alternating pairs isolate
two operations. A parse queries only some gaps.

### Locating the executable entry

The [command walker](../../../../src/compiler/edit/loadcommand.nupp)
validates the full command table and requires a single match. The
[entry reader](../../../../src/compiler/edit/entrycommand.nupp)
checks the executable type, the width of LC_MAIN and both words of
the entry offset. The cold linker uses that offset to find `_main`
and verifies each padded fragment at its assigned slot. Repeated
instruction bytes elsewhere in the image cannot select another slot.

The native entry reader and its helpers occupy 2,040 bytes on ARM64
and 2,338 on x64. The signed probes exercise 15 images per target,
including embedded headers, a duplicate entry, a malformed later
command and offsets beyond the end of the image.

### Locating the signing directory

The [load command reader](../../../../src/compiler/edit/signaturecommand.nupp)
uses the production little-endian reader. It accepts a byte span and the
zero-based image offset. It returns the absolute offset and size of the
code signature or `nil, 0`. The parser checks the header and all command
extents before reporting success. An invalid command following the
signature still invalidates the result.

[Tests](../../../../tests/compiler/ir/commandcases.nupp) compare direct
execution with the evaluator before and after bounds reduction. They
exercise every truncated prefix of a complete small image, malformed
tables, duplicate signatures and offsets at the integer limits. Signed
programs exercise nine of these cases on both targets.

The same module validates the development signing layout with
big-endian reads from a borrowed span. It requires a three-entry
directory, the exact identifier including its terminator, the expected
page count and room for the hashes. It recognizes 4 KiB and 16 KiB pages.
The host checks that the signature occupies the end of the image. A
different layout still goes to the full system signer.

The [driver](../../../../bench/first-edit/commandcases.nupp) also runs
four directory probes on each target. The in-process tests change each
checked field, try all shorter prefixes and confirm that two writes on
one page recompute just one hash. A development run patched a real image
on each target, verified the new signature with the system verifier and
recovered the exact original on undo.

The [range adapter](../../../../src/compiler/edit/digestrange.nupp)
validates signed offsets for a half-open slice before adjusting the
borrowed pointer and length. It tail-calls the existing SHA-256
provider without copying the input. Invalid ranges report a bounds
failure and clear the result descriptor. The caller must have released
any earlier result before reusing the frame. The adapter adds 68 bytes
on ARM64 and 67 bytes on x64.

The [signed range probe](../../../../bench/first-edit/digestrange.nupp)
compiles and runs the adapter writer for each target. The writer
and its helpers comprise 16 functions occupying 5,032 bytes on ARM64
and 5,203 bytes on x64. The probe checks every emitted byte against
the [original encodings](../../../../tests/compiler/ir/digeststubs.nupp)
and checks that the caller released its result exactly once. It links
the returned bytes into the next executable. This tests the writer
independently of the editor and linker closure.

That executable compares complete digests for a full and a partial page against the
existing CodeDirectory of a linked image. It also covers empty and
unaligned ranges, negative starts, reversed ranges, and stops beyond
the span. The native timings compare the range adapter with the same
provider called directly on an already-adjusted span. Each timed
iteration includes obtaining and releasing the owned digest. Five
runs of 2,048 iterations per case on an M5 Pro produced these medians.
The ranged calls ran first in each size pair, so the results include
order and warmup effects.

| Target | Full page | Range / whole (ns) | Final page | Range / whole (ns) |
| --- | ---: | ---: | ---: | ---: |
| ARM64 | 16,384 bytes | 7,589 / 6,885 | 384 bytes | 376 / 378 |
| x64 under Rosetta | 4,096 bytes | 16,051 / 15,429 | 384 bytes | 1,654 / 1,699 |

The [dirty-page planner](../../../../src/compiler/edit/adhocpages.nupp)
accepts a page shift and ordered half-open byte ranges. It checks them
against the code limit and returns each touched page once, including
ranges that straddle a page boundary. The development linker uses the
same planner when updating its CodeDirectory. The
[signed planner probe](../../../../bench/first-edit/adhocpages.nupp)
uses the ordinary array capture to compile the production body for
both targets. The planner occupies 596 bytes on ARM64 and 763 on x64.
One cold refresh of the planner and its probe caller took 25.71 ms and
23.61 ms on the M5 Pro, respectively, excluding linking and execution.
For a 30,000-byte synthetic image with four writes touching three
pages, the seed signer produced identical bytes. Six alternating
250-call batches measured 0.459 ms per sign before the extraction and
0.480 ms after it, including construction of the change lists.
The pinned edition-1 package still requires capture for the array type
and indexing.

The production [signing gate](../../../../src/compiler/edit/adhoclayout.nupp)
combines command lookup with directory validation and accepts only a
directory occupying the end of the image. The production
[page helper](../../../../src/compiler/edit/adhocdigest.nupp) hashes a
borrowed slice of the assembled image. The seed passes the span directly
to CommonCrypto through its counted argument. A pinned M5 Pro run of
seven alternating 300-call batches measured 13.40 μs for a borrowed
16 KiB page and 17.72 μs for a copied substring using the same provider.

The replacement recognizes the page helper's digest of a checked
zero-based inclusive span slice. Its entry adds one to the last
index to form the range adapter's exclusive end. The adapter rejects
a wrapped end before advancing the pointer. The range adapter fits
in the digest slot's trailing padding, so the shared stubs and
transfer offsets retain their widths. Images that only hash whole
spans retain their original digest stub bytes. The
[signed signing probes](../../../../bench/first-edit/adhoclayout.nupp)
check the gate's result and all 32 digest bytes on both targets,
including empty ranges and invalid signed offsets. The gate emits
332 bytes on ARM64 and 337 on x64. The range entry emits 8 and
9 bytes, respectively, excluding the existing shared adapter.

Image assembly, orchestration and publication still run on the seed.

### Publishing compiler artifacts

The [Darwin publisher](../../../../src/compiler/edit/filepublishruntime.nupp)
accepts a directory, a basename and borrowed artifact bytes. It opens
the directory once, creates an exclusive temporary entry with mode
0666 subject to umask, and publishes with a rename through the same
directory descriptor. It consumes partial writes, retries interrupted
writes, and closes the staging file before publication. A failed write
or rename preserves the destination and attempts to remove the staging
entry. A separate status reports a failed cleanup.

The [signed driver](../../../../bench/first-edit/filepublish.nupp)
checks replacement bytes, empty output, inherited permissions, rejected
names, and cleanup after a failed rename. A file-size limit forces a
partial write followed by a write error while the old artifact remains
readable. A forced staging-name collision also exercises the case-folded
destination comparison before exclusive creation. The stub occupies
524 ARM64 bytes and 492 x64 bytes. The development linker still uses its
host publisher.

### Scanning names and numbers without patterns

The replacement uses byte offsets for identifier prefixes, qualified
names inside type expressions and numeric tokens. The
[word reader](../../../../src/compiler/edit/wordspan.nupp) returns
the half-open range of the next name. The resolver uses the same
ranges when it counts dependencies and expands aliases. This preserves
the punctuation around generic arguments, callbacks and optional types.
The [linker](../../../../src/compiler/edit/link.nupp) checks that a
nonempty development path consists of letters, digits, underscores,
dots and slashes.

The [digit reader](../../../../src/compiler/edit/digitspan.nupp)
checks every digit and returns the offset of the first nonzero digit.
An all-zero token returns its length. Invalid input returns −1.
This lets index normalization and exact constants discard leading
zeros without converting large integers to machine words. The
literal parser and exact fallback share one hexadecimal digit decoder.

Across the original editor and linker dependency list, the two scanner
roots add six distinct functions. Their code totals 1,352 ARM64 bytes
and 1,336 x64 bytes beyond the previous census. The counts exclude
duplicate imports of the lexer and literal parser. They measure the
newly compiled subset. The final executable size remains open.

The token representation still uses seed strings for substrings.
The [native probes](../../../../bench/first-edit/scannercases.nupp)
check the offsets and digits before that conversion. The census harness
itself still uses host patterns to migrate seed source.

### Boolean results from byte spans

The [name guards](../../../../src/compiler/edit/nameguards.nupp)
take one borrowed byte span. The parser uses them to recognize
identifier starts, whole identifiers, qualified names and nested
record fields. The linker uses the fifth guard for development paths.
The native signature passes an address and a length. Only the checked
boolean constants zero and one can reach a return. The signature stays
distinct from an integer reader even when both use the same registers.

The [tests](../../../../tests/compiler/ir/guardcases.nupp) include an
edit that changes an integer reader into a predicate. An integer caller
cannot use the new result, so the prior revision stays live. Signed
inputs exercise embedded zeros, high bytes and malformed name segments.
An index suffix on a nested field is legal for the field check.

| Code before linking | ARM64 bytes | x64 bytes |
| --- | ---: | ---: |
| Nine functions in the word scanner and lexer | 2,372 | 2,358 |
| Five guards and their shared segment counter | 1,104 | 1,058 |
| Complete dependency closure | 3,476 | 3,416 |

The updated census finds 110 distinct function variants across 48
migrated roots. It counts the shared lexer and word scanner once.
The original sources contain 662 named definitions across 107 modules
reachable from the editor and linker. A variant can specialize one
definition several ways. These counts cannot establish a percentage
of the compiler that is complete.

### Checked string slices

The [name extractors](../../../../src/compiler/edit/nametext.nupp)
use the same scanner for the name after an optional length marker,
the prefix before punctuation and the first path segment. The scanner
returns a half-open byte range. The capture harness adjusts the seed's
one-based start and inclusive end to the adopted zero-based endpoints.
For example, the prefix of `item.field` uses `text:sub(0, stop - 1)`
with `stop == 4`. An empty prefix returns nil before subtraction. An
empty path segment returns a present empty string.

[Slice lowering](../../../../src/compiler/edit/textslice.nupp) evaluates
both arguments once, resolves negative offsets and clamps before adding
one to the inclusive end. Either endpoint inside a UTF-8 code point
traps at the call. The copy uses ordinary checked byte reads and pushes.
A widened byte can go directly back into byte storage. The verifier
derives its range from the typed load. The index still needs a bounds
check or a verified proof.

The synchronous entry borrows the validated input pointer and length.
A scanner can borrow them again. The returned buffer has its own owner
and an optional result has a separate presence word. The current entry
does not support calling another function that returns dynamic text.

| Native code before linking | ARM64 bytes | x64 bytes |
| --- | ---: | ---: |
| Scan to the first dot (`headEnd`) | 92 | 88 |
| Return the segment (`head`, excluding its scanner) | 632 | 642 |
| All 14 functions including shared dependencies | 4,476 | 4,515 |

On the MBP, refreshing the 14 functions in a new single-worker workspace
took a median 75.7 ms for ARM64 and 73.2 ms for x64 over five runs after
warmup. Source strings were ready before timing. Linking and signing
were separate. Across seven paired trials, returning `budget` from
`budget.left` took about 57 ns per call on ARM64 and 60 ns under Rosetta
after subtracting a one-call launch from a 20,000-call launch. The scan
alone was below the resolution of this launch comparison. These probes
include frame setup, copying and releasing the result. They measure a
small input under concurrent build activity.

### Consuming owned text and bytes

The [token reader](../../../../src/compiler/edit/tokenarena.nupp)
uses zero-based, half-open byte ranges. The seed reads the inclusive
substring from `first + 1` through `stop`. The replacement reads
`first` through `stop - 1`. The empty interval at byte zero needs
a separate case because a negative end counts from the end of the
string. An empty interval inside a multibyte character still fails.

A synchronous string reader receives a validated span and up to two
integer arguments. A local string can own the result of a slice and
lend its bytes to another reader. The [name client](../../../../tests/compiler/ir/textkeys.nupp)
checks that the slice is absent, interns the slice and the input,
then looks up the slice again. A lookup never inserts into the
[completed dictionary](incremental-compiler.md#revision-owned-tokens).
The dictionary may grow while the borrowed text
remains stable. The IR verifier checks the two operands and the
bounds pass invalidates the dictionary length after the call.

The [binary client](../../../../tests/compiler/ir/digestcases.nupp)
holds a digest while it pads another result. Both results are immutable
bytes. If padding fails, cleanup still drops the first result and the
caller reports the producer's source position. The signed probes check
the result, status, release count and failure site on each target.

The name client's 22 functions occupied 9,280 bytes on ARM64 and
10,289 bytes on x64. One fresh single-worker build per target took
198 and 202 ms. Editing the caller selected one function in 3.1 and
2.6 ms. Undo selected none in 1.2 ms on either target. These are
individual workspace measurements on the MacBook Pro. They exclude
capture, linking and execution.

### Returning instruction bytes

The [stack and task frame encoders](../../../../src/compiler/edit/framebytes.nupp)
choose a base register and pass four arguments to the memory encoder.
The x64 calls also set the bit that requires an explicit displacement.
Capture changes the seed's binary string result to `bytes`.

```nupp
export function x64Stack(slot: i64, reg: i64, op: i64): bytes
    return memorybytes.x64(slot, 4, reg, memoryfields.EXPLICIT | op)
end
```

The final call binds an immutable local and returns its owner. A named
local follows the same rule. The verifier rejects a borrowed descriptor
or a mutable array in its place. A call that only freezes a buffer keeps
the conversion shortcut. Changing that helper's body can revoke the
shortcut and restore the call in an unchanged client.

A single block with one owned result can leave the producer's descriptor
in the task frame. The encoder checks that the scalar call is immediately
followed by the length of that owner and a return of that length. It
keeps the failure branch and adjusts the site to identify the operation
in the callee. If another owner needs cleanup, the usual return path
moves the result and releases the other owner.

On the MacBook Pro, those four functions compiled to 552 ARM64 bytes
and 526 x64 bytes. Moving the result into a local slot and back took
1,080 and 1,138 bytes. Both builds used the same four functions and
the same 14 dependencies. The
[return tests](../../../../tests/compiler/ir/bytecallcases.nupp)
also exercise an intervening assertion and a failing byte conversion.

### Emitting a load for the next image

The production [ARM64 and x64 encoders](../../../../src/compiler/edit/immediates.nupp)
take a register number and an integer and return instruction bytes.
Both use the existing little-endian field writer. The entry takes two
integer arguments. A caller expecting a unary producer cannot use it.

The [signed probe](../../../../bench/first-edit/immediatecases.nupp)
checks all bytes of 20 fixed encodings on each target. They include zero,
negative one, both signed limits, nonadjacent ARM64 halfwords and
the x64 transition from a sign-extended 32-bit immediate to a 64-bit
load. The probe copies the payload before freeing the result and only
after its descriptor length matches the requested width.

The first image emits a load of `0x123456789abcdef0` into the return
register. The host adds a return instruction and uses that code for a
leaf in the second image. The second image returns the constant and
emits the same load. The seed still selects the other functions, links
both images and signs them. An independent bootstrap must do all of
those jobs itself.

The two encoders and their four dependencies total 2,328 bytes on
ARM64 and 2,608 bytes on x64. These totals include the standalone
`storage.pack` body, 236 and 244 bytes respectively. Each encoder
transfers its local buffer without calling that body. Adding the
executable leaf brings the totals to 2,348 and 2,619 bytes.

| Time to encode a load | ARM64 | x64 under Rosetta |
| --- | ---: | ---: |
| Integer 7 | 35 ns | 49 ns |
| Integer `0x123456789abcdef0` | 85 ns | 88 ns |

These are medians of seven paired measurements on the MBP during
other compiler work. Subtract the one-call launch from a 50,000-call
launch and divide by 49,999. Each call sets up a frame, builds the
byte buffer, reports the length and first byte, and releases storage.
The timing measures the encoder. Executing the load itself is a
different operation.

### Register moves and comparisons

The [writers](../../../../src/compiler/edit/registerbytes.nupp)
emit the moves for both block allocation and leaf returns. The block
encoder omits moves between identical registers. Integer comparisons
for guards, branches and leaf decisions share the same writers. The
caller chooses the operand order and decides whether the right operand
fits an immediate. The writer checks the target field widths.

For each byte of a text literal, ARM64 loads the input into `w9`
and compares the immediate. On x64 a single instruction compares
memory with the immediate. Its displacement occupies no bytes at
offset zero, one byte through offset 127 and four bytes thereafter.

The [23 cases](../../../../tests/compiler/ir/registercases.nupp)
use bytes from Clang's assembler. They cover each x64 register
extension bit, the immediate limits, both displacement transitions
and the final byte of a 4,096-byte literal. The
[signed driver](../../../../bench/first-edit/selfhost.nupp) checks
each result and one release on both targets. The eight writers and
ten helpers occupy 4,772 bytes on ARM64 and 4,875 bytes on x64
before linking.

The pinned seed takes longer to build these small byte buffers.
The table gives median milliseconds for six paired runs on the MBP,
alternating which implementation ran first. Each group of 10,000
calls used 2,500 calls to each of the four writers in that group.
The last two rows emit the full `branchlayout.positions` function
25 times from the same four-register allocation. Its bytes matched
the block encoder at `758063dcc` on each target. These times exclude
selection, register allocation, linking and execution.

| Seed workload | Previous | Checked writers |
| --- | ---: | ---: |
| Moves and text tests | 11.39 | 31.90 |
| Integer comparisons | 9.40 | 33.54 |
| ARM64 layout function | 19.91 | 22.33 |
| x64 layout function | 20.94 | 23.03 |

### Calling a byte writer with scalar inputs

An immutable `bytes` binding can call a writer with one to four
`i64` arguments. The compiler evaluates the arguments in source order
before creating the destination. As with scalar calls, the third and
fourth inputs go immediately before the call in the graph. The call
keeps the destination owner. Its signature distinguishes the argument
counts. On success the caller takes the descriptor. A failed conversion
keeps the writer’s failure site.

The [memory instruction writers](../../../../src/compiler/edit/memorybytes.nupp)
take a slot, a base register, a register and an instruction form.
The [call cases](../../../../tests/compiler/ir/bytecallcases.nupp) check
ARM64 and x64 encodings against assembler bytes and deliberately reorder
the inputs. They also check failure of the fourth conversion and reject
an interrupted argument sequence.

A signed MBP probe compiled both writers, their dependencies and six
fixture functions. Its 20 bodies occupied 5,728 bytes on ARM64 and
6,185 on x64 before linking. Editing a multiplier selected one caller.
Undoing the edit selected no functions. The probe used the seed to
translate the array and byte types, compile the graph and link the image.

### Emitting the array release stubs

The [release writers](../../../../src/compiler/edit/releasebytes.nupp)
generate the machine code that frees heap-backed array storage. An
inline descriptor skips both the free and the optional probe counter.
The counter runs after saving the caller's registers and before calling
`free`. Its instructions lengthen the skip and move the call. Each
writer checks that the relocation offset supplied to the linker
matches the position it reached when emitting the call.

| Target | Counter | Stub bytes | Relocation offset |
| --- | --- | ---: | ---: |
| ARM64 | Off | 48 | 28 |
| ARM64 | On | 60 | 40 |
| x64 | Off | 23 | 15 |
| x64 | On | 27 | 19 |

The [direct cases](../../../../tests/compiler/ir/releasecases.nupp)
use Clang's object bytes and relocation offsets. ARM64 relocates the
branch instruction. x64 relocates the four bytes after the call opcode.
The [signed driver](../../../../bench/first-edit/selfhost.nupp)
runs both writers on each target. On the matching architecture it
compares the result with the routine that just freed that result,
excluding the patched call field.

A probe can capture up to 72 bytes. It copies the payload only on an
exact length match. A mismatch leaves the payload zeroed. The signed
checks cover both outcomes at 63, 64, 71 and 72 bytes. On x64 the seven
individual bytes at the end of a 63-byte copy require a near branch.
A 64-byte copy uses whole words and still fits a short branch.

The release writers and their helpers occupy 3,492 bytes on ARM64 and
3,482 bytes on x64 before linking.

### Building the array runtime prefix

The [Darwin array runtime](../../../../src/compiler/edit/arrayruntime.nupp)
builds its 1,024-byte prefix in one owned byte buffer. It appends a
[word or byte push routine](../../../../src/compiler/edit/growthbytes.nupp)
to each push slot, writes a jump to `realloc` and appends the release
routine. Each slot must fit before the next one starts. The writer
fills unused bytes with zeros and publishes the buffer once.

| Offset | Slot | ARM64 code bytes | x64 code bytes |
| ---: | --- | ---: | ---: |
| 0 | Word push | 188 | 173 |
| 256 | Byte push | 188 | 173 |
| 504 | Jump to `realloc` | 4 | 5 |
| 512 | Release without counter | 48 | 23 |

The call inside each push uses the distance from that call to the
shared jump. The fast path stores without allocating. On the first
expansion the routine copies the live inline cells. Later expansions
pass the existing allocation to `realloc`. The descriptor changes only
after allocation succeeds.

The [push fixtures](../../../../tests/compiler/ir/pushcases.nupp)
pin the four original instruction streams. The [prefix tests](../../../../tests/compiler/ir/prefixcases.nupp)
check every byte, including padding, against those fixtures and the
release cases. The [signed driver](../../../../bench/first-edit/selfhost.nupp)
reads all 1,024 bytes in 64-byte windows with counting off and on.
When enabled, the counter records two releases per call, one for the
temporary prefix and one for the returned window. The installed prefix
matches the emitted bytes except for the two external call fields.

The array runtime and its dependencies compile as a single root of
30 functions. Before linking, the writers occupy 11,084 bytes on
ARM64 and 10,924 bytes on x64. Those sizes measure the compiler code
that builds the prefix. The resulting prefix remains 1,024 bytes.

On the MBP, the pinned seed took a median 31.80 ms to build 200
complete prefixes, down from 129.49 ms at `3de29db82`. Each run
built 100 prefixes per target, alternating the counter setting.
Building only the four unpadded push routines 100 times took 12.63 ms,
up from 10.57 ms. The overall saving comes from avoiding separate
padded snapshots and concatenation. Both comparisons used six paired
runs in alternating order. Outputs and offsets matched before timing.

### Writing Darwin object files

The [typed adapter](../../../../src/compiler/edit/machinput.nupp)
borrows the text section unchanged and packs call pairs and
length-prefixed import names into one word array. The
[object writer](../../../../src/compiler/edit/machobject.nupp)
accepts this array alongside a byte span and returns owned bytes.
The span occupies two argument words. The third holds a separate
array descriptor. A call can change the array's length, so the
caller must recheck any previous bound on later reads.

The writer builds the [312-byte header](../../../../src/compiler/edit/objectheader.nupp),
text, [relocations and symbol rows](../../../../src/compiler/edit/objectrows.nupp)
and terminated string table. The seed concatenates the text between
two packed buffers. [Capture](../../../../bench/realmodules.nupp)
translates that return expression to two checked append loops into
the first local buffer. The writer checks section sizes, descending
branch addresses, symbol indices and name lengths.
An empty name or embedded zero fails before publication.

| Native writer with dependencies | Functions | ARM64 bytes | x64 bytes |
| --- | ---: | ---: | ---: |
| Header | 11 | 4,768 | 5,077 |
| Rows | 9 | 2,916 | 3,031 |
| Complete object | 17 | 8,756 | 9,704 |

The [direct tests](../../../../tests/compiler/ir/objectcases.nupp)
cover a leaf and an object with three imports and a nonzero entry.
The [signed driver](../../../../bench/first-edit/selfhost.nupp)
compares all 473 bytes of the latter in windows of up to 64 bytes.
Each window releases five buffers. Two hold the header and row
metadata. The others hold the trailer, object and returned slice.
The evaluator also compares the captured writer with the exact seed
join on six more text lengths from one to 1,025 bytes.

In the pinned compiler the complete path includes the typed adapter.
Building 400 three-import objects with 40 bytes of text took 86.71 ms
of median CPU time, previously 53.62 ms. Four objects with 128 KiB
of text each took 1.44 ms, previously 1.14 ms. Four paired runs
alternated the writer order and target. A first version that copied
every text byte through an integer array took 684.34 ms for the four
large objects under the seed.

Calling the signed native writer directly took 1.69 ms on ARM64 and
3.00 ms on x64 for the 400 small objects, and 1.70 and 2.17 ms for
the four large objects. These are medians of eleven CPU samples per
target. The measurement starts with packed metadata and includes
the foreign call, result length check and release. It excludes the
typed adapter, linking and signing.

### Emitting the Darwin file routines

The [reader](../../../../src/compiler/edit/readbytes.nupp) appends the
same instructions to the standalone provider and to the
[span adapter](../../../../src/compiler/edit/sourcefileruntime.nupp).
The adapter writes the complete 768-byte prefix into one buffer.
The [publisher](../../../../src/compiler/edit/publishbytes.nupp)
encodes the stage permissions before the open call. All three use
numeric instructions, so their source contains no binary string literals.

| Native writer with dependencies | Functions | ARM64 bytes | x64 bytes |
| --- | ---: | ---: | ---: |
| Reader | 15 | 7,052 | 7,452 |
| Reader with span adapter | 27 | 14,700 | 15,713 |
| File runtime with both relocation tables | 32 | 15,952 | 16,940 |
| Publisher | 20 | 13,760 | 14,040 |

The [file runtime](../../../../src/compiler/edit/fileruntime.nupp)
returns the standalone instructions as bytes. A separate decision
maps a one-based symbol number to a static UTF-8 name. The compiler
accepts one `i64` parameter and requires a string literal at each
return. A numeric caller fails checking if an edit changes its
callee to return text.

Both the standalone reader and the adapter enumerate relocations
by zero-based row. Each pair holds the patch offset and the symbol
number. The [signed reader probe](../../../../bench/first-edit/fileread.nupp)
reassembles overlapping windows of instructions and links those
bytes with the names and relocation pairs it read from native code.

The [tests](../../../../tests/compiler/ir/filewriters.nupp) check the
original instruction digests and reader call offsets. The
[signed probes](../../../../bench/first-edit/selfhost.nupp) check
every emitted byte in 64-byte windows, sliding the last pair back to
cover a partial tail. Each window releases both owned results.

In the pinned compiler, 200 alternating ARM64 and x64 read prefixes
took 31.88 ms of median CPU time, down from 131.86 ms. Emitting 200
publisher routines took 22.97 ms, up from 12.18 ms with the original
fixed byte strings. Six paired runs alternated which writer ran first.
The publisher remains outside the editor and linker dependency graph.

### Cached branch and call rows

The [reader](../../../../src/compiler/edit/transferrows.nupp) borrows
the original payload. It checks every row before the linker publishes
the template. An instruction must fit, occupy an unused zero-filled
slot and match the architecture of the previous rows. ARM64 also
requires four-byte alignment. A short header, a truncated name or a
bad runtime symbol makes the cache lookup miss.

[Fresh and restored fragments](../../../../src/compiler/edit/transfers.nupp)
use one name column and two integer words per patch. The first word
holds the instruction offset above the three flag bits for a call,
ARM64 and a runtime symbol. The second holds the exclusive end of
the name relative to the start of the patch stream. Its final value
gives the encoded size of the stream in constant time. The disk
format still uses three little-endian fields followed by a name.

The [tests](../../../../tests/compiler/ir/slotcases.nupp) construct
the bytes independently of the writer. Every prefix of a two-row
template is checked against both the seed and the IR evaluator.
The reader can leave partial rows in private scratch space on failure.
Only a complete payload with valid names can reach relocation.

On the MBP, adding and sizing 64 calls 80 times took 1.12 ms before
and 1.02 ms after the change. Restoring and sizing those templates
took 56.88 ms before and 35.98 ms after. These are medians of nine
alternating pairs on the seed. Both versions produced the same 3,076
bytes. The comparison includes reading four field bytes together on
the seed. The captured version checks all four span accesses and the
bounds pass proves each one safe.

| Native reader and two field functions | ARM64 | x64 under Rosetta |
| --- | ---: | ---: |
| Code bytes | 1,596 | 1,976 |
| Fresh workspace, ms | 23.30 | 22.41 |
| Edit one function, ms | 18.05 | 17.43 |
| Scan 5,000 two-row templates, ms | 4.23 | 9.64 |

The signed executable timings include launch and give the median
of five warm runs. The compile and edit times are single observations.
The native probe checks the structural reader. Resolving names,
opening the mapped file and checking its digest still use the seed.

### Resolving runtime symbols

The [linker table](../../../../src/compiler/edit/runtimesymbols.nupp)
maps seven stable names to reserved negative ordinals. A miss returns
`nil` so a user function can resolve through its ordinary slot. A cached
row marked as a runtime transfer must name a known runtime entry.
The [slot binder](../../../../src/compiler/edit/branchslots.nupp)
checks the call bit when it converts the ordinal to an address. Array
operations require a call and span helpers require a tail jump.

Only the names enter the cache. The lookup uses the same frozen map
lowering as the diagnostic dictionary. It needs no second table of
precomputed addresses.

The lookup alone emitted 700 bytes on ARM64 and 392 on x64.
The MBP built the five functions including its dependencies in
28.4 and 27.9 ms with source in memory. Changing one name selected
only the lookup in 3.7 and 3.5 ms. Undo reused all five functions
in 1.5 ms on both targets. These are single observations.

Signed probes exercised the seven names, misses, the edit and undo.
A separate executable made 20,000 calls for `$span.read` in 6.8 ms
on ARM64 and 14.3 ms through Rosetta. These medians of five runs
include launch and exclude signing and linking.

### Editor and linker coverage

With the BDD engine on `836bc5129`, the
[editor and linker census](../../../../bench/first-edit/bootstrap.nupp)
accepts 80 of 141 module roots after capture, including 8 roots
with no machine code. Only the keyword root compiles unchanged.
The two filesystem imports of the seed clone routine appear as
external edges. They are outside the compiler root count and do not
receive stub implementations. The typed object adapter remains in
the count. Its arrays of strings and call records still need the seed.

Compiling the accepted roots together selects 263 functions once.
Their bodies occupy 104,788 bytes on ARM64 and 111,035 bytes on x64.
Compiling each root separately produces 285 distinct variants,
totaling 120,420 bytes on ARM64 and 127,251 bytes on x64.
The original source contains 897 named functions. Neither the editor
nor the linker builds independently.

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
