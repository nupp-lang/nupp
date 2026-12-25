---
order: 50
---

# Nupp syntax

Use `local` to bind a name and `for` to iterate over values. The compiler
infers the types of `prices` and `total` from their initial values.

```nupp
local prices = {10, 20, 30}
local total = 0
for _, price in ipairs(prices) do
    total += price
end
```

## Expressions and statements

### Bit and arithmetic operators

The bit operators are `&`, `|`, `~`, `<<`, `>>`, and the arithmetic right shift
`~>>`. Floor division is `//`.

```nupp
local flags = 0xf0
local mask = flags & 0xff
local high = mask ~>> 4
local half = mask // 2
```

Compound assignment covers `+=`, `-=`, `*=`, `/=`, `%=`, `//=`, `..=`, `&=`,
`|=`, `<<=`, `>>=`, `~>>=`, and `??=`.

```nupp
local total = 0
total += 1
total *= 2
total //= 3
```

### One spelling per operator

Logic is written `not`, `and` and `or`, and inequality `~=`. The C spellings
`!`, `&&`, `||` and `!=` are syntax errors in a `.nupp` file, each with the word
as its fix; `||` still opens a short function with no parameters, `|| -> e`. The
ternary `c ? a : b` chooses between two expressions. `~=` means inequality
everywhere, so exclusive-or assignment is written `x = x ~ y`; LuaJIT's
`x ~= y` statement is `.lua` only.

```nupp
local loaded, failed = true, false
local ready = loaded and not failed
local mode = ready ? "run" : "wait"
```

### Strings and calls

A string is written in double quotes, or as a long bracket `[[...]]`, or as a
backtick interpolated string. A single-quoted string is a syntax error whose fix
writes the same bytes in double quotes.

Call arguments are always parenthesized: `f({x = 1})` and `f("text")`, never
`f{x = 1}` or `f"text"`. The `(` starts on the callee's line. A `(` that begins
a line starts a new statement rather than calling whatever the line before
ended with.

### Optional values

Safe navigation `?.` stops a member chain at the first `nil`, and `??`
supplies a fallback for one. `obj?.:m()` calls a method on a receiver that may
be `nil`. A method call never tests whether the method exists: the receiver's
type says so, and LuaJIT's `obj:m?.()` is `.lua` only.

```nupp
local record Profile
    name: string
end

local record User
    profile: Profile?
    port: integer?
end

local function describe(user: User?): string
    local name = user?.profile?.name
    return `${name ?? "anonymous"}:${user?.port ?? 8080}`
end
```

`??=` assigns only when the target is `nil`.

```nupp:fragment
local function fill(user: User): nil
    user.port ??= 8080
end
```

### Bindings and control flow

`const` binds a name that cannot be reassigned, and `|params| -> expression`
writes a function as the expression it is.

```nupp
const LIMIT = 100
local double = |n| -> n * 2
```

`continue` skips the rest of one iteration.

```nupp
for _, x in ipairs({1, 2, 3}) do
    if x == 2 then
        continue
    end
    print(x)
end
```

`or return`, `or break` and `or continue` leave when an expression's first
result is falsy, and are that result when it is not.

```nupp:fragment
local text = reader:read(4096) or return
```

See [exit-suffixes.md](exit-suffixes.md) for what the operand must look like and
what `or return` forwards.

### Counting loops

`for i in range(n)` counts from 0 to `n - 1`, and runs no iteration when `n` is
zero or less. It compiles to the numeric loop `for i = 0, n - 1`, so it costs
nothing more:

```nupp
for i in range(3) do
    print(i)   --> 0, 1, 2
end
```

The count is read once before the loop starts. `range` is not a
function: it means this only as the whole header of a `for`, and a variable
named `range` that is in scope is used instead. `for i = first, last` still
includes both of its bounds.

### One declaration per scope

A scope declares a name once, so a search for the name finds one declaration.
A second `local` of it in the same block is an error, as is one in a function's
body that repeats a parameter:

```nupp:fragment
local size = 1
local size = size * 2   -- NUPP2159
```

