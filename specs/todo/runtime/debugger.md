---
category: Runtime
---

# Show an agent why a program failed

An agent runs a program or a test, learns where it failed, and reads the
stack, variables and objects as they were when it did. It asks over MCP or
through `nupp debug`, with nothing to step through and no debugger to steer:

```text
run(test = "scoretest/combos")
  k7f2 failed at k7f2@1: assert, score.nupp:88

state(at = "k7f2@1", path = "state.score")
  state.score: integer = -4
```

This spec builds the first release of the
[debugger design](../../design/runtime/debugger-design.md), which holds the
decisions the later parts share. Their specs are listed there.

## Requirements

- R1. Ordinary code pays nothing. Bytecode, stencils and optimized code are
  the same bytes whether debug rows are asked for or not, and `nupp build`
  writes the image it writes today.
- R2. Every error no program code takes leaves a report of the whole stack as
  it was raised, before any cleanup. An error the program catches leaves none.
- R3. Taking a report runs no program code, allocates nothing on the program's
  heap and changes nothing the program can see: its output, exit status and
  cleanups are the ones it has without it.
- R4. Whatever a report or a reply leaves out, it says so. A value past a
  limit, a variable with no slot and a withheld field each have their own
  mark, and none is guessed.
- R5. Withheld values never reach a file or a reply.
- R6. No request raises the disclosure level.
- R7. A finished run answers by name after the server that started it exits,
  until it expires.
- R8. Each operation is declared once. Its MCP tool, its JSON schemas and its
  `nupp debug` command come from that declaration.
- R9. Everything this spec adds to `src/` uses only what the pinned seed
  understands, as [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler)
  requires.

## Design

### Debug rows

An image today holds one source line per instruction and names no variable.
A debug image adds:

- **Positions:** per instruction, its column and whether it starts a
  statement.
- **Variables:** per function, a row for each local, parameter and captured
  variable: its name, its type as source writes it, and the instruction ranges
  it lives in, each with the slot class and slots that hold it there. The
  lowering can move a variable between slots, so a row has several ranges. A
  position in none of them reads as `unavailable`, and a constant is in the
  row. A function that was inlined into its caller has no rows of its own yet.
- **Fields:** per record class and struct, each field's name and type, and
  whether `@debug(redact = true)` marks it.

