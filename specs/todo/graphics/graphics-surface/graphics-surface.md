---
category: Graphics
projected: true
---

# Graphics surface

The [GPU design](../../../design/graphics/graphics-surface/gpu-graphics-surface.md) describes graphics transport
and surface lifetime for `io.gpu`. The [device design](../../../design/graphics/graphics-surface/device-surface.md)
and [window design](../../../design/graphics/graphics-surface/window-design.md) describe the window, input, gamepad
and audio modules, which are built on SDL3. Two tracks have tasks here: DS-1 and DS-2 of the
device design's device track, and the GPU design's GG-1 milestone.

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
  subgraph phase_graphics_transport_viability["graphics-transport-viability Measure viability of native graphics command transport"]
    graphics_transport_control["graphics-transport-control Pin the Tecs frame fixture and a vertex-buffer fixture"]
    graphics_render_bindings["graphics-render-bindings Declare the render-side wgpu-native bindings the fixtures use"]
    graphics_packet_prototype["graphics-packet-prototype Build the versioned packet encoder and its native replayer"]
    graphics_direct_prototype["graphics-direct-prototype Build the checked direct-call prototype"]
    graphics_transport_harness["graphics-transport-harness Measure both candidates against the recorded control in one harness"]
    graphics_browser_packet["graphics-browser-packet Decode the captured packet in JavaScript"]
    graphics_transport_decision["graphics-transport-decision Record the GG-1 measurements and decision"]
  end
  spec_landing_stage_2[["spec landing-stage-2"]]
  device_sdl_pin --> device_sdl_linux_build
  device_sdl_linux_build --> device_sdl_linux_publish
  device_sdl_linux_publish --> device_sdl_bindings
  device_sdl_bindings --> device_sdl_pump
  device_sdl_pump --> device_window_frames
  device_window_frames --> device_surface_registry
  device_surface_registry --> device_window_sdl
  device_window_sdl --> graphics_transport_control
  graphics_transport_control --> graphics_render_bindings
  graphics_render_bindings --> graphics_packet_prototype
  graphics_packet_prototype --> graphics_direct_prototype
  graphics_direct_prototype --> graphics_transport_harness
  graphics_packet_prototype --> graphics_browser_packet
  graphics_transport_harness --> graphics_transport_decision
  graphics_browser_packet --> graphics_transport_decision
  spec_landing_stage_2 --> graphics_transport_control
