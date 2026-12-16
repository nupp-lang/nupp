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
local gamepad = require("io.gamepad")

with pads = gamepad.open()

pads.events:observe(1, gamepad.ButtonDown, |event| -> print(event.button), "jump")

local x = 0.0
with window = io.window.open({title = "pads"})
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

### The surface

```nupp
--- SDL3's standard gamepad buttons, by position.
export type Button =
    "south" | "east" | "west" | "north"
    | "back" | "guide" | "start"
    | "leftStick" | "rightStick" | "leftShoulder" | "rightShoulder"
    | "dpadUp" | "dpadDown" | "dpadLeft" | "dpadRight"
    | "misc1" | "misc2" | "misc3" | "misc4" | "misc5" | "misc6"
    | "rightPaddle1" | "leftPaddle1" | "rightPaddle2" | "leftPaddle2"
    | "touchpad"

--- SDL3's standard gamepad axes. Sticks run from -1 to 1, triggers from 0 to 1.
export type Axis = "leftX" | "leftY" | "rightX" | "rightY" | "leftTrigger" | "rightTrigger"

--- One connected pad, valid while it stays in its slot.
export interface Pad
    @readonly slot: integer
    --- The name SDL3 gives the pad.
    @readonly name: string
end

--- The current value of an axis.
export function axis(self: Pad, which: Axis): number

--- Whether a button is held now.
export function button(self: Pad, which: Button): boolean

--- The open gamepad subsystem.
export interface Pads is own.Closeable
    --- Pad edges, addressed by slot.
    @readonly events: events.MessageBus<integer>
end

--- The pad in `slot`, or nil.
export function get(self: Pads, slot: integer): Pad?

--- The occupied slots, lowest first.
export function slots(self: Pads): {integer}

--- Starts the gamepad subsystem.
--- @raises string when no provider can start it, or off the main thread
export function open(): Pads
```

The events, each its own `events` type:

| Event | Fields | SDL3 source |
| --- | --- | --- |
| `Connected` | `slot: integer`, `name: string` | `SDL_EVENT_GAMEPAD_ADDED` |
| `Disconnected` | `slot: integer` | `SDL_EVENT_GAMEPAD_REMOVED` |
| `ButtonDown`, `ButtonUp` | `slot: integer`, `button: Button` | `SDL_EVENT_GAMEPAD_BUTTON_DOWN`, `_UP` |
| `AxisMoved` | `slot: integer`, `axis: Axis`, `value: number` | `SDL_EVENT_GAMEPAD_AXIS_MOTION` |

`Button` follows `SDL_GamepadButton` from `SDL_GAMEPAD_BUTTON_SOUTH`
through `SDL_GAMEPAD_BUTTON_MISC6`, and `Axis` follows `SDL_GamepadAxis`.
An SDL3 button or axis outside them is not reported.

### The slot table

Nupp owns the slots. A slot is an integer from 1.

- A pad that SDL3 adds is opened with `SDL_OpenGamepad` and takes the
  lowest free slot.
- A pad that SDL3 removes frees its slot. A pad added later may take it.
- `axis` and `button` answer from `SDL_GetGamepadAxis` and
  `SDL_GetGamepadButton`. The provider does not compare frames.

### Focus

Pad input reaches a windowed program while it is unfocused. The SDL3
provider sets `SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS`, and there is no
switch.

### The windowless pump

Every task runs in a `nupp.tasks` scope, and a scope does not end until
its children have. Each device handle (`Pads` here, the audio design's
`Output`) holds an internal scope that no public API names, and the SDL
runtime module keeps a list of the handles open now, oldest first.

- At most one pump child runs, on the main thread's scheduler, in the
  scope of the oldest open handle. It drains through `sdlruntime.pump()`
  and sleeps on a scheduler timer between drains.
- When a frame loop pumps, the child parks until no frame loop has pumped
  for one of its intervals.
- When the handle whose scope runs the child closes, the module cancels
  that child and, in the same main-thread turn, starts a new one in the
  scope of the next oldest open handle. So the pump stops only when the
  last device handle closes.

### Providers

The SDL3 provider is the native one. The deterministic test provider is
the internal module `io.gamepad.internal.testprovider`. A test calls its
`install()` before `open`, which makes `open` use it for the rest of the
process, then adds and removes pads and moves their buttons and axes from
test code, through the same slot table and events. Neither is public
surface.

### Left for later

Rumble, trigger rumble, sensors and the LED (`SDL_RumbleGamepad`,
`SDL_RumbleGamepadTriggers`, `SDL_GetGamepadSensorData`,
`SDL_SetGamepadLED`), each added when a program asks.

## Implementation

This spec provides design context. Its implementation work is tracked in
the [device track](../../../todo/graphics/device-track.md) spec.
