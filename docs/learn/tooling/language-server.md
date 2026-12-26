---
order: 550
---

# Language server

`nupp lsp serve` speaks LSP over stdio and drives the same checker and
incremental engine a build does, so an editor and `nupp check` agree about what
your code means.

```bash
nupp lsp serve [root]
```

With no root it serves the current directory. `nupp lsp` alone prints the
operations it offers. See [editors.md](editors.md) for the clients that start
it.

## LSP features

| Capability | Notes |
| --- | --- |
| Diagnostics | Push-based, republished on change |
| Hover | Signature, then the doc comment |
| Completion | Members after `.` and `:`, plus scope and keywords |
| Signature help | One signature; no overloads exist |
| Go to definition | Single location |
| References | Honors `includeDeclaration` |
| Rename | With prepare support |
| Document symbols | Hierarchical, with children |
| Workspace symbols | Case-insensitive substring over exported declarations and every project function |
| Semantic tokens | Full, delta, and range |
| Document highlight | Occurrences of the symbol under the cursor |
| Folding ranges | Any multi-line node |
| Selection ranges | The enclosing node chain |
| Formatting | Whole document and range |
| Code actions | Quick fixes and direct module exports |
| Code lenses | One `Inspect` lens over every checked function, for a client that asked |

Document sync is full text. Inlay hints, go to implementation, call hierarchy
and type hierarchy have no handler, and an unknown request is answered
`method not found` (-32601).

## Duplicate code

The custom `nupp/duplicates` request runs the same audit as
[`nupp duplicates`](../../reference/cli.md#duplicates) over workspace project
sources and open document buffers. It runs on demand and supports request
cancellation; it does not add diagnostics on every edit.

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "method": "nupp/duplicates",
  "params": {
    "options": {"minTokens": 80, "minLines": 8, "mode": "renamed"}
  }
}
```

The server advertises `experimental.nuppDuplicates: true`. The result has the
CLI report shape, with an additional `location` on each occurrence containing
its URI and standard zero-based UTF-16 LSP range. The report's original `range`
remains one-based bytes. Options use camelCase names: `ignoreLiterals`,
`minTokens`, `minLines`, `maxGroups`, and `budget`, plus `mode`.

This request is available to LSP clients; it is not an automatic refactoring
or a built-in editor code action.

## Direct module exports

The **Convert module table to direct exports** action replaces a plain local
module table and its final `export =` with exported declarations. Preview it
from the command line:

```bash
nupp lsp actions --json src/example.nupp 1 1
```

The action preserves comments and public names. It is offered only when removing
the table qualifier leaves bindings and table identity unchanged. Callable
module values, computed members, and ambiguous names need an explicit rewrite.
Local functions published under their own names become `export function`
declarations when their signatures are explicit and their bindings do not
change. Reassignment, competing bindings, and reads before publication prevent
that conversion.

For repository migrations, run the same refactor from the repository root.
The script previews edits and reports files that need review. Pass `--write`
to apply the edits.

```bash
./bin/nupp run scripts/module-exports.lua src/example.nupp
./bin/nupp run scripts/module-exports.lua --write src/example.nupp
```

Pass `--record-namespace` only after checking that callers use the exported
record solely as a namespace. The refactor checks the record body and its
uses within the file. Callers that construct the record or rely on the
record declaration itself need the original export.

## Lifecycle and framing

The server follows the protocol's lifecycle. A request before `initialize` is
answered `ServerNotInitialized` (-32002), and a request after `shutdown` is
answered `InvalidRequest` (-32600). The process exits 0 when `exit` follows
`shutdown`, and 1 when the client exits without `shutdown` or its input ends
without one.

Documents are named by `file:` URIs in any of the spellings RFC 8089 allows for
a local file: `file:///p`, `file://localhost/p`, and `file:/p` all name `/p`, and
answers name it `file:///p`. Positions follow the protocol's line breaks, so
`\n`, `\r\n`, and a lone `\r` each end a line.

A frame whose body is not JSON is answered `ParseError` (-32700), and JSON that
is not a request or notification is answered `InvalidRequest`. Both answers
carry a null `id`, and the session goes on. A frame may declare at most 64 MiB,
which is also the largest document the server takes. A larger `Content-Length`
ends the session with a message on stderr and exit status 1, because the only
way past such a frame is to read it.

## Cancellation

The server reads its input while it is working, so news of a request can reach
it before that request is finished. A `$/cancelRequest` read before the request
it names is dispatched answers that request `RequestCancelled` without doing
the work:

```json
{"jsonrpc": "2.0", "id": 7,
 "error": {"code": -32800, "message": "request cancelled"}}
```

One read while the request is being answered stops the work at the next point
it offers. Every module checked and every file header read on the way to the
answer is such a point, as is each poll of an isolated comptime evaluation.
Work abandoned that way leaves nothing memoized, so the next request recomputes
from where the project actually stands.

## Stale answers