Assign to the variable, or give the new value its own name. An inner block may
still declare a name that an outer block holds, and `_` may be declared any
number of times.

### Comparing a negated value

`not` applies before a comparison, so Lua reads `not a == b` as `(not a) == b`.
A `.nupp` file refuses it and asks for the parentheses that say which is meant:

```nupp:fragment
if not (a == b) then   -- a and b differ
    retry()
end
```

The same goes for `~=`, `<`, `<=`, `>`, `>=` and `is`.

### Numerals and named varargs

Underscores separate digits, the `LL` and `ULL` suffixes make a 64-bit
integer, the `i` suffix an imaginary number, and a named vararg parameter collects the call's extra arguments into a
table carrying their count as `n`.

```nupp
local big = 1_000_000
local wide = 1LL

local function count(...items)
    return items.n
end
```

### Interpolated strings

A backtick-quoted string interpolates each `${expr}` it holds through
`tostring`.

```nupp
local user = "ada"
local greeting = `hello ${user}, you have ${1 + 1} messages`
```

### Dedent blocks

`dedent` before a long string strips the indentation its lines share, so a
block of text can be indented with the code around it. An own-line closing
`]]` supplies the margin; an inline closing delimiter uses the longest
indentation every nonblank line has in common. Ordinary `[[...]]` strings stay
exact strings.

```nupp
local function usage(): string
    return dedent [[
        nupp check [FILE...]
          --json     print diagnostics as JSON
        ]]
end
```

```text [usage()]
nupp check [FILE...]
  --json     print diagnostics as JSON
```

### Const tables

`const M.field = value` initializes an immutable field. Inside a fresh table
constructor, `const name = value` does the same for one named slot.

```nupp
local M = {}
const M.version = "1.0"
```

`const ...` before an outer field declaration applies immutability recursively
to the new table graph:

```nupp
local M = {}
const ... M.settings = {name = "nupp", nested = {count = 0}}
```

The checker rejects later writes through those paths. Plain `const M.field`
remains shallow: inner fields stay mutable unless they are themselves declared
`const`.

## Types and declarations

Write type information alongside the code it describes. The
[grammar](../../reference/grammar.md) lists the complete syntax.

### Annotations and aliases

A name, parameter, or result takes a type after a colon. `type` names one,
including a union of other types or of string literals.

```nupp
local type Id = uint32
local type Color = "red" | "green" | "blue"

local function tint(id: Id, color: Color): string
    return `${id}:${color}`
end
```

### Declaration kinds

A `record` is a nominal table with named fields.

```nupp
local record Point
    x: number
    y: number
end
```

A `struct` is the same declaration with a fixed reifiable C layout.

```nupp
local struct Vec2
    x: float
    y: float
end
```

An `interface` is a contract that erases: a type satisfies it structurally, or
claims it with `is`.

```nupp
local interface Named
    name: string
end
```

See [records.md](types/records-and-structs.md) for the difference between the
first two, and [interfaces.md](types/interfaces.md) for what
satisfying the third takes.

### Generics and predicates

Angle brackets after a declaration's name introduce type parameters, and a
`v is T` result declares that a function's `true` narrows its argument.

```nupp
local record Point
    x: number
    y: number
end

local function first<T>(xs: {T}, fallback: T): T
    return xs[1] ?? fallback
end

local function ispoint(v: any): v is Point
    return type(v) == "table"
end
```

### C declarations

`cdef` declares a C type or function the FFI loads at run time.

```nupp
cdef struct timeval
    tv_sec: int64
    tv_usec: int64
end

cdef function usleep(usec: uint32): int32
```

### Ownership

A function returning `affine(T, cleanup)` hands back a value carrying a cleanup
obligation, and an ordinary local discharges it at the end of its scope.

```nupp
local record File
    closed: boolean
end

local function close(takes file: File): nil
    file.closed = true
end

local function open(): affine(File, close)
    return File(closed = false)
end

local function readonce(): nil
    local file = open()
    print(file.closed)
end
```

