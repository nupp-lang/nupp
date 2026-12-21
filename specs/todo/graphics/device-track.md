---
category: Graphics
projected: true
---

# Device track

The [device design](../../design/graphics/graphics-surface/device-surface.md)
and the [window design](../../design/graphics/graphics-surface/window-design.md)
describe the window, input, gamepad and audio modules, which are built on
SDL3. This spec holds the tasks of the device design's
[device track](../../design/graphics/graphics-surface/device-surface.md#milestones).
DS-1, DS-2, DS-6 and DS-7's push `Output` have tasks here. The
[graphics surface](../../done/graphics/graphics-surface/graphics-surface.md) spec holds the
GPU design's GG-1 tasks, and neither spec waits on the other.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_device_sdl_provisioning["device-sdl-provisioning Pin SDL3 and add the Linux provisioning job"]
    device_sdl_pin["device-sdl-pin Pin SDL3 and fetch the upstream Windows and macOS archives"]
    device_sdl_linux_build["device-sdl-linux-build Build the Linux SDL3 library in a provisioning job"]
  end
  subgraph phase_device_sdl_runtime["device-sdl-runtime Bind SDL3 and build the SDL runtime module"]
    device_sdl_linux_publish["device-sdl-linux-publish Publish the Linux SDL3 library and pin it"]
    device_sdl_bindings["device-sdl-bindings Declare the SDL3 cdef bindings with an ABI probe"]
    device_sdl_pump["device-sdl-pump Build the SDL runtime module and the lifecycle keeper"]
  end
  subgraph phase_device_minimal_window["device-minimal-window Build the minimal io.window on SDL3"]
    device_window_frames["device-window-frames Add io.window with the deterministic test provider"]
    device_surface_registry["device-surface-registry Add the surface-source registry and the D-1 native registration"]
    device_window_sdl["device-window-sdl Open the window through SDL3 and register its surface source"]
  end
  subgraph phase_device_gamepad["device-gamepad Build io.gamepad on SDL3"]
    device_gamepad_slots["device-gamepad-slots Add io.gamepad with the deterministic test provider"]
    device_pump_task["device-pump-task Pump SDL3 on the main thread while no window is open"]
    device_gamepad_sdl["device-gamepad-sdl Drive io.gamepad from SDL3"]
  end
  subgraph phase_device_audio_output["device-audio-output Play audio through an io.audio push stream on the default device"]
    device_audio_output["device-audio-output Play audio through an io.audio push stream on the default device"]
  end
  subgraph phase_device_window_run["device-window-run Run the SDL3 window on macOS, Windows, X11 and Wayland"]
    device_window_run["device-window-run Run the SDL3 window on macOS, Windows, X11 and Wayland"]
  end
  spec_device_pads_audio[["spec device-pads-audio"]]
  device_sdl_pin --> device_sdl_linux_build
  device_sdl_linux_build --> device_sdl_linux_publish
  device_sdl_linux_publish --> device_sdl_bindings
  device_sdl_bindings --> device_sdl_pump
  device_sdl_pump --> device_window_frames
  device_window_frames --> device_surface_registry
  device_surface_registry --> device_window_sdl
  device_window_sdl --> device_gamepad_slots
  device_gamepad_slots --> device_pump_task
  device_pump_task --> device_gamepad_sdl
  device_gamepad_sdl --> device_audio_output
  device_audio_output --> device_window_run
  spec_device_pads_audio --> device_gamepad_slots
```
<!-- /task-graph -->

## Tasks

This list schedules DS-1, DS-2, DS-6 and DS-7's push `Output` of the device track.

**The device track lands early.** It needs only `cdef` FFI, which the
wgpu-native provider already uses, so none of its tasks depends on
`graphics-transport-decision` in the graphics surface spec. The Tecs migration
needs the track before GG-7.

- DS-1 is the phases `device-sdl-provisioning` and `device-sdl-runtime`.
  SDL publishes no Linux binary, so Nupp builds its own from the pinned
  source archive in a provisioning job and publishes it. Publishing is a
  person's step, `device-sdl-linux-publish`.
- DS-2 is the phases `device-minimal-window` and `device-window-run`. It
  adds no public lease or lending operation; DS-3 adds the lease as a
  method on the window, as the [GPU design](../../design/graphics/graphics-surface/gpu-graphics-surface.md#d-1-the-surface-seam-and-who-owns-a-window)
  gives it. A person runs the window on the four systems in
  `device-window-run`, the last phase, because the repository has no
  display server for X11 or Wayland in CI.
- Between drains the driver sleeps on a scheduler timer, as the window
  design's
  [platform driver](../../design/graphics/graphics-surface/window-design.md#platform-driver)
  says. DS-2 tests that other tasks on the main thread run while the
  driver waits, and `device-window-run` records what a bare `nupp run`
  process does on macOS.
- DS-6 is the phase `device-gamepad`. It waits on the
  [device pads and audio](../../done/graphics/device-pads-audio.md) spec, which writes the
  gamepad and audio designs, and it builds the windowless pump with
  `io.gamepad`. It comes after `device-minimal-window` because the pump's
  test needs the frame loop.
- The phase `device-audio-output` builds DS-7's push `Output`, as the
  [audio design](../../design/graphics/graphics-surface/audio-design.md)
  gives it.
  It needs DS-1 and the windowless pump DS-6 builds, and no window, so it
  comes after `device-gamepad`.

These milestones have no tasks yet:

- DS-3, lending the surface to a foreign renderer, through a lease that is
  a method on the window. Tecs's Rust renderer draws into an `io.window`
  window before `io.gpu` can render.
- DS-4, window control, with the API of the window design's
  [Window control](../../design/graphics/graphics-surface/window-design.md#window-control)
  section. DS-5, windowed input, under `io.window` through
  `window.events`.
- The rest of DS-7, with the API the
  [audio design](../../design/graphics/graphics-surface/audio-design.md)
  gives: the native fill function `openNative`, recording, and device
  enumeration and events.

- [ ] `device-sdl-provisioning` Pin SDL3 and add the Linux provisioning job (**PHASE**)
  - [x] `device-sdl-pin` Pin SDL3 and fetch the upstream Windows and macOS archives
    - An SDL3 pins file modeled on `scripts/wgpu-native.pins.json` names one SDL3 release, 3.4.0 or newer, and pins the upstream Windows archive, the upstream macOS disk image and the source archive by SHA-256.
    - A fetch script installs the Windows and macOS libraries with their headers after it verifies each download against its pin. It compiles nothing, and it serves a verified cached copy when offline.
    - SDL3's zlib license notice is under `notices/`, and the pin's record gives the version, the digest per target and the library size.
  - [x] `device-sdl-linux-build` Build the Linux SDL3 library in a provisioning job
    - A provisioning job verifies the pinned source archive against its digest, builds the SDL3 shared library with a C compiler and CMake for each Linux target the pins file names, with X11 and Wayland video support, and uploads the library, its headers and the license notice as one archive with its SHA-256.
    - The job's output lists the Linux run-time library set the built library loads: the X11, Wayland and decoration libraries.
    - The fetch script never invokes a C compiler or CMake, and a test shows it refuses a Linux archive whose digest differs from the pin.
- [ ] `device-sdl-runtime` Bind SDL3 and build the SDL runtime module (**PHASE**)
  - [x] `device-sdl-linux-publish` Publish the Linux SDL3 library and pin it (**MANUAL**)
    - Door: one-way: publishes the release asset the SDL3 pins file names for Linux.
    - The SDL3 pins file names, for each Linux target, the URL and SHA-256 of the archive the provisioning job built, and the fetch script installs it on a Linux host after verifying the digest.
  - [x] `device-sdl-bindings` Declare the SDL3 `cdef` bindings with an ABI probe
    - A runtime provider module declares a checked `cdef` function or struct for every SDL3 function, event and layout that the SDL runtime module and the minimal window use.
    - An ABI probe, as `tests/fixtures/wgpu/abi.c` is for wgpu-native, prints every declared layout, and a conformance check holds each to the pinned headers on macOS, Windows and Linux.
    - The library is opened the first time a device module asks for it, and a test shows a headless program loads no SDL3 library.
  - [x] `device-sdl-pump` Build the SDL runtime module and the lifecycle keeper
    - One internal module owns per-subsystem initialization through `SDL_InitSubSystem`, the main-thread pump, and the routing of each drained event to the source of the module it belongs to.
    - A test initializes the events subsystem with no video subsystem, pumps, and routes a pushed event to a registered source.
    - The C bridge has a keeper with SDL3's event watch signature that sets one atomic flag for each of the terminating, low-memory and entering-background events and does nothing else, and a test shows the driver reads a set flag at its next drain.
- [ ] `device-minimal-window` Build the minimal `io.window` on SDL3 (**PHASE**)
  - [x] `device-window-frames` Add `io.window` with the deterministic test provider
    - Door: one-way: adds the public `io.window` module with `open`, `OpenOptions`, `Window`, `nextFrame`, `frames` and `close`, as the window design gives them.
    - On the deterministic provider, tests show that `frames()` runs and ends on close, that the first frame and a resumed frame are handed a zero delta, that a parked frame body is resumed with no second frame delta counted, and that a size or scale change raises `revision`, which starts at 1. A size change that arrives while a frame body is parked leaves that body's size and `revision` unchanged and shows on the next frame.
    - On the deterministic provider, a test shows a second task on the main thread makes progress between frames and while `nextFrame` is parked.
    - A test shows `open` raises when no provider can present, and a test shows `io.window.open` called from a worker raises.
  - [x] `device-surface-registry` Add the surface-source registry and the D-1 native registration
    - A Nupp-internal registry registers one surface source per runtime, retains the provider's window record once and returns an opaque registration token.
    - On the deterministic provider, tests show a source is registered, leased and released with every retain paired with one release, a second lease is refused while the first is held, and the internal registration rejects an unknown platform tag.
    - `NativeSurfaceSourceV1` is declared with the fields the GPU design's D-1 gives it, and a layout probe holds its `cdef` declaration to its C declaration. No operation takes the struct at DS-2, so the test that an unknown version is rejected belongs to the task that adds the first operation accepting it, which has no task yet.
    - A test shows `close` with the lease held marks the entry unavailable to new leases and defers the view and window destruction until the lease is released, with the view destroyed before the window.
    - The task adds no exported lease or lending operation.
  - [x] `device-window-sdl` Open the window through SDL3 and register its surface source
    - The SDL3 provider's `open` creates the window with the flags the GPU design's D-1 gives, fills the surface source of the D-1 table's row for the running platform, and registers it. Nothing presents.
    - A test shows the provider takes its platform tag from the running video driver, gives each of the four D-1 rows its tag, and rejects a video driver the table has no row for.
    - On a Linux host with no display server, a test shows `open` raises and does not hang.
    - A headless program still loads no SDL3 library, and a test shows a program that opens no window keeps SDL3 out of its package closure.
- [ ] `device-gamepad` Build `io.gamepad` on SDL3 (**PHASE**)
  - [x] `device-gamepad-slots` Add `io.gamepad` with the deterministic test provider
    - Depends on spec: `device-pads-audio`
    - Door: one-way: adds the public `io.gamepad` module the gamepad design gives.
    - On the deterministic provider, tests show a pad added takes the lowest free slot, a removed pad frees its slot, and a pad added after it takes that slot.
    - On the deterministic provider, tests show a button and an axis change arrive as typed events at the slot's address and that the level queries answer the last value.
  - [x] `device-pump-task` Pump SDL3 on the main thread while no window is open
    - While a device subsystem is held and no window is open, the SDL runtime module pumps on the main thread's scheduler, owned as the gamepad design gives. It drains as `pump()` does, and between drains it sleeps on a scheduler timer.
    - A test shows the windowless pump drains a pushed event while another task on the main thread makes progress, and that it stops when the last subsystem is released or its owner closes.
    - A test shows that a frame loop that pumps stops the windowless pump, and that it starts again when no frame loop pumps.
  - [x] `device-gamepad-sdl` Drive `io.gamepad` from SDL3
    - The SDL3 provider initializes the gamepad subsystem through the SDL runtime module, opens each pad on `SDL_EVENT_GAMEPAD_ADDED`, closes it on `SDL_EVENT_GAMEPAD_REMOVED`, and sets `SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS`.
    - With SDL3 and no pad attached, a test shows `io.gamepad` initializes with no video subsystem and reports no pads, and a program that uses no pad keeps SDL3 out of its package closure.
- [ ] `device-audio-output` Play audio through an `io.audio` push stream on the default device (**PHASE**)
  - Door: one-way: adds the public `io.audio` module with `open`, `OpenOptions` and `Output`, as the audio design's push stream gives them.
  - `audio.open` starts the audio subsystem through the SDL runtime module with no video subsystem, opens a device stream on the default playback device with `SDL_OpenAudioDeviceStream` and resumes it, and answers an affine `Output` that closes with `with`.
  - `push` queues interleaved 32-bit float samples with `SDL_PutAudioStreamData`, and `wanted` answers how many frames keep `leadMs` queued, 50 by default.
  - A keeper in the C bridge, installed as the stream's get-callback, adds one to an atomic counter when SDL3 wants more than is queued and supplies no data, and `underruns` reads that counter. On the deterministic provider, a test shows a drain that wants more bytes than are queued raises `underruns` by one.
  - A test shows `open` raises off the main thread, and a program that opens no audio keeps SDL3 out of its package closure.
- [ ] `device-window-run` Run the SDL3 window on macOS, Windows, X11 and Wayland (**MANUAL**) (**PHASE**)
  - On each of the four, a person runs a window program: the window opens, `frames()` runs and ends when the person closes the window, and a size or scale change raises `revision`.
  - On each of the four, the run shows that `open` registered the surface source the D-1 table gives for the platform and that the source was leased and released while the window was open.
  - On each of the four, a second task on the main thread makes progress between frames and while the window is minimized.
  - The phase PR records the run on each of the four, which wait the driver uses between frames, and whether a bare `nupp run` process opens a window on macOS.