```
<!-- /task-graph -->

## Tasks

This list schedules two tracks: the device track's DS-1 and DS-2, and
the GPU design's GG-1.

**The device track lands early.** It needs only `cdef` FFI, which the
wgpu-native provider already uses, so none of its tasks depends on the
`landing-stage-2` spec or on `graphics-transport-decision`. Its phases
come first in the list because a spec's phases land in list order. The
Tecs migration needs the track before GG-7.

- DS-1 is the phases `device-sdl-provisioning` and `device-sdl-runtime`.
  SDL publishes no Linux binary, so Nupp builds its own from the pinned
  source archive in a provisioning job and publishes it. Publishing is a
  person's step, `device-sdl-linux-publish`.
- DS-2 is the phase `device-minimal-window`. It adds no public lease or
  lending operation, because where those operations live is open question
  6 of the GPU design. The window design's open questions about the
  driver's wait and a bare `nupp run` process on macOS do not hold DS-2:
  its last task records what it chose and what it found.

The other device milestones have no tasks:

- DS-3, lending the surface to a foreign renderer, waits on the owner's
  answer to whether Tecs's Rust renderer draws into an `io.window` window
  before `io.gpu` can render, and on open question 6 of the GPU design.
- DS-4, window control, and DS-5, windowed input, have a scope and no
  API in the designs. Each gets tasks when its design fixes one.
- DS-6, `io.gamepad`, and DS-7, the audio output device, wait on the open
  question of where the pump point is for a program with no window, and
  on their own API designs.

**GG-1 waits on `landing-stage-2`.** Its first task,
`graphics-transport-control`, keeps that dependency, and by list order it
also follows the device phases. The later milestones of the GPU design,
GG-2 to GG-8, are deliberately unscheduled until
`graphics-transport-decision` lands, because that decision fixes what
they build. The packet encoder and its native replayer are built in every
case, since the browser needs the packet. Direct calls on native are the
optional second lowering that the measurements must justify.

- [ ] `device-sdl-provisioning` Pin SDL3 and add the Linux provisioning job (**PHASE**)
  - [ ] `device-sdl-pin` Pin SDL3 and fetch the upstream Windows and macOS archives
    - An SDL3 pins file modeled on `scripts/wgpu-native.pins.json` names one SDL3 release, 3.4.0 or newer, and pins the upstream Windows archive, the upstream macOS disk image and the source archive by SHA-256.
    - A fetch script installs the Windows and macOS libraries with their headers after it verifies each download against its pin. It compiles nothing, and it serves a verified cached copy when offline.
    - SDL3's zlib license notice is under `notices/`, and the pin's record gives the version, the digest per target and the library size.
  - [ ] `device-sdl-linux-build` Build the Linux SDL3 library in a provisioning job
    - A provisioning job verifies the pinned source archive against its digest, builds the SDL3 shared library with a C compiler and CMake for each Linux target the pins file names, with X11 and Wayland video support, and uploads the library, its headers and the license notice as one archive with its SHA-256.
    - The job's output lists the Linux run-time library set the built library loads: the X11, Wayland and decoration libraries.
    - The fetch script never invokes a C compiler or CMake, and a test shows it refuses a Linux archive whose digest differs from the pin.
- [ ] `device-sdl-runtime` Bind SDL3 and build the SDL runtime module (**PHASE**)
  - [ ] `device-sdl-linux-publish` Publish the Linux SDL3 library and pin it (**MANUAL**)
    - Door: one-way: publishes the release asset the SDL3 pins file names for Linux.
    - The SDL3 pins file names, for each Linux target, the URL and SHA-256 of the archive the provisioning job built, and the fetch script installs it on a Linux host after verifying the digest.
  - [ ] `device-sdl-bindings` Declare the SDL3 `cdef` bindings with an ABI probe
    - A runtime provider module declares a checked `cdef` function or struct for every SDL3 function, event and layout that the SDL runtime module and the minimal window use.
    - An ABI probe, as `tests/fixtures/wgpu/abi.c` is for wgpu-native, prints every declared layout, and a conformance check holds each to the pinned headers on macOS, Windows and Linux.
    - The library is opened the first time a device module asks for it, and a test shows a headless program loads no SDL3 library.
  - [ ] `device-sdl-pump` Build the SDL runtime module and the lifecycle keeper
    - One internal module owns per-subsystem initialization through `SDL_InitSubSystem`, the main-thread pump, and the routing of each drained event to the source of the module it belongs to.
    - A test initializes the events subsystem with no video subsystem, pumps, and routes a pushed event to a registered source.
    - The C bridge has a keeper with SDL3's event watch signature that sets one atomic flag for each of the terminating, low-memory and entering-background events and does nothing else, and a test shows the driver reads a set flag at its next drain.
- [ ] `device-minimal-window` Build the minimal `io.window` on SDL3 (**PHASE**)
  - [ ] `device-window-frames` Add `io.window` with the deterministic test provider
    - Door: one-way: adds the public `io.window` module with `open`, `OpenOptions`, `Window`, `nextFrame`, `frames` and `close`, as the window design gives them.
    - On the deterministic provider, tests show that `frames()` runs and ends on close, that the first frame and a resumed frame are handed a zero delta, that a parked frame body is resumed with no second frame delta counted, and that a size or scale change raises `revision`, which starts at 1.
    - A test shows `open` raises when no provider can present, and a test shows `io.window.open` called from a worker raises.
  - [ ] `device-surface-registry` Add the surface-source registry and the D-1 native registration
    - A Nupp-internal registry registers one surface source per runtime, retains the provider's window record once and returns an opaque registration token, and `NativeSurfaceSourceV1` is declared with its platform tag, handle fields, `retain` and `release` callbacks and label.
    - On the deterministic provider, tests show a source is registered, leased and released with every retain paired with one release, a second lease is refused while the first is held, and an unknown version or platform tag is rejected.
    - A test shows `close` with the lease held marks the entry unavailable to new leases and defers the view and window destruction until the lease is released, with the view destroyed before the window.
    - The task adds no exported lease or lending operation.
  - [ ] `device-window-sdl` Open the window through SDL3 and register its surface source
    - A window opens on macOS, Windows, X11 and Wayland, `frames()` runs and ends when the user closes the window, and a size or scale change raises `revision`. The phase PR records the run on each of the four.
    - On each of the four, `open` registers the surface source that the GPU design's D-1 table gives for the platform, and the source is leased and released while the window is open. Nothing presents.
    - A headless program still loads no SDL3 library, and a test shows a program that opens no window keeps SDL3 out of its package closure.
    - The phase PR records which wait the driver uses between frames and whether a bare `nupp run` process opens a window on macOS.
- [ ] `graphics-transport-viability` Measure viability of native graphics command transport (**PHASE**)
  - [ ] `graphics-transport-control` Pin the Tecs frame fixture and a vertex-buffer fixture
    - Depends on spec: `landing-stage-2`
    - A fixture in this repository holds one named Tecs scene, the Tecs commit it was captured at, and the stored command stream of one representative frame, with its per-frame encoder command count and resource-creation call count recorded separately.
    - The fixture records which Nupp commit and runtime the Tecs control runs on at that Tecs commit.
    - A second, small fixture written directly against the proposed API draws from a vertex buffer through a vertex buffer layout and `setVertexBuffer`, and stores its command stream and counts in the same form.
  - [ ] `graphics-render-bindings` Declare the render-side wgpu-native bindings the fixtures use
    - `src/nupp/runtime/provider/wgpurender.nupp` declares a checked `cdef` function for every wgpu-native command the two fixtures use that `src/nupp/runtime/provider/wgpu.nupp` does not already declare, and `src/nupp/runtime/provider/wgpumemory.nupp` declares the struct layouts those commands take.
    - The header ABI probe (`tests/fixtures/wgpu/abi.c`) prints every added layout, and the conformance check holds each to the pinned headers.
    - A test shows a compute-only program does not load `wgpurender.nupp`, and the existing provider tests pass unchanged.
  - [ ] `graphics-packet-prototype` Build the versioned packet encoder and its native replayer
    - A Nupp encoder writes the fixture frames as a versioned binary packet that can be written to a file with its WGSL source and required adapter features.
    - A native replayer written in Nupp replays the packet on one offscreen target through the checked `cdef` declarations, with bounds and alignment checks, generation-checked handles and resource pinning, and records the readback hash.
    - A test shows a malformed record fails with a decode error that names it, and a test shows a stale handle is refused.
    - A byte-comparison test encodes each fixture's command stream and compares it with the stored packet bytes, and it runs with no GPU.
  - [ ] `graphics-transport-prototypes` Build the direct candidate and the browser decoder (**PARALLEL**)
    - [ ] `graphics-native-measurement` Build the direct candidate and measure both
      - [ ] `graphics-direct-prototype` Build the checked direct-call prototype
        - Each encoder and pass method of the prototype is a checked `cdef` call to wgpu-native with its generation check written in Nupp, and the prototype adds no C shim.
        - It replays both fixtures on the same offscreen target, and its readback hash equals the packet replayer's for each fixture.
        - A test shows it refuses a stale handle.
      - [ ] `graphics-transport-harness` Measure both candidates against the recorded control in one harness
        - One harness under `bench/graphics-transport/` runs the packet replay and the direct calls over each fixture's command stream and records, per frame, C crossings, packet bytes, allocations and queue submissions.
        - It records raw timing samples, and each sample names the execution tier of the Nupp side and the call mechanism of its C calls.
        - Its README names where the Tecs control run lives (the Tecs repository, commit and command) and the record format the control writes, and the harness reads a control record in that format.
        - A control record captured from the Tecs run at the fixture commit is stored under `bench/graphics-transport/` with its per-frame C crossings, allocations and queue submissions, and the harness output reports it beside both candidates.
    - [ ] `graphics-browser-packet` Decode the captured packet in JavaScript
      - A JavaScript decoder is fed the packet file that `graphics-packet-prototype` captured, and a test shows it decodes every record of the fixture frame.
      - A test shows it rejects a malformed record and an unknown format version with a decode error that names the record.
      - The decoder's test file states in its header comment that it checks format conformance and not browser viability, and it runs under Node with no browser and no GPU.
  - [ ] `graphics-transport-decision` Record the GG-1 measurements and decision
    - `specs/design/graphics/graphics-surface/gpu-graphics-surface.md` records, for the control, the direct calls and the packet replay on one offscreen target, the deterministic counters (C crossings, packet bytes, allocations, command counts and queue submissions per frame) and the counter verdict under its "Native performance contract" section.
    - It records the raw timing samples with their execution tier and call mechanism, and states that the timing verdict against the control is deferred until guest code compiles natively and guest `cdef` calls are direct calls, and is rerun at GG-7.
    - It records what each transport requires of the frame pump, whether direct calls are worth a second lowering beside the packet, and a go or stop decision for native transport.
    - It records the JavaScript decoder result as format conformance.
