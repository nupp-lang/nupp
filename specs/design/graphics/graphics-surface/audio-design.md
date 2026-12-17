---
repo: nupp
category: Graphics
---

# Design: the audio output device

## Design

Status: design. It fixes the API of the audio output device from the
[device design's Audio output device section](device-surface.md#audio-output-device).
The [device track](../../../todo/graphics/device-track.md#tasks) spec's
`device-audio-output` phase builds its push stream.

### What a program writes

```nupp
local audio = require("io.audio")

with output = audio.open({rate = 48000, channels = 2, leadMs = 50})

local seen = 0
with window = io.window.open({title = "tone"})
for dt in window:frames() do
    output:push(render(output:wanted()))
    if output.underruns > seen then
        seen = output.underruns
    end
end
```

`render` is the program's own function that fills a span of samples.

`audio.open` starts the audio subsystem through the SDL runtime module and
opens a device stream on the default playback device with
`SDL_OpenAudioDeviceStream`, then resumes it. It answers an affine `Output`
handle that closes with `with`. SDL3 moves a stream on the default device
to new hardware when the default changes, so the handle is not reopened by
hand.

### The push stream

```nupp
export type OpenOptions = {
    --- Samples per second per channel. Default 48000.
    rate: integer?,
    --- Interleaved channels. Default 2.
    channels: integer?,
    --- How much audio the stream keeps queued ahead of the device, in
    --- milliseconds. Default 50.
    leadMs: integer?,
}

--- A playback stream on the default device.
export interface Output is own.Closeable
    --- How many times the device wanted more audio than was queued and
    --- played silence for the rest.
    @readonly underruns: integer
end

--- How many frames to push now to keep `leadMs` queued.
export function wanted(self: Output): integer

--- Queues interleaved 32-bit float samples with `SDL_PutAudioStreamData`.
export function push(self: Output, samples: bytes.Span<float32>): nil

--- Opens the default playback device.
--- @raises string when no provider can open it, or off the main thread
export function open(options: OpenOptions?): Output
```

A Nupp task renders blocks and pushes them; no Nupp code runs on the audio
thread. When the task falls behind, for example across a frame that parks
for seconds, the device plays silence. Nothing repeats the last block.

**Where `underruns` comes from.** SDL3 reports no underrun on a push
stream, and polling `SDL_GetAudioStreamQueued` misses dry spells between
polls. So the SDL3 provider installs a keeper in the C bridge as the
stream's get-callback (`SDL_SetAudioStreamGetCallback`). SDL3 calls it on
its audio thread with `additional_amount`, the bytes it needs beyond what
is queued. The keeper adds one to an atomic counter when that is above
zero and does nothing else, as the lifecycle keeper does; it supplies no
data. The handle reads the counter on the main thread at each pump.
The deterministic provider counts the same event: a drain of its fake
clock that wants more bytes than are queued adds one.

### The native fill function

A mixer that must run on the realtime thread, such as Tecs's Rust mixer,
is a native library's C function with SDL3's `SDL_AudioStreamCallback`
signature. Nupp owns the stream's open, resume, pause and destroy, because
the SDL runtime module owns audio initialization.

```nupp
--- Opens the default playback device with `fill` as its get-callback, called
--- with `userdata` on SDL3's audio thread. `fill` is a C function's address.
--- @raises string when no provider can open it, or off the main thread
export function openNative(options: OpenOptions?, fill: voidptr, userdata: voidptr?): Output
```

The library puts the mixed buffer on the stream with
`SDL_PutAudioStreamData`, the one SDL3 symbol it binds. Its `Output` keeps
`underruns` at 0, since the library's own function is the callback.

### Recording

```nupp
--- A recording stream on the default capture device.
export interface Input is own.Closeable end

--- Opens the default capture device.
--- @raises string when no provider can open it, or off the main thread
export function openInput(options: OpenOptions?): Input

--- Moves recorded samples into `into` with `SDL_GetAudioStreamData` and
--- answers how many frames it wrote.
export function pull(self: Input, into: bytes.WriteSpan<float32>): integer
```

Recording moves to SDL3 with playback, so `tecs-audio` drops cpal.

### Devices and their events

```nupp
export type DeviceKind = "playback" | "recording"

export type Device = {
    --- SDL3's `SDL_AudioDeviceID`.
    id: integer,
    name: string,
    kind: DeviceKind,
}

--- The devices SDL3 reports now.
export function devices(): {Device}

--- Device changes, addressed by device ID.
export const events: events.MessageBus<integer>
```

| Event | Fields | SDL3 source |
| --- | --- | --- |
| `Added` | `id: integer`, `kind: DeviceKind` | `SDL_EVENT_AUDIO_DEVICE_ADDED` |
| `Removed` | `id: integer`, `kind: DeviceKind` | `SDL_EVENT_AUDIO_DEVICE_REMOVED` |
| `FormatChanged` | `id: integer`, `kind: DeviceKind` | `SDL_EVENT_AUDIO_DEVICE_FORMAT_CHANGED` |

### The windowless pump

An `Output` or `Input` holds an internal `nupp.tasks` scope and joins the
SDL runtime module's list of open device handles, as the
[gamepad design](gamepad-design.md#the-windowless-pump) gives. At most one
pump child runs, on the main thread's scheduler, in the oldest open
handle's scope, and a closing handle hands it to the next oldest. A
program that holds only the audio device pumps the same way.

### Providers

The SDL3 provider is the native one. The deterministic test provider is
the internal module `io.audio.internal.testprovider`. A test calls its
`install()` before `open`. It has a fake device clock that a test advances;
the provider drains the queue at the stream's rate, so lead time, `wanted`
and `underruns` are tested without hardware. Neither is public surface.

## Implementation

This spec provides design context. The device track spec's
`device-audio-output` phase builds DS-7's push stream.
