---
repo: nupp
category: Graphics
---

# Design: the minimal window

## Design

Status: design, scoped to the minimal version in
[Device surface](device-surface.md#design): one window, frames, and the
state a surface cannot be configured without. Keyboard, pointer, touch,
text input, gamepad and audio are separate designs. Their API shape is
theirs to settle. Their native provider is SDL3, as it is here.

Date: 2026-09-20. Window control and the driver's wait were settled by
the owner on 2026-12-15.

Source baseline: Tecs `282df34a`. Citations into `tecs/` name files at that
commit unless they name another.

### What this specifies

`io.window` is the minimal window surface for Nupp native programs. It
covers one window, a frame pump on the process main thread, and a safe
graphics surface lease.

The native provider is SDL3. It is a pinned, prebuilt C library reached
through `cdef` declarations, as the GPU provider reaches wgpu-native. It
stays out of the package closure of a program that opens no window.
`io.window` uses SDL3's video and events subsystems. SDL3 is the provider
on macOS, Windows and Linux. The browser provider is Nupp's own JavaScript
host over a canvas and DOM events, and it does not use SDL3. Whether a
mobile provider uses SDL3 is an open question.

Tecs opens its window through `io.window`, so a Tecs program and a plain
Nupp program get their window the same way. The
[device design](device-surface.md#native-loop-and-packaging) records where
the pinned library comes from and how it is packaged.

### Platform driver

The platform driver is Nupp code. `nupp run` owns `main`, and the driver is
a Nupp loop that polls SDL3's event queue with `SDL_PollEvent` and resumes
the program once per frame. A parked frame returns to the driver without
drawing. The driver resumes it when it is ready and does not count a second
frame delta.

**Every `io.window` operation runs on the process main thread.** SDL3
requires the main thread for video initialization, for `SDL_CreateWindow`,
for `SDL_PumpEvents` and `SDL_PollEvent`, for `SDL_GetWindowProperties`, for
the Metal view calls and for `SDL_DestroyWindow`
([SDL_InitFlags](https://wiki.libsdl.org/SDL3/SDL_InitFlags),
[SDL_PollEvent](https://wiki.libsdl.org/SDL3/SDL_PollEvent),
[SDL_GetWindowProperties](https://wiki.libsdl.org/SDL3/SDL_GetWindowProperties)).
Nupp's scheduler runs on the main thread's stack
(`src/nupp/runtime/scheduler.nupp`), so the driver is a task of that
scheduler and the pump is an ordinary call from it. `io.window.open` called
from a worker raises. A worker that wants something of the window sends a
message to a task on the main thread, as it would for any other value it
does not own.

**C cannot enter Nupp.** The wgpu-native provider states the rule
(`src/nupp/runtime/provider/wgpu.nupp`): a C callback is one of the C
bridge's keepers, which copies its arguments into a record that Nupp reads
after the call returns. That rule decides the driver's form. SDL3 offers a
plain poll loop and, as an option, main callbacks (`SDL_AppInit`,
`SDL_AppIterate`, `SDL_AppEvent`, `SDL_AppQuit`) that SDL calls from C
([README-main-functions](https://wiki.libsdl.org/SDL3/README-main-functions)).
The driver uses the poll loop. It does not use the main callbacks, and it
does not resume a frame from an event watch, because each would have C
resume Nupp code. The one event watch the provider installs is a keeper for
the lifecycle events the
[device design](device-surface.md#lifecycle-events) describes. It is a new
keeper in the C bridge with SDL3's watch signature. It sets atomic flags
the driver reads on the main thread and does nothing else.

**Startup.** `nupp run` does not use `SDL_main`. On the first `open`, the
provider calls `SDL_SetMainReady` and then initializes the video subsystem
with `SDL_InitSubSystem`
([SDL_SetMainReady](https://wiki.libsdl.org/SDL3/SDL_SetMainReady),
[SDL_InitSubSystem](https://wiki.libsdl.org/SDL3/SDL_InitSubSystem)). One
internal SDL runtime module owns initialization, the pump and the routing of
events to each device module. The
[device design](device-surface.md#one-vocabulary-and-one-pump-per-process)
describes it.

Between drains the driver sleeps on a scheduler timer, so the other tasks
on the main thread keep running, as
[Occlusion and suspension](#occlusion-and-suspension) says. What is open is
whether macOS needs a packaged entry point, which the
[open questions](#open-questions) list. Frames stop while the
user drags or resizes a window on some systems, and
[Window drag and resize](#window-drag-and-resize) states that as accepted
behavior.

### Opening

```nupp
module io.window

--- How a window is opened.
export type OpenOptions = {
    --- The title the platform shows. Ignored where there is no title bar,
    --- which is every browser target. It is not refused there: a program
    --- should not need a target test to name itself.
    title: string?,

    --- The logical width and height requested. The platform may answer with
    --- another size and the window says which it got. A tiling window
    --- manager and a CSS-sized canvas both ignore a request.
    width: integer?,
    height: integer?,

    --- Whether the user may resize the window. Ignored in the browser,
    --- where the page sizes a canvas.
    ---
    --- Distinct from `tracksContainer`. This is about who may change the
    --- size. That is about whether the surface follows a size changed
    --- elsewhere.
    userResizable: boolean?,

    --- Whether the surface follows the element or window containing it.
    --- Defaults true, and is what a browser canvas usually wants. Turning
    --- it off fixes the logical size at the one `open` obtained. The pixel
    --- size and `scale` can still change, and `revision` with them, when a
    --- native window moves to a display with another scale.
    tracksContainer: boolean?
}

--- Opens the window, raising when the platform cannot supply one.
export function open(options: OpenOptions?): affine(Window, close)
```

Affine, used with `with`, matching `io.gpu`'s context and `io.net`'s
listener.

The minimal window has no operation that requests another size after
`open`. That and the other requests a window takes after it opens are the
[window control](#window-control) scope.

### Frames

```nupp
--- Parks until the window's next frame, then answers the seconds elapsed
--- since the previous one. Answers nil once the window has closed.
export function Window:nextFrame(borrows self: Window): number?

--- The same as an iterator, for `for deltaSeconds in win:frames() do`.
--- The closure borrows the window, so it cannot outlive it, and it holds no
--- state of its own, so an early `break` leaves nothing abandoned.
export function Window:frames(borrows self: Window):
    function(): number? borrows (self)
```

```nupp
with win = io.window.open({title = "Triangle", width = 960, height = 540})

for deltaSeconds in win:frames() do
    …
end
```

**A frame body may suspend.** When the body parks, control returns to the
driver before anything is presented for that frame. The driver keeps
pumping, and on a later pass it resumes the same body with a delta of zero.
A frame that parks takes more than one pass, and no frame is presented on
the passes it spent parked. Window events that arrive while it is parked
wait until it completes, so the body still sees one snapshot. A park costs a dropped frame, which is what a
program that loaded an asset in the middle of a frame should expect, and it
is not a compile error.

The Tecs host at the baseline commit is the prior art: its
`bridge.iterate(dt)` answers `Parked`, `Continue` or `Stopped`, and on
`Parked` (`tecs/native/rust/winit-host/src/main.rs:381`) the host returns
before drawing and calls again with `dt = 0.0`.

A `nosuspend` frame callback is the alternative, and it would forbid
suspension in the whole body. It is rejected because the rule that matters
is much narrower, as below.

Whether the body draws inline depends on the transport. The GPU design's
[transport section](gpu-graphics-surface.md#transport-is-provider-specific)
states what each transport requires of the frame pump: direct calls draw
inline while a surface texture is held, and a packet can acquire and
present outside the Nupp body. This design works under either, because the
park protocol does.

**Do not park while holding an acquired surface texture.** Holding a
swapchain image across a suspension stalls the compositor, and no protocol
at this layer can fix that. It is the same discipline as not holding a lock
across an await, and it is narrow: a single affine value, not the whole
frame body.

That is also the scope a language feature would want if one is built: a
temporal obligation attached to an owner, forbidding suspension between its
acquisition and its terminal. `exclusive` cannot express it, because it is
an aliasing mode. A `nosuspend do` region is the wrong granularity, since
it cannot follow a value out of the block that acquired it. Until such a
feature exists this is a documented rule.

**The timestep is `deltaSeconds`.** Use seconds for the simulation step.
`os.monotonic()` returns milliseconds, so convert explicitly when using it
to measure frame time. The driver reads the clock.

**A resumed frame is handed zero**, not the time it spent parked. A program
that parked for four seconds loading an asset must not then integrate four
seconds of physics. The first frame after `open` is zero for the same
reason: the time before it is device and surface creation, which means
nothing as a timestep.

#### The frame clock

The driver runs one pass per frame on the main thread:

1. It drains SDL3's queue with `SDL_PollEvent` and applies each window
   event to window state (pixel size, scale, closed), so the body sees a
   settled snapshot. While a frame body is parked, the driver still drains
   the queue, but it holds the window events and applies them only after
   that body completes its frame.
2. It resumes the program with the frame's delta. If the program parks, the
   driver stops here and re-enters on a later pass with a zero delta.
3. The body completes its frame. Presenting is the act of whoever holds the
   surface lease, as the
   [GPU design](gpu-graphics-surface.md#surfaces-and-windows) says. The
   driver never presents.
4. The driver waits for the next frame time, and other tasks run while it
   waits.

**The driver supplies the clock.** SDL3's polling API has no call that
requests a redraw and no callback per display refresh.
`SDL_EVENT_WINDOW_EXPOSED` says the window should be redrawn, and the
system sends it; a program cannot ask for it
([SDL_EventType](https://wiki.libsdl.org/SDL3/SDL_EventType),
[CategoryVideo](https://wiki.libsdl.org/SDL3/CategoryVideo)). So the driver
reads the refresh rate of the window's display with
`SDL_GetDisplayForWindow` and `SDL_GetCurrentDisplayMode` and keeps a
deadline one refresh period after the previous frame's.

A body that presents under a vsync present mode is also held by its surface
acquire. The deadline has then passed when the body returns, and the wait
in step 4 costs nothing. The deadline is what paces the two cases an
acquire cannot: a window that draws into a texture it reads back and never
presents, and a window whose surface is lent to a foreign renderer.

The Tecs host paces the same way. Its `pacing.rs` keeps a timer of one
refresh period, and on macOS it acquires the drawable on a worker thread so
the main thread never blocks in `nextDrawable`. Whether that second part
moves into the driver is an open question.

In the browser the same pass is `requestAnimationFrame`.

#### Window drag and resize

On Windows, and on some other systems, `SDL_PollEvent` does not return
while the user drags or resizes a window
([SDL_PollEvent](https://wiki.libsdl.org/SDL3/SDL_PollEvent),
[AppFreezeDuringDrag](https://wiki.libsdl.org/SDL3/AppFreezeDuringDrag)).
The main thread is inside SDL for the whole gesture, so under a poll loop
every task on that thread stops, not only the frame.

**Nupp accepts this, for every program including Tecs.** What a program
sees on those systems:

- No frame runs during the gesture. `nextFrame` stays parked and the
  frame body is not resumed, so the body presents nothing until the
  gesture ends.
- No other task on the main thread runs during the gesture either. Work
  on other threads continues, and what it sends to the main thread waits
  there.
- When the gesture ends, the driver drains the queue and applies the
  window's final size and scale, so `revision` has changed if they did.
  The first frame after the gesture is handed a zero delta, by the
  resumed-frame rule under [Frames](#frames). A program does not
  integrate the length of the gesture.

SDL3 offers two remedies, and both run application code from C. The first
is the main callbacks. The second is an event watch (`SDL_AddEventWatch`)
that redraws when it sees `SDL_EVENT_WINDOW_EXPOSED`, whose `data1` is 1
for a live-resize expose from SDL 3.4 on. A watch callback may also run on
another thread
([SDL_AddEventWatch](https://wiki.libsdl.org/SDL3/SDL_AddEventWatch)).
Nupp uses neither. No C-to-Nupp callback and no event-watch keeper is
added for the gesture, and the rule under
[Platform driver](#platform-driver) has no exception for it. The one event
watch the provider installs is the lifecycle keeper, which sets flags and
resumes nothing.

#### Occlusion and suspension

SDL3 does not stop delivering anything when a window is hidden. It reports
`SDL_EVENT_WINDOW_OCCLUDED` and `SDL_EVENT_WINDOW_MINIMIZED`, and a poll
loop keeps spinning unless the driver decides otherwise. So the driver
implements the stop. After either event it stops resuming the frame, and
`nextFrame` stays parked. It keeps draining the queue at a low rate, with a
bounded wait between drains so that other tasks run. On
`SDL_EVENT_WINDOW_RESTORED` or `SDL_EVENT_WINDOW_EXPOSED` it resumes the
frame with a zero delta.

`nextFrame` does not answer nil while the window is hidden, because nothing
is closed, and it does not busy-loop. A backgrounded browser tab behaves
the same way, because the page stops calling `requestAnimationFrame`. Work
that must continue while unseen belongs in a task beside the frame loop.
That task keeps running only if the driver's wait yields to the scheduler.
`SDL_WaitEventTimeout` blocks the main thread for its timeout
([SDL_WaitEventTimeout](https://wiki.libsdl.org/SDL3/SDL_WaitEventTimeout)),
so the driver does not use it: between `SDL_PollEvent` drains it sleeps on a
scheduler timer, which the owner chose on 2026-12-15, at the cost of waking
on that timer.

The minimal `Window` has no `occluded`, `minimized` or `focused` field.
Those are level state in the [window control](#window-control) scope.

### What the frame answers, and why there are no events

**A window's size is level state, not an edge.** The rule this design
follows is that events are edges (a thing happened, order matters, missing
one is a bug) and state is levels: what is true now, where history does not
matter. Nobody needs to know that three resizes occurred between two
frames. They need the size the surface must be configured to. So size is
read and never observed.

With resize as state, and close signalled by `nextFrame` answering nil,
**the minimal window needs no events at all.** That matters because
`events` has no way to expose observation-driven subscription today:
`Observers.byAddress` is private, `count` is a total and not a count per
type and address, and `observe` has no registration hook. A design that
depended on those would need a change to a core module first. Events arrive
with keyboard and pointer, where edges exist, and that design can ask
`events` for what it needs on its own terms.

**How a program knows to reconfigure.** The window carries a `revision`
that increments whenever its size or scale changes:

```nupp
local configured = 0

for deltaSeconds in win:frames() do
    if win.revision ~= configured then
        configure(win)
        configured = win.revision
    end
    …
end
```

`revision` starts at 1, never 0, so that a program initializing its own
`configured` to zero configures on the first frame.

It is a counter and not a boolean, for two reasons. It cannot be missed: a
boolean has to be cleared by somebody, and whoever clears it decides for
every other reader. And it is the idiom the GPU layer already uses for the
same question, so a program keeping several derived things in step keeps
them in step the same way.

Window state changes only between frames, never during one. A size read in
the frame body is the size the whole body sees.

### The window

```nupp
--- An open window. Every field is a snapshot of the last frame's events: it
--- changes only between frames, never during one.
---
--- An interface, not a record, because the fields are read-only to a
--- program and written by the provider before each frame. The provider's own
--- mutable record satisfies it. `io.window.internal.contracts` names that form.
export interface Window
    --- Logical size: the pixel size divided by `scale`. The unit `open`
    --- requested, and the same apparent size on every platform.
    readonly width: integer
    readonly height: integer

    --- Size in device pixels: what a GPU surface is configured to.
    readonly pixelWidth: integer
    readonly pixelHeight: integer

    --- The display scale of the window: how much larger content should be
    --- drawn than at a scale of 1.
    readonly scale: number

    --- Increments whenever any size or scale field above changes. Starts at 1.
    readonly revision: integer

    --- Whether the platform has taken the window away: a close button, a tab
    --- teardown, an OS request. A program cannot refuse. The browser cannot
    --- honor a refusal, and offering one on a single target would be a
    --- portability trap.
    readonly closed: boolean
end

--- Closes the window. The affine terminal `open` names, so it consumes: a
--- closed window is not a value. May suspend, so a pending frame drains
--- and is not abandoned.
export function close(takes self: Window): nil
```

Both unit systems are named, because an undeclared `width` is the bug this
design is most likely to ship: `open` requests a logical size and a surface
is configured in device pixels.

**The fields are defined against SDL3, whose window units differ by
platform.** On Windows and X11, SDL3's window coordinates are device pixels
and high density arrives as a separate content scale. On macOS and Wayland
they are points, and a window has more pixels than points only when it is
created with `SDL_WINDOW_HIGH_PIXEL_DENSITY`
([README-highdpi](https://wiki.libsdl.org/SDL3/README-highdpi)). The
provider hides that difference:

- The provider always creates the window with
  `SDL_WINDOW_HIGH_PIXEL_DENSITY`.
- `pixelWidth` and `pixelHeight` come from `SDL_GetWindowSizeInPixels`. The
  provider never computes them from another size.
- `scale` comes from `SDL_GetWindowDisplayScale`. It is not the ratio of
  the pixel size to SDL3's window size (`SDL_GetWindowPixelDensity`), which
  is 1.0 on a Windows display set to 200%.
- `width` and `height` are the pixel size divided by `scale`. On macOS and
  Wayland that is SDL3's own window size. On Windows and X11 it is smaller
  than SDL3's window size by the content scale.
- `open` requests a logical size. On Windows and X11 the provider
  multiplies the request by the content scale of the display the window
  opens on before it creates the window, so `width = 960` asks for the same
  apparent size everywhere.
- `revision` increments when the driver drains
  `SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED` or
  `SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED`. SDL3 sends the first when a
  window is created and whenever its pixel size changes, which includes a
  window that moves to a display with another density without being
  resized ([SDL_CreateWindow](https://wiki.libsdl.org/SDL3/SDL_CreateWindow)).
- `closed` becomes true when the driver drains
  `SDL_EVENT_WINDOW_CLOSE_REQUESTED`. SDL3 does not destroy the window on
  that event. Only the provider destroys it.

`closed` is polled and not delivered, for the same reason size is: a
program checks it once per frame at a point of its choosing, and a window
that closed twice is not a thing. A program that does nothing special on
close need not check it at all, since `frames()` ends.

**`close` does not destroy a window that still backs a surface.** `close`
marks the window's surface source unavailable to new leases, sets
`closed`, and ends `frames()`. If a graphics context or a foreign renderer
still holds the surface lease, the provider defers `SDL_Metal_DestroyView`
and `SDL_DestroyWindow` until that lease is released. The driver runs them
on the main thread on its next pass, even when the lease is released on
another thread, as the
[GPU design's D-1](gpu-graphics-surface.md#d-1-the-surface-seam-and-who-owns-a-window)
requires. A platform handle therefore outlives every surface built from it,
whatever order a program closes things in. The `with` scope order in the
[frame example](#frame-example) is the ordinary case, and it releases the
lease first.

### Window control

The minimal window opens, reports size and scale, and closes. A program
such as Tecs needs more of a window than that, and SDL3 supplies it. Window
control is a second scope, so that the minimal window does not grow by
accident. It is the small set the owner chose on 2026-12-15: the title, the
size, fullscreen and cursor capture.

```nupp
--- How the cursor is held by a window: free, kept inside it, or hidden and
--- reporting relative motion. Tecs's `none`, `confined` and `locked`.
export type CursorCapture = "none" | "confined" | "locked"

export interface Window
    --- Whether the window covers its display, as the driver last saw it.
    readonly fullscreen: boolean

    --- The cursor capture the driver last applied.
    readonly cursorCapture: CursorCapture
end

--- Asks the platform to show `title`. Ignored where there is no title bar.
export function setTitle(self: Window, title: string): nil

--- Asks for a logical size. The window says what it got, through `width`,
--- `height` and `revision`, on a later frame.
export function requestSize(self: Window, width: integer, height: integer): nil

--- Asks for borderless fullscreen on the window's display, or to leave it.
--- `fullscreen` changes when the platform confirms, on a later frame.
export function requestFullscreen(self: Window, wanted: boolean): nil

--- Asks for a cursor capture mode; `cursorCapture` changes on a later frame.
export function requestCursorCapture(self: Window, mode: CursorCapture): nil
```

On SDL3 the four map onto `SDL_SetWindowTitle`, `SDL_SetWindowSize` (with
the same content-scale rule as `open`), `SDL_SetWindowFullscreen` with no
display mode, and no grab, `SDL_SetWindowMouseGrab` or
`SDL_SetWindowRelativeMouseMode`. Position, visibility, resizability, the
focused, minimized, maximized and occluded levels, and the display's
refresh rate are not in this set; each is added when a program needs it.

Two properties of SDL3 shape this design. A request is a request: a
fullscreen change is asynchronous on some systems and is confirmed by an
event, so fullscreen is level state the driver updates and not a setter
that has taken effect when it returns
([SDL_SetWindowFullscreen](https://wiki.libsdl.org/SDL3/SDL_SetWindowFullscreen)).
And a platform may refuse: a Wayland window cannot position itself
([README-wayland](https://wiki.libsdl.org/SDL3/README-wayland)).

The [device design](device-surface.md#what-sdl3-covers) lists the wider set
of windowing facilities (clipboard, cursor shapes, displays, dropped files
and the rest) and gives each a home.

### Multiple windows

Not in this design, and the reason is the backends and not the API.

SDL3 is not the constraint. It creates several windows and tags events with
a window ID. The constraints are these. D-1 registers one default surface
source, and `acquireSurfaceSource()` answers nil while it is leased. GG-6
transfers one `OffscreenCanvas`, so a second browser window has no canvas
to be. And the adapter is chosen compatible with the first surface, so a
second window on another GPU is not guaranteed to work with it.

The first version supports a single presentable surface. A second window
needs its own renderable surface and verified adapter compatibility.

What would change it, in order:

1. `context:surface(source)` in `io.gpu`: an additional surface on an
   already-compatible adapter, explicitly outside D-1's scope today. This
   is a request to make of that plan. A lease held per window would also
   remove the one-default-source limit.
2. A browser launch protocol carrying more than one `OffscreenCanvas`.
3. An answer for differing refresh rates. One coroutine cannot park on two
   windows, so the obvious shape is a task per window. But a window that
   borrows anything cannot be captured by a spawned child. The `spawn`
   documentation in `src/nupp/tasks.nupp` says "A closure holding a borrowed
   affine capture is refused, because the borrow's proof ends when this call
   returns and the child outlives that." Every window also lives on the
   main thread. Whether a child opens its own window, or ownership is
   arranged some other way, has to be settled before the feature.

Designing for multiple windows now would put all three unknowns into a
public signature. Designing for one leaves them where they belong.

### The provider contract

```nupp
module io.window.internal.contracts

--- The provider's writable view of a window. The public `io.window.Window` is
--- the readonly interface over this; the driver updates these fields between
--- frames and never during one.
export record MutableWindow is types.Window
    width: integer
    height: integer
    pixelWidth: integer
    pixelHeight: integer
    scale: number
    revision: integer
    closed: boolean
end

export interface Provider
    readonly priority: integer?

    --- Opens the platform's window, raising when it cannot.
    readonly open: function(options: types.OpenOptions):
        affine(types.Window, types.close)

    --- Whether this provider can present at all. A headless native build
    --- answers false.
    readonly presents: function(): boolean
end
```

The `types` binding in the sketch refers to shared window types re-exported
by `io.window`. Follow the facade and runtime binding split used by `io.gpu`.
User-package discovery uses `package.providers` and `package.select`.

**`open` refuses when nothing can present.** A window that opens and never
produces a frame turns a configuration failure into a hang, which is the
worst available outcome. Headless testing uses an explicit deterministic
provider that produces frames on demand, not a real provider that silently
produces none.

**The native provider registers the surface source.** This is the job that
motivates the design: `io.window.open` creates the SDL3 window, builds the
platform's surface source from it, and registers that source with the
registry D-1 describes, so `openGraphicsForSurface` finds a surface without
the program shipping a host. The
[GPU design's D-1](gpu-graphics-surface.md#d-1-the-surface-seam-and-who-owns-a-window)
gives the recipe per platform, the teardown order, and the rule for lending
the source to a foreign renderer.

D-1 requires the surface to exist before adapter selection, so **a graphics
context is opened after the window, not before**. `acquireSurfaceSource`
has nothing to lease until the window has registered a source. Requiring
`io.gpu` is not opening a context and may appear anywhere. What must follow
`io.window.open` is `acquireSurfaceSource` and `openGraphicsForSurface`.
This module never initializes the GPU itself.

**The browser provider** takes the `OffscreenCanvas` the launch protocol
transfers into the Worker (GG-6) and reports its size and
`devicePixelRatio` through the same fields. There is no window to open
there, and `open` answering a window object for a canvas is the intended
asymmetry: the program does not learn which it got.

### Provider constraints

**Cleanup is best-effort.** A closing browser tab and a backgrounded mobile
application can be terminated without the code after the loop running at
all. So anything that must survive is written when it changes, and the
close path is a last chance and not the plan.

**The program never sees the provider's structure.** `nextFrame` hides
which SDL3 entry style and which event structures the driver uses. A change
of the SDL3 pin is absorbed in the provider and its ABI probe, as a
wgpu-native pin change is. The declarations assume an SDL3 release no older
than the one the
[device design](device-surface.md#native-loop-and-packaging) names, and the
input design maps SDL3's scancodes and keycodes behind Nupp types. What
this does not buy is freedom from the port itself: when the provider
library changes, the provider is reworked, and that work is Nupp's and not
every program's.

### Where devices that are not the window live

Not here. A gamepad belongs to no window, and SDL3's gamepad subsystem
needs no window and no video subsystem. So a gamepad's connection and
button edges belong to `io.gamepad`, and those are edges, so that module is
where `events` first earns its place. The
[device design](device-surface.md#gamepad) covers it, with the audio output
device.

### Open questions

- Can a windowed Nupp program be a bare `nupp run` process on macOS, or
  does it need a packaged entry point? SDL3's macOS notes require a bundle
  for a distributable application and say nothing against a bare executable
  ([README-macos](https://wiki.libsdl.org/SDL3/README-macos)). The owner's
  answer is to test it first; a packaged entry point is designed only if the
  test fails.
- Does the macOS acquire thread of the Tecs pacer move into the driver? A
  frame body that acquires on the main thread can block there in
  `nextDrawable`. The GPU design records the same risk for GG-4.
- What does the driver use when a display reports no refresh rate?
- Is a mobile provider built on SDL3, and with which entry style? SDL3
  says Emscripten requires the main callbacks and that iOS would rather
  `main` returned
  ([README-main-functions](https://wiki.libsdl.org/SDL3/README-main-functions)),
  and its iOS notes also show an ordinary `main` that runs a loop
  ([README-ios](https://raw.githubusercontent.com/libsdl-org/SDL/release-3.4.22/docs/README-ios.md)).
  The callbacks would need the keeper this design avoids on desktop. A
  poll loop would not.
- Who writes the Metal layer's drawable size? SDL3's Metal view resizes the
  drawable on a pixel-size change unless
  `SDL_HINT_VIDEO_METAL_AUTO_RESIZE_DRAWABLE`, a hint SDL 3.4.0 added, is
  off, and `Surface:configure`
  writes it too. Either turn the hint off or verify that both write the
  same pixel size.
- How are `width` and `height` rounded when the pixel size is not a whole
  multiple of a fractional `scale`? The browser has the same question for a
  fractional `devicePixelRatio`.
- Should the deterministic test provider live beside the window provider or
  in shared test support? Use it to exercise the frame loop in CI.
- In the browser, surface acquisition and present are effect-backed, so
  they park by construction. Every browser frame therefore parks at least
  once, and the driver must not treat that park as a dropped frame or
  nothing will ever present there.
- Does a program need to distinguish "I parked" from "the platform skipped
  me"? Both arrive as a zero delta, and a program measuring frame time
  would want to tell them apart.

### Frame example

The [graphics surface](gpu-graphics-surface.md#surfaces-and-windows) lease
is acquired after opening a window and before selecting the adapter.
Configure the surface at the current pixel size, then build the shader and
pipeline once. On each frame, reconfigure after a `revision` change, build
and submit the render pass, and present by consuming the `SurfaceTexture`.
The driver never presents. Close or cancellation releases the frame, the
graphics context with its surface lease, and the window in scope order.
This sequence is an acceptance example for the proposed APIs.

## Implementation

This spec provides design or historical context. Its implementation work is tracked in the owning spec.
