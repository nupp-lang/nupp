---
order: 137
---

# Snapshot restore policies

A snapshot saves what the heap holds. A type that stands for something outside
the heap, such as a file, a device buffer or a native handle, says how it is
saved and rebuilt through a restore policy. The policy is declared once, apart
from the type: the type carries no snapshot methods, interfaces or fields.

```nupp
local snapshot = require("nupp.snapshot")

export record Channel
    name: string
    volume: number
end

export record ChannelState
    name: string
    volume: number
end

export const policy = snapshot.policy<Channel, ChannelState>({
    capture = function(value: Channel): ChannelState
        return ChannelState(name = value.name, volume = value.volume)
    end,
    prepare = function(state: ChannelState, _: snapshot.RestoreContext): Channel
        return Channel(name = state.name, volume = state.volume)
    end,
})
```

`capture` returns the descriptor, and `prepare` rebuilds the value from it. An
optional `discard` releases a prepared value whose restore was abandoned. The
descriptor is ordinary data, saved like any other value, so a policy writes no
encoding. `RestoreContext` says whether the restore resumes the captured
program or forks another one from it, and where the value was captured.

## Capturability

Whether a value can be captured follows from its type. Records, tables,
closures, coroutines and [structs](#structs-and-pointers) are captured with no
code. A value that reaches outside the heap, such as an untyped pointer or a
userdata, is captured when a restore policy covers the declared type holding
it. A capture that can reach one no policy covers is `NUPP2835`, reported at
the field path:

```text
world.players[*].conn: Socket has no restore policy
```

The help names the package that would own the policy. A value reached only
through `any` is checked when it is saved, and the save's error names the same
field path, with the element it found: `at players[1].conn`.

What a field saves follows from its type's policy, so a per-shape save policy's
`transient` list, which overrides that for named fields, is reported by the
[`snapshot-field-override`](../../../reference/lints.md#snapshot-field-override)
lint.

A save runs each policy it meets, so the module that declares the policy has to
be loaded. The checker loads it for a type the saved value names. For a type
reached only through `any`, the program has to have required that module first.

A closure keeps copies of the variables it captured, but globals and the library
tables, such as `string`, belong to the running program. A restored closure uses
those of the program that restores it. A global the saving program added, or a
library function it replaced, is not in the save.

## Where a policy lives

The checker finds a type's policy by the type's identity. No registry exists at
run time. That is why a policy has a fixed form:

- It is the initializer of an exported module constant. A call anywhere else
  is `NUPP2830`, and so is one that leaves out the type or the descriptor,
  names the type through an alias, or calls `policy` through another name.
- It covers a declared type: a record, struct, interface or `cdef` type
  (`NUPP2831`).
- It is declared in the package that declares the type. For a `cdef` handle,
  that is the package that binds it. Another package cannot supply or replace
  a policy (`NUPP2832`), so two libraries never disagree about one type.
- A type has one policy (`NUPP2833`).

## Preparation order

When a descriptor holds a value of another covered type, that resource is
prepared first and discarded last. The checker orders the policies a module
declares and the ones their descriptors reach. Two descriptors that reach each
other have no order, which is `NUPP2834`.

## Preparation

A restore prepares every resource before it publishes anything, and abandons
the candidate when any step fails. Abandoning is only safe if preparation left
nothing behind, so `prepare` may reopen a file in a read mode, read and
allocate, and nothing else. A file write, a request, a spawned process, an open
in any mode that does not start with `r` or one nothing proves, and a call whose
external effects nothing proves are `NUPP2836`:

```nupp
local snapshot = require("nupp.snapshot")

export record Journal
    path: string
    offset: integer
end

export record JournalState
    path: string
    offset: integer
end

export const policy = snapshot.policy<Journal, JournalState>({
    capture = function(value: Journal): JournalState
        return JournalState(path = value.path, offset = value.offset)
    end,
    prepare = function(state: JournalState, _: snapshot.RestoreContext): Journal
        -- "r+" reopens without truncating; "w" here would be refused.
        local file = assert(io.open(state.path, "r+"))
        file:seek("set", state.offset)
        file:close()
        return Journal(path = state.path, offset = state.offset)
    end,
})
```

A function of the same module, whether `prepare` calls it, passes it to `pcall`
or names it as `prepare` itself, is held to the same rule; any other function
`pcall`, `xpcall`, `table.sort` or `gsub` runs must be one the checker can
prove. A function of another module is admitted when its effect summary has no
external effect. A `prepare` the checker cannot see, one neither written in the
policy's table nor named as a function of the module, is refused too. Writes
belong after the restore is published.

`prepare` runs before the rest of the graph is filled, so a descriptor's plain
tables are ready for it and coroutines are not: a descriptor cannot hold one.

A host that supervises a game never holds an object inside it. It holds the
game's handle and the generation it is routing to, and publishing a restore
retires the previous generation: stepping or polling it fails.

## Resume or fork

A restore either resumes the captured program or forks another one from it.
`mode` in the load options chooses, and `"resume"` is the default:

```nupp
local snapshot = require("nupp.snapshot")

local bytes = snapshot.save({score = 3})
local copy = snapshot.load(bytes, {mode = "fork"})
```

- **Resume** continues the same program, as a quick load or a crash recovery
  does. Every identity is the one captured.
- **Fork** makes another program that runs beside the first, such as a test
  fixture. `prepare` finds `"fork"` in `RestoreContext.mode`, and the policy of an
  identity or a secret makes a new one. If it cannot, it raises, and the restore
  is abandoned.

`math.Random` streams continue from where they were in both modes: they are
seeded on purpose, so a program that wants another sequence seeds one. Random
bytes and UUIDs from `os` come from the operating system, so a fork never
repeats them. No connection is saved in either mode.

## Operations in flight

A supervised game may be writing a file or waiting for a server when it is
captured. `nupp.snapshot.capture` waits for that to finish first, for at most
`drain` seconds:

```nupp:fragment
local image, report = snapshot.capture(game, {drain = 2.0})
if image == nil then
    print(report)
end
```

The game runs on while it drains, but a task that would start another operation
waits until the capture is made or given up. What is in flight decides the
rest:

| In flight | While it drains | At the deadline |
| --- | --- | --- |
| File operations, child processes | Awaited | Nothing is captured |
| Network requests: connections, HTTP, bytes to send | Awaited | Nothing is captured, or with `ontimeout = "capture"`, the capture goes on without them |
| Waits for a stream's next bytes or a connection | Not awaited | |

The report lists each operation left, with the file and line that started it.
In a game restored from the capture, a task that waited for one of them gets an
error that ends in "interrupted by restore". The runtime never sends a request
again: it may have reached the server, and only the program knows whether
asking twice is safe.

An HTTP request is in flight until its response is read to the end or closed.

A capture can miss one kind of wait: one made by a coroutine that a task created
with `coroutine.create`, while the task itself waits for something else. The
report doesn't list it, and in the restored game it may never finish. Start such
work as a task of a scope, or keep it inside `nupp.snapshot.atomic`.

`nupp.snapshot.atomic` keeps a step of several operations whole. No capture
falls inside it, and a drain lets it finish:

```nupp
local snapshot = require("nupp.snapshot")

local function save(text: string): nil
    snapshot.atomic(function(): nil
        local journal = assert(io.open("journal", "wb"))
        journal:write(text)
        journal:close()
        local index = assert(io.open("index", "wb"))
        index:write(tostring(#text))
        index:close()
    end)
end
```

It is not a lock: other tasks run meanwhile.

## Standard types

The types of the standard library that stand for something outside the heap have
policies:

| Value | After a restore |
| --- | --- |
| A file open for reading | Reopened where it was. The restore is refused when the contents changed. |
| A file open for writing | The capture is refused unless `nupp.snapshot.fileStrategy` or `writableFileStrategy` chose `"reopen"` or `"verify"`. Reopening never truncates. |
| A sleep, a timeout or a scope's deadline | Due after the time it had left. |
| A socket or a listener | Fails on first use, saying that it did not survive the restore. It never reconnects. |
| A child process | Fails on first use in the same way. It is never started again. |
| A GPU context, kernel or binding | Made again on the restoring device. |
| A GPU buffer | Allocated again, with its contents [as the program chose](#gpu-buffers). |
| A SQLite connection or statement | [Opened or prepared again](sqlite.md#snapshots). |

HTTP transfers, TLS sessions and compression streams in progress have no policy
yet, and a capture that meets one is refused.

## GPU buffers

A capture reads a buffer's contents back and saves them. A program that can make
them again chooses for one buffer, in one call:

- `nupp.snapshot.recompute(buffer, recipe)` saves the recipe, a function of the
  buffer, instead of the contents. A restore runs it after every value is
  prepared. Recipes run in the order they were chosen, so one may read a buffer
  an earlier one filled.
- `nupp.snapshot.lose(buffer)` saves neither. The buffer comes back as zeros.
- `nupp.snapshot.readback(buffer)` goes back to the default.

A choice travels with the buffer, so a restored one is saved the same way.

## Structs and pointers

A struct is saved as its bytes, with every view of it and every alias kept. A
program whose declaration has another layout refuses the save. A `cdef struct` is
saved the same way. One that comes from a C header is saved only as a field of
another struct, so declare it with `cdef struct` to save it by itself.

A pointer field of a type such as `Node*` or `int32*` is saved as the place it
points at, and points at the restored copy of it. Whatever it points at has to be
in the save by another way, since a pointer keeps nothing alive: a pointer into
memory the save does not hold is refused, naming the field. So is one that does
not say what it points at, such as a `voidptr`, a `cstring`, a function pointer
or a handle to an opaque C struct, unless it is null. Keep such a pointer in a
record with a restore policy.

## Save size

`nupp.snapshot.save` and `nupp.snapshot.durable` name a record type's fields
once, write each string once, keep a sequence of integers as the differences
between them, and compress the whole. To see where the bytes of a save go, run
[`nupp snapshot inspect FILE`](../../../reference/cli.md#snapshot), or call
`nupp.snapshot.sizes`, which gives the bytes by root, by type and by field path.
Two types of one name are listed with their modules, as `Actor (game.world)` is.
A test keeps a save small by holding it to a number of bytes:

```nupp:fragment
const bytes = snapshot.save(world)
assert(#bytes <= 200000, "run `nupp snapshot inspect` to see what grew")
```

## Save only what changed

A program that sets the same world up every time it starts need not save it.
`nupp.snapshot.base` keeps the world as start-up made it, and a save given that
base holds only what changed since:

```nupp
local snapshot = require("nupp.snapshot")

local world = {tiles = {}}
for index = 1, 1000 do
    world.tiles[index] = {height = index % 7}
end
const base = snapshot.base(world)

world.tiles[40].height = 12
local bytes = snapshot.save(world, {base = base})
assert(#bytes < 200)

local restored = snapshot.load(bytes, {base = base})
assert(restored.tiles[40].height == 12)
```

A fresh process of the same build makes the same base and loads the save. Make
the base at the same point of every run, before anything that differs from one
to the next, such as reading input or a random seed. A program whose base differs
refuses the save, naming both bases.

## Record what is saved

A [store registry](serde.md) saves a type under a name and a version. When the
type's fields change, saves already written keep the old form, so the change
needs a new version and a `serde.document.Migration` from the old one. To have
every build check that, add a file named `nupp.schemas` beside the project's
manifest and commit it. An empty one is enough to start: each registration that
is not in it is `NUPP2837`, and the help gives the line to add.

```text
# version, fingerprint, name
1 3f0c9d2be41a77e0 settings
2 9b1e6c80d5f2a413 settings
```

The fingerprint covers the names and types of the fields, and of theirs. Methods,
defaults and the record's own name can change freely. From then on:

- A type that changed under a recorded version fails the build.
- A new version fails it until it has a migration and a line of its own.

Keep the lines of old versions, since they are what says that a migration is
needed. The name and version must be literals to be checked. The fingerprint
does not see what `serde.Options` changes, such as a renamed field.

## Related

- [Serialization](serde.md) keeps codecs off types through bindings, and
  policies follow the same rule.
