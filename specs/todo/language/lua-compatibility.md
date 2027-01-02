---
category: Language
---

# Lua compatibility

Nupp began as Lua and keeps Lua's names where they are right. This spec
says, for each piece of Lua that Nupp inherited, whether the rewritten
compiler and its library keep it, change it or leave it out. The
[language core](../../design/planning/rewrite-core/language-core.md) states
the resulting semantics; this spec owns the list and the work.

## Requirements

- R1. A Lua construct that stays means what it means in Lua, apart from
  positions counting from 0 and numbers having fixed widths.
- R2. A Lua construct whose Lua meaning is a trap is a compile error with a
  message that names the replacement. It never runs with a different meaning.
- R3. A Lua library function keeps its Lua name and is the one way to do its
  job. Its signature may be better than Lua's. No Nupp module beside it does
  the same job.
- R4. A Lua library function is left out only when keeping it would be wrong
  or unsafe, or when Lua itself has dropped it.
- R5. A name that is left out is refused by the new compiler, in source and
  in its own implementation.
- R6. A function keeps its name when its positions move to 0.
- R7. Nothing here is added to the old compiler under `src/nupp/compiler`.

## Design

### The rule for the library

The Lua builtin is the good API. `io.popen` starts a process and returns an
`io.Process`; there is no public process module with a second way to start
one. `os.tmpname` creates a temporary file and returns its name; the files
module has no `mktemp` beside it. Where Lua's signature is weak, the Nupp
function under the same name has a better one, and a wrong use of the old
shape is a type error.

A function goes only when it can't be made right. "Something else does the
same job" is not a reason, so `string.len` stays beside `#s`.

### Conditions and operators

| Lua | Nupp |
| --- | --- |
| Any value in a condition, `nil` and `false` being false | A condition is a `boolean` or an optional. An optional passes when it isn't `nil`; a `boolean?` passes only when it is `true`. Anything else is refused |
| `a and b`, `a or b` return an operand | Same |
| `c and a or b` as a ternary | A compile error when the type of `a` is a boolean or an optional, where it can give `b` for a true `c`. The fix is the [`if` expression](if-expressions.md). Legal otherwise |
| `..` converts numbers | Accepts strings, integers and floats. Anything else is refused |
| `^` on any number | Floats only. `math.<width>.pow` raises an integer |
| `>>` | Logical. `~>>` is arithmetic. A count at or past the width gives 0 for `<<` and `>>` and the sign fill for `~>>` (0, or -1 for a negative value). A negative count traps |
| `//`, `%` | Kept on integers and floats |
| Operator metamethods for every operator | Methods for `+`, `-`, `*`, `/` and unary `-` only. `%`, `^`, `//`, `..`, the shifts and the bitwise operators always mean numbers or strings |
| The right operand's metamethod as a fallback | The left operand's type alone decides. `2 * v` is an error that says to write `v * 2` |

`Bitset`, `HashSet` and `SortedSet` use `|`, `&` and `-` as set operations
today. They get `union`, `intersection` and `difference` methods.

### Statements and functions

| Lua | Nupp |
| --- | --- |
| `goto` and labels | Left out. `break` and `continue` cover the uses |
| Assigning to the variable of a numeric `for` | Refused. The variable is read only |
| `for a, b in f, state, control, closing` | `for a, b in f`, where `f` is `(): (A?, B?)` or a value with `__iter`. No state, control or closing value |
| Every call in return position is a tail call | An ordinary call. `@tail return f(x)` asks for a jump and is a compile error where one is impossible |
| `...` read through `select` and `table.pack` | A named pack, `...args: T`, read as `args[i]`, `#args` and `args.n`. A bare `...` can only be passed on |
| Assigning to an undeclared name makes a global | Left out. There are no user globals, and `global` stays reserved for the prelude |
| `_G`, `_ENV`, `setfenv`, `getfenv` | Left out. Names resolve at compile time, so there is no table of globals |

### Collections

A collection can hold `nil`. Assignment always stores: `m[k] = nil` stores
`nil` in a `Map<K, V?>` and is a compile error in a `Map<K, V>`, with a fix
that writes `table.remove(m, k)`. Only `table.remove` takes an entry out,
and `table.contains` tells a stored `nil` from a missing key. `ipairs` over
an `Array<T?>` visits its whole length.

The method protocol gains `__insert(self, key: K, value: V)` and
`__remove(self, key: K): V?`. `table.insert`, `table.remove` and
`table.unpack` are free functions over the protocol. `table.move(source,
first, last, target, destination?)` is a plain function over values that
coerce to `Span<T>`: it copies a block, handles overlap, and is a compile
error for any other type. There is no `__move`; a type that wants its own
block copy offers a method.

One library `WeakMap<K, V>` covers caches keyed by an object. There is no
`__mode` and no other weak table.

### Library

