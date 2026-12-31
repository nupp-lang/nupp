---
order: 200
---

# Tooling

The `nupp` command runs the checker, formatter, build system, documentation
generator, language server, profiler and interop tools. The checker, editor,
and build share the type system and incremental engine; documentation uses the
same lossless parser without invoking the checker.

```bash
nupp check
nupp build
nupp test
```

Every command takes `-h`, and `nupp help <command>` prints the same reference.

| Command | Purpose | More |
| --- | --- | --- |
| `init` | Create an application or library | [Getting started](../../getting-started/index.md#project-templates) |
| `check` | Type-check the project | [cli.md](../../reference/cli.md) |
| `build` | Check a library, or build a VM program binary or documentation site | [build.md](../projects/build.md) |
| `run` | Compile and run | [cli.md](../../reference/cli.md#run) |
| `test` | Build, then run the bundled or configured suite | [testing.md](../projects/testing.md) |
| `fmt` | Format; fixed style | [fmt.md](formatter.md) |
| `doc` | Generate API documentation from source | [doc.md](documentation.md) |
| `lsp` | Language server, and CLI equivalents | [lsp.md](language-server.md) |
| `debug` | Run a program and look at why it failed | [debugger.md](debugger.md) |
| `mcp` | Serve the debugger and compiler to an agent | [debugger.md](debugger.md) |
| `explain` | Describe a diagnostic code | [diagnostics.md](../../reference/diagnostics.md) |
| `lints` | List the lints and their levels | [lints.md](../../reference/lints.md) |
| `import-c` | Turn a C header into declarations | [c-interop.md](../runtime/c-interop/index.md) |
| `export-c` | Export Nupp struct layouts and entry declarations | [c-interop.md](../runtime/c-interop/index.md) |
| `migrate` | Rewrite retired APIs, imports, methods, or a package's edition | [cli.md](../../reference/cli.md#migrate) |
| `bc` | Show the core instructions a file compiles to | [performance.md](../performance/index.md) |
| `bench` | Run isolated benchmark programs | [benchmarks.md](../performance/benchmarks.md) |
| `reference` | Print focused language and tool reference | [diagnostics.md](../../reference/diagnostics.md) |
| `ownership-audit` | Report resource obligations and transfers | [ownership.md](../runtime/ownership/index.md) |
| `test --coverage` | Aggregate Nupp coverage data | [testing.md](../projects/testing.md) |
| `completions` | Generate shell completion definitions | [cli.md](../../reference/cli.md) |
| `task` | List or run project tasks | [project-tasks.md](../projects/project-tasks.md) |
| `clean` | Remove configured build outputs | [build.md](../projects/build.md) |
| `fixpoint` | Verify the self-hosting rebuild | [distribution.md](../../reference/distribution.md) |
| `ast` | Dump a parsed syntax tree | [cli.md](../../reference/cli.md) |
| `version` | Print the compiler version | [cli.md](../../reference/cli.md) |

## Checking

```bash
nupp check              # the whole configured project
nupp check src/app.nupp # one file
```

Check the whole project rather than the file you changed. That is what lets Nupp
verify module boundaries, ownership contracts, and project lint settings
together. See [file types](../language/file-types.md) for what each extension
is checked for, and [modules](../language/modules.md) for the boundaries it
checks.

## Machine-readable output

Every command that produces data takes `--format json` (written `--json`), and
each one also takes `--schema`, which prints the JSON Schema of that output. A
test runs each command for real and validates its output against its own schema,
so the two cannot drift.

```bash
nupp check --json
nupp check --schema
nupp build --json      # diagnostics, the target, and every path written
nupp test --json       # a record per test: name, status, duration, failure
```

Color is off whenever output is not a terminal, so a pipe never carries escape
codes. `--color=always` forces it back on; `NO_COLOR`, `CLICOLOR_FORCE`, and
`TERM=dumb` are honored. See [JSON and
schemas](../../reference/cli.md#json-and-schemas) for the options every command
shares.

## Diagnostics

Every diagnostic has a stable code, a source span, and often a
machine-applicable fix. `nupp explain` turns the code into the rule, a program
that reports it, and the same program corrected:

```bash
nupp explain NUPP2119
```

See [diagnostics](../../reference/diagnostics.md) for the format and the JSON
shape, and [lints](../../reference/lints.md) for the ones a project can configure
or suppress.

## Editors

`nupp lsp serve` speaks LSP over stdio. It provides diagnostics, hover,
completion, signature help, go-to-definition, references, rename, document and
workspace symbols, semantic tokens, folding, selection ranges, formatting, and
the checker's code-action quick fixes.

The same operations are available without an editor, which is what makes them
usable from a script or an agent:

```bash
nupp lsp inspect --json FILE LINE COLUMN
nupp lsp definition --json FILE LINE COLUMN
nupp lsp references --json --include-declaration FILE LINE COLUMN
nupp grep --json NAME                        # a definition and its uses, by name
nupp lsp symbols --json [--file FILE] [PATTERN]
nupp lsp rename FILE LINE COLUMN NEW_NAME    # previews; --write applies
nupp lsp actions --json --only quickfix FILE LINE COLUMN
```

Positions are 1-based byte line and column numbers, matching the compiler's
diagnostics.

::: seealso
- [editors.md](editors.md) for the VS Code extension and the Claude
  Code plugin in `editors/`
- [lsp.md](language-server.md#lsp-features) for every capability the server
  advertises
- [lsp.md](language-server.md#command-line-operations) for the same operations
  from a script
:::

## Formatting

```bash
nupp fmt              # list what is unformatted, project-wide
nupp fmt --write      # rewrite in place
nupp fmt --check      # report only; exits 1 if anything is unformatted
nupp fmt src/x.nupp   # format one file to stdout
```

The formatting rules are fixed. `--width` controls the code wrap column, while
`--no-method-parens` and `fmt.methodParens = false` preserve unparenthesized
method-call sugar. The formatter guarantees the output re-lexes to an identical
token sequence, so it cannot change a quote style, numeric literal, or trailing
comma. See
[formatter](formatter.md#formatter-modes) for what each way of calling it
does with its result.

## Building

```bash
nupp build                    # the default manifest target
nupp build --target docs      # a named target
nupp task --list              # what targets exist
nupp clean --dry-run          # what clean would remove
```

Builds are incremental across processes. A source edit rechecks that module; dependents are only invalidated when its exported interface
changes. See [build system](../projects/build.md) for the manifest, targets,
caching, and native dependencies.

## Hot reload

```bash
nupp run --watch app.nupp
```

At a safe loop boundary, call `debug.reload.poll()`. Function body edits
commit without recreating application state, closures included; broken or
structural edits leave the last good generation running. Watch mode runs on the
VM CLI. See [hot reload](../projects/hot-reload.md#accepted-edits) for which edits
commit and which need a restart.

## Documentation

```bash
nupp doc --kind site -o build/docs src
nupp doc --kind markdown -o docs/api.md src
```

`nupp doc` reads the parser's lossless CST and never invokes the checker or the
code generator, so a documentation build costs parsing and rendering alone. This
site is built by it. See [documentation
generator](documentation.md) for the doc-comment tags, the public surface rule,
and how handwritten pages join the generated ones.
