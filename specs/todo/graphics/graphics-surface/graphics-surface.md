---
category: Graphics
projected: true
---

# Graphics surface

The [GPU design](../../../design/graphics/graphics-surface/gpu-graphics-surface.md) describes graphics transport
and surface lifetime for `io.gpu`. The [device design](../../../design/graphics/graphics-surface/device-surface.md)
and [window design](../../../design/graphics/graphics-surface/window-design.md) cover presentation and input.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_graphics_transport_viability["graphics-transport-viability Measure viability of native graphics command transport"]
    graphics_transport_control["graphics-transport-control Keep a representative Tecs frame as a fixture"]
    graphics_direct_prototype["graphics-direct-prototype Build the checked direct builder ABI prototype"]
    graphics_packet_prototype["graphics-packet-prototype Build the checked packet replay prototype"]
    graphics_browser_packet["graphics-browser-packet Decode the packet in a browser"]
    graphics_transport_decision["graphics-transport-decision Record the GG-1 measurements and decision"]
  end
  spec_landing_stage_2[["spec landing-stage-2"]]
  graphics_transport_control --> graphics_direct_prototype
  graphics_transport_control --> graphics_packet_prototype
  graphics_direct_prototype --> graphics_browser_packet
  graphics_packet_prototype --> graphics_browser_packet
  graphics_browser_packet --> graphics_transport_decision
  spec_landing_stage_2 --> graphics_transport_control
```
<!-- /task-graph -->

## Tasks

- [ ] `graphics-transport-viability` Measure viability of native graphics command transport (**PHASE**)
  - [ ] `graphics-transport-control` Keep a representative Tecs frame as a fixture
    - Depends on spec: `landing-stage-2`
    - A fixture in this repository holds a representative Tecs frame with its per-frame encoder command count and resource-creation call count, counted separately.
  - [ ] `graphics-transport-prototypes` Build the checked transport prototypes (**PARALLEL**)
    - [ ] `graphics-direct-prototype` Build the checked direct builder ABI prototype
      - A throwaway harness file of its own replays the fixture frame on one offscreen target through an internal direct native builder ABI with validation and handle lookup, and a test shows it refuses a stale handle.
    - [ ] `graphics-packet-prototype` Build the checked packet replay prototype
      - A throwaway harness file of its own replays the fixture frame on the same offscreen target from an internal binary packet with bounds and alignment checks, schema/build identity, generation-checked handles and resource pinning, and a test shows a malformed record fails with a decode error that names it.
  - [ ] `graphics-browser-packet` Decode the packet in a browser
    - A browser JavaScript decoder replays the same packet, and a test shows it decodes the fixture frame and rejects a malformed record with a decode error that names it.
  - [ ] `graphics-transport-decision` Record the GG-1 measurements and decision
    - `specs/design/graphics/graphics-surface/gpu-graphics-surface.md` records, for the current renderer, the checked direct builder ABI and the checked packet replay on one offscreen target, the raw samples, declared equivalence margin, verdict under its "Native performance contract" section, allocations, bytes, ABI crossings, command counts and queue submissions.
    - The same file records the browser packet decoder result and a go or stop decision for native transport.
