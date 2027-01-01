# Converting the tests off `require`

Temporary: delete this directory before the branch lands.

Both scripts were written and run without a machine to run the suites on. The
converted tests in this branch are their output, formatted, and unrun. Run each
changed suite and fix what fails on this branch.

## The scripts

Run from the repository root with `python3 -I`. Without `-w` a script only
counts; with `-w` it writes. Both can be run again: they skip what is already
converted.

- `tconv.py [-w]` works on the code of a test file, outside string literals.
  1. `local loader: any = require` (the alias 500 suites call modules through)
     becomes `local loader: any = loading.image`, with
     `import nupp.internal.loading` added after the file's last import.
  2. Every other `require` in code becomes `loading.image`. A types-only
     destructure, `local {type T} = require("m")`, becomes `import m.{T}`.
     `require = ...` as a table key is left.
  It writes what it could not place to `tleft.txt`.
- `tprog.py [-w]` works on test programs written as string literals. A load at
  the top level of a program becomes an import and no line moves:
  - `local A = require("m.leaf")` becomes `import m.leaf`, and, where `A` is not
    `leaf`, `local A = leaf` on the same line.
  - `local {type T, type U} = require("m")` becomes `import m.{T, U}`.
  - `local {f} = require("m.leaf")` becomes `import m.leaf local f = leaf.f`.
  Every import has to precede every other statement. So for a run of loads at the
  head of a program the `local A = leaf` parts go on the line of the last one,
  and a load further down leaves `local A = leaf` where it was and puts its
  import in front of the program's first statement.

## What was left for a person

- `tests/stdlib/nupp/loadingtest.nupp`: it has its own name `loading`, so rule 1
  was not applied.
- In program strings: loads inside functions, names computed with a format
  (`require("%s")`), `require("m").member`, destructures that rename or mix
  types and values, and modules with no source (`coroutine`, `ffi`, `jit`,
  `bit`, `utf8`). `git grep -n 'require(' -- 'tests/*.nupp' 'bench/*.nupp'`
  lists them.
- The 74 suites written in Lua are not converted. They are deleted with the Lua
  parser.

## What a failure usually means

- **NUPP2008, a name is already an import's.** An import binds the module's last
  path part for the whole file, and a local or parameter anywhere in it may not
  share that name. Rename the local, or where the program has a module's type
  only, import the type in braces, which binds no module name.
- **An import after a statement.** A program assembled from several string
  literals was treated one literal at a time, so an import can land after a
  statement of an earlier literal. Move the import to the first literal.
- **An expected column moved.** `import m local A = m` is longer or shorter than
  the load it replaced. Lines did not move; update the column.
- **An expected message about `require` or about an alias.** The test was about
  the old form. If it tests what a load by name does, write it with
  `loading.image`; if it tests the removed grammar, delete the case.
- **A module has no source.** `import` needs a module with a source in the
  project; a built-in one with none stays on `loading.image("name")`.
- **`unknown` or `any` where a type was expected.** Rule 2 turned a typed
  `local x = require("m")` in test code into a call that answers `any`. Replace
  it with `import m`.
- **A test that counts loads or checks load order.** An import loads when the
  file starts; a load inside a function did not. Keep those on `loading.image`.
