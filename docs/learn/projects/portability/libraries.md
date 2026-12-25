# Portable libraries

Use integer operators for masks, including inside
[compile-time blocks](../../language/comptime.md). For a fixed word width,
use `math.i32` for signed results or `math.u32` for unsigned results.
For example, extract the high byte and format it as two hexadecimal digits.

```nupp
local word = math.u32.wrap(0xAB223344)
local high = math.u32.shiftrightlogical(word, 24)
print(string.format("%02x", high)) -- ab
```

## Library modules

The VM provides `table.new` and `table.clear` on the `table` library.
Nupp has no built-in `bit` module or global. An import of `bit` now
requires a module supplied by your project.
For foreign functions, use [checked C declarations](../../runtime/c-interop/index.md).

## Library dependencies

Keep public types and implementations together in `.nupp` source files.
A library with only Nupp modules needs an include path in its
[manifest](../build.md). If a module calls a C library, declare that
dependency and check that it builds on each platform you support.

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
