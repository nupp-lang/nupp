---
repo: nupp
category: Graphics
---

# Design: the audio output device

## Design

Status: design. It fixes the API of the audio output device from the
[device design's Audio output device section](device-surface.md#audio-output-device).
Its build is scheduled once this design lands.

### What a program writes

```nupp
with audio = io.audio.open({rate = 48000, channels = 2, leadMs = 50})

for dt in window:frames() do
    audio:push(render(audio:wanted()))
    if audio.underruns > shown then
        shown = audio.underruns
    end
end
```

`io.audio.open` starts the audio subsystem through the SDL runtime module
and opens a device stream on the default playback device with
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

export interface Output
    --- How many times the device found the queue empty and played silence.
    readonly underruns: integer
    --- The milliseconds of audio queued now.
    readonly queuedMs: number
end

--- How many frames the program should push now to keep `leadMs` queued.
export function wanted(self: Output): integer

--- Queues interleaved 32-bit float samples with `SDL_PutAudioStreamData`.
export function push(self: Output, samples: bytes.span<float32>): nil
```

A Nupp task renders blocks and pushes them; no Nupp code runs on the audio
thread. When the task falls behind, for example across a frame that parks
for seconds, the device plays silence and `underruns` counts each time the
queue ran dry. Nothing repeats the last block.

### The native fill function

A mixer that must run on the realtime thread, such as Tecs's Rust mixer,
is a native library's C function with SDL3's `SDL_AudioStreamCallback`
signature. `io.audio.openNative(options, fill, userdata)` opens the device
stream with that function and pointer as its callback and userdata. The
library puts the mixed buffer on the stream with `SDL_PutAudioStreamData`,
the one SDL3 symbol it binds. Nupp owns the stream's open, resume, pause
and destroy, because the SDL runtime module owns audio initialization.

### Recording

`io.audio.openInput(options)` opens a recording stream on the default
capture device. `input:pull(into)` reads with `SDL_GetAudioStreamData`.
Recording moves to SDL3 with playback, so `tecs-audio` drops cpal.

### Devices and their events

`io.audio.devices()` lists playback and capture devices. `Added`,
`Removed` and `FormatChanged` are `events` types on `io.audio.events`,
addressed by device ID, from `SDL_EVENT_AUDIO_DEVICE_ADDED`, `_REMOVED`
and `_FORMAT_CHANGED`.

### The windowless pump

While only the audio device is held and no window is open, the
windowless pump is a child of an internal `nupp.tasks` scope the `Output`
handle holds, as the gamepad design gives for `Pads`. The SDL runtime
module runs at most one windowless pump across all handles.

### Providers

- The deterministic test provider has a fake device clock: a test advances
  it, and the provider drains the queue at the stream's rate, so lead
  time, `wanted` and underruns are tested without hardware.
- The SDL3 provider is the native one.

## Implementation

This spec provides design context. Its build is scheduled when this design
lands.
