---
category: Graphics
projected: true
---

# Graphics surface

The [GPU design](../../../design/graphics/graphics-surface/gpu-graphics-surface.md) describes graphics transport
and surface lifetime for `io.gpu`. The [device design](../../../design/graphics/graphics-surface/device-surface.md)
and [window design](../../../design/graphics/graphics-surface/window-design.md) describe the window, input, gamepad
and audio modules, which are built on SDL3. Only the GPU design's GG-1 milestone
has tasks here. The device track's tasks are in the
[device track](../device-track.md) spec.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_graphics_transport_packet["graphics-transport-packet Pin the fixtures and build the packet encoder and its native replayer"]
    graphics_transport_control["graphics-transport-control Pin the Tecs frame fixture and a vertex-buffer fixture"]
    graphics_render_bindings["graphics-render-bindings Declare the render-side wgpu-native bindings the fixtures use"]
    graphics_packet_prototype["graphics-packet-prototype Build the versioned packet encoder and its native replayer"]
  end
  subgraph phase_graphics_transport_viability["graphics-transport-viability Measure viability of native graphics command transport"]
    graphics_direct_prototype["graphics-direct-prototype Build the checked direct-call prototype"]
    graphics_transport_harness["graphics-transport-harness Measure both candidates against the recorded control in one harness"]
    graphics_browser_packet["graphics-browser-packet Decode the captured packet in JavaScript"]
    graphics_transport_decision["graphics-transport-decision Record the GG-1 measurements and decision"]
  end
  spec_landing_stage_2[["spec landing-stage-2"]]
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

This list schedules GG-1 only. Its first task, `graphics-transport-control`,
waits on `landing-stage-2`. The later milestones of the GPU design,
GG-2 to GG-8, are deliberately unscheduled until `graphics-transport-decision`
lands, because that decision fixes what they build. The packet encoder and
its native replayer are built in every case, since the browser needs the
packet. Direct calls on native are the optional second lowering that the
measurements must justify.

The device track of the device design (DS-1 to DS-7) has its tasks in the
[device track](../device-track.md#tasks) spec. GG-1 is an
offscreen measurement that needs no window, so no task here waits on a
device task, and no device task waits on `graphics-transport-decision`.
The Tecs migration needs the device track before GG-7.

- [ ] `graphics-transport-packet` Pin the fixtures and build the packet encoder and its native replayer (**PHASE**)
  - [ ] `graphics-transport-control` Pin the Tecs frame fixture and a vertex-buffer fixture
    - Depends on spec: `landing-stage-2`
    - A fixture in this repository holds one named Tecs scene, the Tecs commit it was captured at, and the stored command stream of one representative frame, with its per-frame encoder command count and resource-creation call count recorded separately.
    - The fixture records which Nupp commit and runtime the Tecs control runs on at that Tecs commit.
    - A second, small fixture is a command stream written by hand in the stored form. It draws from a vertex buffer through a vertex buffer layout and `setVertexBuffer`, and records its counts in the same form.
  - [ ] `graphics-render-bindings` Declare the render-side wgpu-native bindings the fixtures use
    - `src/nupp/runtime/provider/wgpurender.nupp` declares a checked `cdef` function for every wgpu-native command the two fixtures use that `src/nupp/runtime/provider/wgpu.nupp` does not already declare, and `src/nupp/runtime/provider/wgpumemory.nupp` declares the struct layouts those commands take.
    - The header ABI probe (`tests/fixtures/wgpu/abi.c`) prints every added layout, and the conformance check holds each to the pinned headers.
    - A test shows a compute-only program does not load `wgpurender.nupp`, and the existing provider tests pass unchanged.
  - [ ] `graphics-packet-prototype` Build the versioned packet encoder and its native replayer
    - A Nupp encoder writes the fixture frames as a versioned binary packet that can be written to a file with its WGSL source and required adapter features.
    - A native replayer written in Nupp replays the packet on one offscreen target through the checked `cdef` declarations, with bounds and alignment checks, generation-checked handles and resource pinning, and records the readback hash.
    - A test shows a malformed record fails with a decode error that names it, and a test shows a stale handle is refused.
    - A byte-comparison test encodes each fixture's command stream and compares it with the stored packet bytes, and it runs with no GPU.
- [ ] `graphics-transport-viability` Measure viability of native graphics command transport (**PHASE**)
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
