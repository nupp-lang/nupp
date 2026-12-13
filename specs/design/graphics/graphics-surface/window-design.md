---
repo: nupp
category: Graphics
---

# Design: the minimal window

## Design

Status: design, scoped to the minimal version in
[Device surface](device-surface.md#design) — one window, frames, and the state a
surface cannot be configured without. No keyboard, pointer, gamepad or audio;
those are separate designs and this one must not presume their shape.

Date: 2026-09-20

### What this specifies

`io.window` is the proposed minimal window surface for Nupp native programs.
It covers one window, a platform-affine frame pump and a safe graphics
surface lease. The native provider is a pinned prebuilt library reached
through `cdef` declarations, with a polling event API, in the way the GPU
provider reaches wgpu-native. Tecs is switching its windowing from winit
to SDL3, a C library with a polling event API (`SDL_PollEvent`), so SDL3
is the first provider to measure against these criteria. The winit
examples describe the Rust host Tecs has at its baseline commit. The
[device plan](device-surface.md#native-loop-and-packaging) records the
provider criteria.

### Platform driver

The platform driver polls the provider library's events and resumes the
Nupp program once per frame. A parked frame returns to the driver without
drawing. The driver resumes it when ready without counting a second
frame delta. Mobile and browser providers use their OS or page loop.

Where the event loop lives when `nupp run` is the host process, and how it
resumes a parked program, is an open question. The loop could sit in the
runtime's own scheduler, in the provider library, or on the thread a
platform reserves for its events. The contract below holds under each.

Decide on window-capable execution before running the program.
Determine whether a resolved module may open a window, and specify how
dynamic imports may widen that effect. The initial native launcher can
select the platform driver when the resolved effect requires it and
refuse a newly discovered window effect during execution. The selected
provider adopts that driver through a start, resume and cancel contract.

### Opening

```nupp
module io.window

--- How a window is opened.
export type OpenOptions = {
    --- The title the platform shows. Ignored where there is no title bar,
    --- which is every browser target, rather than being refused there: a
    --- program should not need a target test to name itself.
    title: string?,

    --- The logical width and height requested. The platform may answer with
    --- another size and the window says which it got; a tiling window manager
    --- and a CSS-sized canvas both ignore a request.
    width: integer?,
    height: integer?,

    --- Whether the user may resize the window. Ignored in the browser, which
    --- has no such control — a canvas is sized by the page.
    ---
    --- Distinct from `tracksContainer`. This is about who may change the size;
    --- that is about whether the surface follows a size changed elsewhere.
    userResizable: boolean?,

    --- Whether the surface follows the element or window containing it.
    --- Defaults true, and is what a browser canvas usually wants. Turning it
    --- off fixes the surface at the size `open` obtained, so `revision` never
    --- changes; there is no operation to request another size in this version,
    --- which is the honest limit of turning it off.
    tracksContainer: boolean?
}

--- Opens the window, raising when the platform cannot supply one.
export function open(options: OpenOptions?): affine(Window, close)
```

Affine, used with `with`, matching `io.gpu`'s context and `io.net`'s
listener.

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

**A frame body may suspend.** Two earlier drafts got this wrong in opposite
directions — one ignored the problem, the next answered it with a `nosuspend`
callback that forbade suspension outright. Tecs disproves the second: its frame
body parks today, and the host handles it in nine lines.

`bridge.iterate(dt)` answers `Parked`, `Continue` or `Stopped`. On `Parked`
(`tecs/native/rust/winit-host/src/main:381`) the host sets `frame_parked`
and returns *before* `apply_commands` and before anything is drawn; the next
tick calls `iterate` again with `dt = 0.0` rather than the elapsed time. A
frame that parks simply takes more than one tick, and no frame is presented on
the ticks it spent parked.

This design adopts that protocol exactly. A park costs a dropped frame, which
is what a program that loaded an asset mid-frame should expect, and not a
compile error.

**Why the earlier reasoning went wrong, because it decides something else.**
The `nosuspend` requirement came from assuming the Nupp body issues GPU calls
inline — acquire, encode, submit, present — so that returning from
`RedrawRequested` undrawn would violate the platform's redraw contract. Tecs
does not have that problem because *its Nupp code does not draw*: it records
commands and Rust issues them after `iterate` answers `Continue`.

Which of those two this surface is, is not this design's call. The GPU
design's GG-1 decision record states what each transport requires of the
frame pump: direct calls draw inline while a surface texture is held, and a
packet can acquire and present outside the Nupp body. This design must work
under either. The park protocol does.

**The one rule that survives: do not park while holding an acquired surface
texture.** Holding a swapchain image across a suspension stalls the compositor,
and no protocol at this layer can fix that. It is the same discipline as not
holding a lock across an await, and it is narrow — a single affine value, not
the whole frame body.

That is also the scope a language feature would want if one is ever built: a
temporal obligation attached to an *owner*, forbidding suspension between its
acquisition and its terminal. `exclusive` cannot express it, being an aliasing
mode — the reference puts it beside `borrows` as "also requires sole access" —
and a `nosuspend do` region is the wrong granularity, since it cannot follow a
value out of the block that acquired it. Until such a feature exists this is a
documented rule.

**The timestep is `deltaSeconds`.** Use seconds for the simulation step.
`os.monotonic()` returns milliseconds, so convert explicitly when using it
to measure frame time.

**A resumed frame is handed zero**, not the time it spent parked, matching
`frame_parked` above. A program that parked for four seconds loading an asset
must not then integrate four seconds of physics. The first frame after `open`
is zero for the same reason: the time before it is device and surface creation,
which means nothing as a timestep.

**The frame clock.** The driver runs one pass per frame:

1. The platform delivers queued events; the driver applies them to window
   state — size, scale, closed — so the body sees a settled snapshot.
2. On `RedrawRequested`, the driver resumes the program. If it parks, the
   driver stops here and re-enters next tick with a zero delta.
3. The body presents by consuming its `SurfaceTexture`. When the body
   completes a frame, the driver asks for the next redraw. The driver never
   presents.

Pacing comes from `request_redraw` and the platform's own scheduling, which is
the display's refresh — not from `present`, whose timing depends on a
user-chosen present mode, and which a window drawing into a texture it reads
back never calls at all.

In the browser the same pass is `requestAnimationFrame`.

**Occlusion and suspension.** An occluded or minimized window, and a
backgrounded browser tab, stop producing frames: `nextFrame` parks and does not
return until the platform resumes delivery. It does not answer nil — nothing is
closed — and it does not busy-loop. Work that must continue while unseen
belongs in a task beside the frame loop, not in it.

### What the frame answers, and why there are no events

An earlier draft delivered resize through `events`: a program observed
`Resized`, set a flag, and read the flag at the top of the next frame. That was
ceremony around a category error.

**A window's size is level state, not an edge.** The rule this design follows
is that events are edges — a thing happened, order matters, missing one is a
bug — and state is levels: what is true now, where history does not matter.
Nobody needs to know that three resizes occurred between two frames; they need
the size the surface must be configured to. So size is read, never observed.

With resize as state, and close already signalled by `nextFrame` answering nil,
**the minimal window needs no events at all.** That retires a genuine
obstacle: `events` has no way to expose observation-driven subscription
today — `Observers.byAddress` is private, `count` is a total rather than
per-type-per-address, and `observe` has no registration hook — so a design that
depended on it would have needed a change to a core module first. Events return
with keyboard and pointer, where edges genuinely exist, and that design can ask
`events` for what it needs on its own terms.

**How a program knows to reconfigure.** The window carries a `revision` that
increments whenever its size or scale changes:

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
`configured` to zero configures on the first frame rather than skipping it.

A counter rather than a boolean, for two reasons. It cannot be missed: a
boolean has to be cleared by somebody, and whoever clears it decides for every
other reader. And it is the idiom the GPU layer already uses for the same
question, so a program keeping several derived things in step keeps them in
step the same way.

Window state changes only between frames, never during one. A size read in the
frame body is the size the whole body sees.

### The window

```nupp
--- An open window. Every field is a snapshot of the last frame's events: it
--- changes only between frames, never during one.
---
--- An interface rather than a record, because the fields are read-only to a
--- program and written by the provider before each frame. The provider's own
--- mutable record satisfies it. `io.window.internal.contracts` names that form.
export interface Window
    --- Logical size, in the units `open` requested.
    readonly width: integer
    readonly height: integer

    --- Physical size, in device pixels: what a GPU surface is configured to.
    readonly pixelWidth: integer
    readonly pixelHeight: integer

    --- Physical pixels per logical pixel.
    readonly scale: number

    --- Increments whenever any size or scale field above changes. Starts at 1.
    readonly revision: integer

    --- Whether the platform has taken the window away: a close button, a tab
    --- teardown, an OS request. A program cannot refuse — refusal does not
    --- exist in the intersection, since the browser cannot honor it, and
    --- offering it on one target would be a portability trap.
    readonly closed: boolean
end

--- Closes the window and releases the platform's resources. The affine
--- terminal `open` names, so it consumes: a closed window is not a value.
--- May suspend, so a pending frame drains rather than being abandoned.
export function close(takes self: Window): nil
```

Both unit systems are named, because an undeclared `width` is the bug this
design is most likely to ship: `open` requests logical, a surface is configured
in physical, and the two differ on every high-density display.

`closed` is polled rather than delivered, for the same reason size is: a
program checks it once per frame at a point of its choosing, and a window that
closed twice is not a thing. A program that does nothing special on close need
not check it at all, since `frames()` ends.

### Multiple windows

Not in this design, and the reason is the backends rather than the API.

`winit` is not the constraint: `create_window` may be called repeatedly and
`window_event` carries a `WindowId`. The constraints are that D-1 registers one
default surface source and `acquireSurfaceSource()` answers nil while it is
leased; that GG-6 transfers one `OffscreenCanvas`, so a second browser window
has no canvas to be; and that the adapter is chosen compatible with the first
surface, so a second window on another GPU is not guaranteed to work with it.

The first version supports a single presentable surface. A second
window needs its own renderable surface and verified adapter
compatibility.

What would change it, in order:

1. `context:surface(source)` in `io.gpu` — an additional surface on an
   already-compatible adapter, explicitly outside D-1's scope today. This is a
   request to make of that plan.
2. A browser launch protocol carrying more than one `OffscreenCanvas`.
3. An answer for differing refresh rates. One coroutine cannot park on two
   windows, so the obvious shape is a task per window — but a window that
   borrows anything cannot be captured by a spawned child. The `spawn`
   documentation in `src/nupp/tasks.nupp` says "A closure holding a borrowed
   affine capture is refused, because the borrow's proof ends when this call
   returns and the child outlives that." Whether a child opens its own
   window, or ownership is arranged some other way, is unsettled and has to
   be settled before the feature, not alongside it.

Designing for multiple windows now would put all three unknowns into a public
signature. Designing for one leaves them where they belong.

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
produces a frame turns a configuration failure into a hang, which is the worst
available outcome. Headless testing uses an explicit deterministic provider
that produces frames on demand, not a real provider that silently produces
none.

The native provider's second job is the one that motivates the whole design: it
registers itself as the GPU plan's `NativeSurfaceSourceV1`, so
`openGraphicsForSurface` finds a surface without the program shipping a host.
D-1 requires the surface to exist before adapter selection, so **a graphics
context must be opened after the window, not before** — `acquireSurfaceSource`
has nothing to lease until the window has registered one. Requiring
`io.gpu` is not opening a context and may appear anywhere; what must follow
`io.window.open` is `acquireSurfaceSource` and `openGraphicsForSurface`. This
module never initializes the GPU itself.

The browser provider takes the `OffscreenCanvas` the launch protocol transfers
into the Worker (GG-6) and reports its size and `devicePixelRatio` through the
same fields. There is no window to open there, and `open` answering a window
object for a canvas is the intended asymmetry rather than a leak: the program
does not learn which it got.

### Provider constraints

**Cleanup is best-effort.** A closing browser tab and a backgrounded mobile
application can be terminated without the code after the loop running at all.
So anything that must survive is written when it changes; the close path is a
last chance rather than the plan. SDL's callbacks have the same property and
hide it no better.

**The provider library will break again.** The Tecs host at its baseline commit
uses `winit`, and that library's history shows the risk any pinned library,
SDL3 included, carries. Two of its three
large breaks were the
application and event-loop structure — 0.20's move to `EventLoop::run` and
0.30's to `ApplicationHandler` — which `nextFrame` hides entirely. The third was
the 0.29 keyboard correction, which this surface does not touch and which a
later input design starts on the corrected side of. What abstraction does not
buy is freedom from the port itself: the provider is rewritten each time, and
that work becomes Nupp's rather than every program's.

### Where devices that are not the window live

Not here. A gamepad belongs to no window — the property that lets it land with
no windowing at all, and one Tecs already depends on, polling its backend once
a frame rather than reading the host's sealed event batch. So a gamepad's
connection and button edges belong to `io.gamepad`, and those genuinely are
edges, so that module is where `events` first earns its place.

### Open questions

- Where does the event loop live when `nupp run` is the host process, and
  how does it resume a parked program? The GPU design's open question 6 is
  the same gap seen from the surface side: nothing yet opens the window or
  creates the platform layer for a program with no embedding host.
- Does the browser provider report CSS pixels or device pixels? Native reports
  both, so the browser must multiply by `devicePixelRatio`; the question is
  only whether a fractional ratio is rounded, and where.
- Should the deterministic test provider live beside the window provider or
  in shared test support? Use it to exercise the frame loop in CI.
- In the browser, surface acquisition and present are effect-backed, so they
  park by construction. Under the park protocol that is no longer fatal, but it
  means every browser frame parks at least once — the driver must not treat
  that as a dropped frame or nothing will ever present there.
- Does a program need to distinguish "I parked" from "the platform skipped me"?
  Both arrive as a zero delta, and a program measuring frame time would want to
  tell them apart.

### Frame example

The proposed [graphics surface](gpu-graphics-surface.md#surfaces-and-windows)
lease is acquired after opening a window and before selecting the
adapter. Configure the surface at the current pixel size, then build
the shader and pipeline once. On each frame, reconfigure after a
resize, build and submit the render pass, and present by consuming the
`SurfaceTexture`. The driver only requests the next redraw. Close or
cancellation releases the frame, surface lease and window in scope
order. This sequence is an acceptance example for the proposed APIs.

## Implementation

This spec provides design or historical context. Its implementation work is tracked in the owning spec.
