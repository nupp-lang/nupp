# Compiling source at run time

The `compiler` module compiles Nupp while a program runs. Use it for plugins,
formulas and templates whose text the program receives as it runs. Source goes
through the checker a build uses, so a mistake is a diagnostic with a place in
the source and never a surprise halfway through a run.

```nupp
const interfaces = compiler.imports<{i: integer}>()
local unit, err = compiler.compile<integer>("10 + i", "sum", interfaces)
if not unit then
    print(err)
    return
end
assert(unit:run({i = 32}) == 42)
```

`compiler.compile<T>` takes the text, a name for diagnostics and stack traces, and
the types of the imports. `compiler.load<T>` takes a file's path in place of the
first two. Both return a unit, or `nil` and a `CompileError`.

## What a source can be

- An expression, such as `10 + i`.
- Statements that end in a `return`.
- A module, whose exports are the value. They are read-only, so ask for
  `{@readonly area: function(integer, integer): integer}` rather than a table the
  program could write to.

The value must be a `T`. Without a type argument, the unit gives `unknown`, which
the caller narrows before using.

## Imports

`compiler.imports<{name: type}>()` declares what the source may be given. Each
field is a constant in the source. The type of `unit:run`'s argument is the same
one, so the caller's own values are checked when the program is built. A value
that got past that check through `any` is refused as `run` starts, before any of
the source runs:

```text
cannot run the unit: import i must be integer, but it is string
```

Every field and every entry of an array or map is looked at, so a large table
costs a walk on each run. An instance of the declared record is not walked,
because its fields were checked when it was made. A function is only checked to
be one, since its value does not show its signature.

The source also sees the language's own globals and the standard library. It does
not see the program's globals or its modules. Pass those as imports.

This does not make hostile source safe to run. The standard library reaches files
and the network.

## Running

Compiling runs nothing. Each `unit:run` starts a fresh instance with its own
state, so one unit can be compiled once and run many times. What the source
raises, `run` raises.

## Errors

A `CompileError` prints as the report `nupp check` gives. `err.diagnostics` is the
list, and `err.diagnostics:position(diagnostic.span)` gives a line and column.
Warnings of a source that did compile are in `unit.diagnostics`.

`assert(compiler.compile<integer>(...))` raises the `CompileError` itself, so code
that catches it can still read each diagnostic.

Three failures have no place in the source: a file that cannot be read
(`NUPP6006`), one the process has no permission to read (`NUPP6007`), and a program
packaged without the compiler (`NUPP6005`).

## Packaging

A binary whose code uses this module carries the compiler and the standard
library's sources, and needs no Nupp installation to compile with. A binary that
does not use it carries neither. The build fails, naming the module, if part of the
compiler can't be carried.

To leave the compiler out of a program that uses this module, build it with
`--without compiler`, or put `without = {"compiler"}` in its target. Every source
then fails with `NUPP6005`.

Call the functions by name. Each reads its types where the call is written, so
one called through another value raises an error.
