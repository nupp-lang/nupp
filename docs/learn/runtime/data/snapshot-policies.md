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

## Where a policy lives

The checker finds a type's policy by the type's identity. No registry exists at
run time. That is why a policy has a fixed form:

- It is the initializer of an exported module constant. A call anywhere else
  is `NUPP2830`, and so is one that leaves out the type or the descriptor.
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

## Related

- [Serialization](serde.md) keeps codecs off types through bindings, and
  policies follow the same rule.
