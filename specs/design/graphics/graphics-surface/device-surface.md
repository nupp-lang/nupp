---
repo: nupp
category: Graphics
---

# Device surface: window, input, gamepad, audio

## Design

Status: proposed. Answers the question
[GPU graphics surface](gpu-graphics-surface.md#design) deliberately left open under
"Future: broader web platform coverage".

Date: 2026-09-20

Source baseline: Nupp `31825753`, Tecs `282df34a`.

### Decision

Provide one Nupp device API for windows, input, gamepads and audio.
The examples use the proposed `io.window` and `io.gamepad` modules.
Keep loop ownership, surface lifetime, events and per-frame snapshots
explicit. The initial deliverable is the
[minimal window](window-design.md#design) and a real presented frame.
Input, gamepads and audio each require measurements and lifetime
coverage.

On native, the provider is SDL3, a pinned prebuilt library reached through
`cdef` declarations, with a polling event API. `io.window` is built on it,
as the [window design](window-design.md#what-this-specifies) says, and so
are the windowed keyboard and pointer. SDL3 also has gamepad and audio
device subsystems, so `io.gamepad` and the audio device are built on the
same pinned library unless their measurements show a reason not to. Where
the event loop lives and how it resumes a parked program is an open
question in the [window design](window-design.md#platform-driver).
Preserve host-supplied surfaces for embedding. Record SDL3's event
delivery, embedded use and package size. Tecs is switching its windowing
from winit to SDL3 as well. The winit and `gilrs` references below
describe the Rust host Tecs has at its baseline commit.

### Scope

The device surface exposes a window, a frame and input or audio
devices. Rendering remains in the graphics API. Scene graphs,
assets, drawing helpers and action maps belong in libraries.

### Presentation

The core's compute route works without a window. For presentation,
a standalone native app needs a window provider to supply the
[graphics surface lease](gpu-graphics-surface.md#surfaces-and-windows).
An embedding host can supply the lease directly. A browser host
supplies the canvas and transfers it to the rendering worker.

The program presents by consuming its `SurfaceTexture`. The driver only
requests the next redraw. The [window design](window-design.md#frames) and
the [GPU design](gpu-graphics-surface.md#surfaces-and-windows) say the
same.

Offscreen rendering remains available to applications that never
open a window.

#### The minimal version

This argument does not need the whole document. It needs a window and a frame,
and nothing else:

- a native provider that opens one window and registers itself as the surface
  source the GPU plan already specifies, so `nupp run` can present;
- `frames()`, because presentation needs a boundary on both targets; and
- close, size and scale factor, because a surface that cannot be resized
  is not usable. The [window design](window-design.md#what-the-frame-answers-and-why-there-are-no-events)
  supersedes the event form of this bullet: size and scale are level state
  read through `revision`, and close ends `frames()`.

Specified in [Design: the minimal window](window-design.md#design).

No keyboard, no pointer, no gamepad, no audio. That is a far smaller commitment
than the device API this plan otherwise describes, it is independently useful,
and it is the piece the GPU plan's value for ordinary programs actually rests
on. Everything else here can be judged separately afterwards.

### API shape

Expose the platform's state and events with shared Nupp types.
The frame supplies coherent input snapshots and the elapsed time.
An application that owns its own loop can use a registered surface
and its existing event pump. Start with one window and a frame,
then measure input, gamepad and audio consumers separately.

### Provider cost

Use the native package closure to keep SDL3 out of programs that do not
need it. Verify both the absence
of those imports in a headless package and actual presentation in
a package using the selected provider. Keep the Nupp surface stable
across changes to the provider.

### Native loop and packaging

Keep window, surface and presentation operations on the event thread
required by the platform. The program presents; an OS-owned or
embedding-owned loop requests each redraw. Worker code sends work to that loop without borrowing expired
window state. Verify resize, close, cancellation and device teardown.

Record the SDL3 pin, package size, build latency, notices and
the core's no-Rust and offline behavior. Keep the provider outside
the closure of programs that do not use a window.

### The shape: a coroutine loop, not SDL's callbacks

SDL3's main callbacks — `SDL_AppInit`, `SDL_AppIterate`, `SDL_AppEvent`,
`SDL_AppQuit` — exist to solve exactly the problem this plan has: on Emscripten,
iOS and Android the application cannot own `main`. It is the right answer for C,
and Nupp should not copy it, because **C has no way to suspend a function and
Nupp does.** Handing the runtime four callbacks would be importing SDL's
workaround for a constraint Nupp does not have.

The loop reads as a loop and parks at the frame boundary:

```nupp
with window = io.window.open({title = "…", width = 1280, height = 720})

local x = 0.0
for dt in window:frames() do
    local pad = io.gamepad.get(1)
    if pad ~= nil then
        x = x + pad:axis("leftX") * dt
    end
end
```

Edges are not read in the loop body; they are observed once before it, through
`events` — see "Platform events are `events` types" below.

```nupp
window.events:observe(window.id, Resized, |event| -> resize(event), "surface")
```

The [window design](window-design.md#what-the-frame-answers-and-why-there-are-no-events)
supersedes this `Resized` example. A window's size is level state read
through `revision`, so the minimal window has no resize event. Observation
through `events` applies to the keyboard and pointer edges below.

What that buys over callbacks, in order of how much it matters for a fifty-line
program:

- **Frame state is just a local.** No struct threaded through four functions,
  no upvalue table. This is most of the ergonomic difference and it is the whole
  justification this plan rests on.
- **Init is the code above the loop and shutdown is the code below it.** There
  is no `AppInit`/`AppQuit` split, and `with` closes the window deterministically
  — affine terminals may suspend since the settling-terminal work landed, so a
  device that must drain on close can.
- **Errors propagate.** A failure inside a frame raises through the loop like any
  other, rather than becoming an app-result enumeration the host interprets.
- **Quitting is `break`.** A close button, a browser tab teardown or an OS
  request ends `frames()`, and the program continues after the loop.

`frames()` yields the elapsed time because the host already has it —
`bridge.iterate(dt)` takes it today — and returning it settles the open question
about who reads the clock without committing to a fixed-step policy, which stays
the program's business.

One honest caveat: on platforms that can terminate an application rather than
ask it to stop, the code after the loop may not run. Durable state should be
written when the event arrives, not after the loop exits. SDL's callbacks have
the same property and hide it no better.

### Events and state are both required, and the split is not stylistic

The other half of the question is whether `frames()` hands back one merged event
queue. It does, but a queue alone is the wrong API, and SDL is right to ship
both halves (`SDL_PollEvent` beside `SDL_GetKeyboardState` and
`SDL_GetGamepadAxis`). Tecs independently arrived at the same split — live state
that survives frame boundaries, beside frame edges and latched edges.

- **Events are edges**: a key went down, a button was clicked, the window
  resized, a pad was plugged in, text was composed. Order matters and missing one
  is a bug — a click that begins and ends inside a single frame is invisible to
  state.
- **State is levels**: where the cursor is, which keys are held, a stick's
  position, a trigger's analog value. Reading a stick out of an event queue is
  wrong in the other direction; the program wants the current value, not each
  intermediate one it passed through.

#### Platform events are `events` types, not a tagged union

An earlier draft of this plan proposed a flat record with a `kind` string,
dispatched by comparing that string. That was reasoning from the wrong
primitive. `events` (990 lines, already core) is a better fit on every
axis, and using it is not an accommodation — it produces a materially better
device layer.

Each event kind is its own declaration:

```nupp
@derive(events.Event)
local struct KeyDown
    physical: u32
    logical: u32
    repeated: boolean
end
```

and a program observes the types it cares about:

```nupp
window.events:observe(window.id, KeyDown, |event| -> …, "movement")
pads.events:observe(1, ButtonDown, |event| -> …, "jump")
```

What that buys over a queue of tagged records:

- **Dispatch is typed.** No `kind` field, no string comparison, no dependence on
  `switch`'s scalar-equality limits, and no exhaustiveness problem to work
  around — the concern that drove the tagged-record sketch disappears rather
  than being managed.
- **An unobserved event costs nothing.** The module's own contract is that
  emitting by type constructs into storage "only when something at that address
  is observing". A program that ignores pointer motion pays nothing for the
  several hundred motion events a second it does not want. A drained queue has
  to materialize all of them and let the program skip them.
- **No per-frame garbage.** Struct events draw from a typed arena and
  record events from a `table.Pool`, and observers receive a call-scoped
  borrow. Sixty frames a second of input allocates nothing, which a queue of
  records cannot promise.
- **The address is the device.** `MessageBus<A>` is addressed, and the natural
  address here is the window or the pad slot. Multiple windows and multiple
  gamepads fall out of the existing design instead of needing a device field on
  every event and a filter at every observer.
- **Extension stops being a compatibility question.** A new event kind is a new
  type, so a provider emitting one the core does not know about is ordinary
  rather than a breaking change to a union — which retires the "keep the union
  skippable" caveat the earlier draft had to add.

**The optimization this unlocks in the browser is the strongest argument.**
Every browser event crosses the effect channel as JSON. Because the source knows
whether anything is observing a type at an address, the provider can decline to
subscribe to what nothing observes — a program that never observes pointer
motion never ships pointer motion across the boundary at all. A drained queue
cannot do this, because the decision to ignore an event is made after it has
already crossed.

Two consequences to accept:

- **Dispatch is synchronous and inverted.** `events` calls observers at
  emit time, so the shape is "register once, the frame pumps", not "drain a
  queue inline where I choose". A program wanting an inline state machine has to
  capture into its own state and read that in the frame body. Do not ship both
  shapes: the preference for one concept over N applies, and the bus is the one.
- **The frame pumps at a defined point.** The platform's pending events dispatch
  at the top of the frame, before the body runs, so an observer always sees the
  world one step ahead of the code below it. That is the ordinary "pump then
  update" contract and it should be documented as one.

#### One vocabulary and one pump, not one bus

A correction to an earlier draft of this section, which argued for a single
merged source. Devices that are not the window get their own sources —
`io.gamepad` addressed by pad slot, not the window's source addressed by
window — because a gamepad belongs to no window, and that is exactly the
property that lets gamepad ship without windowing. Sharing a bus would mean
opening a window to read a pad.

What the argument below actually requires is one *vocabulary* and one *pump
point*, which typed observers give without a shared bus.

#### One vocabulary is where this beats winit

Gamepad does not come from `winit` on native or from the DOM's event stream in
the browser — it is `gilrs` and a polled `navigator.getGamepads()`. The frame
boundary is where Nupp turns that poll into events: diff against the previous
frame and emit connect, disconnect and button transitions through the **same**
source as the window's key events, so a program has one place to observe rather
than two.

This is not speculative. It is what Tecs does today, and its own documentation
gives the reason: `tecs.PollGamepads` turns what the poll saw into "the same
typed platform events the host would have sent", so that "a synthetic gamepad
event from the debug server and a real one from a controller take one path."
That property — anything can be a source, and the program cannot tell — is the
strongest argument for one source and the thing a raw `winit` layer cannot give
you. It is also why a debug server, a replay file or a test can drive a program
without the program knowing.

### Mouse and keyboard are two APIs sharing a name

They have opposite verdicts, and the plan is clearer for splitting them.

#### The windowed pair

The best-agreed part of the entire windowed surface — better agreed than
gamepad rumble or audio. `winit` and the DOM converged independently on the
same two-axis key model: a physical key (`KeyCode`, `event.code`) for controls
that must stay where WASD is on every layout, and a logical key (`Key`,
`event.key`) for shortcuts that must follow the layout. Both also have pointer
lock for relative motion (`CursorGrabMode`, the Pointer Lock API). The genuine
reconciliation is small: wheel delta units, which are lines on one platform and
pixels on another and have no correct conversion, and the scancode tables.

The one thing the API must not do is conflate keys with text. Game controls
want physical scancodes; typing wants composed text, and IME composition is not
a sequence of key events. `winit` separates `KeyEvent` from `Ime`, and the
browser separates `keydown` from `beforeinput` and the composition events.
Collapsing them yields the classic pair of bugs — a game that cannot accept
Japanese, and a text field that breaks on AZERTY — and every API that has made
this mistake has had to break compatibility to undo it.

None of that helps with sequencing, because neither means anything without a
window. They inherit the window's verdict whole, which is the one the section
above finds does not stand on the Tecs argument.

#### The terminal keyboard

This is the one that is actually missing, and it fits the surviving
justification far better than the windowed pair does.

`src/nupp/cli/internal/terminal.nupp` is output-only: styles and color
mode, with `isatty` through FFI in `terminalhost.nupp` beside it.
**Nupp cannot read a keypress at all**: not
an arrow key, not an escape, not a ctrl chord. A tool that wants a picker, a
prompt that ESC cancels, or a progress display that responds to a key has no
way to do it, and the tool suite is named as one of Nupp's strongest areas
while small-program ergonomics is named as the binding constraint. A one-off
tool wanting a keypress is a much more common need in this work than a one-off
program wanting a window.

It is also the cheapest item in this document. Raw mode is `tcsetattr` through
the same FFI, and above it sits escape-sequence decoding,
bracketed paste, and a resize signal. No new dependency, no window, no question
about who owns the main thread, and no bootstrap risk beyond the ordinary.

Terminal input is native-only and can ship independently of the window and
gamepad APIs. It does not depend on the graphics surface, and it is to get
its own spec instead of tasks under this one.

**Ranked by the surviving justification, terminal input comes first** — ahead
of gamepad, because more of the work this language is judged against is CLI
tools than games written without Tecs.

### Scope boundaries

Keep widgets, asset management, scene graphs and drawing primitives
outside the device API. Rendering uses the graphics surface. Terminal
input and windowed input share types where their event contracts agree.

### What this does to Tecs

Under this framing the original claim — Tecs becomes an ECS engine on top of
Nupp — comes close to true, which was not the case for the narrower device-only
version of this plan. `winit-host` is 18,124 lines; the window, event loop,
keyboard, pointer and touch parts of it move to Nupp here, and the renderer
parts move under the GPU plan. `tecs-gamepad` (1,418 lines) goes entirely, and
`tecs-audio` (5,019) loses its device half.

What Tecs keeps is still substantial and should not be undersold: the ECS
itself, the render graph, materials, culling, shadow cascades, particles, the
176 `.wgsl` files, asset pipelines and the input *semantics* — action maps,
capture layers, latched edges — as distinct from the device events they fold.

### Enabling work

The public host channel exists. `os.host` (`src/os/host.nupp`) lets a
program bind a host request kind it names and await the answer, and in the
browser it moves one binary record batch per frame. Nothing answers host
requests on the VM runtime. The channel is what lets each module here be
prototyped out-of-tree, inside Tecs against its own host, and promoted into
Nupp on evidence. Prefer that order for everything in this document. The
GPU plan's GG-0 records the same channel.

Follow the `io.gpu` split between a public facade and runtime provider
binding. Use `package.providers` and `package.select` where a device API
supports user-package provider discovery.

### Open questions

- Closed by the [window design](window-design.md#frames): `frames()` yields
  `deltaSeconds`, with zero for the first frame and for a resumed one, and
  window size is level state read through `revision`. A fixed-step policy
  stays the program's business.
- Can a windowed Nupp program still be a `nupp run` process on every platform,
  or does macOS force a distinct packaged entry point?
- Can an audio ring buffer use shared storage and a `bytes.span` view
  across the Wasm boundary?
- Does gamepad live under a `io.input` that later gains keyboard and pointer,
  or beside it? Deciding before the window seam exists risks naming a namespace
  around the one device that does not need a window.

## Implementation

This spec provides design or historical context. Its implementation work is tracked in the owning spec.
