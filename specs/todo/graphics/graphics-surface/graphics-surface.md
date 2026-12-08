---
repo: nupp
category: Graphics
projected: true
---

# Graphics surface

The [GPU design](gpu-graphics-surface.md) describes graphics transport
and surface lifetime for `io.gpu`. The [device design](device-surface.md)
and [window design](window-design.md) cover presentation and input.

## Tasks

- [ ] `graphics-transport-viability` Measure viability of native graphics command transport
  - Run GG-1 from the GPU design on a representative Tecs frame. Compare the current renderer, a checked direct builder ABI and a checked packet replay against the same offscreen target.
  - Record timings and command counts against the design's performance criteria. Exercise the packet in a browser independently and document the resulting go or stop decision.
