---
category: Runtime
---

# Look into a program while it runs

An agent or an editor connects to a running program, pauses it, reads it and
lets it go on. A person's editor sets breakpoints and steps, through the
protocol it already speaks:

```text
control(run = "k7f2", action = "pause")
  paused at k7f2@3, frame loop, game.nupp:41

state(at = "k7f2@3", path = "world.players[2].health")
  world.players[2].health: number = 0.5
```

This spec builds
[live programs and editors](../../design/runtime/debugger-design.md#live-programs-and-editors)
on the [first release](debugger.md).

## Requirements

- R1. A program that wasn't started for debugging has no service, no socket
  and no added code. No environment variable adds them to a built program.
- R2. A stop runs no code on the stopped program's heap and changes nothing it
  can see but the time.
- R3. Only the same user on the same machine can connect.
- R4. An agent reads. Changing a program takes a right that a person gave when
  it started.
- R5. A program whose debugger goes away goes on as if there had been none.
- R6. An editor's answers come from the operations an agent uses.

## Design

### Where a program stops

A stop is one of these:

- **A poll that finds a request.** Loops and calls poll already. The request
  sets the word that a poll reads, so a program with no request pays nothing
  new. A counted loop compiled without a poll finishes first.
- **A breakpoint.** Use prebuilt statement stops in a debug build or
  the interpreter's debug dispatch table. Reject unavailable stops on
  stripped hosts. Setting a breakpoint never compiles a function.

- **A wait outside.** A program parked in its event loop is stopped where it
  is.

Today a breakpoint calls a function of the program's, on the heap being
looked at. In its place the handler parks: it writes the frame out, tells the
service, and waits on a word in shared memory until it is told to go on. A
parked worker answers nothing else, and its other tasks are stopped with it.

### The service

`nupp run --debug` and `nupp test --debug` start a service on its own worker,
which has its own heap. It reads a parked program's frames and objects through
the walk that writes a failure's report, so `state` on a live program and on
a report are the same code and give the same answer. It never allocates on the
program's heap, and reads one only while its worker is parked.

A pause is an event of the run, so it has a moment, and its report is kept
like a failure's. After the program goes on, that moment still answers.

Each worker of a program is stopped by itself, or all together with
`control(action = "pause", all = true)`. A program with a GPU kernel or a C
call running stops when it returns.

### Connecting

The service listens on a Unix socket in the run's folder, which the user alone
can enter, or on a Windows named pipe whose access list has that user alone.
It checks the peer's user with the system before it reads a byte. There is no
network port, and a setting to add one is refused.

`run` and `overview` give the run's name, and an operation finds the socket by
it. Messages are those of `nupp mcp`, one JSON object a line.

When the last connection closes, the service removes the breakpoints it set
and lets every parked worker go on. A program can start with
`--debug=wait`, which parks it before its first statement until something
connects.

### Reading and changing

| Started with | An agent can | A person's editor can |
| --- | --- | --- |
| `nupp run` | Nothing | Nothing |
| `nupp run --debug` | Pause, resume, read | The same, with breakpoints and steps |
| `nupp run --debug=control` | The same, and stop it, set a variable and reload code | The same |

`run` over MCP starts a program as `--debug` does. `nupp mcp --allow-control`,
which a person gives, starts it as `--debug=control` does. A variable is set
through its debug row, and only to a value of its type.

`state` at a pause follows the run's
[disclosure level](debugger.md#the-disclosure-level). A program a person
started shows an agent its structure alone.

### `control`

`control` takes `run` and an `action`: `pause`, `resume` or `stop`. An agent
gets no breakpoints and no steps, which the design
[rejects](../../design/runtime/debugger-design.md#rejected-alternatives). It
can pause `at` a line, which stops there once.

### Editors

`nupp dap` speaks the Debug Adapter Protocol over standard input and output,
and turns each request into an operation. The mapping is one module:

| The protocol's | Becomes |
| --- | --- |
| `launch`, `attach` | `run` with `--debug=wait`, a connection |
| `threads` | The program's workers, and each one's tasks |
| `stackTrace`, `scopes`, `variables` | `state`, by frame and by path |
| `evaluate` | [`eval`](debugger-copies.md), or `state` when it is only a path |
| `setBreakpoints`, `next`, `stepIn`, `stepOut` | The service's own requests, which agents aren't offered |
| `setVariable`, `disconnect` with a stop | The changes `--debug=control` allows |

A step runs to the next instruction the debug rows mark as a statement's
start, in this frame, a new one or the one beneath. A breakpoint's condition is
an expression, evaluated by the service from the parked frame, and one that
calls a function of the program is refused, because the call would run on its
heap.

The [editor extension](../../../docs/learn/tooling/editors.md) starts
`nupp dap` for a Nupp file with no settings from its user.

### Rejected alternatives

- **Serving from the program's own event loop.** A program stuck in a loop
  couldn't answer.
- **Stopping with a signal.** It can land in the allocator or a C function,
  where the heap is half changed.
- **A token over a local port.** Every process of every user can reach the
  port, and a token ends up in a log.
- **A second set of requests for editors.** Two readers of the same frames
  would drift apart.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_live_stops["live-stops Stop a program without running code on it"]
    live_parking_stop["live-parking-stop Park at a poll or a breakpoint (R1, R2)"]
    live_service["live-service Read a parked program from another worker (R2, R6)"]
    live_steps["live-steps Step by statement (R2)"]
  end
  subgraph phase_live_connections["live-connections Let the right user in"]
    live_socket["live-socket Serve a socket or pipe only its user can open (R3, R5)"]
    live_control["live-control Pause, resume and stop over MCP (R4)"]
  end
  subgraph phase_live_editors["live-editors Speak the Debug Adapter Protocol"]
    live_dap["live-dap Translate the protocol to the operations (R6)"]
    live_extension["live-extension Start it from the editor extension"]
  end
  spec_native_code[["spec native-code"]]
  live_parking_stop --> live_service
  live_service --> live_steps
  live_steps --> live_socket
  live_socket --> live_control
  live_control --> live_dap
  live_dap --> live_extension
  spec_native_code --> live_parking_stop
```
<!-- /task-graph -->

## Tasks

- [ ] `live-stops` Stop a program without running code on it (**PHASE**)
  - [ ] `live-parking-stop` Park at a poll or a breakpoint (R1, R2)
    - Depends on spec: `native-code`
    - A pause parks a loop in the interpreter and in a native debug build at its next poll, and a breakpoint at every statement of a fixture parks there, each in order.
    - The program's allocation count, output and cleanup order are the same with 1,000 stops as with none.
    - A program not started for debugging has the bytes of code it had at the phase PR's merge base, and `nupp build` leaves out the service.
  - [ ] `live-service` Read a parked program from another worker (R2, R6)
    - `state` at a pause and on a report of the same moment give the same answer. A reader that asks while the worker runs is refused.
    - Two workers pause alone and together, and a task that waits on the event loop reads as waiting.
  - [ ] `live-steps` Step by statement (R2)
    - Stepping over, into and out of each statement of a fixture with calls, coroutines, a caught error and a cleanup stops at the statements a list names.
- [ ] `live-connections` Let the right user in (**PHASE**)
  - [ ] `live-socket` Serve a socket or pipe only its user can open (R3, R5)
    - Another user is refused on Linux, macOS and Windows, and so is the same user's process in another container or session where the system tells them apart.
    - When a debugger is killed while the program is parked at a breakpoint, the program goes on to its end with no breakpoint left.
  - [ ] `live-control` Pause, resume and stop over MCP (R4)
    - Door: one-way: adds `control`, `--debug=wait`, `--debug=control` and `nupp mcp --allow-control`.
    - Each cell of the table in [Reading and changing](#reading-and-changing) has a test, those that refuse too. A variable refuses a value of another type.
    - An agent that attaches to a program a person started sees no value.
- [ ] `live-editors` Speak the Debug Adapter Protocol (**PHASE**)
  - [ ] `live-dap` Translate the protocol to the operations (R6)
    - Door: one-way: adds `nupp dap`.
    - In-process tests drive a session from `initialize` to `disconnect` with breakpoints, conditions, steps, variables in pages and an exception stop, against the protocol's JSON schema.
    - `variables` and `state` give the same names, types and values for a frame that has each kind of value.
  - [ ] `live-extension` Start it from the editor extension
    - The extension runs and debugs an open file and a test case with no settings, by a test of its own, and `docs/learn/tooling/editors.md` shows how.
