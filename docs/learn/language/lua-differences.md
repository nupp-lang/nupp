---
order: 200
title: Differences from Lua
---

# Differences from Lua

Nupp runs Lua 5.5 source, and its native runtime keeps Lua's behavior
wherever it can. This page lists the places where a program can still tell
the difference, each with an example and the reason it stays.

## Error handling

### A cleanup's failure under a body failure that is no string

When a function that owns affine values fails, its owners are destroyed on
the way out. If a destructor raises too, the native runtime keeps the body's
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
error that was unwinding. The Rust VM wraps both in a table,
`{primary = ..., suppressed = {...}}`, that prints as the string form does.
The native runtime cannot make the function that table would print through
when it lands the error, so it keeps the failure the program raised, which
is the one it is most likely to test for.

### Messages that do not name the variable

Lua adds the variable a failed operation read to its message, such as
`attempt to call a nil value (method 'missing')` or `attempt to index a nil
value (global 'config')`. The native runtime's message stops before the
parenthesis:

```lua
local ok, problem = pcall(function()
    local box = {}
    return box:missing()
end)
-- problem ends "attempt to call a nil value"
```

Lua finds that name by reading the bytecode around the failed instruction.
The native runtime keeps no such description of its instructions, so a
message names only the kind of value. Match a message by its prefix rather
than by the whole text.

## Control flow

### goto

The native runtime admits a `goto` only to a label that ends the body of a
loop enclosing it: the `continue` that Lua programs write as
`goto continue`. The loop may be an outer one, so a `goto` can leave an inner
loop for the next iteration of the loop around it:

```lua
for _, row in ipairs({{1, 2}, {3, 4}}) do
    for _, cell in ipairs(row) do
        if cell == 2 then
            goto nextrow
        end
    end
    ::nextrow::
end
```

A `goto` to any other label, backward or forward within a block, fails to
compile. The compiler builds each loop with one entry and fixed exits, and
a `goto` to the end of a loop body is one of those exits. A jump to any
other place in a function is not.

## Environments

### A chunk's `_ENV` can be read, not rebound

A chunk `load` compiles reads and writes its globals in the environment it
was given, and `_ENV` names that table. Declaring or assigning `_ENV` does
not move the chunk's globals to another table, as it does in Lua:

```lua
local chunk = load("local _ENV = {y = 7}; return y", "=chunk", "t", {y = 1})
print(chunk())   -- 1 here; Lua prints 7
```

The native runtime resolves each global to the chunk's environment when it
compiles the chunk, not through whichever `_ENV` is in scope where the name
is read.

### `pcall` and `xpcall` without an environment entry

A call of `pcall` or `xpcall` in a chunk given an environment is Lua's own,
even when that environment holds no such function, where Lua raises
`attempt to call a nil value`. The native runtime builds a protected call
around the function it is given while it compiles the chunk.

## The debug library

The native runtime provides `debug.getinfo` and `debug.traceback`. The rest of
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
print(debug.traceback(co, "where"))   -- "where\nstack traceback:"
```

`debug.getinfo` refuses a thread argument for the same reason.

## Garbage collection

The collector treats every register of a running function as a root, the
temporaries an expression already finished with included, until the
function stores something else there or returns. The native runtime gives
each temporary a register of its own more often than Lua does, so a value
that only such a temporary still holds can survive a collection that Lua's
next call would have let it through:

```lua
local weak = setmetatable({}, {__mode = "k"})
weak[{}] = true
assert(next(weak) ~= nil)       -- next's key stays in a temporary
collectgarbage("collect")
print(next(weak) == nil)        -- false here; Lua may print true
```

Lua makes no promise either way. A test that waits for a value to go asks
from a function of its own, whose registers end when it returns.

## Metatables

A table the native runtime attaches as a metatable is frozen from then on,
as `table.freeze` would freeze it: a store into it raises "attempt to modify
a readonly table", where Lua lets a program change a metatable while values
use it. A record's or class's method table is such a metatable, so its
methods cannot be replaced after its first value exists:

```lua
local Point = {}
Point.__index = Point
local p = setmetatable({}, Point)
Point.norm = function() end     -- raises here; Lua adds the method
```

Fill a metatable before the first `setmetatable` that uses it.

## Process handles

`io.popen` returns a full userdata that `io.type` names `"file"` while the
process runs and `"closed file"` once `close` has waited for it, as Lua's
does. Its `tostring` names the child instead of an address: `file (process
PID)` while it runs, where Lua prints `file (0x...)`, and `file (closed)`
after, as Lua does:

```lua
local p = io.popen("true")
print(type(p), io.type(p))      -- userdata  file
print(tostring(p))              -- file (process 4242); Lua: file (0x...)
p:close()
print(io.type(p), tostring(p))  -- closed file  file (closed)
```

The name says which child the handle runs, which an address doesn't.

`communicate`, which Lua's handles don't have, waits for the process to
end and closes the handle's streams, but leaves the handle itself open.
After it, the native runtime's `io.type` already says `"closed file"`,
while `tostring` still names the process and `close` still works: it
returns at once, with how the process ended.

Outside the native runtime, the `io` library's process handle is a full
userdata only on a host that has `newproxy`; on any other host it is a
table. There `io.type` names it `"file"` until `close`, even after
`communicate`.

## Structs

A struct is a value in C layout: an instance is its bytes, which is what a C
function or the GPU is given. Beside the bytes the native runtime keeps a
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
type reads its fields at their offsets and never looks at the id. Where the
Rust VM's structs (LuaJIT FFI cdata) behave differently:

- Lua reads and writes a scalar field by name: a number, an integer or a
  boolean. A nested struct, a fixed array, a vector, a pointer or a bitfield
  field raises when Lua names it; typed code reaches each at its offset.
- Calling a struct from Lua (`Vec(3, 4)`) fills its fields by position, or
  runs the constructor whose arity admits the arguments. Two constructors of
  the same arity are not told apart by their parameter types: the first
  declared runs.
- `getmetatable` of a struct answers the table its declaration gives its
  instances, where LuaJIT answers `"ffi"`.
- Bytes that reach a program without a struct's type, such as storage cast
  from a raw pointer, carry no type id: `is` answers false for them, and Lua
  cannot name their fields.
- The id is the process's own: a declaration gets the next one the first time
  the process names it, by the key the checker gives the declaration (its
  module and its place there), which is what stays the same from one build to
  the next. A module run twice in one process with a changed struct layout
  keeps one id for both, so `is` answers true for values of either, and Lua
  reads them through the later layout. The Rust VM refuses the second
  declaration as a conflicting native struct declaration.
