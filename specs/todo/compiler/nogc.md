---
category: Compiler
---

# Code that stays off the collected heap

Every allocation gets a storage class with a recorded reason, the compiler
reports each one that falls back to the collected heap, and `@nogc` on a
function turns a fallback into a compile error. Ordinary code keeps the
collector and writes nothing. This spec follows placement in the
[core rewrite](../planning/rewrite-core.md#phases), ahead of the collector
that serves what is left, and it builds what
[placement and collector](../../design/planning/rewrite-core/placement-and-collector.md#placement-in-bytecode)
fixes for the lowering and the checker.

```nupp
@nogc
local function tick(world: Level, input: Input): nil
    local hits: Array<Hit> = {}
    collide(world, hits)
    resolve(world, hits)
end
```

## Requirements

- R1. Every expression that allocates has a storage class and the reason each
  earlier class refused it. No allocation is missing from the record.
- R2. A function that returns a fresh value builds it in storage its caller
  chose, in every tier.
- R3. Frame storage grows as a function needs it and is freed when the
  function returns.
- R4. The fallback report lists each allocation placed on the collected heap,
  with its site and reason, from the bytecode's placement alone.
- R5. `@nogc` refuses a function that can reach a collected-heap allocation,
  in its own body or in any call, and names the site and the reason. Its
  answer is the same on every tier and in every build.
- R6. CI fails when a standard library function that stays off the collected
  heap starts falling back.
- R7. Everything this spec adds to `src/` uses only what the pinned seed
  understands, as [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler)
  requires, so `@nogc` reaches `src/` only a release after it lands.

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

An array, map, set or table goes in frame storage when only the function that
makes it uses it, by index, length, `ipairs`, `pairs` or a library call that
keeps it nowhere. It is on the function's own values data stack, so a table
that outgrows what is left there moves to the collected heap, and the function's
slots are rewritten to match. That is why no other function is lent one: it
would hold the old address. `NEWTABLE.FRAME` and `NEWTABLE.REGION` make one, and
[a loaded chunk](core-interpreter.md#checking-objects) is held to the same uses.

A closure that captures nothing is made once in each process or worker, so every
use of its expression is the same value. A closure copies a local that nothing
assigns after it, and shares a cell for any other. One that its maker only calls
goes in frame storage, and so does a cell that only such closures and their maker
read and write. `NEWCLOSURE.FRAME` and `NEWCELL.FRAME` make them, with an operand
that says whether the region of a loop's pass frees them. `pcall`,
`xpcall` and `table.sort` call theirs from the maker's own code, so those may be in
frame storage too. A closure that is passed to anything else, stored, returned or
captured is collected, with its cells, and so is one that calls itself.

The function such a closure runs can't tell where its captures are, so all the
closures of one function are made alike. `load` works out from them which captures
are cells in frame storage, and holds the function to reading and writing through
those. `debug.getinfo` answers no function for a running closure in frame storage,
since the caller could keep it.

Placement answers what the lowering does. Until [`nogc-strings`](#tasks) lands, a
built string is collected wherever it goes.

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
where a string lives. Every comparison of two strings by address has to change
first.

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

Each task has two values data stacks, 0 and 1, reserved on first use like
today's. Every frame uses one of them for its own objects: its **own stack**. A
caller that wants a result in its frame calls with the callee on the other
stack. The callee's temporaries go on its own stack and are popped at its
return. Its results go on the caller's stack, which its return never touches.

| Frame | Own stack | Its result goes to |
| --- | --- | --- |
| `a` | 0 | the collected heap |
| `b`, called by `a` for a frame result | 1 | stack 0, in `a`'s storage |
| `c`, called by `b` for a frame result | 0 | stack 1, in `b`'s storage |

`c`'s temporaries sit on stack 0 above the part of `b`'s result built so far,
and they are gone before `b` runs again. So two stacks are enough at any depth.

#### The call

`CALLT` uses only the low byte of `d`. The next four bits say where the result
goes:

| Code | Result goes to | Callee's own stack | Callee's result storage |
| --- | --- | --- | --- |
| 0 | The collected heap | The caller's | Heap |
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

`NEW.RESULT a b c d` takes the operands of `NEW.GC`. It reads the frame's result
storage, then does what `NEW.FRAME`, `NEW.REGION` or `NEW.GC` does. It can
collect, so its opcode family is declared as allocating and it is a safepoint.
Collections' backing stores grow the same way,
into the storage their collection is in.

The lowering uses it for an allocation that leaves the body only by being
returned, or by being stored in another object that does. An allocation that
could leave any other way is `NEW.GC`. One that stays is `NEW.FRAME`.

`NEW.FRAME` and `REGION.OPEN` push on the frame's own stack rather than always
on stack 0. Frame arrays do the same: `dataarrayaccess.nupp` reserves and pops
on the frame's own stack. The array an element access reads may be the caller's,
on the other stack, so the access finds the stack by the address, which lies in
one of the two reservations.

The raw stack stays shared and is popped at every return, so nothing on it can
be part of a result. An allocation that needs it and leaves the body in the
result is `NEW.GC`.

A result called for with code 1 while the caller has a region open lands inside
the region's extent. `closeRegion` keeps it, as it keeps the caller's own frame
objects there, and pops only what lies above the last of them.

#### Suspension and snapshots

Both values stacks belong to the task, as its frames do. A coroutine that yields
inside a callee with a frame result keeps the callee's temporaries on one stack
and the partial result on the other. Nothing is popped or moved while it is
parked, and it resumes with the same marks in the same frames. Another task
pushes only on its own stacks. A coroutine's start is code 0, so no result
crosses from one task's stacks to another's.

The collector traces both stacks of a parked task. A coroutine that is cancelled
unwinds frame by frame, and one that is dropped frees both stacks with it. A
snapshot saves both stacks and each frame's mark, and a restore rebuilds each
stack at its saved depth and relocates references into either one. That is a new
version of the task format (`datasnapshot.nupp`). A restore refuses a mark whose
depth is past the stack it names, or whose frame would share its own stack with
its result.

#### In tier 2

- **An inlined callee still switches stacks.** Its temporaries go on the stack
  its result isn't on, and are popped where the callee would have returned. On
  one stack they would sit above the caller's result and could not be freed
  early.
- **An exit rebuilds each inlined frame's mark.** A mark is the two depths at
  the logical call plus the call's code and the caller's own stack. The code and
  the stacks are known from the inlining, or read from the outermost frame's
  mark, so the exit record carries only the depths.
- **Code 3 can stay a runtime choice.** An inlined call with code 3 reads the
  outer frame's mark unless the outer call's code is constant too.
- **`NEW.RESULT` is a call and a safepoint to the optimizer.** It is never
  merged with another or hoisted. A safepoint map may hold a reference into
  either values stack.

#### What keeps it safe

Each side proves only its own half:

- **The caller** uses code 1 or 2 when the result doesn't escape its frame or
  region. That holds whether or not the callee's result is fresh, because an
  older object only lives longer. Every argument the callee may store in its
  result must also live at least as long as that storage. The store facts
  (`storeeffects.nupp`) already say which arguments those are.
- **The callee** uses `NEW.RESULT` when the allocation leaves only through the
  result. That holds for every code.

The verifier gets two new slot kinds. `ref.param` is an object lent as an argument: it
can be read, written and lent again, and never returned or stored. `ref.result` is a
result being built:

- `NEW.RESULT` makes one, and so does a call with code 3.
- It can be returned, read, passed to a call that doesn't keep it, or stored in
  another `ref.result`.
- It can't be stored in a collected object. It can't be stored in a frame or
  region object either, since a load from one doesn't say which storage the
  value is in.
- A `ref.frame` or `ref.region` can't be stored in it or returned.
- A call with code 1 gives the caller a `ref.frame`, code 2 a `ref.region` and
  code 0 a collected reference.

A store into a `ref.result` takes the collected heap's write barrier, because
the object may be there. The barrier must therefore accept an address on
either values stack and do nothing with it.

#### Aliases, chains and panics

- **A result that aliases an argument.** `p = move(p)` builds a new object above
  the old one. Nothing is written in place, so `move` can read `p` until it
  returns.
- **A result returned through two calls.** The middle function calls with code
  3, and the inner function builds straight into the outer caller's storage.
- **A panic partway through.** The partial result was never written to a slot of
  the caller's. Its bytes are freed when the caller's frame is popped. `pcall`
  uses code 0, so a loop that catches panics doesn't pile them up.

Without this, a helper that returns a new value puts it on the collected heap,
and `@nogc` would refuse most code that calls one. Tier 2's
[`opt-result-destinations`](optimizing-tier.md#tasks) writes into the same
storage.

### Allocation in a loop

A frame object built in a loop stays until the function returns, so a long loop
would fill 64 MiB and panic where the collected heap would have been fine. So:

- An allocation that doesn't outlive its iteration goes in a region that the
  lowering opens and closes around each iteration. Leaving the loop closes it
  too, unless something the last iteration built is used after the loop.
- One that does outlive it goes on the collected heap, with that as its reason,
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

An array's backing store grows by a copy to a longer store above it, and the
store it outgrew stays until the frame returns, with nothing left in it for the
collector to find.

### The report

The compiler writes the report that
[collector fallbacks](../performance/performance-gates.md#collector-fallbacks)
defines: `function`, `site` and `reason`. It reads the bytecode's placement.
Tier 2 moves more objects off the collected heap and says which, but those
moves never enter the answer `@nogc` gives. `nupp bc --fallbacks FILE` lists one
file's.

An integer too wide for a value's own bits is boxed when it is kept as a value.
The bytecode writes `BOX.I` for every integer it keeps as one, so the report
leaves `BOX.I` out rather than list every such integer as a fallback.

`NEW.RESULT` isn't a fallback in the callee. When a call uses code 0 and its
callee can run `NEW.RESULT`, the call is the fallback, and its site is reported
with the reason the result escapes. A function's summary gains one fact for
this: whether it builds a result in its caller's storage. If a reload or a
missing summary leaves the fact unknown, the answer is yes.

### `@nogc`

`@nogc` is written on a function, as `@noalloc`, `@noraise` and `@nosuspend`
are. It changes no code.

Each function's summary gains one fact: whether it can allocate on the
collected heap, and through which site. The fact is inferred, joined over
calls and carried across modules as `allocates` is. A function that adds to a
collection it was given grows it wherever the caller keeps it, so the fact
names the parameter and each caller answers for its own argument. Raising an
error is not counted. An interface method and a
function type have no body to infer from, so a call through one is refused
unless its type says `@nogc`. An unknown call is refused.

A callee that builds its result in the caller's storage keeps the fact clear
when the caller's class is not the collected heap.

### The standard library

`src/` cannot write `@nogc` until the pinned seed understands it. Until then a
checked-in list names the public functions that stay off the collected heap,
and CI compares it with the report.
[`regions-library-annotated`](../runtime/regions.md#tasks) replaces the list
with the annotation once the pin moves.

### What moved here

`nogc-report` and `nogc-annotation` take over `collector-fallback-report` from
[collector and barrier](../runtime/collector-and-barrier.md#tasks). It sat
behind the whole collector, and needs only placement.

### Rejected alternatives

- **`@nogc` on a block.** A function says the same thing, and `@unsafe do` is
  the only annotated block.
- **Judging `@nogc` by the best tier.** The same source would compile in one
  build and fail in another.
- **A chain of separate pages.** It has no limit, but every reader of the stack
  (the collector, a snapshot, an array over raw storage) would have to walk the
  chain, and a frame's mark would name a page as well as a depth.
- **A report of record constructions alone.** It would read as clean while
  arrays, strings and closures still fell back.
- **A hidden parameter holding the destination.** It would change the signature
  word and every caller's argument run, and a reload could be refused because a
  body started building its result differently.
- **A pointer to an object the caller already allocated.** It only works for a
  result of known size, so not for arrays, strings, or records that hold other
  new records.
- **Copying the result down at return.** Every reference inside it would have to
  be found and rewritten, on every return.
- **Leaving the callee's temporaries in place.** A loop that calls a helper
  would keep all of them until it finished.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_nogc_placement["nogc-placement Place every kind of allocation"]
    nogc_sites["nogc-sites Decide a class for every allocating operation (R1)"]
    nogc_frame_growth["nogc-frame-growth Grow frame storage by pages (R3)"]
    nogc_destinations["nogc-destinations Build a fresh result in the caller's storage (R2)"]
  end
  subgraph phase_nogc_fallbacks["nogc-fallbacks Report and refuse fallbacks"]
    nogc_report["nogc-report Report every collected-heap fallback (R4)"]
    nogc_fact["nogc-fact Infer whether a function can use the collected heap (R5)"]
    nogc_annotation["nogc-annotation Refuse a fallback under @nogc (R5)"]
    nogc_library_list["nogc-library-list Hold the standard library to its list (R6)"]
  end
  subgraph phase_nogc_closures_and_strings["nogc-closures-and-strings Place closures and strings"]
    nogc_closures["nogc-closures Keep a closure and its cells in frame storage (R1)"]
    nogc_strings["nogc-strings Keep a built string in frame storage (R1)"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  nogc_sites --> nogc_frame_growth
  nogc_frame_growth --> nogc_destinations
  nogc_destinations --> nogc_report
  nogc_report --> nogc_fact
  nogc_fact --> nogc_annotation
  nogc_annotation --> nogc_library_list
  nogc_library_list --> nogc_closures
  nogc_closures --> nogc_strings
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
- [ ] `nogc-fallbacks` Report and refuse fallbacks (**PHASE**)
  - [x] `nogc-report` Report every collected-heap fallback (R4)
    - The compiler writes the fallback report for each idiomatic fixture, and `bench/gates/run --gate collector-fallbacks` reports a count in place of `unavailable`.
  - [x] `nogc-fact` Infer whether a function can use the collected heap (R5)
    - In-process tests carry the fact through a direct call, an import, recursion and a generic call, and refuse an unknown call, an interface method and a function value.
  - [ ] `nogc-annotation` Refuse a fallback under `@nogc` (R5)
    - Door: one-way: `@nogc` on a function becomes public, and what it accepts cannot shrink later.
    - An in-process test refuses a function in which one site falls back and one whose callee falls back, each naming the site and the reason, with a `nupp explain` entry.
    - A call through an interface method or a function type declared `@nogc` passes, by an in-process test.
    - A function that allocates only frame storage passes, and its bytecode is the same with and without the annotation.
  - [x] `nogc-library-list` Hold the standard library to its list (R6)
    - A checked-in list names every public standard library function whose report is empty, and an in-process test fails when one gains a fallback or a listed name is missing.
- [ ] `nogc-closures-and-strings` Place closures and strings (**PHASE**)
  - [ ] `nogc-closures` Keep a closure and its cells in frame storage (R1)
    - A closure its own function alone calls, and the locals it captures, take no collected storage, and one that escapes does, with its reason, by an in-process test.
    - A closure that captures nothing is made once, by an in-process test.
  - [ ] `nogc-strings` Keep a built string in frame storage (R1)
    - A string in frame storage equals, hashes and sorts as an interned string with the same bytes, by an in-process test.
