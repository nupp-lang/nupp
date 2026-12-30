---
category: Compiler
---

# Inferred ownership in the compiler

The compiler chooses storage and emits destruction for every function.
Ordinary source declares no ownership mode or lifetime.

```text
build() returns fresh        -> forward the caller's destination
lookup(a) returns a.item     -> preserve the field's identity and owner
save(a, b) stores b in a     -> prove the edge internal or acquire a claim
```

For the language decision and the limits of the proof, see
[storage and reclamation](../../design/planning/rewrite-core/placement-and-collector.md).
The filename and checked tasks identify the earlier placement work.
The proposal to add `@nogc` is retired.

## Requirements

- R1. Every expression that allocates has a storage class and the reason each
  earlier class refused it. No allocation is missing from the record.
- R2. A function that returns a fresh value builds it in storage its caller
  chose, in both execution modes.
- R3. Frame storage grows as a function needs it and is freed when the
  function returns.
- R4. The placement report identifies every site, result destination and
  reason a cheaper placement failed. Count execution separately.
- R5. Parameter, field and result facts cross modules and calls. A failed
  proof uses safe storage. It cannot authorize a dangling reference.
- R6. CI detects regressions in standard library placement.
- R7. Keep the pinned seed readable and buildable under the
  [stage-zero rules](../../../AGENTS.md#the-stage-zero-compiler).
- R8. Every compiled exit balances ownership, including suspension,
  cancellation, exceptions and suspension in both execution modes.

## Design

### Every kind of allocation

[`interp-lower-placement`](core-interpreter.md#tasks) decides record
constructions. This spec decides the rest: `Array`, `Map` and `Set` literals
and their growth, strings built at run time, closures and their captured
cells, `any` boxes, and coroutines. The lowering refuses an allocating
operation that carries no decision, so a kind added later cannot go
unreported.

Library code allocates through the same sites. An array's backing store takes
the class of the array it belongs to, so an array in frame storage grows in
frame storage. The store it outgrew stays until the frame returns.

A frame table can grow in stable pages or use an indirection. Never
rewrite only local slots if a callee or alias could keep the old address.
Keep any growth operation within the verified lifetime plan.
`NEWTABLE.FRAME` and `NEWTABLE.REGION` give the chosen destination. Hold
[a loaded chunk](core-interpreter.md#checking-objects) to the same rules.

A closure can copy a stable binding without changing the identity of a
referenced payload. A mutable captured local uses a cell when aliases need
it. A call-only closure and its private cells use `NEWCLOSURE.FRAME` and
`NEWCELL.FRAME`. A local function that calls itself reads the active closure
root, so it needs no cell and makes no cycle. Verify every use, including
captures of captures and reentry through a loop. A closure that escapes
gets a stable environment. Its lifetime includes the last task that can
resume it. Debug views must not leak a borrowed address.

A built string may use a frame, its caller's storage or independent
backing. Its lifetime proof includes slices and interning.

A sample of 70 files of this compiler has 245 functions written inside other
functions. 17 capture nothing, 37 only locals of the module, and 191 a local of a
function around them, which only 31 of those assign again. Turning such captures
into arguments helps only a function its maker alone calls: 9 of 442 in a sample
of 150 files. 26 % of nested functions are locals that are only called, which frame
storage takes. Most of the rest are passed to another function, which needs a call
that lends one. A typed signature then says which parameter is a lent
closure, as it does for [an object](core-interpreter.md#objects-in-a-signature),
and `load` checks the callee against it.

A string in frame storage has its own bytes and is not interned. It equals and
hashes as an interned string with the same bytes does, so no program can tell
where a string lives: two strings are the same by address only when both are
interned, and by their bytes otherwise.

`a .. b` goes there when its function only joins it again, compares it, takes its
length or reads a table by it (`vm/framestrings.nupp`). The library calls
`STRING_JOIN_FRAME` and `STRING_JOIN_REGION` make it, up to 1,024 bytes, and a longer
one has its own backing. A metamethod that takes one gets a copy it may keep. What
`tostring` and the functions of `string` build, and a string passed to a function,
keep independent backing.

### Caller-chosen storage

This extends [typed calls](core-interpreter.md#design).

A call says where its result goes, in unused bits of `CALLT`. The callee
allocates its result there with a new opcode, `NEW.RESULT`. Each task gets a
second values data stack, so a result can outlive the callee's temporaries
without being copied.

#### The problem

`NEW.FRAME` pushes onto the values data stack, and a return pops that stack to
the mark taken at the call. A result pushed there disappears with the callee.
Keeping it would also keep every temporary above and below it until the caller
returns.

#### Two values stacks

This is a private implementation for the existing VM. The call codes
and packed marks below do not define the portable IR or its wire format.

Each task has two values data stacks, 0 and 1, reserved on first use like
today's. Every frame uses one of them for its own objects: its **own stack**. A
caller that wants a result in its frame calls with the callee on the other
stack. The callee's temporaries go on its own stack and are popped at its
return. Its results go on the caller's stack, which its return never touches.

| Frame | Own stack | Its result goes to |
| --- | --- | --- |
| `a` | 0 | independent storage |
| `b`, called by `a` for a frame result | 1 | stack 0, in `a`'s storage |
| `c`, called by `b` for a frame result | 0 | stack 1, in `b`'s storage |

`c`'s temporaries sit on stack 0 above the part of `b`'s result built so far,
and they are gone before `b` runs again. So two stacks are enough at any depth.

#### The call

`CALLT` uses only the low byte of `d`. The next four bits say where the result
goes:

| Code | Result goes to | Callee's own stack | Callee's result storage |
| --- | --- | --- | --- |
| 0 | Independent storage | The caller's | Heap |
| 1 | The caller's frame | The other one | The caller's stack, class frame |
| 2 | The caller's open region | The other one | The caller's stack, class region |
| 3 | Wherever the caller's own result goes | The caller's | The caller's own result storage |
| 4 | A region the program holds | The caller's | That region |

Code 4 takes eight more bits of `d`, past the code's four: the value slot of the
caller's that names the region, by its handle or an object in it
([regions](../runtime/regions.md#where-values-go)). The callee's mark says only that
its result goes in such a region. `NEW.RESULT` finds which one from the call that
named it, past any calls that used code 3.

- **Code 3 is safe.** The caller's own stack is never the one its result goes
  to, so the callee can share it.
- **One code covers every result of the call.** When the results need different
  classes, the call uses the one that lives longest.
- **Every other call is code 0.** Boxed calls, `pcall`, a coroutine's start, and
  calls through a function value or an interface behave as they do today.

Only the `CALLT` handler and what it calls decode `d`.

**The signature names the object.** A function that answers a fresh record, or takes
one as an argument, has a second body for typed calls, and its `ENTER` and typed pool
say which values are objects and what fields each has
([objects in a signature](core-interpreter.md#objects-in-a-signature)). A reload
compares them, so it refuses a body that changed whether its result is an object or
what the object holds.

#### The frame

`prepareTyped` works out the callee's two stacks and keeps them in
`Frame.dataMark`, so a frame stays the same size:

| Bits | Holds |
| --- | --- |
| 0 to 22 | Depth of the own stack at the call, in 16-byte units |
| 23 to 45 | Depth of the raw stack at the call, in 16-byte units |
| 46 | Own stack, 0 or 1 |
| 47 to 48 | Result storage: 0 heap, 1 frame, 2 region, 3 a region the program holds |
| 49 | The stack the result storage is on |

A 64 MiB stack needs 23 bits, since a full one is 2^22 units deep. A mark of
zero still means what it does today: stack 0, empty, with results on the heap.

A return pops the own stack and the raw stack. An unwind already drops one frame
at a time and pops to each one's mark, so it does the same. When a task ends,
both values stacks go back to empty.

#### The callee

`NEW.RESULT` uses the verified destination from the call. Allocation can
fail, so the unwind plan tracks the initialized part of the result.
Collections grow their backing in the destination. A value that can
escape independently gets its own unique or shared storage.

`NEW.FRAME` and `REGION.OPEN` push on the frame's own stack rather than always
on stack 0. Frame arrays do the same: `dataarrayaccess.nupp` reserves and pops
on the frame's own stack. The array an element access reads may be the caller's,
on the other stack, so the access finds the stack by the address, which lies in
one of the two reservations.

The raw stack stays shared and is popped at every return, so nothing on it can
be part of a result. An allocation that needs it and leaves the body in the
result needs independent backing.

A result called for with code 1 while the caller has a region open lands inside
the region's extent. `closeRegion` keeps it, as it keeps the caller's own frame
objects there, and pops only what lies above the last of them.

#### Suspension and snapshots

A parked task can keep its values stacks locally. A durable save records
logical frames, live values, result owners, initialized fields and pending
cleanup as [portable state](../../design/runtime/portable-snapshots.md).
Map borrows to a live owner and projection. Never save stack numbers,
depths, marks, pointers or physical calling conventions. On restore,
verify every owner and destination before rebuilding storage. Cancellation
or failure releases each initialized claim once.

#### In native code

Use a direct caller destination where proven. Inline temporaries can
stay in registers or in a local frame. At a suspension point reconstruct
each required logical caller, including any unfinished result. Preserve
the distinction between aliased and fresh results. A resume entry must
work with storage chosen by the receiving build.

#### What keeps it safe

Each side proves only its own half:

- **The caller** uses code 1 or 2 for a fresh result confined to its frame
  or iteration. A result that aliases an input keeps the original identity
  and needs proof that the input owner outlives every use, or a claim
  on it. Age alone proves nothing. For inputs the callee stores, extend
  `storeeffects.nupp` with the fields retained and their destinations.
- **The callee** uses `NEW.RESULT` when the allocation leaves only through the
  result. That holds for every code.

A `ref.param` slot borrows an argument for the call. It permits reading,
writing and lending again. Returning or storing an alias needs a separate
verified transfer or borrow from the caller's owner, as recorded in the
summary. A `ref.result` slot holds a fresh result under construction.

- `NEW.RESULT` makes one, and so does a call with code 3.
- It can be returned, read, passed to a call that doesn't keep it, or stored in
  another `ref.result`.
- It can't be stored in an independently owned object. It can't be stored in a frame or
  region object either, since a load from one doesn't say which storage the
  value is in.
- A `ref.frame` or `ref.region` can't be stored in it or returned.
- A call with code 1 gives the caller a `ref.frame`, code 2 a `ref.region` and
  code 0 a reference to an independent owner.

A store into a `ref.result` follows the ownership plan for the actual
destination, including the history mark if enabled. The caller receives
the initialized result only on success.

#### Aliases, chains and panics

- **A result that aliases an argument.** In `p = same(p)`, where `same`
  returns its argument, keep the object and its existing claim. If the
  function may instead construct a fresh record, keep the original live
  until success and handle the two results separately.
- **A result returned through two calls.** The middle function calls with code
  3, and the inner function builds straight into the outer caller's storage.
- **A panic partway through.** Unwind the initialized fields, release
  external claims and discard the unpublished result. Reclaim reservation
  space when its extent ends. Repeated caught failures with code 0 must
  release each failed result before the next attempt.

Forwarding avoids an independent allocation on each helper return.
Native [result destinations](optimizing-tier.md#tasks) use the same
storage.

### Allocation in a loop

A frame object built in a loop stays until the function returns, so a long loop
would fill 64 MiB and panic where independent storage would have been fine. So:

- An allocation that doesn't outlive its iteration goes in a region that the
  lowering opens and closes around each iteration. Leaving the loop closes it
  too, unless something the last iteration built is used after the loop.
- One that does outlive it goes on independent storage, with that as its reason,
  unless the loop's count is a small constant.

A call's result follows the same rule: code 2 or code 0, never code 1, which
would grow the caller's frame storage on every pass. This is only the
lowering's choice, and it doesn't decide whether a loop body is a region in the
language.

### Frame storage

Each task reserves 64 MiB of addresses for frame storage and commits the pages
its frames reach. A return gives back the pages past the caller's, except
for the first 1 MiB or so, which the next call is likely to use.
Objects never move. Storage a program exhausts panics, as any failed
allocation does.

When an array grows, transfer initialized elements to the new backing.
No claim remains in the old storage, even if its bytes stay until return.

### The report

Preserve the existing `nupp bc --fallbacks` reader during migration. Its
historical records named sites that used collection. The target report
identifies independent allocation, sharing, dynamic checks and missed
elision, with the preventing use and source location. It distinguishes a
conditional box from an actual allocation. Charge `NEW.RESULT` to the
destination selected at the call. A conservative call summary allows
retention, even if a particular profile never exercises it.

### Inference and verification

A call summary contains aliases of each result and writes into projected
arguments, captures, tasks and module state. For each projection distinguish
reading from taking an independent claim. At a join retain every possible
escape. In recursive groups converge before publishing a proof. A body edit
can change a summary without changing a type. Recheck users of changed
facts. Never treat a missing summary as a borrow.

What a constructor returns is new unless its body stores `self` somewhere.
A module publishes what its records' constructors do as it does for its
functions, so this holds for a caller in any module.

Use the existing effect paths, typed result operands and frame layout
tables. Extend them to name the owner, drop point and exception behavior.
A live borrowed slot requires a live backing owner through its last use.
One typed plan drives the interpreter and native compiler. Elaborate
drops per initialized field after moves. At a join, prove the same
outstanding obligation on every incoming edge or guard its cleanup
with verified initialization state. Transfer claims along selected
edges in parallel. Preserve required observation order on all exits.
See [ownership verification][example] for a complete path check.

[example]: ../../design/compiler/portable-ir-examples.md#ownership-verification

Reject an invalid plan before running a loaded unit. For cross-owner
cycles follow the
[cycle contract](../../design/planning/rewrite-core/placement-and-collector.md#cycles).

### Migration

Checked tasks below record the previous implementation. `NEW.GC` and
the old fallback counter retain their old meaning only in old images and
reports. Code 0 in the target version means independent storage. Its plan
distinguishes unique and shared results. Keep the standard library list
as regression coverage until the new report subsumes it.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_nogc_placement["nogc-placement Place every kind of allocation"]
    nogc_sites["nogc-sites Decide a class for every allocating operation (R1)"]
    nogc_frame_growth["nogc-frame-growth Grow frame storage by pages (R3)"]
    nogc_destinations["nogc-destinations Build a fresh result in the caller's storage (R2)"]
  end
  subgraph phase_nogc_fallbacks["nogc-fallbacks Report inferred storage"]
    nogc_report["nogc-report Report every collected-heap fallback (R4)"]
    nogc_fact["nogc-fact Infer whether a function can use the collected heap (R5)"]
    nogc_library_list["nogc-library-list Hold the standard library to its list (R6)"]
    ownership_report["ownership-report Explain inferred storage and ownership (R4, R6)"]
  end
  subgraph phase_nogc_closures_and_strings["nogc-closures-and-strings Place closures and strings"]
    nogc_closures["nogc-closures Keep a closure and its cells in frame storage (R1)"]
    nogc_strings["nogc-strings Keep a built string in frame storage (R1)"]
  end
  subgraph phase_ownership_summaries["ownership-summaries Infer ownership across calls (R5)"]
    ownership_effects["ownership-effects Solve field retention and result aliases"]
    ownership_graphs["ownership-graphs Infer graph owners and independent readers"]
  end
  subgraph phase_ownership_lowering["ownership-lowering Emit and verify destruction (R7, R8)"]
    ownership_values["ownership-values Lower aggregates with reference fields"]
    ownership_drops["ownership-drops Balance every control-flow edge"]
    ownership_image["ownership-image Version the plan and verify loaded code"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  nogc_sites --> nogc_frame_growth
  nogc_frame_growth --> nogc_destinations
  nogc_destinations --> nogc_report
  nogc_report --> nogc_fact
  nogc_fact --> nogc_library_list
  nogc_library_list --> ownership_report
  ownership_report --> nogc_closures
  nogc_closures --> nogc_strings
  nogc_strings --> ownership_effects
  ownership_effects --> ownership_graphs
  ownership_graphs --> ownership_values
  ownership_values --> ownership_drops
  ownership_drops --> ownership_image
  spec_core_interpreter --> nogc_sites
```
<!-- /task-graph -->

## Tasks

- [x] `nogc-placement` Place every kind of allocation (**PHASE**)
  - [x] `nogc-sites` Decide a class for every allocating operation (R1)
    - Depends on spec: `core-interpreter`
    - In-process tests give an array, a map, a set and an `any` box that stays in its function frame storage or a scalar replacement, and one of each that escapes the collected heap with its reason.
    - The lowering fails on an allocating operation with no decision, shown by an in-process test that removes one kind's rule.
    - A table that outgrows frame storage keeps every element, and a suspended task's tables survive a snapshot, each by an in-process test.
  - [x] `nogc-frame-growth` Grow frame storage by pages (R3)
    - A function that builds more than one page of frame objects keeps every object at its address and gives the pages back when it returns, by an in-process test that counts mapped pages across 1,000 calls.
    - An array in frame storage that grows past a page keeps its elements, and collecting at every allocation finds the references in every page, each by an in-process test.
  - [x] `nogc-destinations` Build a fresh result in the caller's storage (R2)
    - Door: one-way: the calling convention and the image format gain a result destination.
    - One compiled function returns its value into the caller's frame and onto the collected heap, by an in-process test that reads the class of each result.
    - 100,000 calls with code 2 in a loop leave both stacks at the depth they had before it, and a frame object the loop's function built while a region was open is still intact.
    - A call with code 1 inside an open region keeps its result when the region closes, and frees the region's objects above it.
    - A callee on one stack reads and writes elements of its caller's array on the other, and of its own.
    - An allocation on the raw stack that leaves in the result is a `NEW.GC`, with that reason.
    - A panic after `NEW.RESULT` has allocated, caught in the caller's caller, leaves both stacks at the marks of the frames that are left and no slot holding the partial result.
    - A coroutine yields inside a callee with a frame result, a collection and other tasks' calls run, and it resumes to the right result.
    - A snapshot taken with live objects on both stacks restores to the same result, and to the same depths, and one whose mark names an impossible depth or stack is refused.
    - In-process tests cover a destination that aliases an argument, a result returned through two calls, and a panic partway through construction, which leaves no partial result visible.
- [ ] `nogc-fallbacks` Report inferred storage (**PHASE**)
  - [x] `nogc-report` Report every collected-heap fallback (R4)
    - The compiler writes the fallback report for each idiomatic fixture, and `bench/gates/run --gate collector-fallbacks` reports a count in place of `unavailable`.
  - [x] `nogc-fact` Infer whether a function can use the collected heap (R5)
    - In-process tests carry the fact through a direct call, an import, recursion and a generic call, and refuse an unknown call, an interface method and a function value.
  - [x] `nogc-library-list` Hold the standard library to its list (R6)
    - A checked-in list names every public standard library function whose report is empty, and an in-process test fails when one gains a fallback or a listed name is missing.
  - [x] `ownership-report` Explain inferred storage and ownership (R4, R6)
    - Direct, imported and unknown calls report storage, owner, result destination, reason and source. No annotation or manifest switch is needed.
    - Keep old reports readable and test missed elision separately from executed allocations, including conditional boxes and forwarded results.
- [x] `nogc-closures-and-strings` Place closures and strings (**PHASE**)
  - [x] `nogc-closures` Keep a closure and its cells in frame storage (R1)
    - A call-only recursive closure and its cells allocate nothing independently. Storing, returning or passing the closure to a retaining callback preserves the captured binding in stable storage.
    - A closure that captures nothing is made once, by an in-process test.
  - [x] `nogc-strings` Keep a built string in frame storage (R1)
    - A string in frame storage equals, hashes and sorts as an interned string with the same bytes, by an in-process test.
- [ ] `ownership-summaries` Infer ownership across calls (R5) (**PHASE**)
  - [x] `ownership-effects` Solve field retention and result aliases
    - In-process tests distinguish borrowing a container, returning one field, returning a fresh record, replacing a receiver field and retaining an argument through a callback. Cover recursion, generics, imports, interfaces and unknown keys.
    - Changing only an imported body from read to retain invalidates its callers. An unchanged summary stops propagation. Reload refuses stale assumptions.
  - [ ] `ownership-graphs` Infer graph owners and independent readers
    - Exercise a document revision, a query session and a syntax graph with back edges. Prove internal edges without per-edge bookkeeping. Preserve aliases across replacement, eviction and escaped tokens.
    - An unknown call cannot shorten a lifetime. A failed proof records the preventing use and selects a safe destination before publication.
- [ ] `ownership-lowering` Emit and verify destruction (R7, R8) (**PHASE**)
  - [ ] `ownership-values` Lower aggregates with reference fields
    - In-process tests cover strings, arrays, optionals, functions, generics and records in structs. Copies have independent fields, shared payloads keep identity, and nested writes and interface calls preserve the language rules. Only C declarations promise C layout.
    - A constructor's summary crosses an import, so what it builds is new to every caller.
    - Reload refuses an edit that breaks an ownership fact a running caller's code relied on, such as a fresh result, and accepts every other change to those facts.
  - [ ] `ownership-drops` Balance every control-flow edge
    - Verify moves, independent claims, replacement, self-assignment and initialized prefixes on early return, caught error, cancellation and unwind. A proven internal edge emits no retain, release, owner link or graph operation.
    - Run the [cache example](../../design/compiler/portable-ir-examples.md#ownership-verification) over rejection, uncached return, insertion and eviction. Check each invalid edit at its first failing edge. A move of an existing claim needs no counter update. An independent holder survives release by the caller.
    - Check a partially initialized caller result at a join, a loop exit and a suspend point. Drop only the initialized paths on panic or cancellation. Reject an unguarded read or repeated cleanup.
  - [ ] `ownership-image` Version the plan and verify loaded code
    - Door: one-way: serialized lifetime facts and destruction actions change the image interface.
    - Reject forged borrows, moves followed by reads, missing cleanup, stale call summaries and double drops. Run the pinned seed and round trip the new format. Keep the old decoder while any supported image needs it.
    - Record claim and release operations only in portable typed IR. Verify the existing runtime count on independent sharing and its absence on proved internal edges. Add no claim operations or pool entries to the legacy format.
    - Admit a verified claim-free function. Reject an omitted required transfer or drop before execution. A missing plan cannot imply that the function borrows everything.