| Function | Nupp |
| --- | --- |
| `type(value)` | Kept. Returns the value's type as a `Type` value, which compares with `==` and works as a map key. Comparing it with a string is a compile error that points to `is` |
| `math.type` | Left out. Its answers, "integer" and "float", say nothing with fixed widths |
| `error(message, level)`, `error(object)` | `error(message)` only |
| `string.sub`, `string.byte`, `table.insert`, `table.remove`, `table.unpack` | Kept, from 0 |
| `string.char` | Kept. Each argument is a byte from 0 to 127. A constant above that is a compile error that points to `utf8.char` or `bytes`, and a computed one traps |
| `string.len` | Kept. The byte length, as `#s` |
| `string.pack`, `string.unpack`, `string.packsize` | Never added. `bytes` covers binary layouts |
| `table.pack` | Left out. A named pack is the packed form |
| `math.floor`, `math.ceil` | Return `i64` and trap when the result does not fit |
| `math.tointeger` | Kept. Returns `i64?` |
| `math.deg`, `math.rad`, `math.modf`, `math.frexp`, `math.ldexp` | Kept, as in Lua 5.5, with real implementations. `modf` returns `(f64, f64)` |
| `math.atan2`, `math.pow`, `math.cosh`, `math.sinh`, `math.tanh` | Left out, as in Lua since 5.3. `math.atan(y, x)` and `x ^ y` replace the first two |
| `coroutine.resume` | Returns the yielded values with no leading boolean. A panic inside the coroutine reaches the resumer |
| `io` and `os` | Ordinary globals, as in Lua. Nothing is handed in |
| `io.popen(command, options?)` | Kept. Takes a string or an array of arguments and returns an `io.Process` with `stdin`, `stdout`, `stderr` and a wait that gives the exit. The process module stays internal |
| `os.execute` | Kept. Runs a command and waits, on the same code as `io.popen` |
| `os.tmpname` | Kept. Creates the file and returns its name. The files module's `mktemp` goes; `mktempdir` stays |
| `io.close`, `io.tmpfile` | Kept |
| `io.input`, `io.output` | Left out. They repoint hidden global state. `io.stdin`, `io.stdout` and `io.stderr` name the standard streams, and `io.open` any other file |
| `io.type` | Left out. The checker knows whether a value is a file |
| `os.difftime` | Left out. `b - a`, or `os.monotonic()` for elapsed time |

Names that an earlier decision already took out, and that the new compiler
refuses under R5: `require`, `package`, `pcall`, `xpcall`, `next`, `warn`,
`load`, `loadfile`, `dofile`, `select`, `collectgarbage`, `setmetatable`,
`getmetatable`, the `raw*` functions, `@private` and loading a `.lua` file.

### Open questions

These are proposed and not yet settled. No task below builds them.

- `tonumber(text, base?)` kept, with its result type taken from where it is
  used (`local n: i64? = tonumber(text)`) and `nil` when the text isn't a
  number of that type. The earlier answer left `tonumber` out for
  `math.<width>.parse`.
- `string.reverse` kept, reversing by code point so the result is always
  valid UTF-8.
- `as` out of `any` checked at run time, trapping on a mismatch.
- `table.sort` stable, unlike Lua's, with a faster unstable algorithm where
  ties can't be seen.
- The format of `file:read` required to be a literal or an integer count, so
  the compiler picks the operation. `"n"` typed by use like `tonumber`.

### What was measured

Counts are text matches from 1 January 2027 on `e85bab68`, outside both
compilers unless a row says otherwise. Nothing was built to get them.

| Construct | Kept code | Tests |
| --- | ---: | ---: |
| `type(x) == "..."` under `src` | 958 | |
| `string.char` | 138 | 207 |
| `string.len` | 25 | 32 |
| `table.move` | 13 | 37 |
| `goto` | | 188 |
| `m[k] = nil` | 269 | |
| `for ... in f, s` with a state value | 221 | |

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_lua_compat_language["lua-compat-language Language rules in the new compiler"]
    lua_compat_refused_names["lua-compat-refused-names Refuse the names that are left out (R5)"]
    lua_compat_conditions["lua-compat-conditions Conditions and the ternary idiom (R1, R2)"]
    lua_compat_operators["lua-compat-operators Operators and their methods (R1, R2)"]
    lua_compat_statements["lua-compat-statements Loops, tail calls and packs (R1, R2)"]
    lua_compat_collections["lua-compat-collections Collections that hold nil (R2)"]
    lua_compat_type_value["lua-compat-type-value type returns a Type value (R2, R3)"]
  end
  subgraph phase_lua_compat_library["lua-compat-library Library under Lua's names"]
    lua_compat_table["lua-compat-table Table functions over the protocol (R3, R6)"]
    lua_compat_strings["lua-compat-strings String functions (R3, R4, R6)"]
    lua_compat_math["lua-compat-math Math functions (R3, R4)"]
    lua_compat_io["lua-compat-io Processes, files and streams (R3, R4)"]
    lua_compat_sets["lua-compat-sets Named set operations (R2)"]
  end
  lua_compat_refused_names --> lua_compat_conditions
  lua_compat_conditions --> lua_compat_operators
  lua_compat_operators --> lua_compat_statements
  lua_compat_statements --> lua_compat_collections
  lua_compat_collections --> lua_compat_type_value
  lua_compat_type_value --> lua_compat_table
  lua_compat_table --> lua_compat_strings
  lua_compat_strings --> lua_compat_math
  lua_compat_math --> lua_compat_io
  lua_compat_io --> lua_compat_sets
