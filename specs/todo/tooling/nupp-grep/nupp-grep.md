---
category: Tooling
---

# Search by name

`nupp grep NAME` finds a definition and every use of it, by the types the
compiler already knows. Plain text search can't tell `File.close` from
another type's `close`, and `file:close()` doesn't say which one it calls.

```text
$ nupp grep File.close
src/app/file.nupp:14    function File.close(takes self): nil

src/app/load.nupp:31    file:close()
src/app/save.nupp:58    file:close()

through an interface:
src/app/pool.nupp:22    item:close()    Closeable.close
```

## Requirements

- R1. `nupp grep NAME` prints where `NAME` is defined, then every use of it.
  A use is a call or any other reference, such as a function passed as a
  value.
- R2. `NAME` can be a bare name, or qualified by its type, its module or
  both, as in `close`, `File.close` and `app.file.File.close`. It names a
  function, method, field, type, constant or module, exported or not.
- R3. A call through an interface that a method implements is listed apart
  from the calls known to reach that method, with the interface's name.
- R4. `*` matches any part of a name, as in `nupp grep '*lower*'`, and lists
  the matching definitions without their uses.
- R5. `--show` prints the whole definition with its doc comment.
  `--callers` lists the functions that call it, each once.
- R6. `--json` prints the same results in a stable form, and `--schema`
  prints its JSON Schema.
- R7. A file with errors is still searched, and the output names each file
  whose uses may be incomplete.
- R8. Finding definitions, `*` patterns, `--show` and `--outline` read only
  the parsed source and never wait for a check. A search that also wants
  uses prints the definition at once and each use as it is found.
- R9. `--outline` prints a type's fields and the signature of each of its
  functions, or a module's exports, and marks an interface's defaults.
- R10. A full public name, such as `foo.gpu.install`, finds exactly that
  declaration, by the rules in
  [canonical names](../../language/canonical-names.md).
  `nupp lsp references --symbol NAME` gives the same answer.
- R11. The search is one function that returns data. The command, the
  language server and a later MCP tool all call it.

## Design

### What exists

`nupp lsp symbols` finds declarations by part of a name, and
`nupp lsp references` finds the uses of whatever is at a file, line and
column. An agent that knows only a name has to run both. Two gaps also show
up on a small file:

- `symbols` doesn't list a method written inside its record's block, nor a
  local record.
- `references` on a method doesn't list a call made through an interface.

`nupp grep` uses the same index and fixes the first gap in it, so
`nupp lsp symbols` and the editor's symbol search gain those names too.
Methods inside a block stay valid until
[methods move outside it](../../language/methods.md), and the index lists
both forms.

### Names

A qualified name matches from its end. `File.close` matches the `close` of
every type named `File`, in any module. When a name matches several
definitions, each one is printed with its own uses below it, and nothing is
guessed. More than ten matches print only the definitions, with a line that
says to qualify the name.

A bare name matches the last part exactly, so `close` finds every `close`
and not `closeAll`. Matching is case-sensitive. A name with no match exits
with status 1 and suggests the nearest names.

A declaration that a public module publishes from an internal one, as
`coroutine` does, prints its definition and its public name. A search for the
internal path gives the same result.

### Uses through another name

A bare `install()` inside `foo.gpu` is a use of `foo.gpu.install`. So is
`onReady()` after `const onReady = gpu.install`, and it is listed as going
through `onReady`. The search follows a `const`, or a `local` never assigned
again, that holds one declaration. Where a function is passed as an argument
or stored in a table, the search lists that place and stops.

### Calls through an interface

`item:close()`, where `item` is a `Closeable`, may reach `File.close`. The
checker knows only the interface. Listing it as a call to `File.close` would
be wrong, and leaving it out would hide it from someone about to change the
method. So it goes in its own group. Searching for `Closeable.close` lists
those calls first, then the methods that implement it.

A call on a value of type `any` can't be resolved. The output ends with the
number of such calls that use the same method name, and `--any` lists them.

### Output

Each line is a path from the project root, a line number and the source
line, so a terminal or an editor can open it. `--json` gives each result the
fields `name`, `kind`, `module`, `file`, `range` and `text`, and each use a
`relation`: `call`, `reference`, `local`, `interface` or `any`. A `local` use
also has `through`, the local's name. File and range have the
form the `nupp lsp` commands use.

