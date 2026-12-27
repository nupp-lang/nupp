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

A task that runs a source, or a function it returned, can be cancelled as any
other can. The source stops at its next checkpoint and `run` gives no value. The unit can
still be run again.

## Saving

`nupp.snapshot` keeps what a unit made: a function it returned is saved with
its state, and a coroutine paused in one goes on from the same place once restored.
A coroutine can also be saved while a source is paused in the middle of `run`. Each
restored instance has its own state.

A `Unit` can be saved too. The save names its source by a digest and does not hold
its code, so the program that loads the save must compile the same source, under the
same name and with the same imports, before it calls `run`:

```text
cannot run the unit: this program has not compiled its source
```

A module the program loads with `require` runs once, so it has one state. If a
coroutine was saved while such a module was still loading, the save can be restored
only while the module isn't loaded. Going back to that save after the module has
finished loading fails:

```text
snapshot: module 'NAME' is already loaded
```

A function or a paused coroutine can be restored only in the process that saved it. A
save identifies code by everything the program compiled since it started, so another
process refuses it with `snapshot: function/compiler digest changed`.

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
