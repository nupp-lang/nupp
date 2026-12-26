---
category: Tooling
---

# Search by name

`nupp grep NAME` finds a definition and every use of it, by the types the
compiler already knows. Plain text search can't tell `File.close` from
another type's `close`, and `file:close()` doesn't say which one it calls.

```text
$ nupp grep File.close
src/app/file.nupp:14    function close(takes self): nil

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
- R8. The search is one function that returns data. The command, the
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

### Names

A qualified name matches from its end. `File.close` matches the `close` of
every type named `File`, in any module. When a name matches several
definitions, each one is printed with its own uses below it, and nothing is
guessed. More than ten matches print only the definitions, with a line that
says to qualify the name.

A bare name matches the last part exactly, so `close` finds every `close`
and not `closeAll`. Matching is case-sensitive. A name with no match exits
with status 1 and suggests the nearest names.

A module that exports a function from elsewhere under its own name, as
`coroutine` does, prints the original definition and names the export. A use
of either name counts as a use of the definition.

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
`relation`: `call`, `reference`, `interface` or `any`. File and range have the
form the `nupp lsp` commands use.

`--show` prints the source from the doc comment to the end of the
declaration. With a type it prints the block. `--callers` prints one line for
each function that calls the name, with the number of calls. Neither follows
callers of callers.

### Scope and speed

The search covers the project's own sources, tests included. `--deps` adds
the standard library and the packages the project uses, and a definition
there is always found, since that is where a name often leads.

The first search has to check the project. On this repository, a first
`nupp lsp symbols` with nothing cached took 2 minutes 39 seconds, most of it
checking. Later ones reuse the cached checks. The uses in each module are
stored with its check, so a search after an edit checks only what the edit
reached. A name's definition can be found from the parsed headers alone, so
it prints first, while the uses are still being collected.

### MCP

The built-in MCP server isn't specified yet. When it is, its search tool
calls the function R8 names and returns the `--json` form. Nothing here
depends on it.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_grep_command["grep-command Search by name"]
    grep_index["grep-index List every declaration by its qualified name (R2)"]
    grep_uses["grep-uses Find uses, with calls through interfaces apart (R1, R3, R7, R8)"]
    grep_cli["grep-cli Add the command (R4, R5, R6)"]
    grep_warm["grep-warm Keep uses with each module's check"]
  end
  grep_index --> grep_uses
  grep_uses --> grep_cli
  grep_cli --> grep_warm
```
<!-- /task-graph -->

## Tasks

- [ ] `grep-command` Search by name (**PHASE**)
  - [ ] `grep-index` List every declaration by its qualified name (R2)
    - Methods inside a block, static functions, fields, local types and
      re-exported names are each found by bare and qualified name, in
      in-process tests.
    - `nupp lsp symbols` lists the methods and local records it omits today.
  - [ ] `grep-uses` Find uses, with calls through interfaces apart (R1, R3, R7, R8)
    - One function takes a name and returns definitions and uses as data,
      each use with its relation, in in-process tests that cover a direct
      call, a function passed as a value, a call through an interface, a
      call on `any` and a use through a re-export.
    - Two types with a method of the same name never share uses.
    - A project with one broken file returns the other files' uses and names
      the broken one.
  - [ ] `grep-cli` Add the command (R4, R5, R6)
    - Door: one-way: `nupp grep` and its JSON form are public.
    - Exact names, `*` patterns, `--show`, `--callers`, `--deps`, `--any`,
      `--json` and `--schema` work as the design says, and a name with no
      match exits with status 1.
    - The CLI reference documents the command, and `AGENTS.md` names it for
      finding a definition and its callers.
  - [ ] `grep-warm` Keep uses with each module's check
    - A second search in an unchanged project checks no module, and one
      after editing a function body checks one, by the check's own count.
