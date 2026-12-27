---
order: 250
---

# Ownership and borrowing

Ownership tracks which value carries a cleanup obligation and where that
obligation is discharged. An affine value may be consumed exactly once, moved
into another affine location, or destroyed by the terminal function carried in
its type.

```nupp
local record Mutex
    locked: boolean
end

-- Only `lock` creates this token; its terminal is the matching unlock.
local record LockToken
    mutex: Mutex
end

local function unlock(takes held: LockToken): nil
    held.mutex.locked = false
end

local type HeldLock = affine(LockToken, unlock)

local function lock(borrows mutex: Mutex): HeldLock borrows (mutex)
    assert(not mutex.locked)
    mutex.locked = true
    return LockToken(mutex = mutex)
end

local function update(mutex: Mutex, write: boolean): nil
    local held = lock(mutex) -- `mutex` cannot move while `held` is live
    if not write then
        return -- lexical destruction calls `unlock(held)` on this path too
    end

    print("update while the lock is held")
end -- falling through also calls `unlock(held)`

local mutex = Mutex(locked = false)
update(mutex, false)
assert(not mutex.locked)
```

Affinity is a public language facility. General cleanup policy remains ordinary
Nupp source. The core additionally defines the explicit `own.Closeable` lifecycle
and managed cells for dynamic aliases. See
[ownership.md](index.md) for the annotations a caller writes.

## Declaring affine types

`affine(...)` is a built-in compile-time type-generator call. It takes one
representation and an optional cleanup, then produces a type:

```nupp
local type Owner<T, const cleanup: function> = affine(T, cleanup)
local type MustForward<T> = affine(T)
```

It introduces no table, wrapper, tag, vtable, or runtime cleanup slot. Two
applications with the same canonical representation and cleanup declaration are
the same type; equal function signatures are not enough, because different
cleanup declarations remain different identities. An application without a
cleanup is deliberately transfer-only, while an invalid cleanup name or
signature is an error. See [affine-types.md](affine-types.md) for the generator
in full, including its comptime counterpart.

## Named resource policies

Packages normally hide a representation and publish the policy they mean:

```nupp:fragment
local record SocketHandle
    descriptor: integer
end

local function close(takes socket: SocketHandle): nil
    close(socket.descriptor)
end

local type Socket = affine(SocketHandle, close)
```

There is no structural `Drop` inference. A foreign pointer or type with several
valid cleanup policies names one explicitly:

```nupp
cdef function malloc(size: uint64): voidptr
cdef function free(takes value: voidptr)

local function allocate(): affine(voidptr, free)
    return malloc(128)
end
```

`affine(voidptr)` says there is deliberately no local terminal.

## Inherent owners

`own.Affine<cleanup>` is the compiler-recognized ownership claim. A declared
`is` edge selects the cleanup function for a record, and another interface may
inherit that claim. `own.Closeable` supplies the common policy:

```nupp
interface own.Closeable is own.Affine<self.close>
    close: function(takes self: own.Closeable): nil
end
```

A record must explicitly state `is own.Closeable`; matching method names do not
infer conformance. Construction then introduces `affine(T, T.close)` behavior,
and a bare owned `T` annotation carries it. Borrow-qualified parameter and
result positions refer to the representation instead of minting an owner.
Calling `close()` consumes the obligation. Resource-specific interfaces may
add non-consuming operations such as `flush()`.

The cleanup function consumes `self`, returns `nil`, and may raise or suspend.
Interface composition rejects competing cleanup identities. A record containing
`own.Closeable` fields inherits their
aggregate obligations and destroys live fields in reverse declaration order.

## Terminal contract

A closed terminal has the exact shape:

```nupp:fragment
function(takes Representation): nil
```

The terminal may raise, and it may suspend. One that waits for the resource's
own work to finish before returning is a *settling* terminal: a task scope's
terminal waits for its children, including those it forked onto lanes. Discharging
one parks the coroutine as any wait does, and is therefore refused inside a
`@nosuspend` region. A terminal declared `@nosuspend` is a stronger promise and
still fits. Automatic destruction keeps the first failure primary,
attempts the independent remaining cleanups, and attaches later failures as
suppressed errors. A suspending terminal is refused only where the surrounding
region is `@nosuspend`; a terminal that must also work without a suspension
handler supplies its own blocking behavior.

Generic terminals use ordinary inference and bounds. A terminal is a const
function identity, not a runtime callback value or a string, which is what makes
`drop` a statically selected call. `own.attemptall(value, operations...)` is
the ordinary way to author a single terminal that performs several independent
operations; the affine type still records only that one terminal identity.

