---
category: Compiler
---

# Parallel and SIMD loop annotations

Game systems use `@parallel` to divide independent rows among cores and
`@simd` to process several rows per instruction. The same loop can request
both, with the caller free to use the rows again at `end`.

```nupp:fragment
@parallel
@simd
for i = 1, #rows do
    rows[i].x += rows[i].vx * dt
    rows[i].y += rows[i].vy * dt
end
```

The proposed loop updates an exclusive [columnar view][rows] of particle
positions and velocities. Each iteration reads and writes its own row.
The compiler checks the accesses, partitions the view and vectorizes the
loop inside each partition.

[rows]: ../../../docs/learn/runtime/data/structure-of-arrays.md#row-access

## Requirements

The annotations make promises that the compiler checks. Removing them
leaves a valid ordinary loop with the same result on successful completion.

- R1. Use ordinary loop syntax and types. Require no task handles, lane
  counts, lifetime annotations or separate callback functions.
- R2. Prove independence, bounds and effects for the requested execution.
  Report the first unproved access or call with its source location.
- R3. For `@parallel`, provide a bounded native partition plan. Join on
  every exit before returning storage to the caller.
- R4. For `@simd`, emit a vector loop for the selected native target.
  Check this after lowering. Permit scalar work for short ranges and tails.
- R5. Compose both contracts without weakening numerical, ownership,
  cancellation, capture or replay guarantees.
- R6. Show which contracts each target met and measure real game loops
  against serial, handwritten SIMD and explicit job implementations.

## Design

### Choosing a loop

The two annotations use the existing [loop attachment rules][attachment].
Either order has the same meaning. Each attaches to the immediately
following loop, takes no arguments and can appear once. Reject duplicates
and attachment to a function, block or other statement.

| Form | Compiler obligation | Runtime choice |
| --- | --- | --- |
| Plain loop | Preserve sequential behavior | Use legal optimizations |
| `@simd` | Generate a vector body for full groups | Handle a short range or remainder safely |
| `@parallel` | Prove independence and generate a partitioned implementation | Choose chunk boundaries and active worker count |
| Both | Discharge both obligations on the same iteration space | Run vector loops within chunks, including a single chunk |

A small workload can run on one core. A build that only generates a
serial loop fails `@parallel`. A build that merely unrolls scalar code
fails `@simd`. Neither annotation promises a speedup.

Start with ascending numeric `for` loops of unit step over checked integer
ranges, including slices. Evaluate the bounds once as in an ordinary
loop. Preserve one-based indexing, empty ranges and the original index
inside every partition. Check extent arithmetic before splitting a range.

Extend this to the built-in `ipairs` on dense, stable storage and counted
`while` loops only where the compiler proves the same finite iteration
space. Preserve the final induction value on normal exit. Reject a
shadowed iterator, a data-dependent exit or an observable loop-carried
counter that cannot be reconstructed. A bounded inner loop can stay local
to one iteration even when it takes a different number of steps per row.

[attachment]: ../../../docs/learn/language/annotations.md#attachment-targets

### Game systems

A [Tecs storage job][jobs] can run the loop above on an exclusive
`span.WriteSpan<Particle, "columnar">` with `float32` fields and a scalar
`dt`. Hold the storage owner through the join. Tecs still decides which
systems run together and when entities can enter or leave an archetype.

For a velocity update, the acceleration column can be a separate shared
read span. A length guard proves the index fits. The borrow checker must
also establish that the write span cannot overlap the read span.

```nupp:fragment
assert(#velocity == #acceleration)
@parallel
@simd
for i = 1, #velocity do
    velocity[i] += acceleration[i] * dt
end
```

For independent branches, use a vector select or masked store when the
inactive lanes have no observable effects. Preserve the original comparison
on NaNs and signed zero. A masked-off lane must never read past a slice,
write an inactive element or raise an error.

```nupp:fragment
@simd
for i = 1, #life do
    if life[i] > 0 then
        life[i] -= dt
    end
end
```

Keep entity creation, removal, compaction and event delivery outside the
loop. A system can write one flag per row and process the flags in index
order after the join. A shared append inside the loop loses that ordering.

[jobs]: ../runtime/parallel-game-storage.md#runtime-and-tecs-integration

### Proof and diagnostics