Catalog descriptor version 6 (`DescriptorV6`) keeps every DescriptorV5 field
and adds one `debug` offset to these tables, beside
[today's typed sections](../compiler/core-interpreter.md#typed-sections-in-todays-catalog).
Only `nupp run --debug` and `nupp test --debug` ask for it, and the runtime
that loads such an image is the one that built it, so no older decoder meets
one. Other images stay version 5. The word-form image keeps the same tables in
its [Debug section](../../design/planning/rewrite-core/typed-bytecode.md#image-format).

`compiler/vm/debugsections.nupp` writes the tables, as `typedsections.nupp`
writes the typed ones, and `runtime/core/guestcatalog.nupp` admits them.

### What counts as a failure

A protected call in the program that takes an error is ordinary control flow,
and reports nothing. The tools' own protected calls are not the program's:
`nupp run`'s, the test runner's around a case, the scheduler's at a task's
base and a worker's at its entry. The modules those calls are in are
**boundaries**, which a program is started with the paths of, so no frame
carries a mark. An error is a failure when the function that made the first
protected call above it, following resumers out of a coroutine, is in a
boundary or missing. An error that leaves a task is reported there, even if
the program that waits for the task then takes it.

A protected call that restores something and raises the error again looks like
one that takes it, so by the time the error is seen as a failure the frames
above that call are gone. `luaload` has one left, around a required source
module while it loads: an error raised there is saved without the program's
frames.

### Taking a report

`guestlanding` finds where an error lands before it unwinds anything, and
`guestuncaught` starts from there. The report is taken at that point, on the
error path alone:

1. If the program was started with a report folder, and the error is a
   failure not yet reported, the failing worker calls the writer.
2. The writer walks the frames from the active one out through each resumer,
   then the objects their variables reach, nearest frame first and breadth
   first.
3. It writes to a mapping outside the heap, then to a file, and the error goes
   on as it would have.

The writer is runtime code beside `guestreport`. It calls no `__tostring` and
no metamethod, so a report can be taken with the heap exhausted or the stack
overflowed. An error raised again by a cleanup, or carried across a task
scope, is still the one failure.

A report holds what the debug rows say of the frames it has, beside their slot
words and the objects those reach, so it reads without the image. Limits keep
it small, and are constants beside the writer:

| | Limit |
| --- | --- |
| Reports in a run | 16 |
| Frames | The innermost 128 and the outermost 128 |
| Bytes of one string | 4,096 |
| Entries of one collection | 64 |
| Whole report | 4 MiB |

Each cut records how much it left out.

### Withheld values

The writer leaves these out of the report, so they are never on disk:

- a field marked `@debug(redact = true)`. The mark already exists for
  [derived debug text](../../../docs/reference/derives.md#field-visibility),
  and here it holds with or without the derive. The runtime keeps no link from
  an object to its class's fields, so the field's name is withheld in every
  object of the program;
- the value under a header name that carries credentials: `authorization`,
  `proxy-authorization`, `cookie` and `set-cookie`, in any case;
- the value under a name the library itself gives a secret: `password`,
  `privatekey` and `proxycredentials`, in any case and any object. Several of
  those are fields of plain table types, which have no class to mark;
- a string that holds the value of an environment variable, when that value is
  8 bytes or longer and the variable isn't on a short list of harmless names
  such as `PATH`, `HOME` and `LANG`.

Program output gets the environment rule too, applied as `run` reads it.

The object a withheld field holds is left out wherever else it is reached. A
secret copied into another string still shows.

### Runs on disk

A run is a folder readable by its owner alone, in the user's state folder and
never in the project, so it can't be committed:

| Platform | Folder |
| --- | --- |
| Linux | `$XDG_STATE_HOME/nupp/debug`, or `~/.local/state/nupp/debug` |
| macOS | `~/Library/Application Support/nupp/debug` |
| Windows | `%LOCALAPPDATA%\nupp\debug` |

Below it is a folder for each project, named by a digest of the project's
root, and below that a folder for each run: `run.json` (what ran, who started
it, when, its status), its reports, its output, the text of each source file
on a reported stack, and `replies.jsonl`. A reply shows source as it was when
the program ran, not as the agent has since edited it.

A run's name is four letters and digits, drawn at random and checked against
every name the project has used. A run is deleted after 7 days, or when the
project's runs pass 2 GiB, oldest first, unless it is marked to keep. Its name
stays in a list, so asking for it answers `expired` and not `unknown`.

### Operations

Each operation is declared once, as the record of its `nupp debug` command in
`tools/cli/debug.nupp`. The MCP tool's name, text and input schema are read
from that record, and its output schema is the one `--schema` prints.

| Operation | Input | Output |
| --- | --- | --- |
| `run` | `program` and `args`, or `test` as `SUITE/CASE`; `timeout`, 60 seconds by default | The run's name, its status, its failures, and the last lines of its output |
| `overview` | `run` | What ran and for how long, each failure with its error, position and innermost frames, and where the output is |
| `state` | `at`, a moment; `path`; `frame`; `first` and `after` for a page of a collection | The stack with each frame's variables, or the value at `path` |

`run` waits for the program to end. At `timeout` it stops the program and what
it started, and the status says so. A program that dies on a signal or an
access violation has a status and no report. A project whose tests use a
command of its own runs through `program`.

`state` with no `path` gives each frame's position, source lines and
variables, one level deep. A path names a variable, then fields, indexes and
keys, as source writes them. A frame is counted from the innermost, 0.

Answers have a size limit, 16 KiB by default. A value past it comes back as
its type, its size and its first entries, with the path that asks for more.
Strings and other values from the program are in fields of their own, apart
from the tool's words, because a program's data can be written to read like
instructions.

`nupp debug run`, `overview` and `state` take the same input and print the
same output, as text or `--json`. They take `--disclose` too, which no MCP
tool does. `nupp debug list`, `keep` and `delete` manage saved runs, for a
person alone.

### The disclosure level

`nupp mcp --disclose=structure` holds every reply to
[`structure`](../../design/runtime/debugger-design.md#disclosure).
`--disclose=values` gives values for every run. With neither, a run some
`nupp mcp` started answers at `values`, and one a person started with
`nupp run --debug` at `structure`. A manifest's `debug.disclose` can lower the
level and never raise it. An agent that can edit the manifest can remove that
line, so the command line is what holds an agent to `structure`.

An error's text can hold a value, so at `structure` a failure shows its
position and the error's type alone.

### The MCP server

`nupp mcp` speaks MCP over standard input and output: one JSON message a line,
as [the stdio transport](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio)
has it. It serves protocol version 2026-07-28, whose requests each carry their
own version and capabilities, and answers `server/discover`. It also takes the
`initialize` handshake of 2025-11-25, because clients that need it are still
common.

Nothing depends on the connection. A request that waits, such as `run`,
doesn't hold up another, and `notifications/cancelled` stops its program. When
standard input closes, the server stops the programs it started, writes each
run's status and exits. If it is killed, a run with no status and no live
process reads as `interrupted`, with whatever reports it had written.

The same server offers what the compiler already answers: `check`, `explain`,
`reference` and the `lsp` queries that take a position, at the schemas their
`--json` has today. Each call runs the command, so a call can be cancelled and
holds up no other, and the build folder's cache is what one check leaves for
the next.

The JSON-RPC parts that `tools/lsp/transport.nupp` and this server share,
which are decoding a message, its errors and cancellation, are one module. The
framing isn't: LSP counts bytes and MCP ends lines.

### Rejected alternatives

- **Copying the frames before every protected call.** It makes the ordinary
  path pay for the rare one.
- **Reporting caught errors.** Programs use `pcall` to probe, and a report for
  each would bury the failure. An agent that wants one can let it through.
- **Rendering the report as text at the failure.** It would need program code
  or a formatter in the runtime, and would fix the answer before the question.
- **Keeping runs in the build folder.** `nupp clean` would delete them, and a
  project could commit them.
- **A sampling of values at `structure`.** Any value can be the secret one.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_debug_names["debug-names Name what a program holds"]
    debug_rows_format["debug-rows-format Read and write debug rows in an image (R1, R4)"]
    debug_rows_lowered["debug-rows-lowered Say where each variable lives (R4)"]
    debug_code_unchanged["debug-code-unchanged Hold ordinary code to the bytes it has today (R1)"]
  end
  subgraph phase_debug_failures["debug-failures Report a failure as it was raised"]
    debug_boundaries["debug-boundaries Tell a failure from a caught error (R2)"]
    debug_report_written["debug-report-written Write the report before anything unwinds (R2, R3, R4)"]
    debug_report_withheld["debug-report-withheld Keep secrets out of the report (R5)"]
    debug_report_read["debug-report-read Read a report without its image (R4)"]
  end
  subgraph phase_debug_answers["debug-answers Answer an agent's questions"]
    debug_runs_kept["debug-runs-kept Keep runs by name (R7)"]
    debug_operations["debug-operations Run a program and look at its failure (R4, R8)"]
    debug_disclosure["debug-disclosure Hold replies to a disclosure level (R5, R6)"]
    debug_mcp["debug-mcp Serve the operations over MCP (R7, R8)"]
    debug_compiler_answers["debug-compiler-answers Offer the compiler's answers beside them (R8)"]
  end
  subgraph phase_debug_measured["debug-measured Measure whether it helps"]
    debug_measured["debug-measured Measure whether it helps"]
  end
  subgraph phase_debug_later_specs["debug-later-specs Write the specs of the later parts"]
    debug_copies_spec["debug-copies-spec Write the spec for eval and try"]
    debug_history_spec["debug-history-spec Write the spec for recordings, changed and trace"]
    debug_live_spec["debug-live-spec Write the spec for live programs and editors"]
    debug_optimized_spec["debug-optimized-spec Write the spec for optimized code"]
  end
  spec_debugger_copies[["spec debugger-copies"]]
  spec_debugger_history[["spec debugger-history"]]
  spec_debugger_live[["spec debugger-live"]]
  spec_debugger_optimized[["spec debugger-optimized"]]
  debug_rows_format --> debug_rows_lowered
  debug_rows_lowered --> debug_code_unchanged
  debug_code_unchanged --> debug_boundaries
  debug_boundaries --> debug_report_written
  debug_report_written --> debug_report_withheld
  debug_report_withheld --> debug_report_read
  debug_report_read --> debug_runs_kept
  debug_runs_kept --> debug_operations
  debug_operations --> debug_disclosure
  debug_disclosure --> debug_mcp
  debug_mcp --> debug_compiler_answers
  debug_compiler_answers --> debug_measured
  debug_measured --> debug_copies_spec
  debug_measured --> debug_history_spec
  debug_measured --> debug_live_spec
  debug_measured --> debug_optimized_spec
  debug_copies_spec --> spec_debugger_copies
  debug_history_spec --> spec_debugger_history
  debug_live_spec --> spec_debugger_live
  debug_optimized_spec --> spec_debugger_optimized
```
<!-- /task-graph -->

## Tasks

- [ ] `debug-names` Name what a program holds (**PHASE**)
  - [ ] `debug-rows-format` Read and write debug rows in an image (R1, R4)
    - A `DescriptorV6` image carries the position, variable and field tables, and core units admit a well-formed one and refuse a table that is out of bounds, a range past its function's code, overlapping ranges for one variable and a slot outside its frame.
    - Versions 1 to 5 decode as they do today, and an image that asks for no debug rows is version 5, byte for byte what the lowering wrote before this task.
  - [ ] `debug-rows-lowered` Say where each variable lives (R4)
    - For each function of the conformance suite, an in-process test runs the interpreter to each statement's start and reads every variable through its rows. The value is the one the program would read there, or the row says `unavailable`, and a parameter is available at the function's first statement.
    - Captured variables, loop variables, shadowed names, a `T?` scalar's presence slot, struct ranges and values that move between the value, integer and float windows each have a case.
    - A field marked `@debug(redact = true)` is marked in its class's row with and without `@derive(types.debug)`.
  - [ ] `debug-code-unchanged` Hold ordinary code to the bytes it has today (R1)
    - An in-process test compiles every conformance function and gate fixture with and without debug rows, and the code words, constants, frame layouts and tier 1 code are the same bytes. Tier 2 code joins the test when functions enter it.
    - The phase PR records that the images `nupp build` writes for the gate fixtures are the same bytes at its merge base and its head, and what the rows add to a debug image's size and compile time.
- [ ] `debug-failures` Report a failure as it was raised (**PHASE**)
  - [ ] `debug-boundaries` Tell a failure from a caught error (R2)
    - The test runner's call of a case, a task's base and a worker's entry mark their protected frames, and in-process tests show an error under each is a failure, and one a program's `pcall`, `xpcall` or `coroutine.resume` takes first is not.
    - An error leaving a `coroutine.wrap` is found from the coroutine that raised it through each resumer.
  - [ ] `debug-report-written` Write the report before anything unwinds (R2, R3, R4)
    - A failure in nested calls that own affine values writes a report with every frame and variable as they were at the raise, and the cleanups then run once each in the order they have without it.
    - A program's output, exit status and cleanup order are the same with reports on and off, for the uncaught-error cases of `tests/core`.
    - Reports are taken for a stack overflow, a heap at its limit, an error object with a `__tostring` that raises, an error raised by a cleanup and an error in a second worker, and the collector's allocation count is unchanged across each.
    - A report past each limit in [Taking a report](#taking-a-report) records what it cut, and the 17th failure of a run writes none.
    - A cyclic object graph is written once per object.
  - [ ] `debug-report-withheld` Keep secrets out of the report (R5)
    - For a redacted field, each credential header and an environment variable's value, inside another string too, a test searches the report's bytes for the secret and finds none, and the reader answers `withheld` with the type.
    - The library's fields that hold keys and passwords are withheld by name, and a test lists every one.
  - [ ] `debug-report-read` Read a report without its image (R4)
    - `tools/debug/report.nupp` reads frames, variables and objects from the file alone, and a truncated or altered file is refused with what is wrong and never raises, over 1,000 random edits.
- [ ] `debug-answers` Answer an agent's questions (**PHASE**)
  - [ ] `debug-runs-kept` Keep runs by name (R7)
    - Door: one-way: adds the run folder's layout and its `run.json`.
    - A second process reads a finished run by name. Its folder and files are readable by their owner alone, checked on Linux, macOS and Windows.
    - With a clock and sizes passed in, runs past 7 days or 2 GiB go oldest first, a kept one stays, a deleted name answers `expired`, a name never used answers `unknown`, and neither is given out again.
  - [ ] `debug-operations` Run a program and look at its failure (R4, R8)
    - Door: one-way: adds `nupp debug`, and `--debug` on `nupp run` and `nupp test`.
    - `run`, `overview` and `state` answer for a program and for a test case, and `nupp debug NAME --json` matches the output schema the declaration gives.
    - `state` follows paths through records, arrays, maps with string and integer keys and `T?`, pages a collection past its first entries, and names the first part of a path that isn't there.
    - A program that passes, fails, exits with a status, runs past `timeout` and dies on a signal each has its own status. The timeout case leaves no process behind on Linux, macOS and Windows.
    - An edit to a source file after a run leaves the lines its answers show unchanged.
    - No answer passes its size limit, over a generated value nested 1,000 deep and an array of 1,000,000 entries.
  - [ ] `debug-disclosure` Hold replies to a disclosure level (R5, R6)
    - Door: one-way: adds `--disclose`, the manifest's `debug.disclose` and the two level names.
    - At `structure`, a program whose every string, number and error text is a marked value gives replies to all three operations that hold none of them.
    - The level follows who started the run, the command line overrides that, and the manifest only lowers it, each by an in-process test. No operation's input schema has a field for it.
    - `replies.jsonl` holds each reply as sent.
  - [ ] `debug-mcp` Serve the operations over MCP (R7, R8)
    - Door: one-way: adds `nupp mcp`.
    - In-process tests over a pipe drive the server at 2026-07-28 and at 2025-11-25: discovery or the handshake, `tools/list`, `tools/call` with structured and text results, an unsupported version, a malformed line and an unknown tool.
    - `overview` answers while a `run` waits, and a cancelled `run` stops its program and sends nothing more.
    - Closing standard input stops the programs the server started and records their status. After the server is killed, a new one reads its finished runs and calls the live one `interrupted`.
    - `docs/learn/tooling/` gains a page on setting up a client, the operations, saved runs and what a reply can disclose.
  - [ ] `debug-compiler-answers` Offer the compiler's answers beside them (R8)
    - `check`, `explain`, `reference` and the position queries of `lsp` are tools of the same server, their results match the schemas the commands print, and a second `check` reuses the first one's work.
- [ ] `debug-measured` Measure whether it helps (**PHASE**)
  - `evals/` gains a tier of programs with a planted bug, among them a wrong value set long before the failure, bad task ordering and state that goes wrong after many frames. Each runs with the same agent and budget with and without the server.
  - The record under `docs/evidence/` gives both conditions' fix rates, costs and turns, and names each operation that raised neither the fix rate nor lowered the cost, with what changes about it.
- [x] `debug-later-specs` Write the specs of the later parts (**PHASE**) (**PARALLEL**)
  - [x] `debug-copies-spec` Write the spec for `eval` and `try`
    - Writes spec: `specs/todo/runtime/debugger-copies.md`
    - It builds [copies](../../design/runtime/debugger-design.md#copies) and restorable stops, and waits on the snapshot policies that restore files, timers and processes.
    - It has tasks for the generated table of raises with no effect before them, for restricted providers installed before the snapshot is read, and for hostile restore policies, cleanups and C bindings that try to reach files, the network and processes. No restorable stop ships before a test shows that resuming the original raises the same error and runs each cleanup once, and that a copy never runs the original's.
  - [x] `debug-history-spec` Write the spec for recordings, `changed` and `trace`
    - Writes spec: `specs/todo/runtime/debugger-history.md`
    - It builds [history](../../design/runtime/debugger-design.md#history), and waits on `snapshot-cards`, `snapshot-dirty-tracking`, `snapshot-delta-capture` and `snapshot-history-replay`.
    - It has tasks for providers that record every effect, for a replay that matches the original's state at each snapshot in every tier, and for `changed` against an interpreter that checks the value after every store, with 0, 1, 0 in one interval and a path that points to a new object among the cases.
    - Its last task measures throughput, p99, p999 and the longest frame with recording off and on, per tier, before recording can be on by default.
  - [x] `debug-live-spec` Write the spec for live programs and editors
    - Writes spec: `specs/todo/runtime/debugger-live.md`
    - It builds [live programs and editors](../../design/runtime/debugger-design.md#live-programs-and-editors), and waits on `stencil-tier`.
    - It has tasks for a stop that parks the worker without running code on its heap, for a local socket and named pipe only the same user can open, for `--debug=control`, and for the Debug Adapter Protocol.
  - [x] `debug-optimized-spec` Write the spec for optimized code
    - Writes spec: `specs/todo/runtime/debugger-optimized.md`
    - It waits on the optimizing tier's guards and exits. It reads frames where that tier already writes them out, shows a variable nothing reads again as gone, and extends `debug-code-unchanged` to that tier's code.
