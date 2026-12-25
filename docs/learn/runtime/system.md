# System services

The `os` table provides system facts, clocks, and UUIDs. `os.info()` returns
a shared, immutable report about the executing runtime.

```nupp
local facts: os.Info = os.info()
print(facts.platform, facts.arch, facts.pointerbits)
print(facts.endianness, facts.parallelism)
```

`platform` names the operating system, such as `macos`, `linux` or
`windows`. `arch` names the instruction set, such as `aarch64` or `x86_64`.
`endianness` is `"little"` or `"big"`, and `pointerbits` is the pointer width
in bits. Under emulation these describe the ABI of the running program.

`parallelism` estimates how many execution units the process may use, including
host restrictions, and is at least one. The first read of `parallelism` queries
that estimate; subsequent reads reuse it.

## Filesystem capabilities

`fs` reports the filesystem guarantees the host supplies. Its first read
queries the host and caches one immutable report, shared by every later read:

```nupp
local facts = os.info()
print(facts.fs.available, facts.fs.atomicwrite)
```

Reading other system fields does not initialize the filesystem. Concurrent
first readers share the same query. Both the system report and `fs`
reject writes.

## Clocks

`os.monotonic()` returns milliseconds from an unspecified origin. Subtract two
readings to measure an interval:

```nupp
local started = os.monotonic()
print(os.monotonic() - started)
```

`os.walltime()` returns milliseconds since the Unix epoch. Clock corrections
can move it backward, so use the monotonic clock for elapsed time and deadlines.

## UUIDs

`os.uuid(4)` returns a random version 4 UUID. `os.uuid(7)` returns a version 7
UUID ordered by its millisecond timestamp; identifiers made in the same
millisecond can compare in either order.

```nupp
print(os.uuid(4))
print(os.uuid(7))
```

Both return lowercase, hyphenated strings and raise when the selected host
service fails or returns a malformed identifier.