`--show` prints the source from the doc comment to the end of the
declaration. With a type it prints the block. `--callers` prints one line for
each function that calls the name, with the number of calls. Neither follows
callers of callers.

### Scope and speed

The search covers the project's own sources, tests included. `--deps` adds
what the standard library and the packages the project uses export, and an
exported definition there is always found, since that is where a name often
leads. A private one is found only by its full name.

Only uses need types, so only they need a check. Everything else comes from
parsed source:

- A definition is looked up in the headers a check or an earlier search
  stored for each unchanged file.
- With nothing stored, the search first drops every file whose text doesn't
  contain the name, then parses the rest.

The parser reads about 1.7 MB a second on one core of an M1, over five large
files. This repository has 29 MB of `.nupp` source, so parsing all of it
would take about 17 seconds. `catalogModule` appears in 2 of its 2,527
files, and `close`, one of the most common names, in 631.

The targets on this repository, on that machine, are recorded and block
nothing:

| Search | Target |
| --- | --- |
| Definition, `--show` or `--outline`, headers stored | Under 1 second |
| The same with nothing stored, for a name in few files | Under 2 seconds |
| The same with nothing stored, for `close` | Under 5 seconds |

Uses are slower the first time. A first `nupp lsp symbols` with nothing
stored took 2 minutes 39 seconds here, nearly all of it checking. The search
checks the files that contain the name first, so uses start to appear
before the rest is done. The uses in each module are stored with its check,
so a later search checks only what an edit reached.

`--json` prints one document when the search ends. `--json-lines` prints
each result as it is found, for a caller that doesn't want to wait.

### MCP

The built-in MCP server isn't specified yet. When it is, its search tool
calls the function R11 names and returns the `--json` form. Nothing here
depends on it.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_grep_command["grep-command Search by name"]
    grep_index["grep-index List every declaration from parsed source (R2, R4, R8, R9)"]
    grep_uses["grep-uses Find uses, with calls through interfaces apart (R1, R3, R7, R8, R10, R11)"]
    grep_cli["grep-cli Add the command (R4, R5, R6, R9)"]
    grep_warm["grep-warm Keep uses with each module's check"]
  end
  grep_index --> grep_uses
  grep_uses --> grep_cli
  grep_cli --> grep_warm
```
<!-- /task-graph -->

## Tasks

- [ ] `grep-command` Search by name (**PHASE**)
  - [ ] `grep-index` List every declaration from parsed source (R2, R4, R8, R9)
    - Methods inside a block, static functions, fields, local types and
      re-exported names are each found by bare and qualified name, in
      in-process tests.
    - `nupp lsp symbols` lists the methods and local records it omits today.
    - An in-process test shows that a definition, a pattern and an outline
      check no module, and the time of each search in the design's table is
      recorded.
  - [x] `grep-uses` Find uses, with calls through interfaces apart (R1, R3, R7, R8, R10, R11)
    - One function takes a name and returns definitions and uses as data,
      each use with its relation, in in-process tests that cover a direct
      call, a bare call inside the module, a call through a local, a function passed as a value, a call through an interface, a
      call on `any` and a use through a re-export.
    - Two types with a method of the same name never share uses.
    - `foo.gpu.install` finds a bare `install()` inside `foo.gpu` and nothing
      that belongs to `bar.gpu.install`.
    - The definition arrives before any module is checked.
    - A project with one broken file returns the other files' uses and names
      the broken one.
  - [x] `grep-cli` Add the command (R4, R5, R6, R9)
    - Door: one-way: `nupp grep` and its JSON form are public.
    - `nupp lsp references --json --symbol NAME` returns the definition and
      uses that `nupp grep --json NAME` does.
    - Exact names, `*` patterns, `--show`, `--outline`, `--callers`,
      `--deps`, `--any`, `--json`, `--json-lines` and `--schema` work as the design says, and a name with no
      match exits with status 1.
    - The CLI reference documents the command, and `AGENTS.md` names it for
      finding a definition and its callers.
  - [x] `grep-warm` Keep uses with each module's check
    - A second search in an unchanged project checks no module, and one
      after editing a function body checks one, by the check's own count.
