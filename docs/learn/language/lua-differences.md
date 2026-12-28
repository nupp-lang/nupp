---
order: 200
title: Differences from Lua
---

# Differences from Lua

When porting a Lua program, check its error handling, control flow and
use of globals. These examples show differences you can encounter when
running legacy code on the Nupp VM.

## Error handling

### A cleanup's failure under a body failure that is no string

When a function that owns affine values fails, its owners are destroyed on
the way out. If a destructor raises too, the Nupp VM keeps the body's
failure. A string failure carries the cleanup's after it, on a line of its
own; a failure of any other kind keeps its identity, and the cleanup's
failure is dropped:

```nupp:fragment
local ok, problem = pcall(function(): nil
    local log = Log()          -- Log.destroy raises "flush failed"
    error({code = 7})
end)
-- problem is the {code = 7} table itself
```

Lua 5.5 does the opposite: an error raised by a `__close` method replaces the
error that was unwinding. The Nupp VM keeps the failure the program
raised, which is the one it is most likely to test for.

### Messages that do not name the variable

Lua adds the variable a failed operation read to its message, such as
`attempt to call a nil value (method 'missing')` or `attempt to index a nil
value (global 'config')`. The Nupp VM's message stops before the
parenthesis:

```lua
local ok, problem = pcall(function()
    local box = {}
    return box:missing()
end)
print(ok, problem:match("attempt to call a nil value.*$"))
--> false attempt to call a nil value
```

Lua finds that name by reading the bytecode around the failed instruction.
The Nupp VM keeps no such description of its instructions, so a
message names only the kind of value. Match a message by its prefix rather
than by the whole text.

## Control flow

### goto

A `goto` reaches the labels Lua lets it reach: one later in an enclosing
block, the one that ends a loop's body, as in `goto continue`, and one already
passed, which repeats the statements after the label. The compiler builds the
repeated statements as a loop: those from the label to the last `goto` back to
it, or to the end of the label's block where they declare a local:

```lua
local n = 0
::again::
n = n + 1
if n < 3 then
    goto again
end
```

Two programs Lua accepts fail to compile for it. One jumps over the label into
the statements it repeats, as a `goto middle` written before `::again::` would
if `::middle::` followed `n = n + 1`. The other is a `repeat` whose `until`
reads a local declared among such statements of its body. Declare the local
before the label.

## Environments

### A chunk's `_ENV` can be read, not rebound

A chunk `load` compiles reads and writes its globals in the environment it
was given, and `_ENV` names that table. Declaring or assigning `_ENV` does
not move the chunk's globals to another table, as it does in Lua:

```lua
local chunk = load("local _ENV = {y = 7}; return y", "=chunk", "t", {y = 1})
print(chunk())   --> 1 -- Lua prints 7
```

The Nupp VM resolves each global to the chunk's environment when it
compiles the chunk, not through whichever `_ENV` is in scope where the name
is read.

### `pcall` and `xpcall` without an environment entry

A call of `pcall` or `xpcall` in a chunk given an environment uses the built-in function,
even when that environment holds no such function, where Lua raises
`attempt to call a nil value`. The Nupp VM builds a protected call
around the function it is given while it compiles the chunk.

## The debug library

The Nupp VM provides `debug.getinfo` and `debug.traceback`. The rest of
Lua's `debug` library (`debug.debug`, `gethook`, `sethook`, `getlocal`,
`setlocal`, `getupvalue`, `setupvalue`, `upvalueid`, `upvaluejoin`,
`getmetatable`, `setmetatable`, `getregistry`, `getuservalue` and
`setuservalue`) is not there: those fields are nil.

`debug.traceback` lists levels as Lua's does, with two differences:

- A library function the runtime runs itself, such as `error`, has no level
  of its own, so a traceback taken in a message handler starts at the
  function that called it, where Lua's starts with `[C]: in function 'error'`.
- Under `nupp run`, the levels below the program's main chunk are the
  command's own, which follow `[C]: in ?` where Lua's listing ends.
- Another thread's levels are not available. A traceback of a coroutine
  other than the running one has a header and no lines:

```lua
local co = coroutine.create(function() coroutine.yield() end)
coroutine.resume(co)
print(debug.traceback(co, "where"))   --> where
--> stack traceback:
```

`debug.getinfo` refuses a thread argument for the same reason.

## Garbage collection

Nupp can keep some local arrays off the collected heap. The goal is to
use the heap only when the compiler cannot prove a shorter lifetime or
another safe way to release the value. Today, even a local value can
require collection.

The runtime starts automatic collection when allocations reach a threshold.
An incremental collection already in progress can advance at a later
safepoint, even if the current function allocates nothing.

