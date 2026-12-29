---
order: 650
---

# `nupp` command

Each `nupp` command carries its own `--help`, which is
the text `nupp help <command>` prints, and this page shows that text beside the
output the command writes.

```bash
nupp check
nupp build
nupp run src/main.nupp
```

The commands, in the order `nupp help` lists them:

- [`init`](#init): create a project from a template
- [`ast`](#ast): dump a Nupp file's parsed syntax tree as JSON
- [`bc`](#bc): show the bytecode a Nupp file compiles to
- [`check`](#check): type-check source without building it
- [`duplicates`](#duplicates): find repeated statements across project sources
- [`fmt`](#fmt): format Nupp source
- [`grep`](#grep): find a definition by name, and every use of it
- [`build`](#build): build a configured project target
- [`clean`](#clean): remove build outputs configured in the manifest
- [`bench`](#bench): run isolated benchmark programs
- [`lints`](#lints): list the lints and the level each runs at
- [`ownership-audit`](#ownership-audit): list foreign pointer contracts and
  unsafe assertion sites
- [`explain`](#explain): describe a diagnostic code, with an example either way
- [`reference`](#reference): list or print a focused Nupp reference chapter
- [`completions`](#completions): print a shell completion script
- [`test`](#test): build and run project tests
- [`task`](#task): list, inspect, or run project tasks from the manifest
- [`doc`](#doc): generate API documentation from source comments
- [`fixpoint`](#fixpoint): verify a byte-identical self-hosting rebuild
- [`run`](#run): compile and run a program
- [`import-c`](#import-c): generate typed Nupp bindings from a C header
- [`migrate`](#migrate): migrate typed foreign source into Nupp
- [`export-c`](#export-c): export canonical C declarations for Nupp structs
- [`lsp`](#lsp): language-server and semantic source operations
- [`snapshot`](#snapshot): show where the bytes of a save go
- [`version`](#version): print the compiler version
- [`help`](#help): show general or command-specific help

## Universal options

Three options are appended to every command's grammar, so no command can be the
one that forgot them:

- `--color[=WHEN]`: always, never, or auto, the default
- `--no-color`: the same as `--color=never`
- `-h`, `--help`: show that command's help

`--color` never consumes the next argument. A bare `--color` means `always`, and
a value is attached with `=`, which is what keeps the argument after it from
being read as the value:

```bash
nupp check --color=never src/greet.nupp
```

`--color` and `--no-color` land on one key, so asking for color and refusing it
on the same command line is an error rather than last-wins.

A given `--color` decides on its own. With none, `NO_COLOR` refuses escapes,
`CLICOLOR_FORCE` asks for them, and what is left is whether the stream is a
terminal that understands them, which `TERM=dumb` says it is not. JSON output is
never colored.

[`test`](#test), [`task`](#task) and the [`lsp`](#lsp) group
hand their arguments to another program or parse them per operation, so the
universal options are not appended to them. Each takes `-h`, and `lsp` declares
a grammar of its own.

## Project directory

`check`, `build`, `test`, `run`, `task`, `fmt`, `clean`, `lints`, `doc`,
`import-c` and `export-c` use the nearest manifest at or above the working
directory. Pass `--root DIR` to select a directory explicitly. Paths passed
as arguments are relative to the directory where you ran the command.

## JSON and schemas

Every command that produces structured data takes `--format json`, shortened to
`--json`, and `--schema`, which prints the JSON Schema of that output:

```bash
nupp check --json
nupp check --schema
```

`init`, `bc`, `check`, `fmt`, `build`, `clean`, `task`, `lints`,
`ownership-audit`, `explain`, `doc`, `fixpoint`, `import-c`, `export-c` and
`version` take all three, and so do every `lsp` operation and
`snapshot inspect`. `reference` names its formats `markdown`, `skill` and
`json` instead. `bench` and `test` take `--json` and `--schema` with no
`--format`, because the JSON each writes is one particular artifact rather than a rendering of the
whole result. [`ast`](#ast) has no `--format` either: a lossless syntax tree has
only the one form, so it takes `--schema` and prints JSON whatever else is asked.
`completions` produces no structured result and takes neither.

A test runs each command for real and validates its output against that
command's own `--schema`, so a schema cannot drift from what the command emits.

`--format`, `--json` and `--text` share one setting, and giving two of them is
an error. No option repeats unless it says so, as `--set` on `init` does.

A command writes its JSON as one line with no ordering guarantee across keys,
and only [`ast`](#ast) offers an indented form, under `--json-pretty`. The
`json` blocks on this page are indented so they can be read; the `text` blocks
are the bytes the command wrote. A test runs each of them in the example project
below and compares, apart from the few that write a project, need Nupp's own
repository or a C toolchain, depend on the host, or are abridged.

## Exit codes

Every command returns one of three statuses:

- `0`: success
- `1`: the work was attempted and failed
- `2`: usage error, such as an unknown option or the wrong argument count

A usage error is whatever the arguments decide on their own: a name checked
against a set compiled into `nupp` (an explain code, a reference section, a shell,
a built-in template) or against the argument alone (a rename's new identifier).
A name checked against the project, such as a target, a task, a file or a line
past its end, is a failure, status `1`. A usage error is settled before any work
starts, names the argument it could not use, and points at that command's help:

```text [nupp check --colour]
nupp: unknown option --colour
Try 'nupp help check' for usage.
```

## Example project

Every example below runs in this project, except where a section says it runs
in Nupp's own repository because it needs a test suite or a compiler to build:

```text
 greeter/
 ├── package.nupp
 └── src/
     ├── greet.nupp
     └── main.nupp
```

```nupp:fragment [package.nupp]
return Manifest(
    edition = 1,
    include = {"src"},
    build = {
        outDir = "build",
        default = "app",
        targets = {
            app = {
                kind = "binary",
                description = "Build the greeter",
                entries = {"main"},
                stub = "nupp",
                output = "build/greeter",
            },
        },
    },
    tasks = {
        greet = {description = "Print a greeting", argv = {"nupp", "run", "src/main.nupp"}},
    }
)
```

```nupp [src/greet.nupp]
--- Greets someone by name.
local function greet(name: string): string
    return "Hello, " .. name
end

return {greet = greet}
```

```nupp:fragment [src/main.nupp]
local greet = require("greet")

print(greet.greet("world"))
```

## Command reference

### `init`

```text [nupp init --help]
Create a project from a template.

Examples:

    nupp init --list
    nupp init app hello
    nupp init lib math

Usage:
  nupp init [options] [TEMPLATE] [DIRECTORY]

Arguments:
  TEMPLATE   Template name or repository.
  DIRECTORY  Destination directory.

Options:
  --name NAME      Project name; defaults to the directory basename.
  --set KEY=VALUE  Set a template variable.
  --from PATH      Use a template directory on disk.
  --rev REV        Commit, tag, or branch for a repository template.
  --list           List built-in templates and exit.
  --yes            Do not ask before writing a repository template.
  --dry-run        Print what would be written and write nothing.
  --format FORMAT, --json, --text
                   Select the report representation.
  --schema         Print the JSON Schema of JSON output and exit.
  -h, --help       Show this help
  --color[=WHEN]   When to color output: always, never, or auto
  --no-color       Never color output
```

The built-in templates travel inside the compiler, so this works with no network
and no checkout:

```text [nupp init --list]
  built-in template  what it writes
  app                A runnable program, with a test and a task to start it
  lib                A typed library with checked exports
```

`--list --json` gives the same listing as `templates`, each with its `name`,
`description` and `kind`.

`nupp init` with no arguments writes the `app` template into a directory named
for it. Naming the directory names the project:

```text [nupp init app greeter]
Created greeter from built-in template app

Next:
  cd greeter
  nupp check
  nupp test
```

```text
 greeter/
 ├── .gitignore
 ├── README.md
 ├── package.nupp
 ├── src/
 │   ├── greeting.nupp
 │   └── main.nupp
 └── tests/
     └── greetingtest.nupp
```

That project checks, builds, tests and runs as it stands, which is what the
template is for.

#### Template sources

A `TEMPLATE` argument is read as text, never by looking at the filesystem, so
the same argument means the same thing in every directory.

| Argument | Resolves to |
| --- | --- |
| `app` | a built-in template of that name |
| `./x`, `../x`, `/x`, `~/x` | a directory on disk |
| `owner/repo` | `https://github.com/owner/repo` |
| `owner/repo@v1.2.0` | the same, at that revision |
| `owner/repo/games/topdown` | that repository's `games/topdown` directory |
| `https://...`, `git@...` | used as given, with `--rev` for a revision |

`--from PATH` forces a directory, for the case where a local path looks like a
repository name. A name with no slash that matches no built-in is
refused by name rather than guessed at as a repository.

#### Writing a template

A template is a directory tree with one `template.lua` at its root, which is not
copied. Every other file is carried, `.git` at any depth is not, and `${name}`
is replaced in both file contents and path components, so
`src/${moduleName}.nupp` becomes a file named for the project. Write `$${` for a
literal `${`.

```lua [template.lua]
return {
   description = "A runnable program",
   variables = {
      name = {pattern = "^[a-z0-9][a-z0-9_-]*$", invalid = "lowercase, please"},
      author = {description = "Author", default = "unknown"},
   },
   raw = { "assets/**" },
   after = { "git" },
}
```

`name`, `moduleName` (the name with its hyphens and underscores removed)
and `directory` are always defined. A template may declare `name` to constrain
it, but its value comes from `--name` or the directory. Anything else is
declared here or it cannot be used, and is supplied with `--set KEY=VALUE`.

`raw` names globs copied byte for byte, for assets that are not text. `after`
names post-init steps from a closed set: `git`, `check`, `build` and `test`.

#### Fetched template limits

A repository template is confirmed before anything is written, and a run with
nothing at the terminal to answer is refused rather than assumed. `--yes`
accepts it unread, and either way its `after` steps are reduced to `git init`,
so the scaffolded project is read before any of it runs.

```bash
nupp init owner/repo@v1.2.0 game --yes
```

::: seealso
- [tour.md](../getting-started/tour.md) for a walk through the scaffolded
  project
- [build.md](../learn/projects/build.md) for the manifest a template writes
:::

### `ast`

```text [nupp ast --help]
Dump a Nupp file's parsed syntax tree as JSON.

The lossless tree includes structural children, tokens, trivia, locations,
and parse errors.

Examples:

    nupp ast src/main.nupp
    nupp ast --json-pretty src/main.nupp

Usage:
  nupp ast [options] FILE

Arguments:
  FILE  Source file to parse.

Options:
  --json-pretty   Indent the JSON instead of printing it on one line.
  --schema        Print the JSON Schema of JSON output and exit.
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

The tree is the one [grammar.md](grammar.md) defines, kept lossless down to
trivia: every byte of the file is in exactly one token or one piece of trivia,
so the report is the file in another shape rather than a summary of it. A file
that does not parse still prints the tree recovery reached, with what went
wrong in `diagnostics`, and then exits 1.

There is no text form and no `--format`. A tree this literal is read by a
program, and `--json-pretty` indents the same document for the times it is read
by a person:

```json [nupp ast --json-pretty src/tiny.nupp]
{
  "ok": true,
  "file": "src/tiny.nupp",
  "root": {
    "tag": "node",
    "kind": "chunk",
    "children": [
      {
        "tag": "node",
        "kind": "block",
        "children": [
          {
            "tag": "node",
            "kind": "returnStmt",
            "children": [
              {
                "tag": "token",
                "kind": "return",
                "text": "return",
                "offset": 1,
                "line": 1,
                "col": 1,
                "trivia": []
              },
              {
                "tag": "node",
                "kind": "number",
                "children": [
                  {
                    "tag": "token",
                    "kind": "number",
                    "text": "1",
                    "offset": 8,
                    "line": 1,
                    "col": 8,
                    "trivia": [
                      {"kind": "whitespace", "text": " ", "offset": 7, "line": 1, "col": 7}
                    ]
                  }
                ]
              }
            ]
          }
        ]
      },
      {
        "tag": "token",
        "kind": "eof",
        "text": "",
        "offset": 10,
        "line": 2,
        "col": 1,
        "trivia": [
          {"kind": "whitespace", "text": "\n", "offset": 9, "line": 1, "col": 9}
        ]
      }
    ]
  },
  "diagnostics": []
}
```

That is the whole of `return 1`, down to the newline the file ends with.

### `bc`

```text [nupp bc --help]
Show the bytecode a Nupp file compiles to.

Source lines are shown beside their instructions.

Examples:

    nupp bc src/main.nupp
    nupp bc --json src/main.nupp
    nupp bc --fallbacks src/main.nupp
    nupp bc --ownership src/main.nupp

Usage:
  nupp bc [options] FILE

Arguments:
  FILE  Source file to inspect.

Options:
  --format FORMAT, --json, --text
                   Select the report representation.
  --fallbacks      List each allocation the typed interpreter's form leaves on
                   the collected heap, and why, in place of the bytecode.
  --ownership      List where each value a function builds or a call gives it
                   is kept, who owns it and why, in place of the bytecode.
  --width COLUMNS  Columns the listing may use. Defaults to the terminal's
                   width.
  --schema         Print the JSON Schema of JSON output and exit.
  -h, --help       Show this help
  --color[=WHEN]   When to color output: always, never, or auto
  --no-color       Never color output
```

The listing is of the core instructions the file lowers to, as a build lowers
them. Each instruction is written as its index in its function, its opcode and
its operands, and a `;` names the constant or the jump target an operand
numbers. Under `--json` the report's `backend` is `"core"`, and each entry of
`functions` carries its `name`, whether it is the file's `chunk` or a
`function`, the lines it is defined on and its `instructions`.

`--ownership` lists each allocation, and each call that answers with a reference, in
the functions a file declares. An entry names the value's storage (`frame`, `region`,
`caller`, `independent`, `owner` for one kept wherever its owner is, or `unknown`), its
owner, and the reason, with the line that ruled out cheaper storage. `allocates` says
whether running it takes storage of its own, and `missed` that cheaper storage would
have done. Nothing in the source or the project turns this on.

The file runs down the left
and what each line compiled to runs down the right. A line that compiled to
several instructions keeps the first beside it and the rest on the rows below.
A line that compiled to nothing -- a comment, a type annotation -- is a row with
nothing beside it, which is the answer to what the annotations cost.

The row is divided by what each half needs: the file gets the width of its
longest line where the terminal has room for it, and the source is what gets
truncated when it does not, since a source line cut short is one you can still
recognize where an instruction cut short is not. [`--width`](#bc) overrides the
width, and redirected output uses a fixed one so the same command produces the
same bytes on any machine.

A terminal gets the listing colored. The left half carries the colors this
documentation uses; the right half is muted, because a listing is mostly
bytecode and coloring all of it leaves the source nothing to stand out against.
The escapes go inside lines and never change how many there are, so a listing
stripped of them is the listing a pipe gets -- which is what redirected output
is, as everywhere else, unless [`--color`](#universal-options) says otherwise.

### `check`

```text [nupp check --help]
Type-check source without building it.

With no files, checks the configured project target. Named files are
checked with project context when available.

Examples:

    nupp check
    nupp check src/main.nupp
    nupp check --json
    nupp check --target app

Usage:
  nupp check [options] [FILE...]

Arguments:
  FILE  Source files to check.

Options:
  --root DIR       Project directory, overriding manifest discovery.
  --target NAME    Check a named manifest target.
  --platform NAME  Check one configured binary platform, or all.
  --progress[=WHEN], -q, --quiet
                   When to report progress and timing.
  --deny LINT      Report a lint, or a lint category, as an error.
  --format FORMAT, --json, --text
                   Select the report representation.
  --schema         Print the JSON Schema of JSON output and exit.
  -h, --help       Show this help
  --color[=WHEN]   When to color output: always, never, or auto
  --no-color       Never color output
```

Write new modules in `.nupp` files. The checker reports unknown variables
and missing types on public declarations. See [File types](../learn/language/file-types.md)
for the different rules for legacy input. `--target` names a manifest
target and cannot be combined with explicit files.

`--deny` takes what the `lints` table in the manifest takes -- a lint's name, its
code, or a category -- and may be repeated. It raises what this run reports and
not what the project's modules are checked under, so a denying run and an
ordinary one reuse each other's work. See [lints.md](lints.md) for the names.

A clean project writes nothing and exits 0. With
`local shout: number = greet("world")` added to `src/greet.nupp`:

```text [nupp check]
src/greet.nupp:6:23: error: NUPP2001: cannot initialize shout: string is not a number
 6 | local shout: number = greet("world")
   |                       ^~~~~
```

See [file-types.md](../learn/language/file-types.md) for what each extension
holds a file to.

#### Diagnostics as JSON

Every diagnostic carries the position, the code, the severity, and the `docs`
anchor that [`explain`](#explain) and the reference share:

```json [nupp check --json]
{
  "ok": false,
  "diagnostics": [
    {
      "code": "NUPP2001",
      "severity": "error",
      "message": "cannot initialize shout: string is not a number",
      "file": "src/greet.nupp",
      "range": {
        "start": {"line": 6, "column": 23, "offset": 128},
        "end": {"line": 6, "column": 28, "offset": 133}
      },
      "notes": [],
      "related": [],
      "fixes": [],
      "docs": "docs/reference/diagnostics.md#code-families"
    }
  ]
}
```

A lint carries its `lint` name and a `help` line as well, and a fix carries the
edits that apply it. See [diagnostics.md](diagnostics.md#code-families) for what
a diagnostic holds and [lints.md](lints.md#severity-levels) for the levels.

`ok` says whether the check ran and found nothing wrong. It is false both for a
project that reported an error and for a run that never got as far as checking:
a manifest the command could not use ends the run before any file is read, and
an empty `diagnostics` cannot tell that apart from a clean project on its own.

#### Parallel checking

A cold whole-project check uses semantic workers when the project has at least
64 modules and 256 KiB of source. The checker uses the smaller of six workers and
the available parallelism. Warm checks, checks of named files, smaller projects,
and targets with an ahead-of-time policy stay in one process.

A cold `nupp build` uses the same workers on the same terms. What it records is
byte-for-byte what a single process records.

`NUPP_CHECK_JOBS` sets the worker count, for checks and builds alike, and
bypasses the workload floor. A count is capped at eight and at the number of
modules. Set it to `1` to keep the work in one process:

```bash
NUPP_CHECK_JOBS=1 nupp check
NUPP_CHECK_JOBS=4 nupp build
```

A worker that stops is restarted once. A second failure returns the whole check
or build to a single process, discarding every partial parallel record first. The
`timing.parallel` object in `--json` reports `parallel`, `serial`, or
`serial-fallback`, with worker, retry, and batch counts and a reason when a
single process was selected. A parallel run also reports `rechecked`, the
modules the coordinating process checked again because a worker's record of
them no longer held once the whole project was in view.

`NUPP_PARALLEL_CHECK_TRACE=1` is a diagnostic aid. It writes one line of
scheduler counters to standard error when a parallel check finishes -- where the
workers spent their time, how many bytes crossed the pipes, and each worker's
batch count -- and the reason when a check falls back to the serial checker. Its
format is not stable.

#### Check progress

Checking a project from a terminal names the module it is working on and how
far through the source set it is, on one line it rewrites in place, and finishes
with how long it took and where that time went:

```text
  [ 62%] [251/405] checking src/nupp/compiler/check/calls.nupp
```

```text
checked compiler in 44.3s: 405 compiled, 0 reused
  check 41.8s  scan 1.9s
  slowest
    nupp.compiler.check.calls      2.7s
    nupp.compiler.syntax.parser    1.6s
    nupp.compiler.pe.evaluate      1.3s
```

The count is what to compare between runs and the percentage is what says at a
glance whether the wait is nearly over; neither passes its total, since a module
can pull in a dependency the source set did not already hold.

Nothing is written unless standard error is a terminal, so a check driven by a
script is as quiet as it has always been, and a check that finds something wrong
prints the diagnostics rather than a summary. `--progress=always` reports anyway,
`-q` reports nothing, and `NUPP_PROGRESS` says the same thing with `always`,
`never` or `auto`. `--json` reports nothing unless `--progress` asks for it, and
carries the same numbers in the `timing` object below instead.

#### Check timing

With no files named, `--json` also carries a `timing` object, so a repeat check
that feels slow can be read rather than waited out. It is the shape
[`build`](#build) publishes, minus the parts only generation charges time to:

```json [nupp check --json]
{
  "ok": true,
  "diagnostics": [],
  "timing": {
    "totalMs": 8.4,
    "compiledModules": 0,
    "reusedModules": 2,
    "queries": [{"kind": "module", "reran": 0, "reused": 2}],
    "phases": [{"name": "check", "durationMs": 3.1}],
    "slowest": []
  }
}
```

`compiledModules` is how many modules this run actually reparsed and rechecked,
and `reusedModules` is how many it answered from the last run's cache without
looking at again. `compiledModules = 0` is the answer to trust that nothing was
redone.

`queries` says the same in the query engine's terms: for each kind of query,
how many entries ran and how many were validated without running. Today the
one kind is `module`, a query a module over its source, whether the cache held
its record, and its dependencies' interfaces, and `compiledModules` is the
number of modules whose `module` query ran. An edit that leaves a module's
interface where it was stops there, so its readers count as reused.

`slowest` ranks modules by wall-clock time spent either way, longest first,
each named both as `module` and as its query's `kind` and `key`.
Confirming a reused module's cache entry is still valid costs time too, so a
check that stayed slow on an unchanged project still names a module to look at
rather than asking to be trusted. `timing` is absent when a diagnostic stopped
the check, the same as it is for `build`, since a run that did not finish has
no account of itself to give.

::: seealso
- [lints.md](lints.md#project-configuration) for moving a lint's level in
  the manifest
- [build.md](../learn/projects/build.md#cache-and-failure-behavior) for what the build
  cache holds between runs
:::

### `duplicates`

```text [nupp duplicates --help]
Finds repeated statements across project sources, including function sections.

Reports candidates for review without changing source. Renamed matching
ignores local names but preserves members, globals, types, and literals.
Findings do not fail the command; incomplete audits do.

Examples:

    nupp duplicates
    nupp duplicates --json --min-tokens=60 --min-lines=6
    nupp duplicates --mode=exact src/first.nupp src/second.nupp

Usage:
  nupp duplicates [options] [FILE...]

Arguments:
  FILE  Files to compare; defaults to project include roots.

Options:
  --mode VALUE        Matching policy for local bindings.
  --ignore-literals   Matches numeric and string literals by token kind instead
                      of value.
  --min-tokens VALUE  Minimum tokens in a matching statement sequence.
  --min-lines VALUE   Minimum token-bearing lines in every occurrence.
  --max-groups VALUE  Maximum groups included in the report, largest first.
  --budget VALUE      Maximum work units before reporting an incomplete audit.
  --format FORMAT, --json, --text
                      Output format.
  --schema            Prints the JSON report schema.
  -h, --help          Show this help
  --color[=WHEN]      When to color output: always, never, or auto
  --no-color          Never color output
```

`nupp duplicates` finds repeated sequences of complete statements across a
project, including sections inside larger functions. Use it when reviewing
new code or auditing a module for implementations that could share a helper.

```bash
nupp duplicates
nupp duplicates --json --min-tokens=60 --min-lines=6
nupp duplicates --mode=exact src/first.nupp src/second.nupp
```

With no files, the command scans `.nupp` sources under the project's include
roots, excluding build outputs. Naming files compares
those files with one another. The scan parses source without executing it or
requiring a successful type check.

The default `renamed` mode ignores whitespace, comments, and consistent changes
to local binding names. It respects lexical scopes and preserves member names,
global names, type names, and literals. `--mode=exact` also preserves local
names. `--ignore-literals` matches string and numeric literals by kind, useful
for finding repeated code that differs only in constants.

A match must contain at least 80 tokens and eight token-bearing lines in every
occurrence. `--min-tokens` and `--min-lines` change these thresholds. Matches
start and end at statement boundaries; statements from separate function
bodies are never joined. Repeated member sequences inside records, structs, and interfaces are also
reported, even when the declarations have different names. The detector does
not find reordered statements or
copies with inserted or deleted statements inside the matching section.

Reports group the copies with their file ranges, enclosing function names,
and token counts. Larger matches come first, and a contained match is omitted
only when all its occurrences are covered by a larger group. JSON also includes
a representative source snippet, capped at 2,000 bytes, and marks snippets
that were shortened. Positions are one-based byte line, column, and offset;
range ends are exclusive. `--schema` prints the report schema.

`--max-groups` defaults to 100; `truncated` says more groups were found. The
`--budget` work limit defaults to 50 million units. Exhausting it, encountering
unreadable files, or finding syntax errors sets `complete` and `ok` to false
and exits with status 1. A completed audit exits with status 0 even when it
finds duplicates. Invalid options exit with status 2.

These are candidates for review, not proof that a shared implementation would
preserve behavior. Similar code can have different ownership, error, or
performance contracts. For AI-assisted changes, run the report before adding
an implementation and again after the change, then inspect the contracts of
each copy before extracting anything.

### `fmt`

```text [nupp fmt --help]
Format Nupp source.

With named files, formats each to stdout or rewrites it. With none, reports
files in the project which are not formatted.

Examples:

    nupp fmt --check
    nupp fmt --write src/main.nupp
    nupp fmt --width 100 src/main.nupp

Usage:
  nupp fmt [options] [FILE...]

Arguments:
  FILE  Source files to format.

Options:
  --root DIR          Project directory, overriding manifest discovery.
  --write, -w         Rewrite files in place instead of writing to stdout.
  --check             Report files which are not formatted and write nothing.
  --no-method-parens  Preserve method-call sugar without parentheses.
  --width N           Code column after which a line may break.
  --format FORMAT, --json, --text
                      Select the report representation.
  --schema            Print the JSON Schema of JSON output and exit.
  -h, --help          Show this help
  --color[=WHEN]      When to color output: always, never, or auto
  --no-color          Never color output
```

With a file named, the formatted source goes to stdout. Given an unformatted
`src/messy.nupp`:

```nupp [src/messy.nupp]
local function greet( name:string ):string
  return  "Hello, "..name
end
return {greet=greet}
```

```text [nupp fmt src/messy.nupp]
local function greet(name: string): string
    return "Hello, " .. name
end

return {greet = greet}
```

With none, the project is the subject and the answer is the list of files that
are not formatted, which is what a build gates on:

```text [nupp fmt --check]
src/messy.nupp
```

```json [nupp fmt --check --json]
{
  "ok": false,
  "written": false,
  "unformatted": ["src/messy.nupp"],
  "failed": []
}
```

See [fmt.md](../learn/tooling/formatter.md) for the rules the formatter applies and for the
`fmt` table in the manifest.

### `grep`

```text [nupp grep --help]
Finds what a name declares and every use of it.

A name can be bare or qualified by its type, its module or both. Uses come from
the types the compiler knows, so another type's method of the same name is
never listed. A * matches any part of a name and lists the definitions alone.

Examples:

    nupp grep File.close
    nupp grep --callers app.file.File.close
    nupp grep --show close
    nupp grep '*lower*'

Usage:
  nupp grep [options] NAME

Arguments:
  NAME  The name to find.

Options:
  --show          Prints each whole definition with its doc comment, and no
                  uses.
  --outline       Prints a type's members or a module's exports, and no uses.
  --callers       Lists each function that calls the name, with its number of
                  calls.
  --any           Lists the calls on values of unknown type instead of counting
                  them.
  --deps          Searches the standard library and the packages the project
                  uses, too.
  --root DIR      Project root.
  --format FORMAT, --json, --text
                  Output format.
  --json-lines    Writes each result as a line of JSON as soon as it is found.
  --schema        Prints the JSON schema of the output.
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

The definition comes first, then a blank line and the uses. Each line is a path,
a line number and the source line:

```text [nupp grep greet.greet]
src/greet.nupp:2    local function greet(name: string): string

src/greet.nupp:6    return {greet = greet}
src/main.nupp:3    print(greet.greet("world"))
```

Uses come from the types the checker knows, so `File.close` never lists another
type's `close`, and a bare `install()` inside `foo.gpu` is listed under
`foo.gpu.install`.

A name matches from its end. `close`, `File.close` and `app.file.File.close` all
find the same method, and `close` does not find `closeAll`. A name that several
declarations share prints each one with its own uses, and more than ten print the
definitions alone. When the project has nothing of the name, the search looks at
what the standard library and the project's packages export. Quote a pattern so the
shell does not expand it:

```bash
nupp grep '*lower*'
```

A use that reaches the declaration some other way says so:

- A call through a local is followed by `through` and the local's name, when that
  local is a `const` or is never assigned again.
- A call through an interface the method implements is listed under
  `through an interface:`, because it may reach another implementation.
- A call on a value of type `any` is only counted. `--any` lists those calls.

Finding a definition, a pattern, `--show` and `--outline` read the parsed source
and check nothing. Uses need a check, which is kept, so a second search checks
only the modules an edit reached. A file with errors is still searched, and the
output names it because its uses may be incomplete.

`--json` prints one document when the search ends, and `--json-lines` prints each
result as it is found. A use's `relation` is `call`, `reference`, `local`,
`interface` or `any`:

```json [nupp grep --json greet.greet]
{
  "definitions": [
    {
      "file": "src/greet.nupp",
      "kind": "function",
      "module": "greet",
      "name": "greet.greet",
      "range": {
        "end": {"column": 21, "line": 2, "offset": 49},
        "start": {"column": 16, "line": 2, "offset": 44}
      },
      "text": "local function greet(name: string): string",
      "uses": [
        {
          "file": "src/greet.nupp",
          "kind": "function",
          "module": "greet",
          "name": "greet.greet",
          "range": {
            "end": {"column": 22, "line": 6, "offset": 127},
            "start": {"column": 17, "line": 6, "offset": 122}
          },
          "relation": "reference",
          "text": "return {greet = greet}"
        },
        {
          "file": "src/main.nupp",
          "kind": "function",
          "module": "main",
          "name": "greet.greet",
          "range": {
            "end": {"column": 18, "line": 3, "offset": 50},
            "start": {"column": 13, "line": 3, "offset": 45}
          },
          "relation": "call",
          "text": "print(greet.greet(\"world\"))"
        }
      ]
    }
  ],
  "incomplete": [],
  "ok": true,
  "query": "greet.greet"
}
```

A name with no match exits with status `1` and suggests the nearest names.
[`nupp lsp references --symbol`](#lsp) gives the same answer.

### `build`

```text [nupp build --help]
Build a configured project target.

Builds the manifest's default or selected target. JSON output carries
diagnostics, written artifacts, materialization facts, and timing data.
Progress and timing stay on standard error so machine-readable standard
output remains one document.

Examples:

    nupp build
    nupp build --target app
    nupp build --json
    nupp build --without sqlite,yaml

Usage:
  nupp build [options]

Options:
  --root DIR            Project directory, overriding manifest discovery.
  --target NAME         Build a named manifest target.
  --platform NAME       Build one configured binary platform, or all.
  --output DIR, -o DIR  Output directory, overriding the target's.
  --host HOST           Runtime host services.
  --without NAMES       Strip these builtins, comma-separated; reaching one
                        fails the build.
  --profile FILE        Compile ahead of time, guessing from what `nupp run
                        --write-profile` wrote.
  --progress[=WHEN], -q, --quiet
                        When to report progress and timing.
  --format FORMAT, --json, --text
                        Select the report representation.
  --schema              Print the JSON Schema of JSON output and exit.
  -h, --help            Show this help
  --color[=WHEN]        When to color output: always, never, or auto
  --no-color            Never color output
```

#### Stripping builtins

`--without` names builtin libraries the target must not carry, and adds them to
the target's own `without` list. A program that reaches one fails with
`NUPP0006`, naming the requires that reach it. See
[builtin libraries](../learn/projects/builtins.md#stripping-a-builtin).

#### Building from a profile

`--profile` compiles the program's typed functions ahead of time, using what an
earlier `nupp run --write-profile FILE` recorded. A call of a function in a
variable goes straight to the one the run nearly always saw there, once a check
that it still is. A function that changed since the run is compiled without its
profile, so an old one costs speed and never changes a result:

```bash
nupp run --write-profile app.profile src/main.nupp
nupp build --target app --profile app.profile
```

A program that ends with `os.exit` writes no profile.

#### Output directories

`--output` (`-o`) names the directory the build writes into, overriding the
manifest target's output directory:

```bash
nupp build --target app --output dist
```

#### Task data stacks

When the compiler proves that an array is never used outside its block, and
the array is too long for the function's own frame slots, it is placed on the
running task's data stack instead of the heap. Its last read in the block frees it. On
the main thread, which has no data stack, the array is an ordinary table.
`NUPP_TASK_STACKS=0` keeps every such array on the heap, which helps when
comparing the two placements:

```bash
NUPP_TASK_STACKS=0 nupp build --target app
```

#### Progress and timing

To a terminal, a build says which module it is on, on one line it rewrites in
place, and then how long the whole thing took, which activities that time went
to, and the modules that cost the most of it:

```text
built app in 2.4s: 2 compiled, 0 reused
  bundle 1.9s  generate 251ms  other 193ms
  slowest
    main  1ms
```

One activity is current at a time, so the second line's parts add up to the
whole rather than overlapping; `bundle` is preparing the program
bundle. A module is charged for its own checking and not for the
dependencies its check pulled in, so the list names where the time went rather
than whichever module happened to be reached first.

To anything that is not a terminal a successful build still writes nothing, so a
script reading its output sees what it always saw. `--progress=always` asks for
the report anyway, `-q` refuses it, and `NUPP_PROGRESS` says the same thing for
the builds nothing passes a flag to.

#### JSON report

`--json` says both what failed and what landed, and carries the same timing as
data rather than as a report:

```json [nupp build --json]
{
  "ok": true,
  "target": "app",
  "artifact": "build/greeter",
  "written": ["build/greeter"],
  "diagnostics": [],
  "materializations": [],
  "timing": {
    "totalMs": 2584.6,
    "compiledModules": 2,
    "reusedModules": 0,
    "queries": [{"kind": "module", "reran": 2, "reused": 0}],
    "phases": [{"name": "bundle", "durationMs": 1995.0}],
    "slowest": []
  }
}
```

It also reports bounded materialization facts under `materializations`:
provider, schema, fingerprint, backend, sizes, runtime features, and ABI
versions.

::: seealso
- [build.md](../learn/projects/build.md) for the manifest's targets, dependencies, and
  cache
- [build.md](../learn/projects/build.md#build-progress-and-timing) for reading the
  progress report
- [distribution.md](distribution.md) for turning a built target into something
  to ship
:::

### `clean`

```text [nupp clean --help]
Remove build outputs configured in the manifest.

With no target, cleans every configured target output. Paths outside the
project and paths that resolve to the project root are always rejected.

Examples:

    nupp clean --dry-run
    nupp clean
    nupp clean --target app

Usage:
  nupp clean [options]

Options:
  --root DIR       Project directory, overriding manifest discovery.
  --target NAME    Clean only the named build target.
  --platform NAME  Clean one configured binary platform, or all.
  --dry-run        Print output paths without removing them.
  --format FORMAT, --json, --text
                   Select the report representation.
  --schema         Print the JSON Schema of JSON output and exit.
  -h, --help       Show this help
  --color[=WHEN]   When to color output: always, never, or auto
  --no-color       Never color output
```

`--dry-run` names the paths and removes nothing, which is how to see what a
clean is about to reach:

```text [nupp clean --dry-run]
would remove build
```

```text [nupp clean]
removed build
```

`--platform` narrows one target's outputs and so requires `--target`; giving it
alone is a usage error. See
[build.md](../learn/projects/build.md#cache-and-failure-behavior) for what a build
leaves in the output directory.

### `bench`

```text [nupp bench --help]
Run isolated benchmark programs.

Selectors are Lua string patterns. Repeated patterns within one dimension
are alternatives; the command interprets and validates those strings.

Examples:

    nupp bench --list
    nupp bench --file bench/optparser.bench.nupp --forks 15
    nupp bench --case mixed-argv --variant record-token --json
    nupp bench --against ./build/baseline/bin/nupp --margin 2

Usage:
  nupp bench [options]

Options:
  --list                List benchmark names and source files without running.
                        An aligned table, or the same listing as JSON under
                        `--json`.
  --file PATH           Inspect and run only one benchmark program.
  --case PATTERN        Run logical case names matching a Lua pattern.
  --parameter PATTERN   Run parameter text matching a Lua pattern.
  --variant PATTERN     Run variant names matching a Lua pattern.
  --geo                 Include geometric-mean variant comparisons.
  --forks INTEGER       Processes to run each benchmark in.
  --seed INTEGER        Seed for the per-round permutation.
  --margin PERCENT      Practical equivalence margin, as a percentage, for
                        duration verdicts.
  --pilot               Estimate variance and report the forks a precision
                        would need.
  --against PATH        Another nupp executable to measure beside this one,
                        interleaved and paired.
  --timeout-ms INTEGER  Child deadline in milliseconds.
  --gpu-costs DIR       Write GPU JSONL cost records per case and fork in a
                        unique run directory.
  --baseline PATH       Compare deterministic counters with this baseline.
  --accept              Replace the named baseline after a complete run.
  --history PATH        Append the complete record as one NDJSON line.
  --label TEXT          Attach a label to the record and history entry.
  --json                Write only the merged JSON record to stdout, or the
                        listing under `--list`.
  --schema              Print the JSON Schema of JSON output and exit.
  -h, --help            Show this help
  --color[=WHEN]        When to color output: always, never, or auto
  --no-color            Never color output
```

`--forks` runs each benchmark in that many separate processes, which is what an
interval is computed across; below ten the harness reports a range and withholds
every verdict, because no interval over fewer observations attains 95%.
`--pilot` reports the count a target precision would need instead of reporting a
result. `--margin` is required for duration verdicts and declares the practical
equivalence margin as a percentage. `--against` measures a second executable
interleaved with this one for a paired, causal comparison, where `--baseline`
compares against a stored record and is observational.

Durations are reported and never gate. The exit status still comes only from the
deterministic counters.

The measurement API and authoring guide are in
[benchmarks.md](../learn/performance/benchmarks.md).

### `lints`

```text [nupp lints --help]
List the lints and the level each runs at.

Levels are off, note, warning and error; only an error stops a build.

Examples:

    nupp lints
    nupp lints --json

Usage:
  nupp lints [options]

Options:
  --root DIR      Project directory, overriding manifest discovery.
  --format FORMAT, --json, --text
                  Select the report representation.
  --schema        Print the JSON Schema of JSON output and exit.
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

The text table has no code column; `--json` includes `code`, `default`, and
`moved`.

```text [nupp lints]
lint                            category     level    summary
deprecated                      suspicious   warning  use of an API marked deprecated
discarded-result                suspicious   warning  a call with nothing to do but return has its result dropped
else-if                         style        warning  a conditional chain written as separate ifs
erased-projection               suspicious   warning  an associated type was erased because inference did not reach its head
exhaustiveness                  correctness  warning  a dispatch leaves members of a closed set unhandled
exit-suffix-binding             suspicious   warning  a binding list takes more than one value from an exit suffix
false-default                   correctness  error    an or selection that replaces an explicit false along with nil
inline-module-path              style        warning  a project module reached by its full path instead of an import
missing-require                 correctness  error    a project module is used without being required
one-growable-arena              suspicious   warning  a function opens more than one growable arena
positional-record-construction  style        warning  a record built by field order rather than by naming its fields
prefer-comptime                 performance  off      a closed no-input function repeats work that comptime can erase
private-export-type             suspicious   warning  an export exposes a private nominal type
redundant-alias                 style        off      a local alias that only repeats the name it copies
reifiable-record                performance  off      a record whose fields would all live in C memory
snapshot-field-override         style        warning  a save policy overrides what fields of a record save
string-pointer                  suspicious   warning  a pointer taken from a Lua string
undocumented-raise              suspicious   warning  a documented function raises without saying so
unused-binding                  suspicious   warning  a local is declared and nothing reads it
```

See [lints.md](lints.md#project-configuration) for moving one in the manifest,
and [lints.md](lints.md#local-suppressions) for waving one away at a statement.

### `ownership-audit`

```text [nupp ownership-audit --help]
List foreign pointer contracts and unsafe assertion sites.

With no files, scans Nupp sources under src. The report enumerates trusted
C contracts and explicit unsafe regions.

Examples:

    nupp ownership-audit
    nupp ownership-audit --regions src/native.nupp
    nupp ownership-audit --json src/native.nupp

Usage:
  nupp ownership-audit [options] [FILE...]

Arguments:
  FILE  Source files to inspect.

Options:
  --regions       Include automatic cleanup regions.
  --format FORMAT, --json, --text
                  Select the report representation.
  --schema        Print the JSON Schema of JSON output and exit.
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

The report is the list of places where the checker is trusting something it
cannot see: a foreign declaration's contract, and every `@unsafe` statement or expression.
Given `src/block.nupp`:

```nupp [src/block.nupp]
cdef struct block
   size: integer
end

cdef function blockcreate(size: integer): block*

cdef function blockfree(takes b: block*)

local function blocknew(size: integer): affine(block*, blockfree)
    return blockcreate(size)
end

local function sizeof(borrows b: block*): integer
    @unsafe do
        return b.size
    end
end

return {new = blocknew, free = blockfree, sizeof = sizeof}
```

```text [nupp ownership-audit src/block.nupp]
Foreign ownership contracts
  src/block.nupp:5  blockcreate
    result 1: block*
  src/block.nupp:7  blockfree
    parameter 1 b: block*  takes
Unsafe assertion sites
  src/block.nupp:14:5  unsafe assertion region
```

The audit reports what the *foreign* boundary states. `blockcreate` returns a
plain `block*` because a `cdef` declaration cannot say it produces an owner; the
obligation begins at `blocknew`, which is ordinary Nupp and so is not a foreign
contract to enumerate.

::: seealso
- [type-system/ownership.md](../learn/runtime/ownership/borrowing.md) for the contract each
  `cdef` declaration states
- [concepts/ownership.md](../learn/runtime/ownership/index.md) for the annotations a caller
  writes
- [c-interop.md](../learn/runtime/c-interop/index.md) for what the foreign side of the
  boundary promises
:::

### `explain`

```text [nupp explain --help]
Describe a diagnostic code, with an example either way.

A code with no worked example still resolves through its family rather than
inventing an example to fit it.

Examples:

    nupp explain NUPP2004
    nupp explain --list
    nupp explain NUPP2004 --json

Usage:
  nupp explain [options] [CODE]

Arguments:
  CODE  Diagnostic code to explain.

Options:
  --list          List the codes with dedicated explanations.
  --format FORMAT, --json, --text
                  Select the report representation.
  --schema        Print the JSON Schema of JSON output and exit.
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

```text [nupp explain NUPP2119]
NUPP2119  A declaration does not say where it lives

A declaration is file-local (`local`), exported from its module (`export`), or
a member of a table (`record m.R`). Plain Lua would have made it a global
silently; Nupp asks instead, because a name that means one thing here and
another elsewhere is worth one word to prevent.

Reports it:

    record Loose
        id: integer
    end

    return Loose

Does not:

    local record Loose
        id: integer
    end

    return Loose

Related: NUPP2106, NUPP2120

Reference: docs/reference/diagnostics.md#nupp2119
```

### `reference`

```text [nupp reference --help]
List or print a focused Nupp reference chapter.

With no chapter, lists the focused references and their sections. A
chapter is compiled into the executable and belongs to this compiler.
`--section` prints one section by heading or documentation pointer, and
`--for` prints the sections which explain one diagnostic code. Skill output
puts its short description in the always-loaded frontmatter and the full
reference in the lazily loaded body.

Examples:

    nupp reference cli
    nupp reference language
    nupp reference --section affine-resources
    nupp reference --section docs/learn/language/modules.md#modules
    nupp reference --for NUPP2004
    nupp reference cli --format skill -o .agents/skills/nupp-cli/SKILL.md
    nupp reference performance --format skill -o .agents/skills/nupp-performance/SKILL.md
    nupp reference --format skill -o .agents/skills/nupp/SKILL.md

Usage:
  nupp reference [options] [CHAPTER]

Arguments:
  CHAPTER  Reference chapter to print.

Options:
  --format FORMAT  Output format.
  --skill          Shorthand for --format skill.
  --json           Shorthand for --format json.
  --section NAME   Print one section, by heading or documentation pointer.
  --for CODE       Print sections which explain a diagnostic code.
  --output PATH, -o PATH
                   Write to this file instead of standard output.
  --schema         Print the JSON Schema of JSON output and exit.
  -h, --help       Show this help
  --color[=WHEN]   When to color output: always, never, or auto
  --no-color       Never color output
```

With no chapter, it lists what there is to print:

```text [nupp reference]
Nupp reference chapters

  language    Nupp syntax, types, runtime constructs, lints, and diagnostics.
  cli         Nupp commands, JSON contracts, testing, and coverage workflows.
  performance Nupp compiler evidence, benchmarks, and the performance workflow.

Language sections
  source-files
  declaring-things
  types
  functions
  …

CLI sections
  …

Performance sections
  …

Run `nupp reference <chapter>` for one chapter, `nupp reference all` for the complete reference,
`nupp reference --section <name>` for one section, or `nupp reference --for <CODE>` for
whichever sections explain a diagnostic.
```

#### Printing one section

A chapter is thousands of words, and `language` is over thirteen thousand, so a
reader who knows which construct they are asking about should not have to load
the rest of it. `--section` prints one:

```bash
nupp reference --section types
nupp reference --section affine-resources
```

A section is named by its heading or by any `docs` pointer at it, and everything
before the `#` is ignored, so the anchor a diagnostic already carries can be
followed straight through:

```bash
nupp reference --section docs/learn/language/modules.md#modules
```

That prints the same section as `--section modules`. A pointer whose anchor is
no heading of the reference is still followed. One at a code's entry in the
diagnostic index, such as `docs/reference/diagnostics.md#nupp2004`, prints that
entry. One at another page prints that page's section, read from the checkout
the compiler runs from. Without a checkout, it prints the reference sections
that cover the codes carrying the pointer. `--for CODE` goes the other
way and prints whichever sections explain a diagnostic, which is what a reader
holding one actually has:

```bash
nupp reference --for NUPP2004
```

A code that no section covers says so and points at [`explain`](#explain), which
is where every code answers. The listing above names every section, so nothing
has to be guessed at.

#### Chapter guarantees

The chapters are generated from the compiler, so they cannot describe a
construct the compiler does not have. Their examples compile in the test suite,
and every cited diagnostic code resolves through `nupp explain`.

::: seealso
- [diagnostics.md](diagnostics.md) for the codes `--for` resolves
- [tour.md](../getting-started/tour.md) for the same material written for a
  first read rather than for pasting
:::

### `completions`

```text [nupp completions --help]
Print a shell completion script.

Examples:

    nupp completions bash
    nupp completions zsh
    nupp completions fish

Usage:
  nupp completions SHELL

Arguments:
  SHELL  Shell whose completion script to print.

Options:
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

The script asks `nupp` itself what fits at the cursor, through a hidden
`__complete` command that reads the same derived command records that parse
arguments and render help. A new command and its options appear without a second
edit, each command offers only its own options, and a value that names a file or
directory is handed to the shell's own path completion. Install it for the shell
that runs `nupp`:

```bash
# Bash: add this to ~/.bashrc.
eval "$(nupp completions bash)"

# Zsh: write _nupp into a directory on fpath.
nupp completions zsh > "${fpath[1]}/_nupp"

# Fish
nupp completions fish > ~/.config/fish/completions/nupp.fish
```

```text [nupp completions bash]
# Completion for nupp; generated from io.cli.
_nupp() {
  local cur="${COMP_WORDS[COMP_CWORD]}"
  local words=( "${COMP_WORDS[@]:1}" )
  local IFS=$'\n'
  local reply=( $(nupp __complete bash "$COMP_CWORD" "${words[@]}") )
  case "${reply[0]}" in
    :files) compopt -o filenames 2>/dev/null; COMPREPLY=( $(compgen -f -- "$cur") ) ;;
    :dirs) compopt -o filenames 2>/dev/null; COMPREPLY=( $(compgen -d -- "$cur") ) ;;
    *) COMPREPLY=( "${reply[@]}" ) ;;
  esac
}
complete -F _nupp nupp
```

### `test`

```text [nupp test --help]
Build and run project tests.

Coverage options belong to Nupp. Every other argument is preserved in
order for the bundled runner or the project's configured test command.
The bundled runner accepts suite names, `--json`, `--verbose`, `--jobs=N`,
repeated `--group=NAME`, `--exclude=SUITE`, `--exclude-group=NAME`, one of
`--lane=shared|shell|isolated`, `--list-suites`, `--list-cases`,
`--list-groups`, `--case=SUITE/CASE`, `--rerun=REPORT`, and
`--scope=unit|component|integration|delivery|all`, `--fresh`, `--audit`, and
`--timings[=N]`. Those remain forwarded arguments rather than fields of this
command because a project may configure a different test executable.

Coverage uses `build/coverage` without changing the ordinary build cache
and writes under `build/reports/coverage` by default. `--report-json` reads
that report without rebuilding or rerunning tests.

Examples:

    nupp test
    nupp test clitest doctest
    nupp test --group=docs --json
    nupp test --coverage clitest

Usage:
  nupp test [options] [ARG...]

Arguments:
  ARG  Arguments owned by the selected test command.

Options:
  --root DIR          Project directory, overriding manifest discovery.
  --coverage          Run against a separately instrumented build.
  --debug             Save each failure's stack and variables for `nupp debug`.
  --coverage-out DIR  Directory for coverage HTML, JSON, and LCOV files.
  --report-json       Print an existing coverage report without running tests.
  --schema            Print the JSON Schema of JSON output and exit.
  -h, --help          Show this help
  --color[=WHEN]      When to color output: always, never, or auto
  --no-color          Never color output
```

These examples run in Nupp's own repository, whose runner takes a suite name.
Progress prints `.` when a unit
passes, `S` when all of it is skipped, `N` when it could not execute, and `E`
when it contains a failure. A parallel unit is a suite slice rather than one
test, which keeps large runs compact; the failure report still names every
failing test:

```text [nupp test elseiftest]
........

8 tests, 8 passed, 0 skipped, 0 failed (1972.3ms)

Timing: 2.0s wall, 2.0s of suite work

  slowest suites                  wall     load    hooks    cases  tests
  elseiftest                      2.0s     24ms      0ms     1.9s      8

  slowest tests                                             wall
  elseiftest / canBeAllowedByNameOrCode                    427ms
  elseiftest / allowsAdjacentConditionsThatCouldBothHol    411ms
  elseiftest / offersAMachineApplicableFix                 276ms
  elseiftest / flagsAdjacentMutuallyExclusiveConditions    273ms
  elseiftest / allowsAdditionalStatementsInTheElse         154ms
  elseiftest / allowsAnAnnotatedNestedIf                   137ms
  elseiftest / canBeTurnedOff                              135ms
  elseiftest / flagsAnElseContainingOnlyAnIf               134ms
```

The timing report is the slowest fifteen of each by default; `--timings` asks
for all of them, `--timings=N` for N, and `--timings=0` for none.

With `--json` the progress marks go to stderr and one document stays on stdout:

```json [nupp test elseiftest --json]
{
  "schemaVersion": 1,
  "ok": true,
  "total": 8,
  "passed": 8,
  "skipped": 0,
  "notExecuted": 0,
  "failed": 0,
  "durationMs": 1830.0378417969,
  "tests": [
    {"id": "elseiftest/allowsAnAnnotatedNestedIf",
     "suite": "elseiftest", "name": "allowsAnAnnotatedNestedIf",
     "file": "tests/compiler/syntax/elseiftest.lua", "line": 130,
     "status": "passed", "durationMs": 142.4580078125}
  ],
  "metrics": [],
  "suites": [
    {"suite": "elseiftest", "durationMs": 1830.037841796875,
     "loadMs": 24.1259765625, "hooksMs": 0.394775390625,
     "casesMs": 1805.449462890625, "tests": 8,
     "slowestCase": "canBeAllowedByNameOrCode",
     "slowestCaseMs": 384.158935546875}
  ],
  "shards": []
}
```

`notExecuted` counts cases the current runtime could not support. These records
do not fail the run. `--list-cases` prints stable IDs, `--case` selects one, and
`--rerun` reads the failed records from an earlier JSON report, and refuses one
whose `schemaVersion` is not its own.

A failing record carries the message and the file and line the error came from.
`suites` says what a suite cost beyond its cases -- compiling or loading it, and
its `beforeAll` -- and `shards` is one record per worker process, empty here
because a single named suite runs in one.

::: seealso
- [testing.md](../learn/projects/testing.md#test-configuration) for the `test` table in
  the manifest
- [testing.md](../learn/projects/testing.md#bringing-your-own-harness) for what a runner
  other than Nupp's has to write
- [testing.md](../learn/projects/testing.md#coverage) for running the same suites
  under instrumentation
:::

### `task`

```text [nupp task --help]
List, inspect, or run project tasks from the manifest.

With `--list`, lists build targets plus configured actions, or inspects NAME.
Otherwise runs `tasks.<name>` from the manifest: builds `tasks.<name>.build` first
when it names one, then executes `tasks.<name>.argv` from `tasks.<name>.cwd` (the
project root by default) with every trailing argument appended.

Examples:

    nupp task --list
    nupp task --list app
    nupp task serve --port 8080

Usage:
  nupp task [options] [NAME] [ARG...]

Arguments:
  NAME  Configured task to run, or inspect with --list.
  ARG   Arguments appended to the configured command.

Options:
  --root DIR      Project directory, overriding manifest discovery.
  --list, -l      List project tasks, or inspect NAME.
  --format FORMAT, --json, --text
                  Select the list representation.
  --schema        Print the JSON Schema of list output and exit.
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

The list marks the default build target:

```text [nupp task --list]
task           kind    description
app (default)  binary  Build the greeter
greet          task    Print a greeting
test           test    Build and run project tests
```

Naming one after `--list` prints its effective configuration, inherited
manifest defaults included:

```text [nupp task --list app]
Name: app
Default: yes
Description: Build the greeter
Kind: binary
Category: build
Command: nupp build --target app
Output directory: build
Entries:
  - main
Resources:
  (none)
Dependencies:
  (none)
```

```text [nupp task greet]
Hello, world
```

Listing options go before `NAME`, because everything after a task name is
passed to that task. The exit code is the task command's own. See
[tasks.md](../learn/projects/project-tasks.md) for declaring a task and for the build it runs
first.

### `doc`

```text [nupp doc --help]
Generate API documentation from source comments.

`--kind` names what to produce. Arguments are source paths; with none, the
manifest's configured sources are used.

Examples:

    nupp doc
    nupp doc --kind markdown -o docs/api.md
    nupp doc --kind site --target library --output build/site

Usage:
  nupp doc [options] [PATH...]

Arguments:
  PATH  Source paths to document.

Options:
  --root DIR         Project directory, overriding manifest discovery.
  --kind KIND        What to produce: site, markdown, json, or both.
  --output PATH, -o PATH
                     Output file or directory.
  --target NAME      Document a named manifest target.
  --title TITLE      Documentation title.
  --include-private  Include unexported, internal and private declarations.
  --format FORMAT, --json, --text
                     Select this command's report representation.
  --schema           Print the JSON Schema of JSON output and exit.
  -h, --help         Show this help
  --color[=WHEN]     When to color output: always, never, or auto
  --no-color         Never color output
```

A successful run writes nothing to the terminal. `--json` names what it wrote:

```json [nupp doc --kind markdown -o docs/api.md --json]
{
  "ok": true,
  "diagnostics": [],
  "kind": "markdown",
  "output": "docs/api.md",
  "files": ["docs/api.md"]
}
```

See [doc.md](../learn/tooling/documentation.md) for the docblock tags it reads and for
configuring a documentation target.

### `fixpoint`

```text [nupp fixpoint --help]
Verify a byte-identical self-hosting rebuild.

Examples:

    nupp fixpoint
    nupp fixpoint --binary
    nupp fixpoint --runtime core --package-seed build/seed

Usage:
  nupp fixpoint [options]

Options:
  --runtime RUNTIME   The runtime stages two and three run on: the native core.
  --package-seed DIR  Package the verified core compiler and runtime pair as a
                      seed archive in this directory, then bootstrap from it
                      cold.
  --binary            Verify the packaged binary instead of the compiler.
  --format FORMAT, --json, --text
                      Select the report representation.
  --schema            Print the JSON Schema of JSON output and exit.
  -h, --help          Show this help
  --color[=WHEN]      When to color output: always, never, or auto
  --no-color          Never color output
```

Stage one is built by the pinned core seed; stages two and three are each the
stage before's compiler running on the C bridge built from these sources.
Stages two and three are compared over everything they emitted, the compiler
and every runtime output beside it, and a mismatch names the first file that
differs. The stages stay under `build/core-fixpoint`, with a `receipt.json`
of what each ran on and emitted. Stage one is not compared with anything: it
is these sources as the pinned seed builds them, and the claim starts at stage
two. A mismatch keeps the stages for inspection and exits 1. See
[build.md](../learn/projects/build.md#self-hosting) for what `selfHost`
configures.

`--binary` names the target it packaged and the size the two runs agreed on. A
mismatch keeps both stages for inspection and exits 1. See
[distribution.md](distribution.md) for the packaging check.

`--package-seed DIR` then packages stage three's compiler and runtime as a
release-ready seed archive in `DIR`, with its SHA-256 digest beside it, and
bootstraps from that archive cold -- installed into an empty toolchain cache,
all three stages on the core -- which must reach the same stage three. It
publishes and pins nothing.

### `run`

```text [nupp run --help]
Compile and run a Nupp or Lua program.

The program path divides compiler options from arguments passed to the
loaded chunk. Use `--` before a program path beginning with a dash.
`--watch` is development-only and applies valid changed-body patches at
cooperative poll boundaries.

With `--debug`, an error nothing takes is saved with its stack, variables and
objects, for `nupp debug` to show.

Examples:

    nupp run src/main.nupp
    nupp run src/main.nupp first second

Usage:
  nupp run [options] FILE [ARG...]

Arguments:
  FILE  Program to compile and run.
  ARG   Arguments passed to the program.

Options:
  --root DIR            Project directory, overriding manifest discovery.
  --watch               Keep named function identities patchable at poll
                        points.
  --debug               Save each failure's stack and variables for `nupp
                        debug`.
  --gpu-costs PATH      Write GPU operation costs and device timestamps to this
                        JSONL file.
  --write-profile FILE  Write what the program's functions did, for `nupp build
                        --profile` to guess from.
  -h, --help            Show this help
  --color[=WHEN]        When to color output: always, never, or auto
  --no-color            Never color output
```

The first non-option argument names the program. The remaining arguments,
including options, go to the program as varargs and in `io.cli.args`.
Index 0 holds the program name and index 1 holds its first argument.

`nupp run` checks a `.nupp` file and runs it on the Nupp VM. Legacy
`.lua` scripts can read the same arguments through `arg`.

```text [nupp run src/main.nupp]
Hello, world
```

::: seealso
- [performance.md](../learn/performance/index.md) for what to measure before
  changing anything
- [hot-reload.md](../learn/projects/hot-reload.md) for `--watch` and the poll points a
  program has to reach
:::

### `debug`

```text [nupp debug --help]
Run a program and look at why it failed.

Examples:

    nupp debug run src/main.nupp
    nupp debug overview k7f2
    nupp debug state k7f2@1 state.score

Usage:
  nupp debug

Commands:
  run       Run a program or a test, and say how it ended and where it failed.
  overview  Say what a saved run did and where it failed.
  state     Show the stack, variables and objects of a failure.
  list      List the project's saved runs, newest first.
  keep      Keep a saved run past the 7 days, or stop keeping it.
  delete    Delete a saved run, with its reports and output.

Options:
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

[Debugging with an agent](../learn/tooling/debugger.md) covers what a run saves,
where it is kept, and what an answer shows of a program's values.

```text [nupp debug run --help]
Run a program or a test, and say how it ended and where it failed.

It runs in a process of its own until it ends or its time is up, with a report
saved of each error nothing took. `state` shows the stack and variables of one.
The exit status is 0 when the run was made, however the program did.

Examples:

    nupp debug run src/main.nupp first second
    nupp debug run --test=scoretest/combos

Usage:
  nupp debug run [options] [FILE] [ARG...]

Arguments:
  FILE  Program to run, a file in the project.
  ARG   Arguments passed to the program.

Options:
  --root DIR         Project directory, overriding manifest discovery.
  --test SUITE/CASE  A test to run in place of a program, as SUITE/CASE.
  --timeout SECONDS  How many seconds it may run, 60 by default.
  --disclose LEVEL   Show values or structure alone, whoever started the run.
  --format FORMAT, --json, --text
                     Select the report representation.
  --schema           Print the JSON Schema of JSON output and exit.
  -h, --help         Show this help
  --color[=WHEN]     When to color output: always, never, or auto
  --no-color         Never color output
```

```text [nupp debug overview --help]
Say what a saved run did and where it failed.

Each failure has a name such as k7f2@1, which `state` takes.

Examples:

    nupp debug overview k7f2
    nupp debug overview k7f2 --json

Usage:
  nupp debug overview [options] RUN

Arguments:
  RUN  The run's name, as `run` gave it.

Options:
  --root DIR        Project directory, overriding manifest discovery.
  --disclose LEVEL  Show values or structure alone, whoever started the run.
  --format FORMAT, --json, --text
                    Select the report representation.
  --schema          Print the JSON Schema of JSON output and exit.
  -h, --help        Show this help
  --color[=WHEN]    When to color output: always, never, or auto
  --no-color        Never color output
```

```text [nupp debug state --help]
Show the stack, variables and objects of a failure.

With no path, it shows each frame's position, source and variables. A path
names a variable and what it holds, as source does. It is read in the innermost
frame that has the variable, unless --frame says another.

Examples:

    nupp debug state k7f2@1
    nupp debug state k7f2@1 state.players[3].name
    nupp debug state k7f2@1 items --after=64

Usage:
  nupp debug state [options] MOMENT [PATH]

Arguments:
  MOMENT  The moment to look at, such as k7f2@1 for a run's first failure.
  PATH    What to show: a variable, then its fields, indexes and keys.

Options:
  --root DIR        Project directory, overriding manifest discovery.
  --frame N         The one frame to show or read the path in, 0 for the
                    innermost.
  --first N         How many of a collection's entries to show.
  --after N         How many of its entries to pass over first.
  --disclose LEVEL  Show values or structure alone, whoever started the run.
  --format FORMAT, --json, --text
                    Select the report representation.
  --schema          Print the JSON Schema of JSON output and exit.
  -h, --help        Show this help
  --color[=WHEN]    When to color output: always, never, or auto
  --no-color        Never color output
```

```text [nupp debug list --help]
List the project's saved runs, newest first.

A run goes after 7 days, or when the project's runs pass 2 GiB, unless `keep`
marks it.

Examples:

    nupp debug list

Usage:
  nupp debug list [options]

Options:
  --root DIR      Project directory, overriding manifest discovery.
  --format FORMAT, --json, --text
                  Select the report representation.
  --schema        Print the JSON Schema of JSON output and exit.
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

```text [nupp debug keep --help]
Keep a saved run past the 7 days, or stop keeping it.

Examples:

    nupp debug keep k7f2
    nupp debug keep k7f2 --off

Usage:
  nupp debug keep [options] RUN

Arguments:
  RUN  The run's name.

Options:
  --root DIR      Project directory, overriding manifest discovery.
  --off           Let the run go when its time comes.
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

```text [nupp debug delete --help]
Delete a saved run, with its reports and output.

Examples:

    nupp debug delete k7f2

Usage:
  nupp debug delete [options] RUN

Arguments:
  RUN  The run's name.

Options:
  --root DIR      Project directory, overriding manifest discovery.
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

### `mcp`

```text [nupp mcp --help]
Serve this project's debugger and compiler to an agent, over MCP.

A client starts this and talks to it on standard input and output. Its tools
run a program or test and show where it failed (run, overview, state), and give
what `nupp check`, `explain`, `reference` and `lsp` print.

An agent sees the values of programs it starts, and only the structure of what
a person ran. `--disclose=structure` hides every program's values.

Examples:

    nupp mcp
    nupp mcp --disclose=structure

Usage:
  nupp mcp [options]

Options:
  --root DIR        Project directory, overriding manifest discovery.
  --disclose LEVEL  Show `values` or `structure` alone, whoever started a run.
  -h, --help        Show this help
  --color[=WHEN]    When to color output: always, never, or auto
  --no-color        Never color output
```

[Setting up a client](../learn/tooling/debugger.md#setting-up-a-client) shows
how an agent starts it.

### `import-c`

```text [nupp import-c --help]
Generate typed Nupp bindings from a C header.

Examples:

    nupp import-c include/widget.h
    nupp import-c -l widget -o src/widget.nupp include/widget.h
    nupp import-c --inspect --json include/widget.h

Usage:
  nupp import-c [options] HEADER

Arguments:
  HEADER  C header to import.

Options:
  --root DIR           Project directory, overriding manifest discovery.
  --output FILE, -o FILE
                       Write the generated module to this file.
  --lib NAME, -l NAME  Name the native library loaded by the bindings.
  --bridge-out FILE    Emit C wrappers for eligible static inline functions.
  --inspect            Report declaration dispositions without writing output.
  --format FORMAT, --json, --text
                       Select the report representation.
  --schema             Print the JSON Schema of JSON output and exit.
  -h, --help           Show this help
  --color[=WHEN]       When to color output: always, never, or auto
  --no-color           Never color output
```

It writes a committed, hand-editable module of `cdef` declarations, formatted as
`nupp fmt` formats it. The output path names the module, so it must sit beneath
an include root and spell each module segment in lowercase luacase; without
`-o` it is the header's basename in that spelling. Given `native/mini.h`:

```c
struct mini_point {
    double x;
    double y;
};

double mini_length(const struct mini_point *point);
int mini_version(void);
```

The command reports the path it wrote:

```text [nupp import-c native/mini.h --lib mini -o src/mini.nupp]
src/mini.nupp
```

```nupp [src/mini.nupp]
-- generated by nupp import-c from mini.h
-- committed and hand-editable: fix or extend freely, re-import
-- only when the header changes.


cdef struct mini_point
    x: float
    y: float
end

cdef function mini_length(point: mini_point*?): float from"mini"
cdef function mini_version(): int32 from"mini"

return {mini_point = mini_point, mini_length = mini_length, mini_version = mini_version}
```

Every imported pointer is nullable unless you edit the generated module to add
a stronger reviewed contract. Fixed arrays retain their bounds, function
pointers remain typed in fields, parameters, results and pointer nesting, and a
typedef-named anonymous aggregate keeps its typedef identity. A declaration the
importer cannot type is left out with a readable `-- import-c: skipped` comment.

#### Inspecting a header

`--inspect` reports what each declaration would lower to and writes nothing,
neither the default module nor an `-o` path:

```bash
nupp import-c native/image.h --inspect
nupp import-c native/image.h --inspect --json
nupp import-c --schema
```

Text inspection prints `direct N, bridged N, skipped N`. JSON also carries the
warning strings and structured `dispositions`, where `direct`, `type-only`,
`bridge-inline`, `bridge-macro` and `skipped` distinguish the lowering
available. A skipped `static inline` function carries
`reason: "bridge-required"`.

#### Bridging static inline functions

A `static inline` definition has no symbol for FFI to load, so ask for wrappers
beside the editable module:

```bash
nupp import-c native/image.h \
  --lib build/lib/libimage.so \
  --bridge-out build/generated/image_bridge.c \
  -o src/native/image.nupp
```

On success, text mode prints the Nupp output path. JSON reports this shape:

```json
{
  "ok": true,
  "output": "src/native/image.nupp",
  "bridgeOutput": "build/generated/image_bridge.c",
  "warnings": [],
  "direct": 1,
  "bridged": 2,
  "skipped": 0,
  "dispositions": [
    {"name": "image_version", "kind": "direct"},
    {
      "name": "image_triple",
      "kind": "bridge-inline",
      "symbol": "__nupp_bridge_..."
    }
  ]
}
```

The command emits C but does not compile it. Build that file into the exact
library named by `--lib`, with the header's include paths, definitions and C
flags. Function-like macros cannot be typed on this command line; configure
their explicit signatures under a C dependency's `bindings.macros`. Combining
`--bridge-out` with `--inspect` previews which inline functions would bridge but
still writes no file.

See [c-interop.md](../learn/runtime/c-interop/index.md#header-only-functions) for complete
direct and bridge headers, a runnable header-only manifest, macro recipe types,
emitted C, ownership refinements, and supported limits.

### `migrate`

```text [nupp migrate --help]
Migrates annotated Lua, retired serialization APIs, methods, or a package's edition.

Annotated Lua moves to a checked `.nupp` destination. Serialization
migrations update `.nupp` files only after the replacement type-checks.
`--dialect imports` rewrites `require` calls as imports, and warns about each
one it leaves. `--edition 2` rewrites the package in a directory, `.` by default, to
edition 2 and flags each site it cannot rewrite.
`--methods` moves each function in a type's block to after the block, as
`function Type.name(...)`, and lists each one it cannot move with its reason.

Examples:

    nupp migrate --dry-run src/legacy.lua
    nupp migrate src/legacy.lua
    nupp migrate --dialect luacats src/one.lua src/two.lua
    nupp migrate --edition 2 --dry-run
    nupp migrate --methods src/shapes.nupp

Usage:
  nupp migrate [options] [FILE...]

Arguments:
  FILE  Files to migrate, or with --edition the package directory.

Options:
  --dry-run          Print the migration plan without changing files.
  --dialect DIALECT  Select the source migration dialect.
  --edition EDITION  Migrate a package to this edition.
  --methods          Move the functions in each type's block to after the
                     block.
  --format FORMAT, --json, --text
                     Select the report representation.
  --schema           Print the JSON Schema of JSON output and exit.
  -h, --help         Show this help
  --color[=WHEN]     When to color output: always, never, or auto
  --no-color         Never color output
```

The annotated-Lua guide describes [always-on comment
ingestion](../learn/projects/integrations/luacats.md) and the shared command/editor migration
planner. `--dry-run` reports the complete plan without writing or removing files.

`--edition 2` migrates the package whose directory it is given, `.` by
default, to [edition 2](../learn/projects/build.md#migrating-to-edition-2). It
checks each module by edition 1 and rewrites what edition 2 reads differently
from the checked types: a loop over an array whose index only indexes it, an
append counted from the length, a constant position, `number`, the long sized
names, an empty `{}`, and a string made from byte values and read only as bytes,
which becomes a `bytes.Buffer`. Every other such site is reported as a `NUPP2157`
warning with its rule and its reason, a note `rule: RULE` under `--json`, and
left unchanged. The `groups.lua` in the package's `tests` directory becomes
`groups.nupp` when it checks as Nupp. The manifest takes `edition = 2`, so running the tool again
changes nothing. Positions are in the files as they were before the run, and
each migrated file lists its `rewrites` by rule and position.

### `export-c`

```text [nupp export-c --help]
Export canonical C declarations for Nupp structs.

Examples:

    nupp export-c -o include/game.h src/game.nupp game.Position
    nupp export-c --target library -o include/library.h src/library.nupp library.Widget
    nupp export-c --json -o include/game.h src/game.nupp game.Position

Usage:
  nupp export-c [options] INPUT...

Arguments:
  INPUT  Source files and declarations to export.

Options:
  --root DIR      Project directory, overriding manifest discovery.
  --output FILE, -o FILE
                  Write the generated header to this file.
  --target NAME   Use a named manifest build target.
  --format FORMAT, --json, --text
                  Select the report representation.
  --schema        Print the JSON Schema of JSON output and exit.
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

The command writes one target-specific header from selected exported structs
and `cdef` functions. It includes transitive layout dependencies, stable C
names, layout assertions, and the typed declarations used by native wrappers.
See [c-interop.md](../learn/runtime/c-interop/index.md#export-ordinary-structs-to-c) for
what a struct has to be for a header to be exportable from it.

### `lsp`

```text [nupp lsp --help]
Language-server and semantic source operations.

`nupp lsp serve [root]` runs the language server over stdio. Semantic
operations are `nupp lsp inspect`, `nupp lsp definition`,
`nupp lsp references`, `nupp lsp symbols`, `nupp lsp rename`, and
`nupp lsp actions`.
Artifact operations are `nupp lsp artifacts` and `nupp lsp artifact`.

Operation-only options: references only: `--include-declaration` and
`--symbol`; symbols only: `--file`; rename only: `--write`; actions only:
`--only`; artifact only: `--kind`.
Ask `nupp lsp <operation> --schema` for an operation's JSON schema.
Source positions are one-based byte line and column numbers. Rename
previews by default and changes files only with `--write`.

Examples:

    nupp lsp serve
    nupp lsp inspect src/main.nupp 12 8
    nupp lsp references --include-declaration src/main.nupp 12 8
    nupp lsp artifact --kind bytecode src/main.nupp

Usage:
  nupp lsp

Commands:
  serve       Run the language server over stdio.
  inspect     Describe the symbol at a position.
  definition  Find where the symbol at a position is defined.
  references  Find semantic references to the symbol at a position, or to a
              name.
  symbols     Search workspace or document symbols.
  rename      Rename a symbol and every semantic reference to it.
  actions     List code actions available at a position.
  artifacts   List the compiled artifacts available at a position.
  artifact    Print what a file compiles to.

Options:
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

`inspect` describes the symbol under a position:

```json [nupp lsp inspect --json src/main.nupp 3 13]
{
  "symbol": {
    "name": "greet",
    "kind": "variable",
    "type": "function(name: string): string",
    "range": {
      "start": {"line": 3, "column": 13, "offset": 45},
      "end": {"line": 3, "column": 18, "offset": 50}
    }
  }
}
```

`definition` returns the site a name was bound at:

```json [nupp lsp definition --json src/main.nupp 3 7]
{
  "definition": {
    "file": "src/main.nupp",
    "range": {
      "start": {"line": 1, "column": 7, "offset": 7},
      "end": {"line": 1, "column": 12, "offset": 12}
    }
  }
}
```

`references` returns semantic references rather than matching by name, and adds
the declaration with `--include-declaration`:

```json [nupp lsp references --json --include-declaration src/greet.nupp 2 16]
{
  "declarationIncluded": true,
  "references": [
    {"file": "src/greet.nupp",
     "range": {"start": {"line": 2, "column": 16, "offset": 44},
               "end": {"line": 2, "column": 21, "offset": 49}}},
    {"file": "src/greet.nupp",
     "range": {"start": {"line": 6, "column": 17, "offset": 122},
               "end": {"line": 6, "column": 22, "offset": 127}}}
  ]
}
```

A method's references include the calls that reach it through an interface it
implements. Each carries an `interface` field, such as `Closeable.close`. With
`--symbol NAME` in place of a position, `references` gives the answer
[`nupp grep`](#grep) does:

```bash
nupp lsp references --json --symbol greet.greet
```

`rename` previews as a diff and changes files only with `--write`:

```text [nupp lsp rename src/greet.nupp 2 16 hello]
--- src/greet.nupp
+++ src/greet.nupp
@@ 2:16 @@
-greet
+hello
@@ 6:17 @@
-greet
+hello
```

`actions` lists what can be applied at a position, and `--json` carries the
edits with each one. On the `else` of a file whose conditional the `else-if`
lint reports:

```text [nupp lsp actions src/scratch.nupp 4 5]
quickfix: write `elseif`
```

`symbols` searches the workspace, or one document with `--file`. Each line is
the kind, the name, and where it was declared:

```text [nupp lsp symbols greet]
function greet src/greet.nupp:2:16
```

`nupp help lsp` shows a merged option list; each of `--include-declaration`,
`--symbol`, `--file`, `--only` and `--write` belongs to exactly one operation. Every
operation prints its own schema for `--schema`.

::: seealso
- [lsp.md](../learn/tooling/language-server.md) for what the resident server supports
- [editors.md](../learn/tooling/editors.md) for wiring it into an editor
- [diagnostics.md](diagnostics.md) for the codes a quickfix answers
:::

### `snapshot`

```text [nupp snapshot --help]
Read a save that `nupp.snapshot` wrote.

Examples:

    nupp snapshot inspect world.save

Usage:
  nupp snapshot

Commands:
  inspect  Show where a save's bytes go.

Options:
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

`inspect` reads a save made by `nupp.snapshot.save` or `nupp.snapshot.durable`
without restoring it, so it needs none of the program that wrote it:

```text [nupp snapshot inspect --help]
Show where a save's bytes go.

Lists the save's roots, the types of its objects and the field paths they
sit at, each from the most bytes to the least. The sizes are from before
compression. A path's bytes include those of the paths under it, and `[]`
stands for every entry of a sequence.

Examples:

    nupp snapshot inspect world.save
    nupp snapshot inspect --json world.save

Usage:
  nupp snapshot inspect [options] FILE

Arguments:
  FILE  Save to read.

Options:
  --format FORMAT, --json, --text
                  Select the report representation.
  --schema        Print the JSON Schema of JSON output and exit.
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

The report starts with the save's length, then lists the bytes and the objects
of each root, type and path:

```text
world.save: 178 bytes, 721 before compression

       bytes   objects

Roots
         721        95  value

Types
         312        33  string
         277        32  table
          97        30  Actor

Paths
         679        95  value
         666        93  value.actors
         632        92  value.actors[]
         291        30  value.actors[].name
         251        32  value.actors[].tags
          13         2  value.actors[].tags[]
           8         1  value<key>
```

A string or a table that several paths reach is written once and counts at the
first of them. A path of more than six steps counts at its sixth. The text
report shows the first 20 rows of each list, and `--json` has them all.

`nupp.snapshot.sizes` gives a program the same report, so a test can fail when a
save grows past a number of bytes.

### `version`

```text [nupp version --help]
Print the compiler version.

The text form is the single line `nupp VERSION`, which is what an install
script should read. `nupp --version` prints the same line.

Examples:

    nupp version
    nupp --version
    nupp version --json

Usage:
  nupp version [options]

Options:
  --format FORMAT, --json, --text
                  Select the report representation.
  --schema        Print the JSON Schema of JSON output and exit.
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

The text form is one line and stays one line, in the shape an install script or
a packaging recipe already expects:

```text
nupp 1.2.3
```

A version with a `-dev` suffix is a checkout between releases rather than a
release. A release is a tag, the tag is built from the commit that set the
number, and release CI runs the archived binary and compares what it prints to
the tag before publishing it.

The `runtime` field in `--json` reports the Lua compatibility string
returned by `_VERSION`. Nupp runs on its own VM.

```json
{"ok": true, "runtime": "Lua 5.5", "version": "1.2.3"}
```

Answering costs nothing but starting the process: the number is a string in the
compiler and reaching it loads no part of the compiler it names. That makes it
the cheapest way to tell whether an install works at all.

### `help`

```text [nupp help --help]
Show general or command-specific help.

With no command, prints the command list.

Examples:

    nupp help
    nupp help build
    nupp help lsp rename

Usage:
  nupp help [COMMAND...]

Arguments:
  COMMAND  Command path to describe.

Options:
  -h, --help      Show this help
  --color[=WHEN]  When to color output: always, never, or auto
  --no-color      Never color output
```

Bare `nupp` prints the same list:

```text [nupp help]
Nupp compiler and project tool.

Examples:

    nupp check
    nupp build
    nupp run src/main.nupp

Usage:
  nupp <command> [options]
  nupp help [command ...]
  nupp --version

Commands:
  init             Create a project from a template.
  ast              Dump a Nupp file's parsed syntax tree as JSON.
  bc               Show the bytecode a Nupp file compiles to.
  check            Type-check source without building it.
  duplicates       Finds repeated statements across project sources, including
                   function sections.
  fmt              Format Nupp source.
  grep             Finds what a name declares and every use of it.
  build            Build a configured project target.
  clean            Remove build outputs configured in the manifest.
  bench            Run isolated benchmark programs.
  lints            List the lints and the level each runs at.
  ownership-audit  List foreign pointer contracts and unsafe assertion sites.
  explain          Describe a diagnostic code, with an example either way.
  reference        List or print a focused Nupp reference chapter.
  completions      Print a shell completion script.
  test             Build and run project tests.
  task             List, inspect, or run project tasks from the manifest.
  doc              Generate API documentation from source comments.
  fixpoint         Verify a byte-identical self-hosting rebuild.
  run              Compile and run a Nupp or Lua program.
  debug            Run a program and look at why it failed.
  mcp              Serve this project's debugger and compiler to an agent, over
                   MCP.
  import-c         Generate typed Nupp bindings from a C header.
  migrate          Migrates annotated Lua, retired serialization APIs, methods,
                   or a package's edition.
  export-c         Export canonical C declarations for Nupp structs.
  lsp              Language-server and semantic source operations.
  snapshot         Read a save that `nupp.snapshot` wrote.
  version          Print the compiler version.
  help             Show general or command-specific help.

Run 'nupp help <command>' for command-specific help.
```
