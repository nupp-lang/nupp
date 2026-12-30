---
category: Runtime
---

# Debugger design

A running Nupp program answers questions about itself. An agent asks over
MCP, an editor over the Debug Adapter Protocol and a person through
`nupp debug`, and all three reach the same operations. This record holds the
decisions every part shares. The [debugger spec](../../todo/runtime/debugger.md)
builds the first release from it: `run`, `overview` and `state` over failure
reports. [Later parts](#later-parts) says what the rest waits on.

## Design

### Questions, not steps

An agent never steps, and never keeps track of where a debugger is stopped.
Each operation answers one whole question:

| Operation | Question | Works on | Part |
| --- | --- | --- | --- |
| `run` | What happens when I run this program or test? | A new run | First release |
| `overview` | What did this run do, and where did it fail? | Any run | First release |
| `state` | What were the stack, variables and objects at this moment? | Any moment | First release |
| `eval` | What does this expression give at this moment? | A throwaway copy | [Copies](#copies) |
| `try` | What happens with each edit under the recorded inputs? | Isolated branches | [Patched replay](#patched-replay) |
| `changed` | What last changed this value? | A recording | [History](#history) |
| `trace` | What were these expressions each time this line ran? | A recording | [History](#history) |
| `control` | Attach to, pause, resume or stop a live program | A live program | [Live programs](#live-programs-and-editors) |

Handing raw debugger tools to an agent helps little. In
[Debug2Fix](https://arxiv.org/html/2602.18571), GPT-5 fixed 60.2% of
GitBug-Java's bugs without a debugger, 60.8% with one, and 64.0% with one
behind a question-and-answer interface. Requiring a question before an edit
raised that to 73.1%. Editors still get stepping and breakpoints.

### Runs and moments

A **run** identifies one execution. A **moment** such as `k7f2@412`
names an event in a run. Append `+N` for the IR operations the interpreter
runs after that event on the recorded revision. A recording can include
inputs, tick boundaries, snapshots, pauses and failures. Without a
recording only failures are events, so the first is `k7f2@1`.

Names carry all the state. MCP has no sessions from
[2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28/changelog)
on, so an operation takes the name of what it works on and nothing depends
on which connection asked.

### Ordinary code pays nothing

A function compiles to the same IR and native code
whether or not debugging exists or is asked for: no added check, saved value,
spill, poll or store. What a debugger needs from compiled code it takes at
the points where the frame is already whole. Two limits follow. A counted
loop with no poll finishes before a pause takes effect, and in optimized code
a variable nothing reads again shows as gone.

Statement stops and recording are separate build options.
Finding changed memory takes a mark on each store, and
[snapshot cards](../../todo/runtime/snapshot-cards.md#when-stores-mark) put
those marks only in a recording build.

### Two contracts for a failure

| | Failure report | Restorable stop |
| --- | --- | --- |
| Taken | When the error is raised, before any cleanup | Only when the run asked for it, before the failing instruction has any effect |
| Holds | The stack, variables and objects they reach, up to a limit | A full snapshot |
| Allowed | At every error no program code takes | With no C call on the stack, no error traveling, no cleanup begun and no outside operation pending |
| Runs program code | Never | Only the restore policies a normal capture runs |
| Serves | `overview`, `state` | Those, `eval` and exact resume |

`try` can use earlier history even when the failure itself has only a
report. A report cannot resume. The runtime's rule stays as
[runtime contracts 10.4](nupp-native-runtime/nupp-runtime-contracts.md) has
it: a checkpoint needs a safepoint outside a propagating error. A generated
table says, for each place a handler raises, whether anything was stored,
called or allocated before it on any path, and only those with nothing before
them allow a restorable stop. Overflow, division and bounds checks mostly do.
Most failed calls, and every explicit `error`, get a report only.

### Disclosure

A value in a reply can enter a hosted model's context and its client's logs,
where nothing can take it back. File permissions don't cover that, so every
run answers at one of two levels:

| Level | Replies hold | Default for |
| --- | --- | --- |
| `structure` | Names, types, sizes, positions and which fields changed. No values, error text, program output or `eval` | Everything else |
| `values` | Those, and the values, error text, output and `eval` results | Runs an agent starts in its project |

- A person sets the level. No operation takes it as an argument, so no
  request can raise it.
- Some values stay out of replies, reports and exports. Fields
  marked `@debug(redact = true)`, credentials in HTTP headers, and strings
  holding an environment value are withheld. They show their type and
  `withheld`, and an `eval` that reads one fails.
- Withholding isn't a guarantee. A secret copied out of its field into an
  ordinary string looks like any other string. `structure` is for data that
  must not leave.
- Each reply is logged beside its run, so a person can read what was sent.
- This covers the debugger alone. An agent with a shell can run a program and
  print its data.

### Access

- `nupp build` leaves out the debug rows, the failure writer's switch and the
  debug service unless the project asks for them. No environment variable
  adds them to a built program.
- Only the same user on the same machine can connect to a live program, over
  a Unix socket or a Windows named pipe that user alone can open. There is no
  network port.
- Reading and changing are separate rights. An agent reads and works in
  throwaway copies. Changing a live program takes `--debug=control`, which a
  person gives when starting it.
- Saved runs are readable by their owner alone.

### Copies

`eval` and `try` run in separate processes and discard their copies.
The process starts with restricted providers already installed, before it
reads the snapshot, because a restore reaches outside too:
[`coregames`](../../../src/nupp/runtime/provider/coregames.nupp) reopens files
before it loads a program's state. Restore policies, evaluation, replay and
cleanup all run under those providers.

A C function can be called only when its binding has an implementation
written for debugging, one that replays or is known safe to run again. The
list is by library and function and is checked where the VM makes the call.
An `@effects` declaration admits nothing, since the compiler records it
without proof. `eval` refuses `@unsafe`.

### Patched replay

`try` restores the original revision, verifies the recording up to a safe
point and activates a body edit before the affected call. The copy can
produce different state and output. Its external inputs still have to
match. Compare candidates at a shared logical boundary. Without history,
report a fresh run separately.

See [patched replay](patched-replay.md) for the rewind search, replacement
rules, input matching and native verification.

### History

Record checkpoints at the program's own
[capture points](nupp-native-runtime/vm-snapshots-rewind-tecs.md#capture-points)
and ordered events. A read can fill a buffer as well as return a result.
Record errors, logical writes, handle identities and callbacks in order. Use offsets only within logical byte buffers.
A provider that cannot reproduce its observations ends exact replay
at the call. Identify the provider in the result.

`changed` takes a path, looked up again at each point in time, or one
object's field. A path is the default, so pointing `state` at another object
changes `state.score`. The search replays an interval in the interpreter to
find the exact store, and skips an interval only when the index proves the
value couldn't have changed there. A mark made by each store, or by the first
write to a protected page, proves it. A comparison of an interval's two ends
doesn't: a value can go 0, 1, 0.

Native code and the interpreter use the same IR liveness table for
capture and resume. Check canonical state and weak observations during
exact replay. For a patched branch, check its prefix exactly and report
later differences. See [recording transfer][transfer] for an
owner-authorized copy on another host.

[transfer]: ../../todo/runtime/debugger-history.md#recording-transfer

Recording stays off by default until its cost is measured: throughput, p99,
p999 and the longest frame on the frame and server fixtures, in both execution modes,
with it on and off.

### Live programs and editors

A debug service on its own worker reads a program parked at a stop, and never
allocates on that program's heap. A stop is a poll with a request waiting, or
a breakpoint. A debug build can provide prebuilt statement stops.
The interpreter can select stops through dispatch. The worker parks
without invoking a callback on the inspected heap.

Editors connect through the
[Debug Adapter Protocol](https://microsoft.github.io/debug-adapter-protocol/specification),
which translates to the same operations plus stepping.

### Later parts

Each has its own spec:

| Part | Adds | Waits on |
| --- | --- | --- |
| [Copies](../../todo/runtime/debugger-copies.md) | Restorable stops, restricted providers, `eval` | The table of raises with no effect before them; [`snapshot-policies`](../../todo/runtime/snapshot-policies.md#tasks) for restore policies; a test that resuming the original raises the same error and runs each cleanup once |
| [History](../../todo/runtime/debugger-history.md) | Recordings, `changed`, `trace` | [`snapshot-cards`](../../todo/runtime/snapshot-cards.md#tasks); `snapshot-dirty-tracking` and `snapshot-delta-capture` in [snapshot policies](../../todo/runtime/snapshot-policies.md#tasks); `snapshot-history-replay` in the [native runtime plan](../../todo/runtime/nupp-native-runtime/nupp-native-runtime.md#tasks); providers that record every effect |
| [Patched replay](patched-replay.md) | `try` and native comparison | [Copies](../../todo/runtime/debugger-copies.md#try), [history](../../todo/runtime/debugger-history.md#replaying) and [native reload](../../todo/compiler/native-code.md#patched-replay) |
| [Live programs](../../todo/runtime/debugger-live.md) | The debug service, `control`, the local socket, the editor adapter | The parking stop; [native stops](../../todo/compiler/native-code.md#suspension) |
| [Optimized code](../../todo/runtime/debugger-optimized.md) | Reports, stops and optimized frames | [Logical frames](../../todo/compiler/optimizing-tier.md#tasks) and native location maps |

### Limits

- Exact replay requires the same semantic revisions, compatible numeric
  behavior and complete recorded observations. A different machine or
  build profile can run it. Instruction-level queries require an IR host.
- Another worker's messages are recorded and its insides are not. Debugging
  that worker means recording it too.
- A GPU kernel or a C function is one step.
- A program holding an open socket can't be copied until sockets have a
  restore policy.

### Rejected alternatives

- **Breakpoints and stepping for agents.**
  [Undo leaves both out](https://docs.undo.io/HowUndoAIWorks.html) of its
  agent tools, because models overuse forward stepping and lose track of
  breakpoints.
- **A debugger beside the VM, over a CLI.** It would rebuild the stack, types
  and values from outside, and could not replay.
- **A debug version of compiled code.** The points where a frame is already
  whole are enough, and one version can't drift from the other.
- **`eval` on the live heap.** An expression can change what it inspects.
