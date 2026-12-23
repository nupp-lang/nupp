# Portable Lua libraries

Use integer operators for masks, including inside
[compile-time blocks](../../language/comptime.md). For a fixed word width,
use `math.i32` for signed results or `math.u32` for unsigned results.
For example, extract the high byte and format it as two hexadecimal digits.

```nupp
local word = math.u32.wrap(0xAB223344)
local high = math.u32.shiftrightlogical(word, 24)
print(string.format("%02x", high)) -- ab
```

## LuaJIT library modules

The VM provides `table.new` and `table.clear` on the `table` library.
Nupp has no built-in `bit` module or global. An import of `bit` now
requires a module supplied by your project.
The checker declares `ffi`, but the VM cannot load it.

## Target implementations

The build binds builtin implementations for the selected native or browser
host, and standard-library calls use those bindings. Fixed hashing, scalar SIMD,
and layout arithmetic remain ordinary modules.

Storage and struct operations use private runtime contracts. Their layouts and
scalar codecs agree with the representation compiled into the program.
[](bytes.Buffer) owns growable FIFO byte storage on native and browser hosts.
Borrowed spans retain its storage for the duration of their loan. Serialization
belongs to [](serde).

Each GPU context retains its device methods. CPU workgroups and tensor layout
operations are ordinary code. HTTP clients are created with
`io.http.Client.create(options)` and retain their response and body cleanup
responsibilities.

Host code pumps network events with `io.net.pump(milliseconds)`. Processes
return plain `io.Process.Exit` data containing `exitcode`, `killed`, and
`timedout`.

## Workers

Worker lanes each run their own VM over the same immutable artifact. They load
and cache their own module instances. Provider objects and closures do not cross
lane boundaries; each consumer binds its implementation during its own
initialization.

## Validation

Run behavioral conformance tests on each supported host. Exercise signed bit
operations, JSON markers, buffer ownership, storage interoperability, and
resource lifecycles. Type-check package provider exports against the interfaces
they implement, and test each implementation directly as well as through its
consumer.