The collector treats every register of a running function as a root, the
temporaries an expression already finished with included, until the
function stores something else there or returns. The Nupp VM gives
each temporary a register of its own more often than Lua does, so a value
that only such a temporary still holds can survive a collection that Lua's
next call would have let it through:

```lua
local weak = setmetatable({}, {__mode = "v"})
local function fill()
    weak[1] = {}
    return weak[1]
end
local count = #{fill()}         -- fill's result stays in a temporary
collectgarbage("collect")
print(weak[1] == nil)           --> false -- Lua prints true
```

Lua makes no promise either way. A test that waits for a value to go asks
from a function of its own, whose registers end when it returns.

## Integers

### Overflow raises an error in a Nupp file

Integer `+`, `-`, `*` and unary `-` wrap in a `.lua` file, as they do in Lua. In a
`.nupp` file a result that does not fit raises an error, so renaming a file to
`.nupp` changes what its overflowing arithmetic does. Use `uint64` where it should
wrap, as a hash does:

```nupp
local function mixed(h: uint64): uint64
    return (h * 0x85ebca6bULL) & 0xffffffffULL
end
```

## Metatables

Nupp source has none. A record's methods with reserved names say what its
operators, indexing and loops do, and
[The method protocol](metamethods.md#retired-names) lists what replaces
`setmetatable`, `getmetatable` and the `raw*` functions. They still work in
`.lua` files, with one difference.

A table the Nupp VM attaches as a metatable is frozen from then on,
as `table.freeze` would freeze it: a store into it raises "attempt to modify
a readonly table", where Lua lets a program change a metatable while values
use it. A record's method table is frozen the same way once its first value
exists.

```lua
local Point = {}
Point.__index = Point
local p = setmetatable({}, Point)
local ok, problem = pcall(function()
    Point.norm = function() end
end)
print(ok, problem:match("attempt to modify a readonly table.*$"))
--> false attempt to modify a readonly table
```

Fill a metatable before the first `setmetatable` that uses it.

## Process handles

`io.popen` returns a table, where Lua's returns a full userdata. `io.type`
names it `"file"` until `close` has waited for the process and
`"closed file"` after, as Lua's does. Its `tostring` is a table's address,
whether the process runs or not, where Lua prints `file (0x...)` and then
`file (closed)`:

```lua
local p = io.popen("true")
print(type(p), io.type(p))      --> table file -- Lua prints userdata file
print(tostring(p))              --> table: 0x... -- Lua prints file (0x...)
p:close()
print(io.type(p))               --> closed file
```

Ask `io.type` whether a value is a file, rather than `type` or `tostring`.

`communicate`, which Lua's handles don't have, waits for the process to
end and closes the handle's streams, but leaves the handle itself open.
After it, `io.type` still says `"file"` and `close` still works: it returns
at once, with how the process ended.

## Structs

A struct is a value in C layout: an instance is its bytes, which is what a C
function or the GPU is given. Beside the bytes the Nupp VM keeps a
type id that names the struct's declaration, so a struct that reaches `any`,
`unknown` or plain Lua still answers `is`, and Lua can call the struct to
build one and read its fields by name:

```nupp:fragment
local struct Vec
    x: float64
    y: float64
end
local value: any = Vec(1, 2)
assert(value is Vec)          -- the type id names Vec's declaration
local class: any = Vec
local made = class(3, 4)      -- built from Lua, by position
assert(made.x == 3)           -- read by name, through the declaration
```

Two structs with the same layout in two modules are two types, because the
id names the declaration, not the layout. Code that knows a struct's static
type reads its fields at their offsets and never looks at the id. Lua code
can use the declared type in the following ways.

- Lua reads and writes a scalar field by name: a number, an integer or a
  boolean. A nested struct, a fixed array, a vector, a pointer or a bitfield
  field raises when Lua names it; typed code reaches each at its offset.
- Calling a struct from Lua (`Vec(3, 4)`) fills its fields by position, or
  runs the constructor whose arity admits the arguments. Two constructors of
  the same arity are not told apart by their parameter types: the first
  declared runs.
- In a `.lua` file, `getmetatable` of a struct answers the table its declaration gives its
  instances.
- Bytes that reach a program without a struct's type, such as storage cast
  from a raw pointer, carry no type id: `is` answers false for them, and Lua
  cannot name their fields.
- The id is the process's own: a declaration gets the next one the first time
  the process names it, by the key the checker gives the declaration (its
  module and its place there), which is what stays the same from one build to
  the next. A module run twice in one process with a changed struct layout
  keeps one id for both, so `is` answers true for values of either, and Lua
  reads them through the later layout.
