---
order: 137
---

# Snapshot restore policies

A snapshot saves what the heap holds. A type that stands for something outside
the heap, such as a file, a device buffer or a native handle, says how it is
saved and rebuilt through a restore policy. The policy is declared once, apart
from the type: the type carries no snapshot methods, interfaces or fields.

```nupp
module game.channel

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
closures, coroutines and `cdef` values with a known layout are captured with no
code. A value that reaches outside the heap, such as a raw pointer or a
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

## Where a policy lives

The checker finds a type's policy by the type's identity. No registry exists at
run time. That is why a policy has a fixed form:

- It is the initializer of an exported module constant. A call anywhere else
  is `NUPP2830`, and so is one that leaves out the type or the descriptor, or
  calls `policy` through another name.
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
module game.journal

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

A host that supervises a game never holds an object inside it. It holds the
game's handle and the generation it is routing to, and publishing a restore
retires the previous generation: stepping or polling it fails.

## Related

- [Serialization](serde.md) keeps codecs off types through bindings, and
  policies follow the same rule.
