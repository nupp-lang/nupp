# Offscreen graphics transport fixtures

The [Tecs frame](fixtures/tecs-shapes/frame.json) captures the warmed
offscreen rectangle grid. The [vertex triangle](fixtures/vertex-triangle/frame.json)
uses three vertices from a buffer through a `float32x2` layout and
`SetVertexBuffer`. Both render into a 160 × 90 BGRA8 sRGB texture.

| Frame | Encoder commands | Frame resource creations | Setup resource creations | Queue submissions |
| --- | ---: | ---: | ---: | ---: |
| Tecs rectangle grid | 47 | 1 | 147 | 1 |
| Vertex-buffer triangle | 5 | 0 | 5 | 1 |

A pass contributes its begin and end plus each recorded pass command. Copy
commands count once. The counts omit encoder creation, finish, queue writes,
and queue submissions. Resource creations count the `Create*` actions
separately. The Tecs frame creates one texture view after dropping the
previous frame's view.

## Capture source

The control is [Tecs at `282df34a`](https://github.com/tecs-dev/tecs/tree/282df34a181e18b45eef17aadd3c3c2e6b9a1f90)
running the Rust `tecs-winit-host` with the
[`e9b4f25d` Nupp embedding SDK](https://github.com/nupp-lang/nupp/tree/e9b4f25d144a1dc717a7b29b16f94890e3c6963c).
That Nupp revision compiles the `ex-shapes` target as a LuaJIT `.nuppc`
component and builds `libnupp` with `base,native-files,native-net`. The
build uses the original Tecs target and source files in a separate project
view. That view omits the development-task registry because the pinned
Nupp manifest reader does not accept its `cwd` field.

The capture uses wgpu 30.0.1 with its trace feature on Apple M5 Pro and
Metal. Its offscreen device uses wgpu's disk trace. The capture build
selects that trace through a temporary default on the wgpu dependency.
The Tecs renderer and scene sources match the pinned revision.

The host command takes one warmup frame and one reported frame.

```sh
BENCH_COUNT=64 BENCH_SHAPE=rectangle BENCH_MOTION=static BENCH_INTERACTIVE=0 \
TECS_ASSETS_LIBRARY="$PWD/target/release/libtecs_assets.dylib" \
target/release/tecs-winit-host \
  --component out/nupp/shapes.nuppc --entry shapes.create \
  --width 160 --height 90 --benchmark-warmup 1 --benchmark-samples 1 \
  --benchmark-output render.json
```

The control reported 64 GPU-drawn instances and zero instance upload bytes
in the measured frame. The fixture includes initialization and the warmup
under `setup`. Its `frame` ends at the second render submission. The host's
subsequent draw-count readback and teardown are outside the frame.

## Stored actions

The two JSON fixtures share a schema version and use wgpu 30.0.1 trace
action names for the ordered `setup` and `frame` lists. The captured actions
are converted from wgpu's RON trace with its typed action reader. The
conversion replaces process pointer values with consecutive IDs in
first-use order. Shader and upload files retain their byte contents, and
the capture's `Init` action records its required adapter features. The
triangle requires the default feature set and its upload stores six
little-endian float32 values.

These fixtures are inputs to the later packet encoder and replayer. The
Tecs shader material carries its [MIT notice](fixtures/tecs-shapes/LICENSE-MIT).

## Encode and replay a frame

Run the fixture byte comparisons without a GPU.

```sh
cd bench/graphics-transport
../../bin/nupp run test.nupp
```

Create a packet and replay it with a pinned wgpu-native library selected by
`NUPP_WGPU_LIBRARY`. Run the native test to replay both fixtures and check a
stale vertex-buffer reference.

```sh
../../bin/nupp run encode.nupp fixtures/vertex-triangle triangle.packet
../../bin/nupp run run.nupp triangle.packet
../../bin/nupp run nativetest.nupp
```

The direct-call prototype takes its commands from the fixture and calls the
same checked wgpu-native bindings. Its test compares the pixels from both
routes and checks that the direct route refuses a stale vertex-buffer
generation.

```sh
../../bin/nupp run src/nupp/graphics/transport/directtest.nupp
```

Version 1 starts with the eight bytes `NUPPGPU\0`, a little-endian 32-bit
version, and a little-endian 32-bit record count. Each record starts with its
32-bit kind and byte length in the same order. Zero padding places the next
record on a four-byte boundary. The kinds are metadata (1), setup action (2),
frame action (3), and asset (4). Actions carry ordered command JSON with
sorted object keys. An asset starts with its name's 32-bit byte length, then
the name and original file bytes. A referenced `PointerId` in a packet carries
the fixture ID and its generation. Replay refuses stale generations and
released IDs before calling the provider.

The replayer submits the captured setup and frame commands against one
offscreen device. It waits for the readback, removes row padding, and reports
the SHA-256 of the BGRA bytes. On Apple M5 Pro and Metal, the Tecs frame
produced `3b16ab856e3a3b4b4879449031114f191cee8f71613c452821b7b5bcf93ffb83`
and the vertex frame produced
`6957656539ec4ec7f1deee62c3010a66c24cf9ba6a58f7665deddc333439f62b`.
The native test checks the rendered content without requiring the same hash
on every adapter.

## Check the JavaScript decoder

The Node test compares the metadata, every command record, and the assets
in both captured packets against the source fixtures. It also checks
truncated data, malformed commands, and unsupported versions.

```sh
node --test packet.test.mjs
```

## Measure native frame transport

The frame harness runs the direct and packet paths against the same recorded
setup and frame on the selected headless adapter. It completes the setup's
warmup render before sampling. Direct execution starts with the captured
command values. Packet execution encodes those values and referenced uploads
into a frame-only packet before decoding and replaying it. The byte count
includes the packet header, records, alignment and referenced uploads.

Each sample records encoding, decoding, replay before submit, and the submit
call in milliseconds on the monotonic clock. The CPU frame duration ends when
the submit call returns. A separate interval runs from submit to queue
completion, including command cleanup. Readback follows completion and checks
that the two routes rendered the same pixels. The timing runner alternates the
first candidate in each pair and waits for completion before the next run.
Each candidate timing labels the interpreted Core guest and the libffi call
mechanism.

An untimed pass counts wgpu-native calls and queue submits between frame
construction and command cleanup. Matched setup-only and one-frame guests
give the managed allocation delta. These are Core heap allocation events and
requested bytes collected from the same runtime before teardown. The native
allocator remains a separate measure.

The captured Rust-host control in `tecs-control.json` uses the source,
embedding SDK and host command above with `--benchmark-samples 12`. The nested
`tecsBenchmark` object preserves the uninstrumented host's JSON. Its sample columns are
`update`, `extract`, `render_and_gpu_wait` and `completed_frame`, all in
milliseconds. The render column includes the queue wait. The control has
one protected embedding crossing for the render packet and one render
submission per measured frame. The guest allocator field contains the
LuaJIT fresh and resize calls from two separately instrumented render-packet
samples. The Rust malloc
counts come from the difference between one and two reported frames after
the same warmup, grouped by the extract, render, and completion call stacks.

From `bench/graphics-transport`, use the Core compiler and the pinned
`NUPP_WGPU_LIBRARY`. The second command emits the captured control, both
sets of counters and every individual timing row. Pass `1` as the second
argument for a parity and instrumentation smoke run.

```sh
../../bin/nupp build --target framebenchmark
node measure.mjs ./build/framebenchmark > graphics-frame-samples.json
```
