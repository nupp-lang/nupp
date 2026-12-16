---
category: Graphics
projected: true
---

# Device pads and audio

The [device design](../../design/graphics/graphics-surface/device-surface.md)
describes `io.gamepad` and the audio output device, which are built on SDL3
and need no window. This spec writes the designs DS-6 and DS-7 of its
[device track](../../design/graphics/graphics-surface/device-surface.md#milestones)
start with. The `io.gamepad` build and the windowless pump are the
`device-gamepad` phase of the [device track](../../todo/graphics/device-track.md) spec, which
waits on this one; the audio build is scheduled once its design lands.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_device_pad_audio_designs["device-pad-audio-designs Fix the gamepad and audio output APIs"]
    device_gamepad_api["device-gamepad-api Write the gamepad design"]
    device_audio_api["device-audio-api Write the audio output design"]
  end
```
<!-- /task-graph -->

## Tasks

Each design fixes its device's API from the device design's sections, and
the two do not wait on each other.

- [x] `device-pad-audio-designs` Fix the gamepad and audio output APIs (**PARALLEL**) (**PHASE**)
  - [x] `device-gamepad-api` Write the gamepad design
    - `specs/design/graphics/graphics-surface/gamepad-design.md` gives the public `io.gamepad` module: the slot table, the typed edge events a program observes through `events` addressed by slot, and the level queries for axes and buttons.
    - It states that pad input reaches a windowed program while it is unfocused, with no switch, and that the native provider forwards SDL3's events and queries SDL3 for levels.
    - It names the deterministic test provider the build tests against, and the rumble, sensor and LED calls it leaves for later.
    - It says what owns the windowless pump that `device-pump-task` in the device track builds, under structured concurrency while a pad is held: an internal `nupp.tasks` scope the `io.gamepad` handle holds.
  - [x] `device-audio-api` Write the audio output design
    - `specs/design/graphics/graphics-surface/audio-design.md` gives the push stream: how a Nupp task queues samples, the configurable lead time and its default, and the underrun level a program reads, which is silence on the device.
    - It gives the native fill function path for a mixer that runs on the realtime thread, as the device design describes for Tecs.
    - It covers recording streams on SDL3 with playback, device enumeration and the device change events, and names the deterministic test provider.
    - It says what owns the windowless pump while only the audio device is held, under structured concurrency.