`@unsafe` marks operations whose validity the author must establish. It can
cover an expression, a statement, or a `do` block. See
[annotations](annotations.md#unsafe-operations) for its boundaries
and [ownership](../runtime/ownership/index.md#unsafe-representation-boundaries)
for the obligations that remain checked.

### Assertions and tests

`as` asserts a type without checking it, and `is` tests one at run time. The
test is the only one of the two that emits code.

```nupp
local record Point
    x: number
    y: number
end

local function widen(v: any): number
    local n = v as number
    if v is Point then
        return v.x
    end
    return n
end
```

### Do expressions

`do ... yield value ... end` evaluates statements and produces one value.
Locals stay in the block, and `yield` exits the nearest do expression.

```nupp:fragment
local value = do
    local computed = calculate()
    yield computed
end
```

See [do-expressions.md](do-expressions.md) for conditional evaluation and exits.

### Switch expressions

`switch selector do` dispatches in order and produces a value.

```nupp
local function label(status: integer): string
    return switch status do
        case 200 -> "ok"
        case 301, 302 -> "redirect"
        else -> "other"
    end
end
```

See [switch-expressions.md](switch-expressions.md) for arms, type binding,
destructuring, and block-arm `yield`.

### Type syntax

Types are built from a fixed set of forms.

| Form | Means |
| --- | --- |
| `T?` | T or nil |
| `T*` | pointer to T |
| `T*?` | pointer that may be NULL |
| `T[4]`, `T[?]` | C array, zero-based |
| `{T}` | Array, one-based in [edition 1](../projects/build.md#editions) |
| `{T, U}` | tuple |
| `{[K]: V}` | map |
| `{x: T, y: U}` | inline shape |
| `A \| B` | union |
| `const T` | read-only view |
| `function(A): B` | function type |
| `Box<T>` | generic application |
| `self` | the receiver, inside a declaration |

::: seealso
- [type-system/overview.md](types/index.md) for what the checker
  does with these forms
- [annotations.md](annotations.md) for the `@` annotations that
  decorate a declaration
- [grammar.md](../../reference/grammar.md) for the normative production of every
  form on this page
:::

## Reserved words

Besides Lua's keywords, a `.nupp` file reserves `continue`, `export`, `global`,
`interface`, `sealed`, `struct` and `switch`. A reserved word is never a name:
not a variable, a parameter, a field after `.` or `:`, or a table key written
`word = value`. Write such a key as `["struct"] = value` and read it as
`t["struct"]`. `global` declarations were removed; a module shares a declaration
with `export`, and another file reads it through `require`.

The remaining introducers stay contextual: `type`, `record`, `const`, `cdef`,
`from`, `module`, `as`, `is`, `comptime`, `metamethod`, `takes`, `borrows`,
`exclusive`, `retains`, `releases`, `out`, `case`, `where` and `yield` are
ordinary names wherever a declaration cannot start.

```nupp
local record = 5
print(type(record))
local with = "ok"
```

A `.lua` file keeps Lua's grammar: none of these rules apply to it.

## Compatibility with Lua

When migrating a legacy `.lua` file, check for ambiguity. The `.nupp` parser
recognizes declarations and the checker validates their uses. For runtime
differences, see [Differences from Lua](lua-differences.md).

Lua reads

```lua
local type Alias = 5
```

as the two adjacent statements `local type` and `Alias = 5`, while Nupp reads
it as a type alias. Put a newline or a semicolon after `type` to select the Lua
meaning:

```lua
local type
Alias = 5
```

Moving a file from `.lua` to `.nupp` also brings in the rules above: double
quotes, parenthesized call arguments, one spelling per operator and the reserved
words. Each refusal carries a fix that `nupp check --json` reports.

### Builtin functions

`table.new`, `table.clear` and `table.clone` are available directly.
A local named `table` shadows the standard library.

```nupp
local buffer = table.new(64, 0)
local copy = table.clone(buffer)
table.clear(buffer)
```

`table.clone` copies one level: the keys the table holds directly, plus its
metatable. A value that is itself a table stays shared, and `__index` is not
consulted, so the copy holds what `next` would have walked and inherits the
rest the same way the original did.