Derive one account of the induction range, storage roots, fields, strides,
offsets, reads, writes, reductions and transitive effects in the typed IR.
Check each annotation against those facts separately. Adjacent SIMD lanes
and concurrent chunks can require different proofs.

```nupp:fragment
@parallel
for i = 2, #positions do
    positions[i] = positions[i - 1]
end
```

Report a concrete conflict when one is available.

```text
error: @parallel iterations depend on each other
    positions[i] = positions[i - 1]
    ^^^^^^^^^^^^   ^^^^^^^^^^^^^^^^
    iteration 2 writes positions[2]
                   iteration 3 reads positions[2]
```

For this update, read from a separate previous-frame buffer if that is
the intended simulation. A sequential propagation must stay sequential.

Distinct indices into an array of records can refer to the same object.
Reject a write through such a reference without proof of distinct targets.
Track aliases through slices, record fields, captured state and helpers.
A struct can also contain a shared reference. Read-only inputs may overlap
each other. Neither `@unsafe` nor an annotation supplies an alias proof.

Apply the [native job eligibility rules][eligibility] to parallel bodies.
Require bounded scratch and prove that the body cannot suspend, allocate,
raise, escape a borrow or touch unclassified foreign state. Check calls
through their verified summaries. Diagnose the call chain when a helper
hides the offending effect. Reject exits from the annotated loop, including
an early return from its enclosing function. A branch that only skips the
current iteration can lower to a mask.

A serial alias fallback is valid for an unannotated optimization. For a
checked loop, require a static proof or an established checked partition
whose validation precedes the loop. Never run an unsafe path on the
assumption that different variable names mean different storage.

[eligibility]: ../runtime/parallel-game-storage.md#job-eligibility

### Lowering and execution

Store the requested contracts, source span and loop identity with the
portable typed IR. Recheck the derived facts after transformations that
change accesses, induction ranges, calls or effects. Invalidate dependent
native units when a helper's relevant summary changes. Keep target vector
width, pool size and native entry addresses out of portable identities.

For `@parallel`, lower the loop to the existing [partitioned job
model][partition]. Split contiguous ranges with the audited partition
operation and keep read views shared. Submit bounded chunks to the same
CPU pool as ordinary workers. A worker calling a nested operation must
lend capacity, help execute work or use one eligible chunk. Prove progress
with one worker. Never copy a mutable component array into an isolate.

For `@simd`, use the [vectorizer][vectorizer] on the scalar loop. With both
annotations, partition first and vectorize the loop inside each chunk.
Prefer full vector groups and keep adjacent chunks from writing the same
cache line where the layout permits. Never round a store beyond its
chunk. Handle an offset start, a short chunk and the final remainder
inside that chunk's bounds.

A successful native build must contain a reachable vector implementation
of the loop's useful work across at least two logical iterations. Packing
unrelated fields of one row or calling a scalar helper once per lane for
the entire body does not qualify. Check the selected operations after
target lowering. A target missing the required operations reports the
unsupported operation and element type. Diagnose a statically unreachable
vector path for a nonempty constant range shorter than every supported
width. A proven empty loop needs no dispatch or vector code.

The direct IR interpreter runs the scalar semantics for a checked loop.
Its result serves as a correctness oracle. A report must distinguish
interpreted execution from a native build that met a target contract.
For a multi-target build, report each failing target separately.

[partition]: ../runtime/parallel-game-storage.md#public-execution-model
[vectorizer]: vectorization.md#rules-every-pass-keeps

When the same loop meets only one contract, identify that contract and
report why the other failed. For example, a helper can have a safe
parallel implementation even when the backend has no vector equivalent.

```text
error: @simd cannot vectorize update on arm64
    output[i] = update(input[i])
                ^^^^^^^^^^^^^^^^
    update calls a scalar-only helper
    @parallel passed the independence check
```

### Numerical contracts

The annotations preserve operand order, rounding, overflow, signed zero
and NaN behavior. They grant no permission to contract a multiply and add
or reassociate a floating-point expression.

Use [existing reducer contracts][reducers] where iterations contribute
to one result. A wrapping integer sum may use partial sums. An ordered
float sum keeps its addition order. A pairwise sum keeps the prescribed
tree across chunk counts and vector widths. An algebraic sum permits only
the regrouping its contract allows. Preserve compensation where required.