## Introducing an owner

Runtime representation equality does not imply an implicit conversion from `T`
to an affine type over `T`, because that would let aliases mint duplicate
cleanup obligations. Ownership is introduced by a fresh annotated function
result, a record constructor result, a declared C output, a transfer, or audited
adoption:

```nupp:fragment
local record File
    descriptor: integer

    constructor(self, descriptor: integer): affine(File, File.destroy)
        self.descriptor = descriptor
    end

    function destroy(takes self): nil
        nativeclose(self.descriptor)
    end
end

local file = File(nativeopen("notes.txt"))
```

The constructor still builds and returns `File`; its result annotation adds the
obligation at that fresh introduction point. Methods on `File` remain available
directly, because the affine type has the same representation. See [unsafe
representation boundaries](#unsafe-representation-boundaries) for audited
adoption, which is reserved for a boundary no typed producer can describe.

## Consumption and lexical destruction

`own.drop(owner)` consumes an affine value and invokes its statically
selected terminal. Passing to `takes`, returning through a matching affine
result, or moving into another affine location transfers the obligation instead:

```nupp:fragment
local function peek(path: string): string
    local file = File(nativeopen(path))
    local head = file:read(16)
    own.drop(file)
    return head
end
```

Dropping a terminal-less affine value is reported, since there is nothing to
call.

Live terminal-bearing owners are destroyed at every lexical exit: fallthrough,
return, loop exit, outward `goto`, and errors. Bindings are acquired left to
right and destroyed right to left, and a successful move deactivates the source
exactly once:

```nupp:fragment
local function copy(from: string, to: string): nil
    local source = File(nativeopen(from))
    local sink = File(nativeopen(to))
    sink:write(source:read(4096))
end -- destroys `sink`, then `source`
```

An obligation still live on a path that leaves without discharging it is
reported. An owner handed out by a `for … in` iterator is a local of the loop
body: it is destroyed at the end of each iteration, and on every exit from the
body.

An owned temporary loaned to a `borrows` or `exclusive` parameter lives through
the full statement and is then destroyed. The callee cannot retain that loan, so
the hidden statement lifetime is enough for natural spellings such as
`use(open())`. Several such temporaries are destroyed in reverse acquisition
order, including when the rest of the statement raises or returns.

Other uses still have no sound place to discharge an unbound owner. Reading
`open().id` or testing `if open() then` is reported (NUPP2603); bind the result to
a local, or pass it to a `takes` parameter.

Assigning to a name that still holds a live owner is refused (NUPP2602), since
nothing would run the old value's terminal: `drop` it first, or move it out.
A `Res?` local may be set to `nil` once its owner is discharged, and one that
starts as `nil` takes its first owner without overwriting anything. A swap is
spelled through a temporary, each assignment landing on a name whose owner has
already moved out:

```nupp:fragment
local held = first
first = second
second = held
```

## Affine aggregates and closures

An affine value may be stored inside another value, and the container inherits
the obligation.

### Affine aggregates

A record containing affine fields is an affine aggregate:

```nupp:fragment
local record Session
    inbound: File
    outbound: File
end
```

Its synthesized cleanup plan consumes live fields in reverse declaration order
and attempts later fields after a failure. Field moves are path-sensitive, so a
field is tracked apart from the record holding it. A structural
`drop(takes self)` method may replace the synthesized behavior, but it must
discharge every affine field on every path.

### Single-shot closures

A closure with `takes (capture)` is an affine, single-shot callable:

```nupp:fragment
local file = File(nativeopen("notes.txt"))
local finish = function(): nil takes (file)
    print(file:read(16))
    own.drop(file)
end

finish() -- moves `file` into the invocation frame
```

Calling it moves captures into its invocation frame; dropping it destroys
captures without running the body. Borrowed captures use `borrows (source)` and
remain tied to their roots, and a `scoped` callback parameter proves that
borrowed captures do not escape the call. An affine closure can only be handed
to a `takes` callback parameter: `scoped` and `borrows` parameters are
repeatable and therefore cannot borrow a single-shot closure.

## Borrowing and pinning

Two facilities give access without transferring an obligation, and they are
independent of each other.

### Borrowing

`borrows` grants call-scoped access without consuming the owner, and `exclusive`
adds sole-access proof for operations that may invalidate derived views:

```nupp:fragment
local function checksum(borrows file: File): integer
    return hash(file:read(4096))
end

local file = File(nativeopen("notes.txt"))
print(checksum(file)) -- `file` is still live and still owed a close
own.drop(file)
```

A function literal or short function written where a callable is expected,
as a call argument or as the initializer of a local annotated with a function
type, adopts the expected slot's `borrows` or `exclusive` mode for any
parameter it leaves without one, so a callback slot states the contract once
and every literal passed to it is checked under it. `|event| -> ...` handed to a
`function(borrows event: E): nil` parameter borrows `event` for the call, and
a body that stores it is reported. A mode the literal writes itself is kept,
and `takes` is never adopted, since an obligation the literal never wrote is
not one its body promised to discharge.

```nupp:refused
local record Damage
    amount: number
end

local function each(callback: function(borrows event: Damage): nil): nil
    callback(Damage(amount = 1))
end

local kept: {Damage} = {}
each(|event| -> do event.amount = 2 end)   -- a borrow may be written to
each(|event| -> do kept[1] = event end)    -- NUPP2603: a borrow cannot be stored
```

`T borrows (source)` records provenance on results and declared fields, and it
is the only way a rooted value leaves the scope that made it. Without it the
escape is reported:

```nupp:refused
local function leak(borrows value: table): table
    return borrow(value) -- NUPP2608: a rooted value escapes its lifetime
end

local function view(borrows value: table): table borrows (value)
    return borrow(value)
end
```

The clause states the result it is about, so it may be written on any of them.
A generic for is handed an iterator, a state and a control variable, so a
function that gives a loop something it only borrows puts that borrow second:

```nupp:fragment
local function entries(borrows value: table): (function(table, integer): (integer, string), table borrows (value), integer)
    return step, value, 0
end
```

A callable records one source set. Multiple results may each declare that same
set when every result is fixed and carries the clause:

```nupp
local function pair(borrows value: table): (table borrows (value), table borrows (value))
    return value, value
end

local owner = {}
local left, right = pair(owner)
print(left, right)
```

Each result keeps the source alive independently. An owning result also keeps
its cleanup obligation. Different source sets, a mix of borrowed and ordinary
results with multiple clauses, or a variadic result tail are refused with
NUPP2621.

### Pinning

`pinned(T)` pairs a pointer with a strong anchor, so C may retain the
pointer under declared `retains` and `releases` contracts:

```nupp
@unsafe do
    local callback = function()
    end
    local pointer = ffi.cast<voidptr>(callback)
    local handle = own.pin(pointer, callback)
end
```

`pinned(T)` is a built-in compile-time type-generator call, and
`own.pin(pointer, root)` is the runtime operation that proves and installs the
anchor. Raw pointer indexing and provenance reconstruction remain unsafe unless
a checked span supplies bounds and a root.

## Public capability contracts

Exported functions need explicit modes only for parameters that may carry a
nontrivial capability. Ordinary strings, numbers, and GC-managed records stay
unannotated, but an unconstrained public generic parameter states `takes`,
`borrows`, `exclusive`, or `scoped`, because callers may instantiate it with a
capability:

```nupp:refused
local m = {}

function m.forward<T>(value: T): T -- NUPP2610: the contract is implicit
    return value
end

function m.send<T>(takes value: T): T preserves value
    return value
end

return m
```

`takes` transfers responsibility at the call boundary: the callee discharges
the owner itself, and the caller no longer does. A consuming parameter whose type names a
terminal is an owner inside the body like any other: every path out of the
body — each `return`, and the fall-through end — must have dropped it, moved it
on, returned it, or released it with `@unsafe own.release`, and a branch that
discharges it on only some of its arms is reported (NUPP2603). A consuming
parameter whose type names no terminal is the endpoint of the obligation: the
body of a cleanup function written over the plain payload, a record's own
terminal method, and a generic `takes value: T` all implement the terminal
action themselves, and the compiler never invokes a cleanup recursively when
such a body returns.

A raise leaves no statement to discharge the owner, so one the body still holds
in such a parameter is closed as the raise leaves it, as a local owner is. The
owner closes once whoever made the call: `pcall(consume, owner)`, `xpcall`,
`coroutine.resume` of a suspended coroutine and a function generic over its
callback's parameters each hand `owner` on to the function that takes it, and
hold nothing afterwards. Where the call ends without that function taking
`owner`, because the coroutine had finished or the generic function raised or
returned before it called anything, `owner` closes as the call ends. Handing one
on to an untyped function this way is reported (NUPP2611), as calling that
function with it is.

A public forwarder also writes `preserves source`. Visible-body inference
remains a private implementation convenience rather than part of an implicit API
contract.

## Independent lifetimes

A taking parameter may still depend on a resource its caller owns. An API
that retains the value beyond the call requires `own.SelfContained<T>`:

```nupp
local function install(takes sink: own.SelfContained<debug.log.Sink>): nil
    local previous = debug.log.setsink(sink)
    own.drop(previous)
end

local file = assert(io.tmpfile())
install(debug.log.writersink(io.Writer.of(file)))
```

The contract requires an owner with no borrowed dependencies. A writer taken
from a buffer remains tied to that buffer through a writer sink, a record,
or another consuming wrapper, so installing it is rejected:

```nupp:refused
local buffer = bytes.Buffer.create()
local previous = debug.log.setsink(debug.log.writersink(buffer:writer()))
```

A helper forwarding an input to this boundary states the same contract.
An ordinary `takes value: T` parameter may carry its caller's loans, so it
cannot establish independence. The requirement survives generic aliases,
callable assignments, and module imports, and adds no runtime wrapper.
`own.manage` requires the same independence when it creates a managed cell.

## Generic preservation

`preserves source` transports a source's complete capability through a result:

```nupp
local function forward<T>(takes value: T): T preserves value
    return value
end

local record Box<T>
    value: T
end

local function box<T>(takes value: T): Box<T> preserves value
    return Box(value = value)
end
```

Movable cleanup obligations, transfer-only obligations, pins, and foreign
retentions move exactly once. Borrow roots and region provenance are reproduced
on the result instead, because several shared views may name the same root.

An unconstrained `T` may carry a movable capability, so a preserving public
function writes `takes`, and `borrows` there is reported. Copyable values
still pass through the same function without becoming affine. Preservation
follows one unambiguous path through records, tuples, optionals, unions,
intersections, identity-mapped and projected types, callable records, closures,
and result packs, and callable assignment keeps the exact result-to-parameter
relation rather than erasing or inventing one. Where the source type appears in
two result components, the checker reports it rather than guessing which
component owns the obligation.

## Regions and loop-carried capabilities

A loan names a place, and the checker decides overlap from the place path rather
than from the name a method happens to have.

### Loan places

Loans use a general place path: stable fields, tuple slots, dereferences,
constant or unknown indexes, checked intervals, and audited partitions. Sibling
fields, tuple slots, different constant indexes, and non-overlapping exact
intervals are disjoint. A parent overlaps every descendant, and unknown indexes,
bounds, and pointer arithmetic widen conservatively:

```nupp:refused
local function pair(exclusive a: table, exclusive b: table): nil
end

local value = {}
pair(value, value) -- NUPP2607: two exclusive loans of the same place
pair({}, {}) -- fine: disjoint places
```

After validating runtime bounds, audited unsafe library code can attach an exact
interval to a child view:

```nupp:fragment
@unsafe do
    local left = own.region(storage, leftview, 1, 8)
    local right = own.region(storage, rightview, 9, 16)
    writeboth(left, right)
end
```

`own.region(parent, child, first, last)` erases to `child`. It grants no bounds
check of its own and therefore requires `@unsafe`, and dynamic bounds produce
an unknown overlapping interval. `bytes.span` splitting uses the same algebra
rather than receiving ownership privilege from method names.

### Loop-carried capabilities

A loop back edge must re-enter its header with the same obligation, roots,
access, pin, retention, and live-region shape. Iteration-local borrows end
before the edge, and consuming an outer owner on a repeating path is
reported:

```nupp:fragment
local function run(again: boolean): nil
    local value = File(nativeopen("notes.txt"))
    while again do
        own.drop(value) -- NUPP2609: the second iteration has nothing to drop
    end
end
```

Carrying a newly exclusive child into the next iteration reports the same code.

Consuming and refilling one binding inside the same iteration is the legal
shape of that loop. The back edge then re-enters the header with a live owner
of the same obligation, and its fresh capability identity is tolerated exactly
when no borrow or region loan is live on either side of the edge, because no
loan can dangle across an edge that carries none:

```nupp:fragment
local frame = heap.alloc(ffi.typeof<uint8>(), size)
do
    local scope = coroutine.scope()
    for generation = 1, 60 do
        frame = scope:work(frame, generation, jobs.fill):await()
    end
end
own.drop(frame)
```

A borrow taken before the loop and held across it keeps the identity
comparison, and with it the report.

## Values that live in a region

A `Region<T>` owns one value, its root, and what the root reaches. Dropping it
frees all of that at once, which suits a game's level or a server's request.
Reading `root` borrows the region, and so does everything read through it:

```nupp:refused
local region = require("region")

local record Enemy
    id: integer
end

local record Level
    boss: Enemy
    enemies: {Enemy}
end

local record Hud
    target: Enemy?
    targetId: integer = 0
end

local function load(count: integer): Level
    local enemies: {Enemy} = {}
    for i = 1, count do
        enemies[i] = Enemy(id = i)
    end
    return Level(boss = Enemy(id = 0), enemies = enemies)
end

local function play(hud: Hud): nil
    local level = region.create(load, 20)
    level.root.boss = level.root.enemies[1] -- both live in `level`
    hud.targetId = level.root.boss.id       -- a number is copied
    hud.target = level.root.boss            -- NUPP2623: `hud` can outlive `level`
    own.drop(level)
end
```

A function needs no annotation to take such a value: the checker reads its body,
and refuses the call only when the function may keep the argument. A callback or
an interface method has no body to read, so its parameter says `borrows`.

A region can't hold a value with a cleanup, such as a file, because dropping the
region doesn't run it. Keep that value beside the region.

## Ownership in switch patterns

`case is T as whole` and direct field destructuring introduce const views of the
selector. Matching does not move the selector or duplicate an ownership
obligation, and the views last for the selected arm:

```nupp:fragment
local size = switch handle do
    case is File as file -> file:read(16)
    case is Buffer {length} -> length
    else -> 0
end
```

An arm whose value names an owner moves it: the name is spent on that arm, and
the switch's value carries the obligation to whatever binds or consumes it.
A block arm may `return` an owner under the ordinary return contract, or `yield`
a value to the switch merge. When a yield leaves a lexical block, its automatic
cleanup completes before evaluation resumes after the switch, as it does for
other control flow.

Pattern aliases are therefore convenient for reading nominal data, but they do
not create an independent affine owner. Use the explicit move or borrow
operations when an arm must transfer capability. See
[switch-expressions.md](../../language/switch-expressions.md) for the binding forms
themselves.

## C interop

Affine wrappers erase at the ABI, so a C return can state `affine(T, cleanup)`
directly and an output slot can state `out value: affine(T, cleanup)*`:

```nupp
cdef function free(takes value: voidptr)
cdef function strdup(text: cstring): affine(voidptr, free)
```

The checker allocates physical output holders, returns logical affine values,
and preserves C parameter order.

`out view: T* borrows (source)` describes a borrowed output rooted in a shared
input, and several sources may be named in the parenthesized list. `Success<T,
N>` and `Failure<T, N>` describe when conditional outputs are initialized. These
status and borrow contracts are independent of the affine facility. See
[c-interop.md](../c-interop/index.md#describe-lifetime-behavior) for the
import side of the same contracts.

## Dynamic boundaries and managed cells

A nontrivial capability cannot disappear into `any` or an untyped call. Prefer
a typed wrapper or static borrow. When references must escape, `own.manage`
moves one self-contained exact obligation into an independently owned cell:

```nupp:fragment
local owner = own.manage(Client())
local client = owner:alias()

local answer, problem = client:with(function(borrows value)
    return value:request()
end)
```

`managed(T)` is affine and closes its payload lexically. `alias(T)` is copyable,
does not extend custody, and points permanently at the same cell. The runtime
states are live, shared-borrowed, exclusive-borrowed, closing, closed, and
taken. State changes before cleanup or transfer, active borrows are released
even when callbacks raise, and close or take clears the payload and cleanup.

`with` provides a shared callback borrow, `withexclusive` provides an exclusive
one, `take` restores the original affine payload, and `close` exercises close
authority without making the alias an owner. `own.recoveralias(anyValue)`
checks the unforgeable brand and yields `alias(unknown)`; `downcast<T>` then
checks its erased representation and exact cleanup policy. Failures return
`AliasError`, preserving success/error correlation.

Transfer-only owners, external loans, pins, and unmatched foreign retentions
cannot be managed because a cell could not discharge them independently.

### Managed cells across a reload

Generated modules publish stable cleanup-policy keys to the hot-reload
transaction. Removing or incompatibly changing a policy with live managed cells
rejects the patch. Close or take those cells first. Aliases remain tombstones
after terminal state and never select a replacement resource. See
[hot-reload.md](../../projects/hot-reload.md) for the reload transaction.

## Unsafe representation boundaries

Audited adoption is reserved for boundaries where no typed producer can state
the policy:

```nupp:fragment
@unsafe do
    local owner = @unsafe own.adopt<affine(voidptr, free)>(raw)
end
```

The reverse operation is also explicit:

```nupp:fragment
@unsafe do
    local raw = @unsafe own.release(owner)
end
```

`@unsafe` grants only the representation assertion. The resulting affine value
still participates in normal move, borrow, and lexical-destruction checks, and
`@unsafe own.release` consumes an obligation without running its terminal, which
makes the caller responsible for the resource from that line on.