```
<!-- /task-graph -->

## Tasks

- [ ] `lua-compat-language` Language rules in the new compiler (**PHASE**)
  - [x] `lua-compat-refused-names` Refuse the names that are left out (R5)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - Every name in the design's list of refused names, with `goto`, labels,
      `_G`, `_ENV`, `setfenv`, `getfenv`, `math.type`, `table.pack`,
      `io.input`, `io.output`, `io.type` and `os.difftime`, is refused by
      `src/compiler/edit` with a message naming the replacement, in
      in-process tests.
    - A check over `src/compiler/edit` finds none of those names in its own
      source.
  - [ ] `lua-compat-conditions` Conditions and the ternary idiom (R1, R2)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - A condition whose type is neither `boolean` nor an optional is refused,
      and a `boolean?` passes only when `true`.
    - `c and a or b` is refused exactly when the type of `a` is a boolean or
      an optional, and compiles to Lua's meaning otherwise.
  - [ ] `lua-compat-operators` Operators and their methods (R1, R2)
    - Door: one-way: removes operator methods that packages outside this repository can declare.
    - `..` accepts strings, integers and floats and refuses the rest.
    - `^` is refused on integers; `>>` and `~>>` shift as the design says,
      with tests at the width and for a negative count.
    - A declaration of an operator method other than `__add`, `__sub`,
      `__mul`, `__div` and `__unm` is refused, and `2 * v` is refused where
      only `v` has `__mul`.
  - [ ] `lua-compat-statements` Loops, tail calls and packs (R1, R2)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - Assigning to a numeric `for` variable is refused.
    - `for a, b in f` runs a function of type `(): (A?, B?)`, and a loop
      header with a state, control or closing value is refused.
    - `@tail return f(x)` compiles to a jump and is refused where it can't.
    - `...args: T` gives `args[i]`, `#args` and `args.n`; a bare `...` is
      refused anywhere but a call's last argument.
  - [ ] `lua-compat-collections` Collections that hold nil (R2)
    - Door: one-way: `m[k] = nil` stops removing, which changes what stored programs do.
    - `m[k] = nil` is refused on `Map<K, V>` with a fix to `table.remove`,
      and stores `nil` on `Map<K, V?>`.
    - `__insert` and `__remove` are bound from the declaration like the
      other protocol methods.
    - `ipairs` over an `Array<T?>` with a `nil` in the middle visits every
      index.
  - [ ] `lua-compat-type-value` `type` returns a `Type` value (R2, R3)
    - Door: one-way: changes the result type of a global function.
    - `type(value)` returns the `Type` of a value held as `any`, a union or
      an interface, and a constant where the type is known.
    - `i64`, `string` and the other primitives have `Type` values.
    - `type(x) == "string"` is refused with a fix to `x is string`.
- [ ] `lua-compat-library` Library under Lua's names (**PHASE**)
  - [ ] `lua-compat-table` Table functions over the protocol (R3, R6)
    - Door: one-way: changes exported function signatures.
    - `table.insert`, `table.remove` and `table.unpack` work from 0 on any
      type with the protocol methods, and `table.contains` exists.
    - `table.move` copies between spans, overlapping ones included, and is
      refused for a type that doesn't coerce to `Span<T>`.
    - `WeakMap<K, V>` exists and no other weak table does.
  - [ ] `lua-compat-strings` String functions (R3, R4, R6)
    - Door: one-way: changes exported function signatures.
    - `string.char` refuses a constant above 127, traps on a computed one and
      folds constant arguments to a literal.
    - `string.len` returns the byte length.
  - [ ] `lua-compat-math` Math functions (R3, R4)
    - Door: one-way: adds and removes exported functions.
    - `math.deg`, `rad`, `modf`, `frexp` and `ldexp` have implementations and
      tests; `math.floor` and `math.ceil` return `i64` and trap out of range;
      `math.tointeger` returns `i64?`.
  - [ ] `lua-compat-io` Processes, files and streams (R3, R4)
    - Door: one-way: removes exported functions.
    - `io.popen` returns an `io.Process` for a string and for an argument
      array, and `os.execute` runs on the same code.
    - `os.tmpname` creates the file it names, and the files module does not
      export `mktemp`.
    - `coroutine.resume` returns the yielded values alone, and a panic in the
      coroutine reaches the resumer.
  - [ ] `lua-compat-sets` Named set operations (R2)
    - Door: one-way: removes operators from exported types.
    - `Bitset`, `HashSet` and `SortedSet` have `union`, `intersection` and
      `difference`, and no caller uses `|`, `&` or `-` on them.