Reject an annotation when the requested lowering cannot honor the
reduction. Point to the accumulator and explain the restriction. Never
infer permission to relax the math from a failed proof. A reduction whose
result can vary across targets cannot claim bit-exact portable replay.

[reducers]: ../../../docs/learn/performance/ahead-of-time/simd-programming.md#reducer-contracts

### Explicit vectors and tasks

Keep [explicit SIMD][vectors] when lane relationships are part of the
algorithm. The [JSON decoder][decoder] aligns bytes from adjacent blocks,
looks up UTF-8 classes with lane swizzles and drains event bits in source
order. Its block boundaries carry information that independent particle
rows do not. Keep masks, shuffles, fixed-width vector fields and explicit
tails available. No annotation is required on an explicit vector loop.

Keep waiting, deadlines, racing requests and overlapping I/O in
[task scopes][tasks]. This proposal adds no `@concurrent`, `async` or
`await` syntax. It also leaves `scope:spawn`, `scope:work`, `scope:worker`
and explicit chunk jobs available. Ordinary loops need no new collection
API to request parallel execution.

[vectors]: ../../../docs/learn/performance/ahead-of-time/simd-programming.md#vectors-and-species
[decoder]: ../../../src/nupp/codec/json/internal/decoder/fused.nupp
[tasks]: ../../../docs/learn/runtime/concurrency/task-scopes.md#bounded-fan-out

### Cancellation and snapshots

An annotated parallel loop observes the enclosing cancellation and
deadline. Stop starting work after cancellation, join all admitted jobs
and make their writes visible before releasing loans. A cancelled loop
can leave partial writes. For all-or-nothing frame publication, update
a back buffer and publish it only on success.

Use [portable capture points][capture] outside a running native job
batch. Finish or drain the batch before capturing the caller. A missed
capture deadline leaves the live operation usable. Record committed
writes in snapshot history, including partial writes on cancellation.
For exact replay, reproduce the observable cancellation boundary and
its committed rows or report replay unavailable.

Never persist physical lanes, job pointers or machine registers. A save
after the join resumes at the next logical operation. A patch changing
the loop can run on the next invocation. To replay the changed loop
itself, start from a compatible checkpoint before entry and follow the
[patched replay rules][patch].

[capture]: ../../design/runtime/portable-snapshots.md#capturing-a-task
[patch]: ../../design/runtime/portable-snapshots.md#patched-replay

### Inspection

Show each requested contract and its outcome beside the source loop in
compiler artifacts. Include target, element type, emitted width, tail
strategy, partition policy and the proof or refusal. Distinguish runtime
counters from static facts. For example, a two-row input can take the
scalar tail of a loop built for four lanes.

```text
integrate  arm64  rows[i]
  @parallel  checked  contiguous disjoint chunks
  @simd      emitted  float32 x 4  scalar tail
  run        2 rows   1 chunk  0 vector groups  2 scalar rows
```

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_loop_contract_check["loop-contract-check Check iteration spaces (R1, R2)"]
    loop_contract_source["loop-contract-source Resolve annotations and preserve source identity"]
    loop_contract_access["loop-contract-access Prove numeric ranges, field access and effects"]
  end
  subgraph phase_loop_contract_vectors["loop-contract-vectors Verify native SIMD lowering (R4, R5)"]
    loop_contract_vector_body["loop-contract-vector-body Lower full groups and tails"]
    loop_contract_mask["loop-contract-mask Preserve conditions and numerical order"]
  end
  subgraph phase_loop_contract_workers["loop-contract-workers Partition and join loops (R3, R5)"]
    loop_contract_chunks["loop-contract-chunks Use the existing job pool"]
    loop_contract_composition["loop-contract-composition Vectorize each chunk"]
    loop_contract_replay["loop-contract-replay Capture around a joined loop"]
  end
  subgraph phase_loop_contract_ranges["loop-contract-ranges Check more loop shapes (R1, R2)"]
    loop_contract_ranges["loop-contract-ranges Check more loop shapes (R1, R2)"]
  end
  subgraph phase_loop_contract_evidence["loop-contract-evidence Measure loop contracts (R6)"]
    loop_contract_artifacts["loop-contract-artifacts Publish target-specific evidence"]
    loop_contract_bench["loop-contract-bench Compare game and parser workloads"]
  end
  spec_vectorization[["spec vectorization"]]
  spec_parallel_game_storage[["spec parallel-game-storage"]]
  loop_contract_source --> loop_contract_access
  loop_contract_access --> loop_contract_vector_body
  loop_contract_vector_body --> loop_contract_mask
  loop_contract_mask --> loop_contract_chunks
  loop_contract_chunks --> loop_contract_composition
  loop_contract_composition --> loop_contract_replay
  loop_contract_replay --> loop_contract_ranges
  loop_contract_ranges --> loop_contract_artifacts
  loop_contract_artifacts --> loop_contract_bench
  spec_vectorization --> loop_contract_vector_body
  spec_parallel_game_storage --> loop_contract_chunks