A request is answered from a version of the document, and an edit that arrives
while the answer is being worked out replaces the text its positions are
measured against. That answer is discarded and the request is answered
`ContentModified` instead, which is the client's cue to ask again against the
text it now has:

```json
{"jsonrpc": "2.0", "id": 9,
 "error": {"code": -32801, "message": "document changed while answering"}}
```

An edit the server had already read when it took the request up is not that:
the client sent both, in that order, and the answer it asked for is the one it
gets. `textDocument/publishDiagnostics` carries the `version` of the document
its diagnostics were found in, so an editor that has typed on since drops them
rather than showing them against text it no longer has.

## Workspace folders

A project is a manifest, `package.nupp` or `nupp.lua`. Each one is read under its own manifest, with its own
dependencies, lint levels, language mode and target, so a file is checked the
same way whichever window opened it and whichever folder the server was
launched against. A project still searches its neighbors for modules, so a
`require` that crosses projects resolves as it always did. See
[modules.md](../language/modules.md) for how a module name maps to a file.

A folder the client opened is usually one project, and does not have to be. One
checkout can hold several. A workspace of packages does, and so does a template
beside the compiler that builds it. A file is read under the nearest manifest
at or above it, stopping at the folder that owns it, so each of those projects
is read under its own manifest. A directory with no manifest of its own belongs
to the project above it.

Each project has its own incremental graph, built the first time something asks
that project a question. Buffers the editor has open are overlays in all of
them: a file open in one folder is the module another folder requires, and both
read what you are typing rather than what is saved.

