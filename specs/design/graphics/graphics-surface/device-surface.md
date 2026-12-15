---
repo: nupp
category: Graphics
---

# Device surface: window, input, gamepad, audio

## Design

Status: proposed. This design covers the window, windowed input, the
gamepad and the audio output device, beside the
[GPU graphics surface](gpu-graphics-surface.md#design), which covers
rendering.

Date: 2026-09-20. The owner's answers to its open questions are dated
2026-12-15 and are listed under [Decisions taken](#decisions-taken).

Source baseline: Nupp `31825753`, Tecs `282df34a`. Line counts for Tecs
name the commit they were taken at.

### Decision

Provide one Nupp device API for windows, input, gamepads and audio output.
Keep loop ownership, surface lifetime, events and per-frame state explicit.

**The native provider is SDL3.** It is a pinned, prebuilt C library reached
through `cdef` declarations, as the GPU provider reaches wgpu-native. It is
kept out of the package closure of a program that uses none of these
modules. On Windows and macOS the pinned library is SDL's own release
archive. SDL publishes no Linux binary, so on Linux it is a library Nupp
builds from the pinned source archive and publishes.
[Native loop and packaging](#native-loop-and-packaging) gives the detail.
SDL3 is the provider on macOS, Windows and Linux, and it is used
for every windowing need it covers:

| Nupp module | SDL3 subsystem | Needs a window |
| --- | --- | --- |
| `io.window` | video and events | it is the window |
| Windowed keyboard, pointer, touch and text input | events, keyboard, mouse and touch | yes |
| `io.gamepad` | gamepad, which brings joystick and events | no |
| Audio output device | audio streams | no |

`io.gamepad` and the audio output device are independent of `io.window`: a
program can use either with no window open. Measurements and lifetime
coverage shape each module's API. They do not reopen the choice of
provider.

**The browser is a second provider of the same Nupp surface.** It is Nupp's
own JavaScript host over a canvas, DOM events, the Gamepad API and Web
Audio. It does not use SDL3's Emscripten port, which requires rendering on
the page's main thread and a main loop that returns
([README-emscripten](https://wiki.libsdl.org/SDL3/README-emscripten)),
while Nupp's browser design runs the program in a Worker with a transferred
`OffscreenCanvas`. Whether a mobile provider uses SDL3 is an open question
in the [window design](window-design.md#open-questions).

**Rendering stays WebGPU through the pinned wgpu-native library.** SDL3
supplies the window and the platform layer. It does not render.

The initial deliverable is the [minimal window](window-design.md#design)
with its surface source registered and leased. The first frame presented
into it comes from whichever consumer of that lease is ready first: a
foreign renderer library at DS-3, or `io.gpu` at GG-4. Tecs moves onto
these modules, which removes
its Rust window host, its gamepad crate and the device half of its audio
crate. [What this does to Tecs](#what-this-does-to-tecs) gives the
inventory.

### Scope

The device surface exposes a window, a frame, and input and audio devices.
Rendering remains in the graphics API. Scene graphs, assets, drawing
helpers and action maps belong in libraries.

### Presentation

The core's compute route works without a window. For presentation, a
standalone native program needs a window provider to supply the
[graphics surface lease](gpu-graphics-surface.md#surfaces-and-windows). On
native, `io.window` owns the window and registers its surface source. A
browser host supplies the canvas and transfers it to the rendering worker.
A foreign renderer library can borrow the surface `io.window` registered,
under the lifetime rule in the
[GPU design's D-1](gpu-graphics-surface.md#lending-the-surface-to-a-foreign-renderer).

Presenting is the act of whoever holds the surface lease. A Nupp program
presents by consuming its `SurfaceTexture`, or by recording that into a
packet. The window driver never presents. The
[window design](window-design.md#frames) and the
[GPU design](gpu-graphics-surface.md#surfaces-and-windows) say the same.

Offscreen rendering remains available to applications that never open a
window.

A window owned by a native host that embeds Nupp is deferred. The core
runtime has no embedding API through which a host could register one
(`src/nupp/runtime/provider/nativehost.nupp`). When it has one, `io.window`
can adopt a foreign window through SDL3's window creation properties
([SDL_CreateWindowWithProperties](https://wiki.libsdl.org/SDL3/SDL_CreateWindowWithProperties))
or through the registration struct D-1 reserves.

#### The minimal version

This argument does not need the whole document. It needs a window and a
frame, and nothing else:

- a native provider that opens one window and registers itself as the
  surface source the GPU plan specifies, so `nupp run` can present;
- `frames()`, because presentation needs a boundary on both targets; and
- close, size and scale, because a surface that cannot be resized is not
  usable. Size and scale are level state read through `revision`, and close
  ends `frames()`.

Specified in [Design: the minimal window](window-design.md#design).

No keyboard, no pointer, no gamepad, no audio. That is a far smaller
commitment than the whole device API, it is independently useful, and it is
the piece the GPU plan's value for ordinary programs rests on. Everything
else here can be judged separately afterwards.

### API shape

Expose the platform's state and events with shared Nupp types. The driver
settles device state before the frame body runs, and `frames()` yields the
elapsed time and nothing else. Edges go to typed observers at the pump
point, and levels are read from the device. Start with one window and a
frame, then design input, gamepad and audio separately.

### Native loop and packaging

**The loop.** Nupp owns `main` and polls. The driver is a Nupp loop over
`SDL_PollEvent` on the process main thread, and every window operation runs
on that thread. The [window design](window-design.md#platform-driver)
states the rule and what is still open. Surface use is not bound to the
main thread: a surface built from a `CAMetalLayer` has no main-thread
requirement in wgpu for configure, acquire or present. Worker code sends work
to the main thread's task and never borrows window state. Verify resize,
close, cancellation and device teardown.

**The package closure.** Keep SDL3 out of programs that do not need it. The
library is opened the first time a device module asks for it, as the
wgpu-native library is (`NUPP_WGPU_LIBRARY` in
`src/nupp/runtime/provider/wgpu.nupp`), so a headless program loads no SDL3
library. Verify both that a headless package carries and loads none, and
that a package using the provider presents. Keep the Nupp surface stable
across changes to the provider.

**Where the pinned library comes from.** wgpu-native publishes a prebuilt
asset per target, and `scripts/wgpu-native.pins.json` pins each by digest.
SDL3 publishes less. Its release assets are Windows archives, a macOS disk
image, Android and development packages, and source archives. There is no
Linux binary
([release 3.4.22](https://github.com/libsdl-org/SDL/releases/tag/release-3.4.22)).

- Windows and macOS: the upstream archive, pinned by version and digest in
  a pins file modeled on the wgpu-native one.
- Linux: Nupp builds its own and publishes it. The provider does not load
  the system's SDL3.

**The Linux provisioning job.** A provisioning job fetches the pinned
source archive, verifies it against its digest, and builds the SDL3 shared
library for each Linux target. The job needs a C compiler and CMake, and
the X11 and Wayland development packages, because SDL3 builds a video
backend only when its headers are present
([README-linux](https://raw.githubusercontent.com/libsdl-org/SDL/release-3.4.22/docs/README-linux.md)). Those tools
are needed in that job only. A user's machine never compiles SDL3: it
fetches the published library.

Nupp publishes the job's output as a release asset. The pins file names it
per Linux target by URL and SHA-256, and the fetch verifies that digest
before it installs the library, which is how `scripts/toolchain.pins`
pins the core seed archives Nupp publishes for each host
(`STAGE0_CORE_URL_*` and `STAGE0_CORE_SHA256_*`). The source archive has
its own version and SHA-256 in the pins, as the C libraries in that file
do. A verified cached copy serves an offline build, so Linux keeps the
same pinning and offline behavior as the other two systems.

On Linux the SDL3 library loads X11, Wayland and decoration libraries at
run time, so its closure is not one file. On GNOME, Wayland window
decorations depend on libdecor being installed
([README-wayland](https://wiki.libsdl.org/SDL3/README-wayland)).

The `cdef` declarations assume SDL 3.4.0 or newer. Three facilities the
designs use set that floor. The whole-tick fields of the wheel event need
3.2.12
([SDL_MouseWheelEvent](https://wiki.libsdl.org/SDL3/SDL_MouseWheelEvent)).
`SDL_HINT_VIDEO_METAL_AUTO_RESIZE_DRAWABLE` needs 3.4.0
([SDL_hints.h](https://raw.githubusercontent.com/libsdl-org/SDL/release-3.4.22/include/SDL3/SDL_hints.h)).
The live-resize marker in `data1` of `SDL_EVENT_WINDOW_EXPOSED` is in the
3.4 headers and not in the 3.2.12 ones
([3.4.22](https://raw.githubusercontent.com/libsdl-org/SDL/release-3.4.22/include/SDL3/SDL_events.h),
[3.2.12](https://raw.githubusercontent.com/libsdl-org/SDL/release-3.2.12/include/SDL3/SDL_events.h)).
An ABI probe holds the declared layouts to the pinned headers, as
`tests/fixtures/wgpu/abi.c` does for wgpu-native.

Record for the pin: the version, the digest per target, the library size,
the Linux run-time library set, the zlib license notice
([LICENSE](https://raw.githubusercontent.com/libsdl-org/SDL/release-3.4.22/LICENSE.txt)),
build latency, and the core's no-Rust and offline behavior.

### The program's shape: a loop that parks

SDL3 offers two entry styles: a plain poll loop, and optional main
callbacks (`SDL_AppInit`, `SDL_AppIterate`, `SDL_AppEvent`, `SDL_AppQuit`).
SDL3 documents the callbacks as optional on desktop. Emscripten requires
them. iOS prefers a `main` that returns, and SDL3's iOS notes also show an
ordinary `main` with a poll loop
([README-ios](https://raw.githubusercontent.com/libsdl-org/SDL/release-3.4.22/docs/README-ios.md)).
The callbacks are also SDL3's answer for compositor-driven frame timing on
Wayland and for the window drag that stalls a poll loop
([README-main-functions](https://wiki.libsdl.org/SDL3/README-main-functions),
[AppFreezeDuringDrag](https://wiki.libsdl.org/SDL3/AppFreezeDuringDrag)).
Nupp accepts that stall, as the window design's
[Window drag and resize](window-design.md#window-drag-and-resize) says.

The public shape of a Nupp program is the same under either: a loop that
parks at the frame boundary. C has no way to suspend a function and Nupp
does, so a Nupp program does not need its loop turned into four callbacks.
On desktop the driver beneath it is the poll loop. Which entry style a
mobile SDL3 provider uses is part of the open mobile question, and either
one sits under the same `frames()` contract.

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

The gamepad calls are a sketch of the shape, not signatures. Edges are not
read in the loop body. They are observed once before it, through `events`,
as [Platform events are `events` types](#platform-events-are-events-types-not-a-tagged-union)
describes.

What the loop buys over a callback-shaped public API, in order of how much
it matters for a fifty-line program:

- **Frame state is just a local.** No struct threaded through four
  functions, no upvalue table. This is most of the ergonomic difference.
- **Init is the code above the loop and shutdown is the code below it.**
  There is no `AppInit` and `AppQuit` split, and `with` closes the window
  deterministically. Affine terminals may suspend, so a device that must
  drain on close can.
- **Errors propagate.** A failure inside a frame raises through the loop
  like any other, and does not become an app-result enumeration the host
  interprets.
- **Quitting is `break`.** A close button, a browser tab teardown or an OS
  request ends `frames()`, and the program continues after the loop.

`frames()` yields the elapsed time. The driver reads the clock, and a
fixed-step policy stays the program's business. The
[window design](window-design.md#frames) fixes the details: the value is
`deltaSeconds`, and it is zero for the first frame and for a resumed one.

One caveat: on platforms that can terminate an application without asking
it to stop, the code after the loop may not run. Durable state is written
when it changes. [Lifecycle events](#lifecycle-events) says what a program
can and cannot rely on when the platform is about to take it away.

### Events and state are both required, and the split is not stylistic

A device API needs both halves, and SDL3 ships both: an event queue
(`SDL_PollEvent`) beside state queries (`SDL_GetKeyboardState`,
`SDL_GetGamepadAxis`). Tecs independently arrived at the same split: live
state that survives frame boundaries, beside frame edges and latched edges.

- **Events are edges**: a key went down, a button was clicked, a pad was
  plugged in, text was composed. Order matters and missing one is a bug. A
  click that begins and ends inside a single frame is invisible to state.
- **State is levels**: where the cursor is, which keys are held, a stick's
  position, a trigger's analog value, a window's size. Reading a stick out
  of an event queue is wrong in the other direction. The program wants the
  current value, not each intermediate one it passed through.

`frames()` does not hand back a queue. At the top of each frame the driver
drains SDL3's queue, updates level state, and emits each edge as a typed
event to whoever observes it.

#### Platform events are `events` types, not a tagged union

A flat record with a `kind` string, dispatched by comparing that string, is
the obvious alternative. `events` (990 lines, already core) is a better fit
on every axis, and using it produces a materially better device layer.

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

`window.events` and `window.id` are additions the keyboard and pointer
design makes to `Window`. The minimal window has neither.

What that buys over a queue of tagged records:

- **Dispatch is typed.** No `kind` field, no string comparison, no
  dependence on `switch`'s scalar-equality limits, and no exhaustiveness
  problem to work around.
- **An unobserved event is not constructed.** The module's own contract is
  that emitting by type constructs into storage "only when something at
  that address is observing". On native the provider still dequeues every
  SDL3 event, because `SDL_PumpEvents` puts all pending input in the queue
  and the driver must drain it to keep window state current. What a program
  that ignores pointer motion saves is the Nupp event and its dispatch,
  several hundred times a second.
- **No per-frame garbage.** Struct events draw from a typed arena and
  record events from a `table.Pool`, and observers receive a call-scoped
  borrow. Sixty frames a second of input allocates nothing, which a queue
  of records cannot promise.
- **The address is the device.** `MessageBus<A>` is addressed, and the
  natural address here is the window or the pad slot. Multiple windows and
  multiple gamepads fall out of the existing design. They need no device
  field on every event and no filter at every observer.
- **Extension is not a compatibility question.** A new event kind is a new
  type, so a provider emitting one the core does not know about is
  ordinary, where it would be a breaking change to a union.

**In the browser the saving can be larger, and it needs an addition to
`events`.** Every browser event crosses the effect channel as JSON. A
provider that knows whether anything observes a type at an address can
decline to subscribe to what nothing observes, so a program that never
observes pointer motion never ships pointer motion across the boundary. A
drained queue cannot do this, because the decision to ignore an event is
made after it has crossed. `events` does not expose that knowledge today:
`Observers.byAddress` is private, `bus:count()` is a total, and `observe`
has no registration hook, as the
[window design](window-design.md#what-the-frame-answers-and-why-there-are-no-events)
records. A count per type and address, or a registration hook, is
[enabling work](#enabling-work) for the browser provider. The native
provider does not need it.

Two consequences to accept:

- **Dispatch is synchronous and inverted.** `events` calls observers at
  emit time, so the shape is "register once, the frame pumps", not "drain a
  queue inline where I choose". A program wanting an inline state machine
  has to capture into its own state and read that in the frame body. Do not
  ship both shapes: the preference for one concept over several applies,
  and the bus is the one.
- **The frame pumps at a defined point.** The queued events dispatch at the
  top of the frame, before the body runs, so an observer always sees the
  world one step ahead of the code below it. That is the ordinary "pump
  then update" contract and it is documented as one. The
  [lifecycle events](#lifecycle-events) are the exception.

#### One vocabulary and one pump per process

SDL3 has one event queue for the process. Window, key, pointer, touch,
gamepad and audio-device events all arrive in it, and only the main thread
may pump it ([SDL_PumpEvents](https://wiki.libsdl.org/SDL3/SDL_PumpEvents)).
So one internal SDL runtime module owns three things: subsystem
initialization (`SDL_InitSubSystem`, per subsystem, when a device module
first needs it), the main-thread pump, and the routing of each drained
event to the source of the module it belongs to. Two modules never drain
the same queue, and `io.gamepad` works with no `io.window` loaded. The
module is part of DS-1, because every device module depends on it.

Each device module has its own source: `io.gamepad` addressed by pad slot,
the window's source addressed by window. A gamepad belongs to no window,
and that is the property that lets the gamepad ship without windowing.
Sharing one bus would mean opening a window to read a pad. What a program
gets is one vocabulary (typed observers) and one pump point (the top of the
frame), without a shared bus.

When no window is open there is no frame loop to pump from. `SDL_INIT_GAMEPAD`
and `SDL_INIT_AUDIO` each bring the events subsystem and neither brings
video ([SDL_InitFlags](https://wiki.libsdl.org/SDL3/SDL_InitFlags)), and
`SDL_UpdateGamepads` updates pads without the event loop. So while a device
subsystem is held and no window is open, the SDL runtime module pumps on the
main thread's scheduler by itself. Between drains it sleeps on a scheduler
timer, the same wait the window driver uses. When a window opens, the frame
loop pumps instead; when the last window closes, the windowless pump starts
again. A program with a pad and no window observes pad edges the way a
windowed one does. Tasks have owners (`nupp.tasks` scopes), so what owns the
windowless pump, such as a scope the device handle a program opens holds, is
fixed by the gamepad design.

#### One vocabulary: anything can be a source

On native, SDL3 delivers pad edges as events in its one queue
(`SDL_EVENT_GAMEPAD_ADDED`, `SDL_EVENT_GAMEPAD_REMOVED`,
`SDL_EVENT_GAMEPAD_BUTTON_DOWN`, `SDL_EVENT_GAMEPAD_AXIS_MOTION`), and the
provider forwards them. Only the browser provider turns a poll into events:
`navigator.getGamepads()` is polled, so at the frame boundary that provider
compares against the previous frame and emits connect, disconnect and
button transitions. Either way a program observes pad edges the way it
observes key edges.

Tecs shows why one vocabulary matters. `tecs.PollGamepads` turns what its
poll saw into "the same typed platform events the host would have sent", so
that "a synthetic gamepad event from the debug server and a real one from a
controller take one path." Anything can be a source, and the program cannot
tell. That is why a debug server, a replay file or a test can drive a
program without the program knowing, and it does not depend on which
library sits underneath.

#### Lifecycle events

Some SDL3 events cannot wait for the frame pump. SDL3 documents that
`SDL_EVENT_TERMINATING`, `SDL_EVENT_LOW_MEMORY` and
`SDL_EVENT_WILL_ENTER_BACKGROUND` must be handled in an event watch set
with `SDL_AddEventWatch`, which runs when the OS delivers them and may run
on another thread
([SDL_EventType](https://wiki.libsdl.org/SDL3/SDL_EventType),
[SDL_AddEventWatch](https://wiki.libsdl.org/SDL3/SDL_AddEventWatch)). A
program that learns of them only at the top of the next frame may be gone
before that frame.

C cannot enter Nupp, so the watch is a keeper in the C bridge, and it is a
new one. The existing keepers in `native/corebridge/main.c` have
wgpu-native's callback shapes and run inside the call that settled the
request (`src/nupp/runtime/provider/wgpu.nupp`). An SDL3 event watch has
its own signature and may run on another thread, so the record it writes
must be safe to write from that thread. The new keeper sets one atomic flag
per lifecycle event and does nothing else, and the driver reads the flags
on the main thread at its next drain. It is added with the SDL runtime
module in DS-1. The provider surfaces the three as level state on the
device surface. Nupp code does not run inside the watch. A program
therefore cannot rely on running code between the platform's warning and
its termination, which is why durable state is written when it changes.
Whether the program gets one bounded resume after a background warning is
part of the mobile question, since desktop systems rarely send these.

### Windowed input: keyboard, pointer, touch and text

Mouse and keyboard are two APIs sharing a name. The windowed pair means
nothing without a window and arrives with one. The
[terminal keyboard](#the-terminal-keyboard) needs no window and is a
separate module.

This section fixes the model the windowed input design starts from. It
fixes no signature.

#### Keys

SDL3 and the DOM agree on a two-axis key model. A physical key
(`scancode` in `SDL_KeyboardEvent`, `event.code` in the DOM) serves
controls that must stay where WASD is on every layout. A logical key (`key`
in `SDL_KeyboardEvent`, `event.key`) serves shortcuts that must follow the
layout. The `KeyDown` sketch above fits: `physical`, `logical`, `repeated`.

SDL3 is the native reference for both spaces
([SDL_KeyboardEvent](https://wiki.libsdl.org/SDL3/SDL_KeyboardEvent)):

- `physical` is the SDL3 scancode space, or a Nupp enumeration mapped from
  it. The browser provider maps `event.code` into the same space.
- `logical` is SDL3's keycode: the base key the scancode produces in the
  current layout, without modifiers applied. `event.key` is the value after
  modifiers, so the browser provider maps it back to the base key.
- Every SDL3 key event also carries the modifier state, the raw platform
  scancode and the keyboard ID. The input design decides which of those the
  Nupp event carries. Modifier state is at least level state on the
  keyboard device.
- A layout change arrives as `SDL_EVENT_KEYMAP_CHANGED`.

#### Text

The API must not conflate keys with text. Game controls want physical
keys. Typing wants composed text, and IME composition is not a sequence of
key events. Collapsing them yields the classic pair of bugs: a game that
cannot accept Japanese, and a text field that breaks on AZERTY.

SDL3 keeps them apart and makes text opt-in
([SDL_StartTextInput](https://wiki.libsdl.org/SDL3/SDL_StartTextInput)).
Text events are not delivered until the program starts text input for a
window with `SDL_StartTextInput`. Starting it can raise an on-screen
keyboard or an IME, and that can withhold some key events while it is
active. Committed text arrives as `SDL_EVENT_TEXT_INPUT`, composition as
`SDL_EVENT_TEXT_EDITING`, and candidates as
`SDL_EVENT_TEXT_EDITING_CANDIDATES`. `SDL_SetTextInputArea` tells the
platform where to place the candidate window. The browser separates
`keydown` from `beforeinput` and the composition events in the same way.

So the Nupp surface needs, as scope items: an operation that starts and one
that stops text input on a window, an input area for candidate placement,
and three event types (text, composition, candidates). Tecs forwards
committed IME text today
(`tecs/native/rust/winit-host/src/main.rs:664` at Tecs `479256d8`) and
keeps that through the first of them.

#### Pointer and wheel

SDL3 has three distinct mouse mechanisms, and the API names each:

- **Relative mode** (`SDL_SetWindowRelativeMouseMode`) is pointer lock. It
  hides the cursor, confines the mouse to the window, and keeps reporting
  relative motion at the edges. The hidden cursor is a side effect the API
  states. The browser equivalent is the Pointer Lock API.
- **Mouse grab** (`SDL_SetWindowMouseGrab`) confines the cursor and leaves
  it visible.
- **Capture** is short-term. SDL3 captures automatically while a button is
  held, so a drag that leaves the window keeps reporting
  ([SDL_CaptureMouse](https://wiki.libsdl.org/SDL3/SDL_CaptureMouse)).

Tecs's three cursor modes (`none`, `confined`, `locked`) map onto no grab,
mouse grab and relative mode.

The wheel event takes SDL3's shape
([SDL_MouseWheelEvent](https://wiki.libsdl.org/SDL3/SDL_MouseWheelEvent)):
a fractional amount on each axis, whole ticks beside it, and a direction
flag. SDL3 does not normalize the amounts. When the flag is
`SDL_MOUSEWHEEL_FLIPPED` the amounts have the opposite sign, and a program
multiplies them by -1 to get them back. The Nupp event promises the amounts
as SDL3 reports them, which follow the user's scroll setting as the DOM's
wheel deltas do, with the flag beside them. The provider does not multiply,
and a program that wants the physical direction of the wheel applies the
flag itself. SDL3 does not say whether the source counted lines or pixels.
The event carries the unit of its amounts beside them, so no conversion
factor is fixed in the API. The SDL3 provider reports SDL3's own unit, and
the browser provider reports the DOM's `deltaMode` (pixels, lines or pages)
with the amounts as the DOM gives them and the flag as not flipped. A
program that scrolls by lines or by pixels reads the unit.

#### Touch

Touch arrives as finger events (`SDL_EVENT_FINGER_DOWN`,
`SDL_EVENT_FINGER_UP`, `SDL_EVENT_FINGER_MOTION`,
`SDL_EVENT_FINGER_CANCELED`), addressed by window, with touch and finger
IDs and coordinates normalized from 0 to 1
([SDL_TouchFingerEvent](https://wiki.libsdl.org/SDL3/SDL_TouchFingerEvent)).
That matches the normalized coordinates Tecs's finger events carry.

SDL3 also synthesizes mouse events from touch and pen input. The provider
drops a mouse event whose source is `SDL_TOUCH_MOUSEID` or
`SDL_PEN_MOUSEID`, so one touch is reported once
([CategoryMouse](https://wiki.libsdl.org/SDL3/CategoryMouse)).

### The terminal keyboard

This is the input Nupp is missing today, and more programs need it than
need a window.

`src/nupp/cli/internal/terminal.nupp` is output-only: styles and color
mode, with `isatty` through FFI in `terminalhost.nupp` beside it.
**Nupp cannot read a keypress at all**: not an arrow key, not an escape,
not a ctrl chord. A tool that wants a picker, a prompt that ESC cancels, or
a progress display that responds to a key has no way to do it. The tool
suite is one of Nupp's strongest areas, and a one-off tool wanting a
keypress is a much more common need in this work than a one-off program
wanting a window.

It is also the cheapest item in this document. Raw mode is `tcsetattr`
through the same FFI, and above it sits escape-sequence decoding, bracketed
paste, and a resize signal. No new dependency, no SDL3, no window, no
question about who owns the main thread, and no bootstrap risk beyond the
ordinary.

Terminal input is native-only and can ship independently of the window and
gamepad APIs. It does not depend on the graphics surface, and it is to get
its own spec instead of tasks under this one.

**Terminal input ranks first**, ahead of the gamepad, because more of the
work this language is judged against is CLI tools than games written
without Tecs.

### Gamepad

`io.gamepad` is built on SDL3's gamepad subsystem. It needs no window and
no video subsystem.

- **Edges are forwarded and levels are queried.** Connection, button and
  axis changes are SDL3 events, and current values come from
  `SDL_GetGamepadAxis` and `SDL_GetGamepadButton`. The native provider
  needs no layer that compares frames.
- **Nupp owns the slot table.** SDL3 identifies a pad by instance ID
  (`SDL_GetGamepads`), requires each pad to be opened (`SDL_OpenGamepad`),
  and its player index can be absent
  ([SDL_GetGamepadPlayerIndex](https://wiki.libsdl.org/SDL3/SDL_GetGamepadPlayerIndex)).
  So the provider opens each pad when `SDL_EVENT_GAMEPAD_ADDED` arrives,
  assigns it a free slot, and frees the slot on
  `SDL_EVENT_GAMEPAD_REMOVED`. The slot is the address a program observes.
- **Input while unfocused is a decision for windowed programs only.** A
  program with no window always receives pad events. SDL3 withholds them
  only when the program has windows and none has keyboard focus
  ([SDL_joystick.c](https://raw.githubusercontent.com/libsdl-org/SDL/release-3.4.22/src/joystick/SDL_joystick.c)),
  and `SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS`, which can be set at any
  time, lifts that
  ([hint](https://wiki.libsdl.org/SDL3/SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS)).
  The provider sets the hint, so a windowed program receives pad input
  while unfocused. `tecs-gamepad` has no focus test, so this keeps what
  Tecs does today. A program cannot turn it off; a switch is added when a
  program asks for one.
- **Hotplug is required.** SDL3 says applications should always support
  it ([CategoryGamepad](https://wiki.libsdl.org/SDL3/CategoryGamepad)), and
  the slot table is how.

SDL3 supplies these, so the gamepad design starts from them and does not
build them: rumble (`SDL_RumbleGamepad`), trigger rumble
(`SDL_RumbleGamepadTriggers`), sensors (`SDL_GetGamepadSensorData`), the
LED (`SDL_SetGamepadLED`), and the built-in mapping database.

### Audio output device

The audio output device is built on SDL3 audio streams. It needs no window:
`SDL_INIT_AUDIO` brings the events subsystem and not video.

**Output is a device stream on the default playback device.**
`SDL_OpenAudioDeviceStream` opens the device and a stream bound to it. The
device begins paused and is started with `SDL_ResumeAudioStreamDevice`
([SDL_OpenAudioDeviceStream](https://wiki.libsdl.org/SDL3/SDL_OpenAudioDeviceStream)).
SDL3 moves a stream on the default device to new hardware when the default
changes ([CategoryAudio](https://wiki.libsdl.org/SDL3/CategoryAudio)), so
the provider does not reopen devices by hand.

**A stream is fed one of two ways, and the rule that C cannot enter Nupp
decides which is Nupp's.**

- **Push.** The stream has no callback, and the program queues samples with
  `SDL_PutAudioStreamData`. This is the Nupp-facing device: a Nupp task
  renders blocks and pushes them. No Nupp code runs on the audio thread.
- **A native fill function.** SDL3 calls a stream callback when it needs
  data, and the callback may run on any thread
  ([SDL_AudioStreamCallback](https://wiki.libsdl.org/SDL3/SDL_AudioStreamCallback)).
  Nupp code cannot be that callback. A native library's C function can.
  This is the path for a mixer that must run on the realtime thread.

Tecs uses the second. Its mixer is Rust and runs in the device callback
today, on a thread that may not enter the VM or allocate
(`tecs/native/rust/tecs-audio/src/device.rs`). The two callbacks differ in
shape. cpal hands its callback a buffer to fill. SDL3 hands a stream
callback the stream and the byte counts it wants and no buffer, and the
callback supplies data by calling `SDL_PutAudioStreamData` itself. So the
move is an adapter and not a renamed function:

- The Rust library exports one C function with SDL3's stream callback
  signature. It mixes the requested amount into a buffer allocated before
  the stream starts and puts that buffer on the stream.
- The Rust library therefore binds one SDL3 symbol,
  `SDL_PutAudioStreamData`, and no other part of SDL3.
- Nupp's audio module opens and owns the device stream, because the SDL
  runtime module owns audio subsystem initialization. It passes the
  library's exported function and the mixer's pointer as the callback and
  its userdata, and it resumes, pauses and destroys the stream.

That keeps the mixer and its latency and removes cpal from playback. The
Tecs migration plan has to carry the adapter and the one bound symbol.

The push form keeps a configurable lead time of queued audio, with a
default its design states. When the pushing task falls behind, for example
across a frame that parks for seconds, the device plays silence, and the
underrun is level state on the device that the program reads. Recording
moves to SDL3 audio streams with playback, in the same milestone, so
`tecs-audio` drops cpal entirely.

In scope with no API fixed here: playback streams, recording streams
(`SDL_GetAudioStreamData` reads one), device enumeration, and device change
events (`SDL_EVENT_AUDIO_DEVICE_ADDED`, `SDL_EVENT_AUDIO_DEVICE_REMOVED`,
`SDL_EVENT_AUDIO_DEVICE_FORMAT_CHANGED`) through the same typed observers
as every other device.

The browser provider is Web Audio. Whether its ring buffer can use shared
storage across the Wasm boundary is a browser-only open question. Native
needs no shared ring with a push stream.

### What SDL3 covers

SDL3 is used for every windowing need it covers. This table places each
facility: in the minimal window, in a later design, or out. "Tecs today"
says whether Tecs's host uses or reports it (window state in
`tecs/native/rust/winit-host/src/bridge.rs`, window commands in `main.rs`).
The SDL3 names are from
[CategoryVideo](https://wiki.libsdl.org/SDL3/CategoryVideo),
[CategoryMouse](https://wiki.libsdl.org/SDL3/CategoryMouse),
[CategoryClipboard](https://wiki.libsdl.org/SDL3/CategoryClipboard) and
[SDL_EventType](https://wiki.libsdl.org/SDL3/SDL_EventType).

| Capability | SDL3 facility | Tecs today | Nupp home |
| --- | --- | --- | --- |
| Open, pixel size, content scale, close | `SDL_CreateWindow`, `SDL_GetWindowSizeInPixels`, `SDL_GetWindowDisplayScale`, window events | yes | minimal window |
| Title, size, position, visibility, resizable after open | `SDL_SetWindowTitle`, `SDL_SetWindowSize`, `SDL_SetWindowPosition`, `SDL_ShowWindow`, `SDL_HideWindow`, `SDL_SetWindowResizable` | yes | window control |
| Fullscreen | `SDL_SetWindowFullscreen`, asynchronous on some systems | yes | window control, as level state an event confirms |
| Focused, minimized, maximized, occluded | window events, `SDL_WINDOW_OCCLUDED` | yes | window control |
| Cursor visibility and confinement | `SDL_ShowCursor`, `SDL_HideCursor`, `SDL_SetWindowMouseGrab` | yes | window control |
| Pointer lock | `SDL_SetWindowRelativeMouseMode` | yes | windowed input |
| Cursor shape | `SDL_CreateSystemCursor` | no | window control, later |
| Refresh rate of the window's display | `SDL_GetDisplayForWindow`, `SDL_GetCurrentDisplayMode` | yes | the driver's frame clock; exposed with window control |
| Display list | `SDL_GetDisplays` | no | later, with multiple windows |
| Safe area | `SDL_GetWindowSafeArea` | not checked | with a mobile provider |
| System theme | `SDL_GetSystemTheme` | not checked | later, as level state |
| Lifecycle | terminating, low memory and background events through `SDL_AddEventWatch` | a suspend flag | [lifecycle events](#lifecycle-events) |
| Keyboard | key events, `SDL_GetKeyboardState` | yes | windowed input |
| Text and IME | `SDL_StartTextInput`, `SDL_StopTextInput`, `SDL_SetTextInputArea`, text events | committed text | windowed input |
| Pointer and wheel | mouse events | yes | windowed input |
| Touch | finger events | yes | windowed input |
| Pen | pen events | not checked | out of the first input design |
| Clipboard text | `SDL_GetClipboardText`, `SDL_SetClipboardText` | no | a later scope item of windowed input |
| Lazy clipboard data, file dialogs | `SDL_SetClipboardData`, `SDL_ShowOpenFileDialog` | no | deferred: SDL3 answers through a C callback that may run on another thread |
| Dropped files | drop events | no | later |
| Gamepad | gamepad subsystem | `tecs-gamepad` | `io.gamepad` |
| Audio playback and recording | audio streams | `tecs-audio` over cpal | audio output device |

### Scope boundaries

Keep widgets, asset management, scene graphs and drawing primitives outside
the device API. Rendering uses the graphics surface. Terminal input and
windowed input share types where their event contracts agree.

### What this does to Tecs

Tecs becomes an engine written in Nupp on top of Nupp's device and graphics
modules, with its Rust reduced to what must be native. The move has two
steps, and the specs follow the Tecs migration plan in both.

**First, the device modules.** Tecs moves to `io.window`, windowed
keyboard, pointer, touch and text input, `io.gamepad`, and the SDL3 audio
device. Its Rust wgpu renderer stays, built as a shared library that is
lent the surface `io.window` registered (the
[GPU design's D-1](gpu-graphics-surface.md#lending-the-surface-to-a-foreign-renderer)),
as the owner confirmed for the GPU design's question 8.
None of this depends on the GG-1 transport decision.

**Second, at GG-7, the renderer.** `io.gpu` takes the surface lease and the
Rust renderer library is deleted.

The Rust crates are under `tecs/native/rust`. Line counts are at Tecs
`479256d8` unless they say otherwise.

| Crate | What happens | When |
| --- | --- | --- |
| `winit-host`: window, event loop, input and pacing (`main.rs`, `pacing.rs`; about 1,700 lines) | replaced by `io.window` and windowed input | device step |
| `winit-host`: embedding glue (`bridge.rs`, `sdk.rs`; about 1,600 lines) | goes with the host, since Tecs is a Nupp program and not a Rust host | device step |
| `winit-host`: renderer (about 12,000 lines) and its render tests (3,568 lines) | kept as a shared library that is lent the surface, then replaced by `io.gpu` | GG-7 |
| `tecs-gamepad` (gilrs; 1,418 lines at the baseline commit) | replaced whole by `io.gamepad` | device step |
| `tecs-audio`: device, capture, enumeration and reopen code over cpal (about 1,900 of 10,081 source lines) | replaced by SDL3 audio streams, capture included, since recording moves to SDL3 with playback | device step |
| `tecs-audio`: mixer and render code | stays Rust, because it runs on the realtime audio thread where Nupp code cannot | stays |
| `tecs-audio-abi`, `tecs-ui` (taffy), `tecs-assets`, `physics` (rapier2d), `build-support`, `example-assets` | untouched by this plan | stays |

If GG-1 ends in a stop decision, Tecs stays on `io.window` with the Rust
renderer library and the first step still stands, on the same assumption.

What Tecs keeps in Nupp is substantial: the ECS itself, the render graph,
materials, culling, shadow cascades, particles, its 32 `.wgsl` files, asset
pipelines and the input semantics (action maps, capture layers, latched
edges) as distinct from the device events they fold.

### Milestones

The device track is separate from the GPU design's GG milestones, and it
lands early. It needs only `cdef` FFI. It does not wait on the GG-1
transport decision. Its tasks are in a spec of their own, the
[device track](../../../todo/graphics/device-track.md#tasks) spec, which
schedules DS-1 and DS-2 and says what each later milestone waits on.

- **DS-1.** The SDL3 pin and its fetch script, modeled on
  `scripts/wgpu-native.pins.json`, the provisioning job that builds the
  Linux library and the published library it pins, `cdef` declarations
  with an ABI probe, and the
  [SDL runtime module](#one-vocabulary-and-one-pump-per-process):
  per-subsystem initialization, the main-thread pump, event routing to a
  module's source, and the lifecycle keeper in the C bridge. Acceptance is
  that a test initializes the events subsystem, pumps, and routes a pushed
  event, and that a headless program loads no SDL3 library.
- **DS-2.** The minimal `io.window` on SDL3 with the deterministic test
  provider, the surface-source registry, and the D-1 native registration.
  Nothing presents at DS-2, because both consumers of the lease come
  later. Acceptance is what DS-2 can prove alone: a window opens on macOS,
  Windows, X11 and Wayland, `frames()` runs and ends on close, size and
  scale changes raise `revision`, a source is registered, leased and
  released, and the deferred teardown order holds. The frame loop and the
  lease order are tested on the deterministic provider.
- **DS-3.** Lending the registered surface to a foreign renderer library.
  Acceptance is a shared-library renderer presenting a frame into the
  window on macOS, Windows, X11 and Wayland. This is the first presented
  frame of the device track.
  The lease is a method on the window, one lease per window.
- **DS-4.** Window control, with the API the window design's
  [Window control](window-design.md#window-control) section gives.
- **DS-5.** Windowed keyboard, pointer, touch and text input, under
  `io.window` through `window.events`.
- **DS-6.** `io.gamepad`.
- **DS-7.** The audio output device.

DS-6 and DS-7 depend on DS-1 and on no window milestone. Each starts with a
design spec of its own that fixes its API from the sections above. The
windowless pump of
[One vocabulary and one pump per process](#one-vocabulary-and-one-pump-per-process)
comes after the gamepad design, which says what owns it. Terminal input is
outside this track and has its own spec.

### Enabling work

Native device modules are Nupp code over SDL3 `cdef` declarations, built in
this repository, with Tecs as the first consumer.

`os.host` (`src/os/host.nupp`) is the browser provider's channel. It lets a
program bind a host request kind it names and await the answer, and in the
browser it moves one binary record batch per frame. Nothing answers host
requests on the VM runtime, and the native device modules do not use it.
The GPU plan's GG-0 records the same channel.

The browser provider's saving from unobserved events needs `events` to
report observation per type and address, or to call a hook when an
observer registers. That is a change to a core module, and it belongs to
the browser provider's design, not to the native track.

Follow the `io.gpu` split between a public facade and runtime provider
binding. Use `package.providers` and `package.select` where a device API
supports user-package provider discovery.

### Decisions taken

The owner answered these on 2026-12-15, each with the default proposed.

- **The pump point with no window.** The SDL runtime module pumps on the
  main thread by itself while a device subsystem is held and no window is
  open, as
  [One vocabulary and one pump per process](#one-vocabulary-and-one-pump-per-process)
  says.
- **Gamepad and audio APIs.** Each gets a design spec of its own. The
  gamepad keeps the slot table, forwarded edges and queried levels, and
  pad input reaches a windowed program while it is unfocused, with no
  switch. The audio device is a push stream with a configurable lead time
  and silence on underrun, reported as a level, and recording moves to
  SDL3 with playback.
- **Where windowed input lives.** Keyboard and pointer are under
  `io.window`, through `window.events`. `io.gamepad` is a module of its
  own. The wheel event carries its unit beside its amounts.
- **The surface lease (GPU design question 6).** A method on the window,
  one lease per window.
- **Tecs's renderer (GPU design question 8).** Confirmed: Tecs's Rust
  renderer draws into an `io.window` window before `io.gpu` can render.
- **Window control.** A small set (title, size, fullscreen and cursor
  capture), specified in the window design.
- **The driver's wait.** A scheduler sleep between `SDL_PollEvent` drains,
  not a blocking `SDL_WaitEventTimeout`. Whether a bare `nupp run` process
  opens a window on macOS is tested first.

### Open questions

- The remaining loop questions (a mobile provider, a display with no
  refresh rate) are listed once, in the
  [window design](window-design.md#open-questions).
- Can a browser audio ring buffer use shared storage and a `bytes.span`
  view across the Wasm boundary?

## Implementation

This spec provides design or historical context. Its implementation work is tracked in the owning spec.