```
<!-- /task-graph -->

## Tasks

- [ ] `loop-contract-check` Check iteration spaces (R1, R2) (**PHASE**)
  - [ ] `loop-contract-source` Resolve annotations and preserve source identity
    - Door: one-way: `@parallel` and `@simd` become checked loop annotations.
    - Test both orders, duplicates, wrong targets, name conflicts, formatting
      and editor ranges. Keep unannotated loops unchanged. Until a target can
      honor a contract, diagnose it.
  - [ ] `loop-contract-access` Prove numeric ranges, field access and effects
    - Check contiguous and columnar spans, offset slices, nonoverlapping writers
      and overlapping readers. Refuse shifted dependencies, repeated record
      references, escaping pointers, hidden writes, suspension and early exits.
    - Test a helper edit that invalidates a proof. Report the exact access or
      call chain in both the checker and language server.
- [ ] `loop-contract-vectors` Verify native SIMD lowering (R4, R5) (**PHASE**)
  - [ ] `loop-contract-vector-body` Lower full groups and tails
    - Depends on spec: `vectorization`
    - Inspect ARM64 and x86-64 code for packed operations on multiple rows.
      Refuse scalar-only lowering and unrelated vector instructions. Compare
      random and adversarial inputs with the scalar oracle, including offset
      starts, zero, one, width minus one, width and width plus one elements.
  - [ ] `loop-contract-mask` Preserve conditions and numerical order
    - Exercise the lifetime update, NaNs, signed zero, inactive out-of-range
      lanes, overflow and reductions. Check strict results bit for bit and
      reject an unsupported reduction without silently changing its contract.
- [ ] `loop-contract-workers` Partition and join loops (R3, R5) (**PHASE**)
  - [ ] `loop-contract-chunks` Use the existing job pool
    - Depends on spec: `parallel-game-storage`
    - Prove disjoint coverage and exactly one visit per row on success. Force
      uneven chunks, reverse completion, one worker and nested submissions under
      saturation. Check cancellation, submission failure and owner reuse after
      every join.
  - [ ] `loop-contract-composition` Vectorize each chunk
    - Compare all four annotation combinations with the scalar loop at one, two
      and four workers. Check nonzero offsets and uneven partitions with
      canaries, including a short chunk between two full groups.
  - [ ] `loop-contract-replay` Capture around a joined loop
    - Exchange saves across ARM64 and x86-64 with different worker counts. Check
      cancellation, timeout, dirty rows, no duplicate updates, exact replay and
      a patch activated before the next invocation.
- [ ] `loop-contract-ranges` Check more loop shapes (R1, R2) (**PHASE**)
  - Check built-in `ipairs` and normalized counted `while` loops against numeric
    loops. Reject shadowed iterators, nonprogressing counters and unproved
    termination. Preserve the post-loop counter and test divergent inner work
    with inactive lanes.
- [ ] `loop-contract-evidence` Measure loop contracts (R6) (**PHASE**)
  - [ ] `loop-contract-artifacts` Publish target-specific evidence
    - Test artifact output and diagnostics for each target, including a short
      run that executes only a tail. Document the proposed examples as
      executable tests once the seed supports the syntax.
  - [ ] `loop-contract-bench` Compare game and parser workloads
    - Measure integration, lifetime masking and culling on identical Tecs
      columns. Compare scalar, automatic, annotated SIMD, annotated parallel,
      combined, explicit SIMD and explicit jobs. Record CPU and wall time,
      allocation, copied bytes, lane counts, utilization and the size at which
      each route pays off.
    - Run the existing JSON and UTF-8 fixtures with explicit vectors, including
      malformed input split across blocks. Preserve the first error offset and
      compare throughput with the unchanged decoder. Report measurements without
      a fixed speedup gate.