Building one resolves the project's pinned [type
dependencies](../projects/integrations/luacats.md#pin-the-source), so a `kind = "types"`
tree an editor has never fetched is fetched once and the project types the way
its build does.

Which project answered travels with the answer. `nupp/inspect` names it in
`root`, and a `workspace/symbol` result carries the folder its declaration is
in as `data.root`:

```json
{"name": "greet", "kind": "function",
 "detail": "function(name: string): string",
 "root": "/home/you/app"}
```

## Diagnostics in an editor

Diagnostics carry `source: "nupp"`, a code, related information, and a `data`
bag holding `help`, `notes`, and the lint name:

```json
{"range": {"start": {"line": 3, "character": 10},
           "end": {"line": 3, "character": 15}},
 "severity": 1, "code": "NUPP2105", "source": "nupp",
 "message": "unknown variable \"gret\"\n\nhelp: use the suggested visible name",
 "data": {"help": "use the suggested visible name"}}
```

`help` and `notes` are appended to the message text as well, so an editor that
ignores `data` still shows them. Severity maps `error` to Error, `warning` to
Warning, and `note` to Information.

One diagnostic is deliberately quieter in an editor than in a build:
`missing-require` is an error in a build and a warning here. A file
you are typing into is half-written by definition, and the `require` is usually
the next thing you add. See [lints.md](../../reference/lints.md) for the levels a
project sets for the rest of them.

## Code actions

Quick fixes come from the checker, so an editor offers exactly what
`nupp check --json` reports in `fixes`. They are offered anywhere within the
token carrying the diagnostic rather than only at its first byte.

| Title | Reported by |
| --- | --- |
| ``change to `name` `` | a misspelled name within edit distance |
| ``convert with `math.f32.narrow` `` | establishing a binary32 value |
| ``convert with `math.i32.wrap` `` | establishing a signed 32-bit integer |
| ``convert with `math.u32.wrap` `` | establishing an unsigned 32-bit integer |
| ``change the type to `number` `` | preserving a value without a fixed-width guarantee |
| `require("module")` | an unbound module, one fix per candidate module |
| `use bound.name` | the module is already bound in this file |
| `require("m") and use m.name` | the module is not bound yet |
| ``drop `local` `` | a qualified name that also states visibility |
| `mark it local` | a declaration with no visibility |
| `attach it to <moduleLocal>` | a declaration where the module returns a table |
| `import module paths` | a project module or its type written as a full path |

A spelling fix refuses on a tie rather than picking one, and a missing require
offers one fix per candidate module rather than guessing between them.

## Custom requests

Beyond the protocol, the server answers five requests of its own. Each is named
`nupp/<method>`, the `<tool>/<method>` convention rust-analyzer uses, rather
than under the `$/` prefix LSP reserves for messages a peer may drop, and each
has a command-line twin that runs the same handler:

| Request | Command-line form | What it returns |
| --- | --- | --- |
| `nupp/inspect` | `nupp lsp inspect` | The symbol at a position, and which project answered |
| `nupp/artifacts` | `nupp lsp artifacts` | What the buffer compiles to, without compiling it |
| `nupp/artifact` | `nupp lsp artifact` | One compiled artifact of the buffer |
| `nupp/search` | `nupp grep`, `nupp lsp references --symbol` | Where a name is defined, and its uses |
| `nupp/migrate` | `nupp migrate --dry-run` | The plan for migrating an annotated Lua buffer to Nupp |

`nupp/migrate` takes a document, its current `text`, and an optional `dialect`
(`auto`, `luacats`, `emmy` or `luadoc`). The text travels with the request, so a
Lua language server can keep owning the document's synchronization. It returns
`ok: true` with the `sourceUri`, the `destinationUri`, the migrated `text`, the
`edits`, the importer's `warnings` and the `dialect` it resolved, or `ok: false`
and an `error`. It plans and writes nothing; the client applies the plan.

## Compiled artifacts

What a file compiles to, answered for the buffer rather than for the file on
disk. Two requests, because the two questions cost different amounts:

| Request | Cost |
| --- | --- |
| `nupp/artifacts` | The check already done, so a client may ask per function |
| `nupp/artifact` | Lowers the buffer, so a client asks once something is opened |

A lens carries a command the *client* runs, so the server advertises
`codeLensProvider` only for a client whose `initializationOptions` name one:

```json
{"artifacts": {"inspectCommand": "nupp.inspectCompiledFunction"}}
```

A client that names none is offered no lenses, which is what keeps an editor on
an older extension from showing a button over every function that nothing it has
can run. The command on each lens is the one the client gave, so the server never
needs to know what any particular editor calls it.

`nupp/artifacts` takes a document and an optional position and returns the kinds
available and the innermost function the position is in. `nupp/artifact` takes a
document and a `kind`, and returns the artifact or why there is not one. The
core has one lowering, so the `optLevel` a client may still send selects nothing. The kinds the server can produce are advertised under
`capabilities.experimental.nuppArtifacts`, so a client can tell what it may ask
for without asking for it.

| Kind | Language | Mapping |
| --- | --- | --- |
| `bytecode` | `nupp-bytecode` | `lines-collapsible` |
| `image` | `nupp-image` | `lines` |

Both are the core instructions the buffer lowers to, and both say so in
`metadata.backend`, which is `"core"`. `bytecode` is
the instructions laid out against the source: line N holds the first instruction
line N compiled to, a line that compiled to several indents the rest beneath it,
and a line that compiled to nothing is blank, so folding every indented run puts
the two panes back in step. An instruction is written as `nupp bc` writes it:
its index in its function, its opcode, its operands, and after a `;` the
constant or jump target an operand numbers. `image` is the module's own text --
each function's `function NAME` header, its `source`, its `const` rows, its
`lines` table and its code, closed by `end` -- with every
instruction row mapped to the source line its line table names. The mappings
are read from that line table, which the lowering records for every instruction.
The file's requires are not lowered into either: an artifact is the file's own
code.

An artifact that could not be produced returns `available: false` with an
`unavailable` reason and detail, rather than with an empty document. A file that
checks can still fail to lower, and which of those happened is the whole answer.

## Command-line operations

Every navigation and refactoring operation has a command-line form. Each runs
the same in-process session, with no subprocess, which is what makes them
usable from a script or an agent:

```bash
nupp lsp inspect     --json FILE LINE COLUMN
nupp lsp definition  --json FILE LINE COLUMN
nupp lsp references  --json [--include-declaration] FILE LINE COLUMN
nupp lsp references  --json --symbol NAME
nupp lsp symbols     --json [--file FILE] [PATTERN]
nupp lsp rename            FILE LINE COLUMN NEW_NAME
nupp lsp actions     --json [--only quickfix] FILE LINE COLUMN
nupp lsp artifacts   --json FILE LINE COLUMN
nupp lsp artifact    --json --kind bytecode|image FILE
```

Every operation takes `--root DIR` (default `.`), the format group, and
`--schema`. Positions are 1-based byte line and column numbers, matching
compiler diagnostics, and a column pointing into the middle of a multibyte
character is an error rather than a guess.

`rename` previews its project-wide edits and changes files only with
`--write`. It refuses a new name that is not an identifier or is a keyword, and
refuses a symbol not declared in a project file. It also refuses a new name that
would change what the program means: one already bound where the declaration or
a use stands, so that a use would resolve to a different declaration afterwards,
or a member name the module already declares.

`artifact` prints the artifact itself, so `nupp lsp artifact --kind image FILE`
pipes the module's image text like any other command, and `--json` adds the mapping and
the metadata beside it. An artifact that could not be produced is a failure with
the reason on stderr. It reads the language server's unsaved document overlay,
so an editor and a terminal answer for the same bytes.

## Agent workflow

An agent editing Nupp reads the checker first and reaches for the semantic
operations only where a diagnostic does not say enough:

1. Run `nupp check --json`.
2. Apply a whole titled fix from `diagnostics[].fixes` when its title matches
   the intended repair, rather than selecting individual edits from it.
3. Read `related` before changing a cross-file declaration or an ownership
   transfer.
4. Use [`nupp grep NAME`](../../reference/cli.md#grep) to find a definition and
   its callers by name, and `nupp lsp inspect`, `definition`, and `references`
   for a symbol at a position.
5. Re-check after each edit group, and run `nupp test` before committing.
