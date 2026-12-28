---
order: 150
---

# Workers and channels

`coroutine.Scope.work` runs parallel jobs on a shared pool, and
`coroutine.Scope.worker` runs a dedicated entry until it returns.
Both start isolated states and return a `coroutine.Task`; bounded channels carry
messages while an entry runs.

```nupp
export function hash(payload: string): string
    return bytes.fnv1a64(payload)
end
```

```nupp:fragment
const jobs = require("jobs")
const tasks = coroutine

export function hashes(left: string, right: string): (string, string)
    local scope = tasks.scope()
    const first = scope:work(left, jobs.hash)
    const second = scope:work(right, jobs.hash)

    return first:await(), second:await()
end
```

`jobs.hash` is still an ordinary function. Calling `jobs.hash(bytes)` runs it
in the current VM state; passing it to `scope:work` runs it on the worker
scheduler. There is no worker declaration or parallel version of the function.

::: note Building a program with workers
Use a [binary target](../../projects/build.md#native-facilities) with the
Nupp runtime. Each worker runs in its own VM state.

```lua
-- nupp.lua
return {
   include = { "src" },
   build = {
      kind = "binary",
      stub = "nupp",
      entries = { "main" }
   }
}
```

The browser target checks which host services the program uses. It does
not produce a runnable browser package. See
[Browser host](../../projects/build.md#browser-host) for the build options.
:::

## Structured scopes

Every worker task belongs to the task scope that submitted it. Leaving its
lexical extent waits for all of its children, including tasks the body never
awaited and every path out by return or error.

```nupp:fragment
do
    local scope = tasks.scope()
    scope:work(snapshot, jobs.rebuildindex)
end -- rebuildindex has settled here
```

`Task:await()` returns exactly the values the function returns. The argument
list and complete result pack are inferred from that function, so wrong
arguments and wrong result uses are ordinary type errors at the call site.

Awaiting a settled task is repeatable. A failure is raised by `await`, and it is
the scope's from the moment it happens, whether or not anything awaits it: the
scope cancels its unfinished children, waits for them, and raises the failure
where the block is left. [Failure and termination](#failure-and-termination)
says more.

`Task:isdone()` returns whether a reply has arrived without waiting for one. It
is a progress question, not a scheduling one: a task is settled or it is not,
and the way to have its values is still `await`.

`Task:status()` returns `queued`, `running`, `done`, `failed`, or `cancelled`.
`Task:cancel(reason)` idempotently requests cancellation and reports whether
this call made the first request. A queued cancellation settles immediately and
the lane discards its work frame without loading or invoking the function. A
running task is cooperative as described under [Failure and
termination](#failure-and-termination).

`Task:await()` and leaving the block are suspension-aware. With a [suspension
handler](suspension.md) they park the current coroutine; without one they sleep
on the native channel.

## Fanning out over a list

Two submissions are two calls; a list is a loop. A scope is never told how many
children it will have.

A handle borrows the scope that made it, so it lives in a local rather than a
table. A list therefore fans out through children: each submits its item and
waits for it, and the children wait together, so every item is on a lane at
once.

```nupp:fragment
export function hasheach(inputs: {string}): {string}
    local hashed: {string} = {}

    local function hashinto(index: integer, bytes: string): nil
        local lane = tasks.scope()
        hashed[index] = lane:work(bytes, jobs.hash):await()
    end

    local scope = tasks.scope()
    for index, bytes in ipairs(inputs) do
        scope:spawn(index, bytes, hashinto)
    end

    return hashed
end
```

Waiting inside the submission loop would run one task, wait for it, then submit
the next: still correct, and exactly as parallel as calling the function. A
handle rarely needs a type annotation, because `const task = scope:work(bytes,
jobs.hash)` infers one. Where one is written, it is `coroutine.Task<F>`, named
by the submitted function's type: the handle is derived from the signature
alone, so it is `coroutine.Task<function(string): string>` even though [`work`
requires an `@sendable` function](#functions-that-can-be-submitted).

### Work in the caller

The calling thread has nothing to do while lanes run. Give it a share when the
work divides:

```nupp:fragment
export function bothhashes(left: string, right: string): (string, string)
    local scope = tasks.scope()
    const task = scope:work(right, jobs.hash)
    const mine = jobs.hash(left)

    return mine, task:await()
end
```

### Batches instead of items

Arguments and results are copied, so a task whose work is smaller than its
message spends longer being sent than being run. Submit chunks of a list rather
than its elements when the work per element is small:

```nupp:fragment
export function hashchunks(inputs: {string}, size: integer): {string}
    local chunks: {{string}} = {}

    local function hashchunk(at: integer, chunk: {string}): nil
        local lane = tasks.scope()
        chunks[at] = lane:work(chunk, jobs.hashall):await()
    end

    do
        local scope = tasks.scope()
        local count = 0
        for first = 1, #inputs, size do
            local chunk: {string} = {}
            for offset = first, math.min(first + size - 1, #inputs) do
                chunk[#chunk + 1] = inputs[offset]
            end
            count = count + 1
            scope:spawn(count, chunk, hashchunk)
        end
    end

    local hashed: {string} = {}
    for _, chunk in ipairs(chunks) do
        for _, one in ipairs(chunk) do
            hashed[#hashed + 1] = one
        end
    end

    return hashed
end
```

`jobs.hashall` is the ordinary loop over `jobs.hash`, exported like anything
else. Lanes are bounded by the host's processor count, so a chunk count near
that number is the useful knob; ten thousand one-element tasks queue behind the
same lanes and pay ten thousand copies to do it.

## Shared scheduler

The first pooled `work` submission creates one scheduler for the process. Its lane
count is the host's online processor count, capped at 64, and
`os.info().parallelism` returns that count without opening
anything. Later and concurrent scopes reuse the same lanes rather than creating
a pool or a thread per task.

Submission chooses the lane with the fewest unsettled tasks. Each lane runs
one task at a time in its own VM state, while different lanes run in parallel.
The lanes remain alive until process exit so repeated short scopes do not pay
VM startup for every task.

The scheduler also owns one suspension readiness source. A poll pass drains
available replies from every lane and wakes the tasks that settled. Awaiting
many tasks therefore does not register one source or lock every lane again for
each awaiter.

A worker task cannot submit another worker. Its isolated state cannot submit
back into the parent scheduler without either exposing scheduler internals
across the heap boundary or risking that a lane waits on itself.

```nupp
const tasks = coroutine

-- Submitting this raises at the work call: a worker task cannot open another
-- worker scope.
export function countall(shards: {{string}}): integer
    local total: integer = 0
    local scope = tasks.scope()
    for _, paths in ipairs(shards) do
        total = total + scope:work(|| -> #paths):await()
    end

    return total
end

-- One shard of the same work, which a lane can run.
export function count(paths: {string}): integer
    return #paths
end
```

Compose nested parallel work in the calling state instead, and pass each leaf
operation to the shared scheduler. A tree of work becomes a flat submission of
its leaves:

```nupp:fragment
const indexjobs = jobs.index

export function countall(shards: {{string}}): number
    local total: number = 0

    local function countshard(paths: {string}): nil
        local lane = tasks.scope()
        total = total + lane:work(paths, indexjobs.count):await()
    end

    do
        local scope = tasks.scope()
        for _, paths in ipairs(shards) do
            scope:spawn(paths, countshard)
        end
    end

    return total
end
```

## Dedicated workers

`scope:worker(arguments..., entry)` starts a dedicated thread.
It uses the same sendable functions, result packs, task methods, and scope
limits as `work`, with a separate host limit of 64 dedicated workers. Admission
never queues behind pooled jobs; exhausting the dedicated limit raises an
admission error.

A service receives commands until its sender closes. This entry returns the
sum of the commands it processed. Event updates are best effort; a full or
closed event queue does not stop command processing:

```nupp
export function serve(takes commands: coroutine.Receiver<integer>,
    takes events: coroutine.Sender<integer>): integer
    local input, output = commands, events
    local total: integer = 0
    while true do
        local kind, value = input:receive()
        if kind == "closed" then return total end
        total = total + value
        output:trysend(total)
    end
end
```

Close the command sender before awaiting a persistent service. Close the event
receiver too when its remaining messages are no longer needed, so a producer
waiting for event capacity can finish:

```nupp:fragment
local counter = require("counter")
local scope = coroutine.scope()
local commands, input = scope:channel<integer>(8, 4096)
local output, events = scope:channel<integer>(8, 4096)
local service = scope:worker(input, output, counter.serve)
commands:send(3)
commands:send(4)
commands:close()
events:close()
print(service:await())
```

Normal scope exit joins children. It does not send an implicit stop command;
close commands or cancel a persistent child before leaving its scope. Channels
remain usable while children settle and are dropped afterward. A child failure,
deadlines, and explicit cancellation request cancellation before joining.

Workers cannot start other workers. They can open local scopes and run
cooperative tasks and channels inside their isolated state.

## Channels

`scope:channel<T>(messages, bytes)` creates one `coroutine.Sender<T>` and one
`coroutine.Receiver<T>`. Both limits must be positive, finite integers. The
queue bounds accepted messages by count and retained payload bytes; an
oversized message raises immediately.

```nupp:fragment
local scope = coroutine.scope()
local sender, receiver = scope:channel<string?>(2, 1024)
sender:send(nil)
local kind, value = receiver:receive()
assert(kind == "value" and value == nil)
sender:close()
assert(receiver:receive() == "closed")
```

`send` waits for capacity and raises on closure or cancellation. `trysend`
never waits: it returns `"sent", nil`, or `"full", value` or `"closed", value`
with the unsent payload. Blocking send owns a movable payload even if it
raises; unwinding drops that payload once. A failed `trysend` returns its
ownership to the caller.

The signatures use [](coroutine.MessageArguments), a compile-time type function
that produces one argument of the channel's message type. It preserves the
`takes` mode for owned payloads; `any` messages use a plain copied value.
Calls to `send` and `trysend` pass one message.

`receive` waits and returns `"value", payload` or `"closed", nil`.
`tryreceive` never waits and also returns `"empty", nil`. The tag distinguishes
a nil message from an empty or closed queue. Both try operations are
`@nosuspend`.

Closing the sender lets the receiver drain accepted messages before reporting
closure. Closing the receiver discards queued messages and wakes blocked
senders with closure. Cancellation wakes both capacity and receive waits.
An idle state sleeps while the host waits for work.

Endpoints are affine owners. Passing one as a direct `takes` worker argument
moves it; subsequent use of the old binding is a compile error. Each endpoint
borrows the scope that created it, and a worker receiving it must belong to
that scope. Endpoints cannot cross inside messages, captures, or task results.
They cannot be cloned, and their payload types cannot be widened through
`any`.

Mutable messages cross as independent copies. Native channels also support
published `bytes.SharedBytes` and moved fixed-width arrays under the storage rules
below. A channel typed `any` accepts copied values; declare an explicit
owning payload type when moving storage, so failed sends preserve its type.

## Functions that can be submitted

The final argument to `work` or `worker` must be a `@sendable function`. A function read
from a loaded module is sendable with no captures:

```nupp:fragment
export function resize(input: string, width: integer): string
    return resizebytes(input, width)
end
```

```nupp:fragment
const imagejobs = image.jobs
const task = scope:work(bytes, 320, imagejobs.resize)
```

The function reference is also the build dependency. The binary automatically
carries `image.jobs`; there is no list of worker entries in `nupp.lua`.

An eligible function literal is sendable too. Its activation-local captures are
snapshotted when the literal is created and copied with the explicit arguments:

```nupp:fragment
scope:work(bytes, |input: string| -> imagejobs.resize(input, requestedwidth))
```

The binding `requestedwidth` must be initialized and never reassigned. Its value
must be copyable, just like an explicit argument. The source file must declare a
module so a worker state has a stable place to load the outlined body. The local
value is still an ordinary closure when called directly; outlining is additional
worker metadata, not a different local calling convention.

Module locals are reconstructed independently when that module loads in a lane.
Activation locals are copied as captures. In neither case does an upvalue or
heap identity cross between states.

A callable held as a value keeps the guarantee only where the type says so, so a
dispatch table names it:

```nupp:fragment
const handlers: {[string]: @sendable function(string): string} = {
    hash = jobs.hash,
    resize = jobs.resize,
}
```

`nupp reference --section sendable-callables` describes contextual literals,
effective finality, and how the guarantee travels through types.

The worker requires the module in its own state and invokes the authored export
or compiler-registered outline. Top-level module initialization therefore runs
once in each lane that first uses the module. Treat mutable module state as
lane-local, not shared state.

A module that raises while loading in a lane fails the task that needed it, and
so does a record value whose declaring module cannot load there. Neither ends
the lane: later tasks sent to it run normally.

## Values crossing the boundary

Transferable values are nil, booleans, numbers, strings, and tables recursively
made from those values with scalar keys. An instance built by an exported Nupp
record declaration is transferable too. Each receiver decodes an independent
copy, and a record receives that state's declaration table as its metatable.
Nil positions in argument and result packs are retained.
A struct crosses as a copy of its bytes, unless it holds a pointer, and an
edition 2 `Array` crosses with its elements. An integer stays an integer and a
float stays a float.

A submitted signature is held to this where it is written. A parameter or a
result no copy could reproduce is refused at the call site, and the message
names the path to it rather than the argument:

```
main.nupp:9:9: error: NUPP2006: argument 1.hook is a function, which cannot
  cross into another VM state
```

Refused this way: functions, threads, userdata, cdata, C pointers, and any
parameter carrying an ownership mode, wherever one of them sits inside an
array, a tuple, a union, or a shape. Owned buffers move under the rules [below](#moving-owned-buffers), and channel
endpoints move as direct startup arguments under the [channel rules](#channels).

A type that says nothing definite is left to the copy. `any`, a bare `table`,
and a record all describe values that may or may not be copyable. A record built
by calling its declaration carries its declaration table and crosses with that identity; a plain
table cast to the same record type remains plain. The type alone cannot decide
which value arrives. The checker's guarantee is therefore one level deep -- each
capture and argument is held to its declared type -- and the transport walks the
values themselves when the message is built, at `work`.

The following are therefore still rejected while copying:

- an unsendable value that arrived through `any`, `table`, or a record;
- tables with metatables other than an exported Nupp record declaration;
- cycles and repeated table aliases;
- tables deeper than 32 levels;
- keys outside the transferable scalar set.

A rejection names the position it found, so the message says which argument and
which field stopped the copy rather than that the message was untransferable:

```nupp:fragment
local scope = tasks.scope()
const row = jobs.Row(name = "a")

-- The lane receives its own jobs.Row metatable, so its methods work there.
scope:work(row, jobs.displayrow)

const plain = {name = "a"}

-- nupp: cannot copy task arguments: arguments[1][2] repeats a table
-- already present in the message
scope:work({plain, plain}, jobs.count)

-- Two tables, and a lane that reads two rows:
scope:work({{name = "a"}, {name = "a"}}, jobs.count)
```

All fields present on a record table cross, including dynamic fields not named
by the declaration. Only the canonical metatable stamped during construction
is reproducible. A prototype-style instance carrying a private metatable whose
`__index` points at a record is still rejected rather than silently losing that
private behavior.

Identity is a property of values rather than of types, which is why these stay
here whatever a signature said. A repeated table is rejected because decoding it
twice would silently turn one identity into two identities. Pass two explicit
copies if that is the intended meaning.

Each lane direction holds at most 1,024 messages and 256 MiB. Submission raises
`nupp: a worker queue is full` when a lane's task queue is full rather than
turning producer backpressure into an additional hidden wait; awaiting what is
already submitted makes room. A lane that has closed for good refuses with
`nupp: a worker lane is closed` instead, which no retry reaches. A lane whose reply queue is full waits instead, until
the parent awaits or polls and takes replies off it, because a refused reply
would be a task its parent never hears of.

Each lane direction also names at most 256 distinct record types. A task or a
result that would carry a 257th fails with a message saying so; the lane keeps
running, and so do tasks whose values use records it already carries.

## Moving owned buffers

One exception to the ownership refusal is deliberate. A worker parameter may
take a [](table.Array) array of a fixed-width element, and an affine result
may return one; neither is a copy. The array's storage lives outside both VM
heaps, so the message hands its pointer across and the receiving lane becomes
the one owner. The submission consumes the sender's binding, so touching it
afterwards is a compile error at the send site, and an affine result moves
ownership back to whichever lane awaits the task.

```nupp
const heap = table.Array

export function fill(takes frame: affine(table.Array<uint8>, table.Array.destroy), seed: integer): affine(table.Array<uint8>, heap.destroy)
    local writable = frame:write()
    for index = 1, #writable do
        writable[index] = (seed + index) % 256
    end
    own.drop(writable)

    return frame
end
```

```nupp:fragment
local frame = heap.alloc(ffi.typeof<uint8>(), 8 * 1048576)
do
    local scope = tasks.scope()
    for generation = 1, 60 do
        frame = scope:work(frame, generation, jobs.fill):await()
    end
end
own.drop(frame)
```

Sixty generations shuttle one allocation between lanes with nothing copied
and nothing allocated after the first line. On the retained benchmark's
machine an 8 MiB buffer moves there and back in about 7 us where copying the
same working set as a string costs about 900, and the move's cost does not
grow with the payload; below tens of kilobytes the string copy's fast path
is still quicker, the same guidance regions carry.

Exactly one owner exists at any moment: a lane's binding, or the in-flight
message, which frees the allocation if it is destroyed unread by a cancelled
task, a closing queue, or a dying lane. A lane that keeps a received buffer
instead of returning it consumes it like any affine owner, with
`own.drop(values)`. The element layout crosses as a tag the receiver validates
before rebuilding its owner, and primitive elements move; every other
ownership mode and element shape keeps the refusal above.

[](bytes.SharedBytes) shares immutable engine storage with any number of readers; a move
hands exclusive mutable storage to one lane. Build shared bytes with
`bytes.Buffer` and consume its unread bytes with `buffer:freeze()`. Freezing
copies the unread bytes once through a string. Later worker transfers
share the immutable region.

## Failure and termination

An error raised by the submitted function becomes that task's failure, worded
`nupp: worker task failed: ...`, and the scope's from the moment it happens. The
scope cancels its unfinished children, waits for every one of them so it never
abandons a live child, and raises the failure where the block is left. `await`
raises it too, and so does any later task operation in the scope.

```nupp:fragment
export function observed(): string
    local digest = ""
    do
        local scope = tasks.scope()
        const bad = scope:work("beta", jobs.refuse)

        -- false, "nupp: worker task failed: ...: cannot hash beta"
        print(pcall(|| -> bad:await()))

        digest = jobs.hash("alpha") -- the block goes on, but the scope has failed
    end

    return digest -- not reached: leaving the scope raised the failure
end

export function unobserved(): string
    local scope = tasks.scope()
    scope:work("beta", jobs.refuse)

    return jobs.hash("alpha") -- the failure is raised leaving the scope
end
```

A worker failure carries its message and the worker's traceback back to the
caller. The stack is captured before the worker call unwinds, so it identifies
where the worker failed. Cancellation keeps its separate identity and does not
become a failure with a traceback.

Both raise. A scope is fail-fast rather than a supervisor, so a failure is
handled where the scope is left, not by awaiting the task that carries it. Where
each item should keep its own outcome, give each one a scope of its own, as the
[fan-out](#fanning-out-over-a-list) children do, and catch there.

A running task is not preempted. Nupp and foreign code have no safe general
interruption point, so leaving a scope waits for a task that is already running.
A bounded function can cooperate by calling `tasks.checkpoint()`:

```nupp:fragment
const tasks = coroutine

export function search(limit: integer): integer
    for index = 1, limit do
        tasks.checkpoint()
        if matches(index) then return index end
    end
    return 0
end
```

The checkpoint raises the same nominal cancellation value that coroutine tasks
use. A task submitted through an [application task scope](task-scopes.md) inherits
that scope's absolute deadline; expiry becomes a cancellation request in the
native task registry. A normal result or application failure that wins the race
remains that result or failure.

Cancelling one child with `Task:cancel` does not cancel its siblings, and
`scope:cancel` cancels every one. When a sibling fails, the task scope requests
cancellation for every unfinished worker child, then awaits running cleanup
through the installed suspension handler. The task scope owns its worker children and joins them before returning.

The same rule applies to nontermination: an infinite worker task makes its
scope infinite. Use `work` for bounded CPU jobs and `worker` for a service that shuts down
within its scope. Durable work, retries across process failure, and jobs that
outlive the caller belong to a broker or [](io.Process).
