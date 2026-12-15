---
category: Graphics
projected: true
---

# Device pads and audio

The [device design](../../design/graphics/graphics-surface/device-surface.md)
describes `io.gamepad` and the audio output device, which are built on SDL3
and need no window. This spec schedules DS-6 and DS-7 of its
[device track](../../design/graphics/graphics-surface/device-surface.md#milestones),
with the answers the owner gave on 2026-12-15
([Decisions taken](../../design/graphics/graphics-surface/device-surface.md#decisions-taken)).
DS-1 and DS-2 are in the [device track](device-track.md) spec.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_device_pad_audio_designs["device-pad-audio-designs Fix the gamepad and audio output APIs"]
    device_gamepad_api["device-gamepad-api Write the gamepad design"]
    device_audio_api["device-audio-api Write the audio output design"]
  end
  subgraph phase_device_windowless_pump["device-windowless-pump Pump SDL3 with no window open"]
    device_pump_task["device-pump-task Pump SDL3 on the main thread while no window is open"]
  end
  subgraph phase_device_gamepad["device-gamepad Build io.gamepad on SDL3"]
    device_gamepad_slots["device-gamepad-slots Add io.gamepad with the deterministic test provider"]
    device_gamepad_sdl["device-gamepad-sdl Drive io.gamepad from SDL3"]
  end
  device_gamepad_api --> device_pump_task
  device_audio_api --> device_pump_task
  device_pump_task --> device_gamepad_slots
  device_gamepad_slots --> device_gamepad_sdl
```
<!-- /task-graph -->

## Tasks

No task here needs a window. The first phase writes a design spec for each
device that fixes its API from the device design's sections, and the two do
not wait on each other. The next phase gives a program with no window a pump
point, on the SDL runtime module of `device-sdl-pump`, owned as the gamepad
design says. The gamepad is then built from its design. The audio device's build is scheduled when its
design lands, because the design fixes the stream API it builds.

- [ ] `device-pad-audio-designs` Fix the gamepad and audio output APIs (**PARALLEL**) (**PHASE**)
  - [ ] `device-gamepad-api` Write the gamepad design
    - It says what owns the windowless pump under structured concurrency, such as a `nupp.tasks` scope the device handle a program opens holds.
    - `specs/design/graphics/graphics-surface/gamepad-design.md` gives the public `io.gamepad` module: the slot table, the typed edge events a program observes through `events` addressed by slot, and the level queries for axes and buttons.
    - It states that pad input reaches a windowed program while it is unfocused, with no switch, and that the native provider forwards SDL3's events and queries SDL3 for levels.
    - It names the deterministic test provider the build tests against, and the rumble, sensor and LED calls it leaves for later.
  - [ ] `device-audio-api` Write the audio output design
    - `specs/design/graphics/graphics-surface/audio-design.md` gives the push stream: how a Nupp task queues samples, the configurable lead time and its default, and the underrun level a program reads, which is silence on the device.
    - It gives the native fill function path for a mixer that runs on the realtime thread, as the device design describes for Tecs.
    - It covers recording streams on SDL3 with playback, device enumeration and the device change events, and names the deterministic test provider.
- [ ] `device-windowless-pump` Pump SDL3 with no window open (**PHASE**)
  - [ ] `device-pump-task` Pump SDL3 on the main thread while no window is open
    - While a device subsystem is held and no window is open, the SDL runtime module pumps on the main thread's scheduler, owned as the gamepad design gives. It drains as `pump()` does, and between drains it sleeps on a scheduler timer.
    - A test shows the windowless pump drains a pushed event while another task on the main thread makes progress, and that it stops when the last subsystem is released or its owner closes.
    - A test shows that a frame loop that pumps stops the windowless pump, and that it starts again when no frame loop pumps.
- [ ] `device-gamepad` Build `io.gamepad` on SDL3 (**PHASE**)
  - [ ] `device-gamepad-slots` Add `io.gamepad` with the deterministic test provider
    - Door: one-way: adds the public `io.gamepad` module the gamepad design gives.
    - On the deterministic provider, tests show a pad added takes the lowest free slot, a removed pad frees its slot, and a pad added after it takes that slot.
    - On the deterministic provider, tests show a button and an axis change arrive as typed events at the slot's address and that the level queries answer the last value.
  - [ ] `device-gamepad-sdl` Drive `io.gamepad` from SDL3
    - The SDL3 provider initializes the gamepad subsystem through the SDL runtime module, opens each pad on `SDL_EVENT_GAMEPAD_ADDED`, closes it on `SDL_EVENT_GAMEPAD_REMOVED`, and sets `SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS`.
    - With SDL3 and no pad attached, a test shows `io.gamepad` initializes with no video subsystem and reports no pads, and a program that uses no pad keeps SDL3 out of its package closure.
