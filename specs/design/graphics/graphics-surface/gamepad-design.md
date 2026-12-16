---
repo: nupp
category: Graphics
---

# Design: `io.gamepad`

## Design

Status: design. It fixes the public API of `io.gamepad` from the
[device design's Gamepad section](device-surface.md#gamepad). The
`device-gamepad` phase of the
[device track](../../../todo/graphics/device-track.md) builds it.

### What a program writes

```nupp
with pads = io.gamepad.open()

pads.events:observe(1, gamepad.ButtonDown, |event| -> jump(event.button), "jump")

for dt in window:frames() do
    local pad = pads:get(1)
    if pad ~= nil then
        x = x + pad:axis("leftX") * dt
    end
end
```

`open` is the one entry point. It starts the gamepad subsystem through the
SDL runtime module and answers a `Pads` handle, which is affine and closes
with `with`. A program with no window opens it the same way.

### The handle owns the windowless pump

Tasks have owners: every task runs in a `nupp.tasks` scope, and a scope
does not end until its children have. So the windowless pump the device
design asks for is a child of an internal scope the `Pads` handle holds;
no public API names it. While no
window is open, that child drains SDL3's queue through
`sdlruntime.pump()` and sleeps on a scheduler timer between drains. When a
frame loop pumps, the child parks until no frame loop has pumped for one
of its intervals. Closing the handle cancels the child, waits for it, and
releases the subsystem. The audio device's handle holds its own, and the
SDL runtime module runs at most one windowless pump at a time across all
handles.

### The slot table

Nupp owns the slots. A slot is an integer from 1, and it is the address a
program observes.

- A pad that SDL3 adds (`SDL_EVENT_GAMEPAD_ADDED`) is opened with
  `SDL_OpenGamepad` and takes the lowest free slot.
- A pad that SDL3 removes frees its slot. A pad added later may take it.
- `pads:get(slot)` answers the pad in that slot, or nil.
- `pads:slots()` answers the occupied slots in order.

### Events

Each edge is its own `events` type, emitted on `pads.events`, a
`MessageBus` addressed by slot:

| Event | Fields | SDL3 source |
| --- | --- | --- |
| `Connected` | `slot`, `name` | `SDL_EVENT_GAMEPAD_ADDED` |
| `Disconnected` | `slot` | `SDL_EVENT_GAMEPAD_REMOVED` |
| `ButtonDown`, `ButtonUp` | `slot`, `button` | `SDL_EVENT_GAMEPAD_BUTTON_DOWN`, `_UP` |
| `AxisMoved` | `slot`, `axis`, `value` | `SDL_EVENT_GAMEPAD_AXIS_MOTION` |

Buttons and axes are named by SDL3's standard layout (`"south"`,
`"leftShoulder"`, `"leftX"`, `"rightTrigger"` and the rest), as string
literal unions. An axis value is a number from -1 to 1, or 0 to 1 for a
trigger.

### Levels

`pad:axis(name)` and `pad:button(name)` answer the current value, from
`SDL_GetGamepadAxis` and `SDL_GetGamepadButton`. The provider does not
compare frames.

### Focus

Pad input reaches a windowed program while it is unfocused. The SDL3
provider sets `SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS`, and there is no
switch.

### Providers

- The deterministic test provider adds and removes pads and moves their
  buttons and axes from test code, and drives the same slot table and
  events. The build's tests run on it.
- The SDL3 provider is the native one.

### Left for later

Rumble, trigger rumble, sensors and the LED. SDL3 has each
(`SDL_RumbleGamepad`, `SDL_RumbleGamepadTriggers`,
`SDL_GetGamepadSensorData`, `SDL_SetGamepadLED`), and each is added when a
program asks.

## Implementation

This spec provides design context. Its implementation work is tracked in
the [device track](../../../todo/graphics/device-track.md) spec.
