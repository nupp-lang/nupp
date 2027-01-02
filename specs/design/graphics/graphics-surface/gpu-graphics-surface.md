---
repo: nupp
category: Graphics
---

# GPU graphics surface

## Design

GG-1 stopped at the native allocation gate. See the
[GG-1 result](#gg-1-result) for the measured routes and decision.

Date: 2026-09-20

Source baseline: Nupp `core-dev` at
`2c69b1145caa18c37d830295a1c630cbd3e6b1ec`, Tecs
`282df34a181e18b45eef17aadd3c3c2e6b9a1f90`. Citations into `tecs/` name
files at that Tecs commit.

Current source basis: the native provider is Nupp code that calls the
pinned wgpu-native C library through checked `cdef` declarations.
`src/nupp/runtime/provider/wgpu.nupp` declares the C functions,
`src/nupp/runtime/provider/wgpumemory.nupp` declares the C struct layouts,
and `src/nupp/runtime/provider/gpudevice.nupp` adds resource kind checks,
stale-handle rejection and byte-range validation over them. The repository
has no Rust. Compilation is one route: the partial evaluator builds a graph
and the Nupp-owned backend emits machine code from it. Generated C is
scheduled for deletion by the
[core rewrite](../../../todo/planning/rewrite-core.md#deletion-schedule).
Graphics and presentation remain proposed.

Relationship to other plans:

- No fusion or residency planner for the compute path exists on
  `core-dev`. This plan adds a graphics path beside the compute path. A
  compute planner would share the device, the buffer type and the provider
  selection with it, and nothing else. Neither blocks the other.
- The `gpu-map-kernels` task of the
  [GPU kernel plan](../../../done/compiler/gpu-kernels.md#tasks),
  called the compiler plan's below, rebuilds the WGSL emitter over
  the evaluator's graph. That emitter is the shared shader emitter: the
  generated-kernel compute path returns with it, and the typed shader work
  under [Shaders](#shaders) builds on it.

### Decision

Extend `io.gpu` with the WebGPU graphics subset (textures, samplers, bind
groups, render pipelines, command encoding, render passes, draws, and
surface presentation) across both the native wgpu provider and the browser
WebGPU provider.

On native, rendering is WebGPU through the pinned wgpu-native C library,
reached through `cdef`. The window comes from
[`io.window`](window-design.md#design), whose native provider is SDL3, also
a pinned, prebuilt C library reached through `cdef` and kept out of the
package closure of a program that opens no window. SDL3 supplies the window
and the platform layer. It does not render.

This completes a platform API Nupp already exposes half of. Tecs on native
is the first consumer and the proof that the surface is real, not the
reason for it. Browser Tecs follows when a Wasm backend exists (GG-8).

### Shared graphics model

WebGPU and wgpu-native share WGSL and the resource, descriptor and
command models. Reuse those contracts for graphics alongside Nupp's
existing compute support. Design presentation, feature negotiation
and command transport for the provider. Measure the frame cost of
crossing the native or browser boundary before adopting a transport.

### Scope and baseline

Extend compute with textures, pipelines, render passes, command
encoding and presentation. Window ownership and input stay with
the [device surface](device-surface.md#design). Match the WebGPU
descriptor vocabulary where the native and browser implementations
agree. Establish feature and limit negotiation at the device boundary.

Tecs provides the first measured frame. Its renderer pulls geometry from
storage buffers, so that frame exercises no vertex buffer layout. Vertex
buffer layouts and `setVertexBuffer` are in the GG-2 and GG-3 scope all the
same, because most WebGPU programs use them. A second, non-Tecs fixture
written directly against this API uses one, so the measured surface is not
only the part Tecs happens to need. Count live commands and resource
creation before freezing the public shape. Keep the native compute route
headless and measure it after adding graphics.

### Transport is provider-specific

This is the finding that shapes the design, and it is not visible from the API
surface.

Every browser GPU operation today is a JSON effect through the suspension
channel: `response.await("gpu", {operation = "runtime-create-buffer", ...})` in
`src/nupp/runtime/browser/webgpu/internal.nupp`, and the same shape there
for compile, dispatch, upload, download and synchronize. The effects layer
states the contract at `src/nupp/runtime/browser/effects.nupp:4`: "Browser
effects cross the one yieldable Lua/Wasm boundary as JSON."

Bulk data already avoids JSON: uploads and dispatch words take a
linear-memory lease (`awaitLease` in the same file). Every *call* is still
a round trip with a park. A render frame
with ten passes and a handful of pipeline and bind-group changes each is on the
order of a hundred crossings; at 60Hz that is thousands of JSON round trips per
second through a yield boundary. Per-call WebGPU over the current effect
channel will not hold a frame rate.

The public `CommandEncoder` model is portable. WebGPU is
record-then-submit, so one recorded form of a submit can serve every
provider. Whether native also keeps a second lowering that skips the
recorded form is a measured question, answered below.

The browser provider therefore splits the surface as follows:

- **Resource creation** (buffers, textures, samplers, shader modules, bind
  group layouts, bind groups, pipelines) stays per-call. It happens at load
  time and on graph changes, not per frame. The existing effect channel is
  fine for it.
- **Command recording** (`begin_render_pass`, `set_pipeline`,
  `set_bind_group`, `draw`, `dispatch_workgroups`, `finish`, `submit`) is
  recorded into a Nupp-owned binary packet and crosses once per submit.
  JavaScript validates and decodes it into WebGPU calls.

The packet encoder and a native replayer are built in every case. The
browser needs the packet, and a native replayer of the same packet is what
gives capture and replay and byte-level golden tests that need no GPU (see
[The packet format](#the-packet-format)). They are part of the design, not
a candidate that can lose.

The open native question is whether a second lowering earns its place:

- **Packet replay.** Nupp records the packet. Nupp provider code validates
  it and replays it once per submit as checked `cdef` calls to wgpu-native.
- **Direct calls.** Each encoder and pass method is a checked `cdef` call to
  wgpu-native at the moment the program makes it. Generation checks on the
  handles are written in Nupp and run before the call. There is no
  intermediate packet and no new C shim: this candidate adds Nupp code and
  `cdef` declarations only.

Direct calls on native are the optional second lowering, and a measurement
must justify them. GG-1 compares both candidates with the Tecs path at the
baseline commit, which builds one Tecs-specific frame packet in Nupp and
decodes it in Tecs's Rust renderer. If direct calls do not justify a second
code path, native ships packet replay alone. If only direct calls pass the
gate against the control, native ships direct calls for the frame path and
keeps the replayer for capture, replay and tests. If neither passes, Tecs
keeps the Rust renderer library, which draws into the window `io.window`
opened (see [D-1](#lending-the-surface-to-a-foreign-renderer)).

The two transports require different things of the frame pump, and the
[window design](window-design.md#frames) must work under either:

- **Direct calls draw inline.** The Nupp frame body acquires the surface
  texture, encodes, submits and presents while it holds that texture. The
  rule against parking while a surface texture is held covers the whole
  draw.
- **A packet can acquire and present outside the Nupp body.** The body
  records a packet whose records include the acquire and the present, and
  the provider replays it after the body returns. The platform image is
  held only for the replay.

The GG-1 decision record states which of these each transport requires.

On the browser, ordering is part of correctness. `handleBrowserEffects`
currently settles the requests of one yielded batch through `Promise.all`
(the app runtime of the removed `runtime/wasm` host), so resource creation, release and submit
can otherwise overtake one another across coroutines. Every GPU operation
for one context (create, write, release, packet replay, submit, acquire and
present) is appended to a per-context promise queue in effect-arrival
order. Independent contexts may progress independently. Handles are
generation checked, and releasing a resource only makes its handle
unavailable; physical destruction waits until dependent objects and
in-flight submissions have finished.

For Tecs, its own frame packet disappears only after a native candidate
passes the gate. The replacement may be the Nupp command packet or direct
calls. Either way Tecs can delete `framepacket.nupp` (1,345 lines),
`meshpacket.nupp` (271), `viewpacket.nupp` (131) and `packet` (1,549) only
after parity and performance are proved. This is not a zero-crossing
renderer.

### Native performance contract

Native performance is a hard constraint, not a benchmark deferred until the
port is complete. The control is the Tecs Rust renderer at the source commit
named above, including its existing Nupp frame-packet build and one
Nupp-to-Rust crossing. GG-1 uses one fixed command stream, warmed resources
and pipelines, and the same adapter and machine for three native paths:

1. the current Tecs packet and Rust renderer, as the control;
2. the Nupp graphics API over direct calls;
3. the Nupp graphics API over packet encode, validation and replay.

**The GG-1 gate is the deterministic counters.** For the fixed command
stream, each candidate records C crossings, packet bytes, allocations and
queue submissions per frame, and both candidates produce the same readback
hash on the offscreen target. These numbers do not depend on how the Nupp
side is executed, so GG-1 can decide on them. The counter verdict passes a
candidate that adds no steady-state allocation and no queue submission over
the control.

**Timings are recorded with their execution tier and call mechanism.**
Guest C calls go through libffi today
(`src/nupp/runtime/core/guestforeign.nupp`,
`src/nupp/runtime/core/foreignabi.nupp`), so a timing taken on this tree
measures libffi marshalling on every crossing. Each recorded sample names
the execution tier of the Nupp side (interpreted or compiled natively) and
the call mechanism (libffi or a direct call). The timing verdict against the
control is taken only when guest code compiles natively and a guest `cdef`
call is a direct call. GG-7 then reruns it, as below.

**The control's runtime is stated.** The Tecs control at the baseline commit
builds against the Nupp source commit its CI pins (`NUPP_REF`
`e9b4f25d144a1dc717a7b29b16f94890e3c6963c`). It builds the Tecs code as a
`.nuppc` component and runs it inside Tecs's Rust host through the embedding
library (`libnupp`) that commit's `scripts/toolchain host-library` stages.
That runtime is not the core runtime in this repository. The fixture task
records the exact Nupp commit and runtime, and the harness task stores the
control's counters as a record captured from that run. If Tecs cannot run
on the core runtime when the timing verdict is taken, the comparison is
candidate against candidate, plus an absolute per-frame CPU budget declared
before the run.

**There are two controls.** The GG-1 counters use the baseline-commit Rust
host described above. By the GG-7 rerun Tecs runs on the core runtime with
`io.window`, and the control is the Rust renderer built as a shared library
and called from that runtime. The GG-7 record names the control each number
came from.

The timing metric at GG-1 is CPU frame time from frame construction through
`queue.submit`. Presented frame time belongs to the GG-7 rerun: an offscreen
replay presents nothing, so it cannot measure it. GPU timestamps and queue
completion are recorded separately so changed queue depth cannot disguise
cost on either processor. Report command-build, boundary, decode/replay and
submit time separately.

Timing runs are warmed, serialized and interleaved. Before the comparison,
declare a practical equivalence margin from the product tolerance, capped at
1%; pilot noise determines the sample count, not the margin. Exact equality
cannot be proved with noisy timings, so "no performance hit" means an
`unchanged` or `improved` duration verdict inside that narrow declared
bound. `Inconclusive` is not a pass. A statistically detected regression of
any size, or an interval that permits more than the margin, rejects the
candidate.

GG-7 may start only with a transport that passes the counter verdict. The
complete port reruns the whole gate, counters and timings, with presented
frame time as a second primary metric, because the prototype cannot
represent all core-side engine work. A failed gate retains the existing
renderer until a passing transport is available.

Existing native compute benchmarks also remain unchanged, since the graphics
path is additive and may not slow `io.gpu.device.open()`, kernel dispatch or
synchronization. On this tree that gate has a narrower meaning. Nothing
emits a shader, native `io.gpu.device.open()` raises
(`src/nupp/runtime/provider/nativegpu.nupp`), and the generated-kernel path
returns with the compiler plan's `gpu-map-kernels` task. Until that task
lands, the gate is that the provider-level compute tests
(`tests/stdlib/io/gpu/gpudevicetest.nupp` and `gpuspirvtest.nupp`) and the `gpu-conformance` jobs
stay green, and that a compute-only program loads no graphics module. Once
`gpu-map-kernels` lands, the gate is the benchmark comparison as written.

#### GG-1 result

The counter gate retains the Tecs renderer. Both Nupp transports submitted
once per frame and produced the same offscreen pixels on Apple M5 Pro with
Metal. Each Nupp transport exceeded the control's steady-state guest
allocation count.

| Tecs frame route | Renderer crossings | Packet bytes | Encoder commands | Managed allocations | Render submissions |
| --- | ---: | ---: | ---: | ---: | ---: |
| Tecs control | 1 | 1,344 | 47 | 143–160 | 1 |
| Nupp direct | 64 | 0 | 47 | 217 | 1 |
| Nupp packet | 64 | 5,460 | 47 | 13,513 | 1 |

The control crosses the embedding C ABI once to hand the completed render
packet to Rust. The Nupp paths cross into wgpu-native through libffi. The
control's guest allocator observed two render-packet samples of 143 and
160 fresh allocations with one and zero resize calls. Its Rust host
allocation counts are recorded separately in the
[Tecs control record](../../../../bench/graphics-transport/tecs-control.json).
The Nupp counts subtract a matched setup-only guest from a guest that
renders one frame.

The vertex-buffer triangle produced five encoder commands, 11 renderer
crossings and one render submission per route. Its direct path allocated
73 guest objects. Its packet path allocated 2,117 guest objects and
encoded 764 bytes. See the [fixture and harness
description](../../../../bench/graphics-transport/README.md#measure-native-frame-transport)
for the readback checks and measurement scopes.

The direct frame pump opens an encoder, borrows each pass and resolves
generation-checked resources at the call sites. The packet frame pump
encodes the matching command stream, validates bytes and referenced
uploads, and pins the resolved resources through replay and submit. Both
serialize their warmed frames through queue completion. Defer a second
lowering until a transport meets the counter gate.

See the [raw candidate timing
samples](../../../../bench/graphics-transport/gg1-candidate-timing.tsv) for
12 alternating pairs on the interpreted Core guest. The CPU interval ends
at submit and the next interval records queue completion. The Tecs record
labels the LuaJIT guest and embedding C ABI. Its render interval includes
the queue wait. Defer a timing verdict against the control until native
guest code calls `cdef` directly, then rerun the timing gate at GG-7.

The JavaScript decoder passed the version, malformed packet and complete
command-record conformance checks with the captured fixtures.

### Surfaces and windows

The native compute provider (`src/nupp/runtime/provider/gpudevice.nupp`)
opens without a presentation surface. The graphics provider creates its
first surface before selecting the adapter. Keep the compute entry point
available for headless use.

**Who owns the window.** On native, `io.window` owns it.
`io.window.open` creates the SDL3 window on the main thread, builds the
platform's surface source from it, and registers that source. Tecs is a
Nupp program that opens its window this way. It is not a host.

In the browser, the host owns the canvas. The built-in launcher accepts an
`OffscreenCanvas`, includes it in the Worker transfer list, and registers
it in the Worker's registry. A custom browser host may register an
already-owned `OffscreenCanvas` through the same contract. A DOM selector
is never accepted in the Worker.

A native host that embeds Nupp and owns its own window is a reserved case.
It has no implementation on `core-dev`, because the core runtime has no
embedding API (`src/nupp/runtime/provider/nativehost.nupp`). D-1 keeps a
registration struct for it.

**The lease.** A runtime holds one default surface source. Nupp obtains an
affine lease with `io.gpu.acquireSurfaceSource()`. It returns `nil` when
nothing registered a source or while that registration is leased. The lease
is an opaque `SurfaceSource`, not a raw window handle or selector. The
lease and lending operations are a method on the window, one lease per
window, so a foreign renderer gets its lease without the graphics half of
`io.gpu`, and multiple windows are not held to one default source;
`acquireSurfaceSource` is the convenience that leases the default one.
`io.gpu.device.openGraphicsForSurface(takes source, request)` creates the first
surface before adapter selection and returns one `GraphicsContext`; there
is no `context:surface(handle)` in this scope. The context retains the
source until it is dropped, then releases the lease back to the registry.
The window or canvas therefore cannot be invalidated underneath wgpu-native
or WebGPU, and recovery can acquire a fresh lease without retransferring a
canvas. `io.gpu.device.openGraphics(request)` is the separate headless entry point
for offscreen rendering. If surface or device creation raises, the consumed
lease is released during unwind; a failed open cannot strand the only
source.

The registered source has a second possible consumer: a foreign renderer
library that is lent the native source. The lease is affine, so the two
consumers are exclusive. D-1 below defines the registration, the recipe per
platform, and the lending rule.

**Who presents.** Presenting is always the act of whoever holds the lease.
A Nupp program presents by consuming its `SurfaceTexture` with `present`,
or by recording that into a packet. Under packet transport the GPU provider
performs the platform present when it replays the submit. A foreign
renderer that holds the lease presents itself. The window driver never
presents. The [window design](window-design.md#frames) and the
[device design](device-surface.md#presentation) say the same.

### The Nupp API surface

The existing compute `Context` remains unchanged. `GraphicsContext is Context`
adds the graphics methods so compute-only `io.gpu.device.open()` keeps its existing hot
path. `io.gpu.device.openGraphics(request)` selects a headless graphics device;
`io.gpu.device.openGraphicsForSurface(takes source, request)` performs the
surface-compatible selection.

#### Seventeen new interfaces

Nine are ordinary context-borrowed handles: `ShaderModule`, `Texture`,
`Sampler`, `BindGroupLayout`, `BindGroup`, `PipelineLayout`, `RenderPipeline`,
`ComputePipeline`, `Surface`. `TextureView` is instead a dependent view that
borrows its source `Texture` or `SurfaceTexture`. `SurfaceSource` is an affine
registry token consumed by `openGraphicsForSurface`. `GraphicsContext` extends the
existing compute context.

Five are **affine state-machine values, not ordinary resources**:
`CommandEncoder`, `RenderPass`, `ComputePass`, `CommandBuffer`,
`SurfaceTexture`. This is a settled design decision, not a later refinement:
an active pass exclusively borrows its encoder; finishing consumes the pass;
finishing the encoder consumes it; submission consumes each command buffer;
and present or discard consumes an acquired surface texture.

#### Methods, about fifty

At module level and on `GraphicsContext`, one constructor and one release per
ordinary resource kind, plus queue operations:

```
io.gpu.device.openGraphics(request: DeviceRequest) -> affine GraphicsContext
io.gpu.acquireSurfaceSource() -> affine SurfaceSource?
io.gpu.device.openGraphicsForSurface(takes source: SurfaceSource, request: DeviceRequest)
    -> affine GraphicsContext
GraphicsContext: capabilities() -> DeviceCapabilities
                 status() -> DeviceStatus
                 pollError() -> GpuError?
                 surface() -> Surface? borrows (self)
shaderModule(descriptor) / releaseShaderModule
texture(descriptor) / releaseTexture
releaseTextureView
sampler(descriptor) / releaseSampler
bindGroupLayout(entries) / releaseBindGroupLayout
bindGroup(layout, entries) / releaseBindGroup
pipelineLayout(layouts) / releasePipelineLayout
renderPipeline(descriptor) / releaseRenderPipeline
computePipeline(descriptor) / releaseComputePipeline
encoder(label) -> affine CommandEncoder
submit(takes {CommandBuffer})
writeBuffer(buffer, offset, source: Span<T>)
writeTexture(destination, source: Span<T>, layout, size)
```

On the others:

```
Texture:        view(descriptor?) -> TextureView borrows (self)
CommandEncoder: beginRenderPass(exclusive self, descriptor),
                beginComputePass(exclusive self, label),
                copyBufferToBuffer, copyTextureToBuffer, clearBuffer,
                finish(takes self) -> affine CommandBuffer
RenderPass:     setPipeline, setBindGroup(index, group, dynamicOffsets?),
                setVertexBuffer(slot, buffer, offset?, size?),
                setIndexBuffer, setViewport, draw, drawIndexed,
                drawIndirect, drawIndexedIndirect, finish(takes self)
ComputePass:    setPipeline, setBindGroup, dispatchWorkgroups(x, y, z),
                finish(takes self)
Surface:        configure(configuration), capabilities(),
                currentTexture() -> AcquisitionResult
SurfaceTexture: view() -> TextureView borrows (self), present(takes self),
                discard(takes self)
```

`currentTexture` cannot answer an unconditional texture. wgpu reports success,
suboptimal, timeout, occluded, outdated, lost and validation failure, and Tecs
handles them four different ways at
`tecs/native/rust/winit-host/src/graphics:1928`: suboptimal draws and flags a
reconfigure, timeout and occluded skip the frame, outdated and lost reconfigure
and drop a frame, validation is fatal. `AcquisitionResult` must be a
provider-neutral sum of those outcomes, with documented reconfigure and
recreate rules. Device loss is handled separately below.

The backend tracks dependencies the public borrow types cannot enumerate. A
texture view retains its texture; bind groups retain their layouts and bound
resources; pipelines retain shader modules and layouts. A recorded command
pins every referenced resource. `finish` transfers those pins to the command
buffer, and `submit` transfers them to the in-flight submission. `releaseX`
invalidates the public handle immediately but defers physical destruction until
dependent objects and submitted work release their pins. This rule is shared by
native and browser registries.

`releaseX` consumes its handle, so use after release through the released
binding is a check error. Generation checks remain for the handles a
program reaches another way: through a retained reference such as a bind
group entry, through a packet, and through a capture file.

GG-3 aims for a frame body that passes `@noalloc` on the Nupp side. That
needs trusted `@effects` contracts on the pass and encoder `cdef`
declarations, and descriptor storage allocated before the frame loop.

#### Adapter capabilities and device requests

Both graphics open functions take a public `DeviceRequest`. Tecs requests
`INDIRECT_FIRST_INSTANCE`, `TEXTURE_COMPRESSION_BC`, `TEXTURE_BINDING_ARRAY`
and `SAMPLED_TEXTURE_AND_STORAGE_BUFFER_ARRAY_NON_UNIFORM_INDEXING`, plus
raised `max_storage_buffer_binding_size`, `max_buffer_size`,
`max_binding_array_elements_per_shader_stage` and
`max_storage_buffers_per_shader_stage`
(`tecs/native/rust/winit-host/src/graphics:573`).

Note the shape it uses: `adapter.features() & (...)`. Tecs *intersects* its
wanted features with what the adapter has and degrades, rather than failing on
an unsupported one. The public records are therefore:

```
DeviceRequest {
    requiredFeatures, optionalFeatures,
    requiredLimits, preferredLimits
}
DeviceCapabilities {
    adapterFeatures, adapterLimits,
    enabledFeatures, enabledLimits, adapterInfo
}
```

Missing required features or limits make the open call raise. Optional
features are enabled when supported. Each preferred limit is clamped to the
adapter's supported value but never below the required floor. The returned
context's `capabilities()` reports both what the adapter offered and what the
device actually enabled, so the caller can select a degraded path without a
second adapter request. The existing no-argument `io.gpu.device.open()` retains its
current compute defaults; graphics negotiation does not silently change it.

#### Errors and device loss

Resource constructors and pipeline creation raise a `GpuError` with operation,
object label and provider diagnostic when validation fails. Shader-module
errors also carry normalized severity, message, source line and column from
wgpu-native or WebGPU `getCompilationInfo()`. Browser pipeline creation uses the
asynchronous validation path; native and browser both use error scopes so an
authored error is attributed to the call that caused it.

Backends never invoke Nupp from a driver callback. They record uncaptured errors
and device loss in a context-owned queue. Every public GPU boundary drains
the oldest pending error before doing more work, and `pollError()` exposes the
same queue for an application that wants an explicit frame boundary. Device
loss changes the context to a terminal `lost` state carrying reason and message;
all operations except `status`, `pollError`, `driver`, `capabilities` and `drop`
then raise. Recovery means dropping the context and reopening it; a surface
context reacquires a source lease from the registry. Every operation
refuses a handle from the lost generation.

Pipelines and shader modules keep the description that created them. One
rebuild routine recreates them from those descriptions on a reopened
context, and the same routine serves device-loss reopen, snapshot restore
and later shader hot reload.

#### Descriptor and result records, about twenty-eight

`BufferDescriptor`, `TextureDescriptor`, `TextureViewDescriptor`,
`SamplerDescriptor`, `ShaderModuleDescriptor`, `BindGroupLayoutEntry` with its
four binding-type variants (buffer, sampler, texture, storage texture),
`BindGroupEntry`, `RenderPipelineDescriptor` with `VertexState`,
`FragmentState`, `ColorTargetState`, `BlendState`, `BlendComponent`,
`PrimitiveState`, `DepthStencilState`, `MultisampleState`,
`ComputePipelineDescriptor`, `RenderPassDescriptor` with `ColorAttachment` and
`DepthStencilAttachment`, `SurfaceConfiguration`, `SurfaceCapabilities`, and
the texture-copy pair `TexelCopyTextureInfo` / `TexelCopyBufferLayout`, plus
`DeviceRequest`, `DeviceCapabilities`, `DeviceStatus`, `AcquisitionResult`,
`GpuError` and `ShaderDiagnostic`.

`VertexState` carries `VertexBufferLayout` and `VertexAttribute` records.
All ten Tecs render pipelines declare `buffers: &[]` and pull geometry from
storage buffers, so the second fixture is what exercises them.

Descriptor records stay plain typed values with no `any` fields, so a later
evaluator pass can fold a descriptor built from constants.

#### Enumerations, measured rather than guessed

What Tecs actually uses, counted from `tecs/native/rust/winit-host/src`:

| Enumeration | Variants Tecs uses |
| --- | --- |
| `TextureFormat` | `Rgba8UnormSrgb`, `Rgba8Unorm`, `Bgra8UnormSrgb`, `Bgra8Unorm`, `Rgba16Float`, `R8Unorm`, `R16Float`, `Depth32Float`, `Bc3RgbaUnorm` |
| `BufferUsage` | `COPY_SRC`, `COPY_DST`, `INDEX`, `INDIRECT`, `STORAGE`, `UNIFORM`, `MAP_READ` |
| `TextureUsage` | `COPY_SRC`, `COPY_DST`, `TEXTURE_BINDING`, `RENDER_ATTACHMENT` |
| `ShaderStage` | `VERTEX`, `FRAGMENT`, `COMPUTE` |
| `AddressMode` | `ClampToEdge`, `Repeat`, `MirrorRepeat` |
| `FilterMode` | `Nearest`, `Linear` |
| `CompareFunction` | `LessEqual` |
| `BlendOperation` | `Add`, `Min`, `Max` |
| `BlendFactor` | `One`, plus what premultiplied-alpha blending needs |
| `LoadOp` / `StoreOp` | `Clear`, `Load` / `Store`, `Discard` |
| `IndexFormat` | `Uint32` |
| `VertexFormat` / `VertexStepMode` | none in Tecs; the second fixture's |
| `TextureSampleType` | `Float`, `Depth` |
| `SamplerBindingType` | `Filtering`, `NonFiltering`, `Comparison` |
| `BufferBindingType` | `Uniform`, `Storage` |

No `PrimitiveTopology` variant appears, because every pipeline takes the
default triangle list. No storage-texture access, no query sets, no render
bundles.

Ship the complete WebGPU enumerations anyway. They are a closed standard set
and a hand-picked subset means revisiting this list for every new consumer.
What the measured column decides is the *validation* burden: these are the
values that must be exercised.

Enumeration constants and struct declarations are generated from the pinned
wgpu-native headers, so a pin change cannot leave a stale value behind.
Function signatures stay hand-written, because their ownership and effect
contracts are not in the headers.

What a backend accepts is a separate question from what the enumeration
defines, and the two must not be conflated. A device enables only the features
and limits requested at creation, so `Bc3RgbaUnorm` is a valid enumeration
value everywhere and a usable format only where `TEXTURE_COMPRESSION_BC` was
requested and granted. Naming a value the device did not enable is a runtime
failure with a reason, not a compile-time impossibility.

#### Changes to the existing compute surface

Five, and two of them are not cosmetic:

1. **Buffers need usage.** `Context.buffer(element, count)` takes no usage and
   creates compute storage. Graphics needs index, indirect, uniform and
   map-read buffers, so a descriptor form is required beside the existing one.
2. **Entry point must move off the module.** `ArtifactSet.entrypoint` binds one
   entry point to one artifact, because a generated kernel has exactly one.
   Tecs puts `vertexMain` and `fragmentMain` in the same module, so shader
   module creation and entry point selection have to separate. The entry
   point belongs on the pipeline stage, as it does in WebGPU.
3. **Graphics opening is separate from compute opening.** The existing
   `io.gpu.device.open()` stays unchanged. `openGraphics` is headless;
   `openGraphicsForSurface` creates the surface before requesting its compatible
   adapter. Both return the extended `GraphicsContext`.
4. **Byte buffers.** `Buffer<T>` is typed by `ctype<T>`; index, indirect and
   uniform buffers are frequently untyped bytes. Either `Buffer<uint8>` is
   blessed for this or a byte-buffer form is added.
5. **Public exports.** Publish the graphics interfaces, records and
   enumerations through `io.gpu`. Keep implementation declarations in
   `nupp.gpu.api`, the private module.

The generated-kernel path (`compileGenerated`, `bindKernel`,
`dispatchwords`, `dispatchpacked`) keeps its API. The partial evaluator
lowers checked map kernels to WGSL with a compute entry point and explicit
bind group declarations. The compatibility API maps the existing
positional slots onto that group. Hand-written shaders use explicit bind
groups. SPIR-V remains an intake format for modules a user supplies.

### Shaders

Hand-written WGSL is a permanent input. A program may always hand
`shaderModule` WGSL source it wrote, and nothing below removes that.

Two steps add checking on top of it:

1. **Typed shader interfaces.** One Nupp struct declaration yields the WGSL
   struct and binding declarations, the `BindGroupLayoutEntry` values, and a
   host-side packer that follows WGSL alignment. A shader module opts in
   one interface at a time, so a module that declares nothing keeps working
   as hand-written WGSL.
2. **Shader entry points as checked Nupp functions.** A vertex, fragment or
   compute entry point is a checked Nupp function lowered to WGSL from a
   lane parsed from its source.

The shared emitter is the one
[GPU lowering](../../../todo/compiler/gpu-lowering.md) builds, in
`src/compiler/gpu/`. Its `gpu-shader-entry-points` phase emits the vertex
and fragment entry points this section names, with the stage structs,
the bind group layout entries and the host-side packer from one struct
declaration. Compute entry points come from the same emitter and the
same verifier.

### The packet format

The packet is a versioned format that can be written to a file. A packet
file carries its WGSL source and the adapter features it requires. One
format then serves four uses: browser replay, native replay, capture and
replay of a recorded frame, and byte-level golden tests that need no GPU.

A decoder refuses a version it does not know, a record that runs past its
bounds or breaks alignment, and a handle whose generation is stale, and its
error names the offending record.

Pixel tests on a software adapter are promised only after lavapipe's
support for the fixture's features (BC compression and binding arrays) is
checked. The byte-level tests do not depend on that.

### Browser embedding

The page owns the canvas, input and audio. The worker receives an
offscreen surface and a bounded transport for host effects. Preserve
resource generations and command ordering across the bridge.
Keep Tecs-specific event and asset policy in Tecs.

### Provider work and Tecs adoption

Keep Tecs's Rust renderer as the comparison until the viability and
behavior gates pass. Record the Tecs revision, command count, CPU frame
time and memory. Retain the shader and scene controls.

On native, extend the pinned wgpu-native provider
(`src/nupp/runtime/provider/wgpu.nupp`) through checked `cdef`
declarations. The render-side functions live in a module of their own
(`src/nupp/runtime/provider/wgpurender.nupp`), so a compute-only program
does not load them. Keep graphics handle, surface and command
lifetime in the provider, and keep compute closure working. Use shared
descriptors and target-specific transport where it improves measured
rendering. Extend the browser provider through its own handle and
transfer boundary.

### Settled decisions

#### D-1. The surface seam, and who owns a window

The public shape is settled: one surface source is registered per runtime,
Nupp acquires an affine `SurfaceSource` lease, `openGraphicsForSurface`
consumes and retains it, and the surface exists before adapter selection.
Additional surfaces are out of scope. On native the registrant is
`io.window`. Browser launch transfers an `OffscreenCanvas`; no Worker
resolves a selector.

**Native forces an ordering.** The Tecs renderer at the baseline commit
shows it: `tecs/native/rust/winit-host/src/graphics:559-571` builds an
instance carrying a display handle, then `create_surface(window)`, then
requests an adapter with `compatible_surface: Some(&surface)`. The surface
exists before the adapter is chosen. So "open a context, then ask it for a
surface" is not a valid sequence for the first surface. Surface creation
has to precede or be part of context creation, and
`context:surface(handle)` can only ever mean an additional surface on an
already-compatible adapter. A platform handle must also outlive the surface
built from it, so the registration carries a lifetime obligation and never
hands out an unretained handle.

**The browser needs launch-protocol work.** The app runs in a Worker, and
the browser entry of the removed `runtime/wasm` host posted its `run` message
with no transfer list, and `canvas` appeared nowhere in that host. A
canvas selector cannot resolve in a Worker. The HTML model requires
transferring an `OffscreenCanvas` into the Worker on the transfer list. GG-6
adds that documented host contract.

**The native surface is built from wgpu-native's C surface-source
descriptors.** wgpu-native creates a surface from a `WGPUSurfaceDescriptor`
whose chain names one platform source: `WGPUSurfaceSourceMetalLayer`,
`WGPUSurfaceSourceWindowsHWND`, `WGPUSurfaceSourceXlibWindow`,
`WGPUSurfaceSourceXCBWindow` or `WGPUSurfaceSourceWaylandSurface`
([webgpu.h](https://raw.githubusercontent.com/webgpu-native/webgpu-headers/main/webgpu.h)).
GG-4 declares their layouts as `cdef struct`s in
`src/nupp/runtime/provider/wgpumemory.nupp` beside the existing ones, and
the header layout probe (`tests/fixtures/wgpu/abi.c`) holds them to the
pinned headers. Field names are checked against the pinned header, which
may differ from the upstream one linked here. No Rust crate and no
`raw-window-handle` type is involved.

**`io.window` fills the descriptor from SDL3.** SDL3's window properties
do not hand back everything on every platform, so the recipe differs
([SDL_GetWindowProperties](https://wiki.libsdl.org/SDL3/SDL_GetWindowProperties),
[SDL_Metal_CreateView](https://wiki.libsdl.org/SDL3/SDL_Metal_CreateView),
[SDL_Metal_GetLayer](https://wiki.libsdl.org/SDL3/SDL_Metal_GetLayer)):

| Platform | What `io.window` does | Descriptor it fills |
| --- | --- | --- |
| macOS | Creates the window with `SDL_WINDOW_METAL`, calls `SDL_Metal_CreateView`, then `SDL_Metal_GetLayer` on that view | `WGPUSurfaceSourceMetalLayer`: the layer |
| Windows | Reads `SDL_PROP_WINDOW_WIN32_HWND_POINTER` and `SDL_PROP_WINDOW_WIN32_INSTANCE_POINTER` | `WGPUSurfaceSourceWindowsHWND`: the window and instance handles |
| Linux on X11 | Reads `SDL_PROP_WINDOW_X11_DISPLAY_POINTER` and `SDL_PROP_WINDOW_X11_WINDOW_NUMBER` | `WGPUSurfaceSourceXlibWindow`: the display and window |
| Linux on Wayland | Reads `SDL_PROP_WINDOW_WAYLAND_DISPLAY_POINTER` and `SDL_PROP_WINDOW_WAYLAND_SURFACE_POINTER` | `WGPUSurfaceSourceWaylandSurface`: the display and surface |

- On macOS the window property is the `NSWindow`, not a layer. The
  `CAMetalLayer` exists only after the provider creates the Metal view, and
  the view is a second object with its own lifetime.
- One SDL3 library chooses X11 or Wayland at run time, so on Linux the
  platform tag is read at run time from `SDL_GetCurrentVideoDriver`
  ([SDL_GetCurrentVideoDriver](https://wiki.libsdl.org/SDL3/SDL_GetCurrentVideoDriver))
  and is not fixed at build time.
- SDL3 exposes an Xlib display and window and no XCB connection. The XCB
  descriptor is declared and `io.window` never fills it. Only a native
  embedder could.
- The provider creates every window with `SDL_WINDOW_HIGH_PIXEL_DENSITY`,
  adds `SDL_WINDOW_METAL` on macOS, and never sets `SDL_WINDOW_VULKAN`.
  With that flag `SDL_CreateWindow` fails when there is no working Vulkan
  driver ([SDL_CreateWindow](https://wiki.libsdl.org/SDL3/SDL_CreateWindow)),
  and wgpu-native creates its own Vulkan surface from the raw handles.

**Registration has two forms.**

The first is a Nupp-internal registry interface that `io.window` calls
directly. It has no C callbacks, because the registrant is Nupp code. The
retained object is the provider's window record, which holds the
`SDL_Window` and, on macOS, the `SDL_MetalView`. Registration copies the
handle fields, retains the window record once and returns an opaque
registration token.

The second is `NativeSurfaceSourceV1`, a pinned C struct containing:

- a platform tag and the handle fields of the matching surface-source
  descriptor;
- opaque userdata plus non-throwing `retain` and `release` callbacks; and
- a registration label for diagnostics.

The struct is the form in which a source is lent to a foreign renderer,
below, and the reserved shape for a native embedder that registers a window
it owns. When `io.window` is the registrant, the lease holds the lifetime
and the callbacks are not the mechanism.

`acquireSurfaceSource` leases the runtime's registration.
`openGraphicsForSurface` fills the surface-source descriptor from the
copied fields, calls `wgpuInstanceCreateSurface`, and keeps the window
record retained through the surface lifetime. Nupp provider code holds that
lifetime obligation: it releases the record only after the surface is
released. Unregister, which `io.window`'s `close` performs, marks the entry
unavailable to new leases; actual release waits for every lease and context
to drop. Runtime teardown performs the same deferred unregister.

**Teardown order is an invariant with a test.** `wgpuSurfaceRelease` comes
first, then `SDL_Metal_DestroyView` on macOS, then `SDL_DestroyWindow`. The
last two run on the main thread
([SDL_Metal_DestroyView](https://wiki.libsdl.org/SDL3/SDL_Metal_DestroyView),
[SDL_DestroyWindow](https://wiki.libsdl.org/SDL3/SDL_DestroyWindow)). SDL3
does not destroy a window when the user closes it. It sends
`SDL_EVENT_WINDOW_CLOSE_REQUESTED`, so the handles stay valid until
`io.window` destroys the window.

**Threads.** Registration and first open run on the process main thread.
SDL3 requires it for window creation, the property reads and the Metal view
calls. Surface use is not bound to that thread: a surface built from a
`CAMetalLayer` has no main-thread requirement in wgpu for configure,
acquire or present
([wgpu-hal Metal surface](https://github.com/gfx-rs/wgpu/blob/trunk/wgpu-hal/src/metal/surface.rs)).
One risk is open. A frame body that acquires on the main thread can block
there in `nextDrawable` on macOS, which delays input. The Tecs host
acquires on a worker thread for that reason
(`tecs/native/rust/winit-host/src/pacing.rs` at Tecs `479256d8`). GG-4
measures it or designs around it.

No platform handle is interpreted by checked Nupp code. The one unsafe
claim sits in the provider: the copied OS handles remain valid while the
retained window record lives. It holds on SDL3 because only `io.window`
destroys the window. Tests pair every retain with one release, cover
unregister during an active context, cover the teardown order, reject an
unknown version or platform tag, and verify that a failed surface or device
open releases its lease. GG-1 still uses an offscreen target; GG-2 and GG-3
remain headless.

The loop that drives the window is the
[window design](window-design.md#platform-driver)'s subject.

##### Lending the surface to a foreign renderer

A renderer that is not `io.gpu` can draw into an `io.window` window. This
is how Tecs renders until GG-7: its
Rust wgpu renderer is built as a shared library, reached through `cdef`,
and is lent the native source of the window `io.window` opened. The same
rule holds for good if GG-1 ends in a stop decision.

1. **One consumer at a time.** The registered source has two possible
   consumers, `openGraphicsForSurface` and a foreign renderer. The affine
   lease makes them exclusive, because a native window takes one swapchain.
2. **The lending form is `NativeSurfaceSourceV1`.** It carries the platform
   tag and the descriptor's handle fields. On macOS it carries the
   `CAMetalLayer` and the view, which `SDL_Metal_CreateView` documents as
   castable to an `NSView`. Rust wgpu builds a surface from either form
   ([SurfaceTargetUnsafe](https://docs.rs/wgpu/latest/wgpu/enum.SurfaceTargetUnsafe.html)).
   A trusted lease operation yields the struct as an opaque pointer that
   checked code can only pass to a `cdef` function. Checked Nupp code never
   reads a field of it.
3. **The handles are valid only while the lease is held.** The foreign
   renderer drops its surface before the lease is released, and the window
   is destroyed after that. The checker cannot see the foreign surface, so
   this is the library's obligation and a second unsafe claim, stated where
   the library is bound.
4. **The lease holder configures, acquires and presents.** Nothing else
   does.
5. **Size comes from the window.** The foreign renderer reconfigures from
   `pixelWidth`, `pixelHeight` and `revision`, which the program reads
   between frames and passes to it.
6. **The lent surface may be used on the renderer's own thread.** Window
   state still changes only between frames.
7. **Lending needs `io.window` and the registry only.** A program that
   never opens an `io.gpu` graphics context does not load the graphics half
   of `io.gpu` to get its lease. Where the lending operation lives is an
   open question, and no signature is fixed here.

#### D-2. Linear values in a module built on borrow-and-release

`io.gpu`'s compute half hands out context-borrowed resources with an explicit
`releaseX`. That remains right for reusable buffers, textures, samplers and
pipelines. It is unsound for encoders, passes, command buffers and acquired
frames: ordinary resources would let checked code finish an encoder twice,
mutate one while a pass is active, or resubmit a spent command buffer.

wgpu already expresses this: `finish` consumes the encoder, and an active
pass holds it exclusively. Nupp has the vocabulary to say so: `takes`,
`exclusive`, `borrows`, affine types. The shape is not in doubt: a pass
exclusively borrows its encoder, pass `finish` consumes the pass and releases
that borrow, encoder `finish` consumes the encoder, `submit` consumes its
command buffers, and `present` or discard consumes the acquired frame.

Decision: use the affine shape. The graphics half is deliberately different
from reusable compute resources because the underlying state machines are
different. Uniform naming is not worth making invalid transitions expressible.

Whether the compute half's `Kernel` and `Binding` should later become affine is
open question 2 and is not part of this work.

### Milestones

GG-1 uses an offscreen target and internal prototypes. D-1's registry, its
native registration and the lending rule are built in the device track
(DS-2 and DS-3 in the
[device design](device-surface.md#milestones)), which lands early: it
needs only `cdef` FFI and does not wait on GG-1. GG-4 builds the `io.gpu`
consumer of D-1. D-2 is reflected in GG-3's signatures.

The [graphics plan](../../../done/graphics/graphics-surface/graphics-surface.md#tasks)
holds the tasks for GG-1. The
[device track](../../../todo/graphics/device-track.md#tasks) spec holds the
tasks for DS-1 and DS-2, and no GG-1 task waits on a device task. GG-2
to GG-8 get tasks after the GG-1 decision,
because that decision fixes what they build.

- **GG-0.** A host channel exists. `os.host` (`src/os/host.nupp`) lets a
  program send a host request of a kind it named and await the answer, and
  in the browser it moves one binary record batch per frame
  (`src/nupp/runtime/browser/hostwire.nupp`). Nothing answers host requests
  on the VM runtime. Open question 5 asks whether the browser GPU packet is
  a kind on that channel.
- **GG-1.** Measure before choosing the native transport.
  - Pin the fixture: a representative Tecs scene at the Tecs baseline
    commit and its stored command stream, with per-frame encoder commands
    and resource-creation calls counted separately. Add a second, small
    fixture that uses a vertex buffer, a command stream written by hand in
    the stored form.
  - Build the versioned packet encoder and its native replayer, and the
    direct-call candidate, over the same checked `cdef` declarations. Both
    replay the fixtures on one offscreen target and produce the same
    readback hash.
  - In one shared harness, run both candidates and read the recorded
    control. Apply the
    native performance contract above: record the deterministic counters
    and the counter verdict, and record raw timing samples with their
    execution tier and call mechanism.
  - Feed the captured packet to a browser JavaScript decoder. This records
    format conformance, not viability: the decoder shows that JavaScript
    reads the bytes Nupp wrote and refuses a malformed record. Browser
    viability waits on GG-6.

  The packet prototype carries what a real one would: bounds and alignment
  checks, a format version, generation-checked handles, resource pinning,
  and decode errors naming the offending record. The direct prototype
  includes validation and handle lookup too; comparing an unsafe fast sketch
  with a checked packet would answer the wrong question.

  This milestone can conclude that the plan is not viable, and it is the
  cheapest place to learn that.
- **GG-2.** Native graphics resources: textures, samplers, bind groups and
  layouts, pipeline layouts, shader modules, render and compute pipelines,
  with vertex buffer layouts in the render pipeline descriptor.
  Add device negotiation, normalized validation/shader errors, dependency
  retention and generation-checked registries. Extend the compute ABI without
  changing the no-argument compute `open()` path.
- **GG-3.** Command encoding over the native transport selected by GG-1:
  render and compute passes, `setVertexBuffer`, draws including indirect,
  viewport, copies, affine transitions, submit and in-flight resource pins. Do not implement both
  production transports merely because both were prototyped.
- **GG-4.** The `io.gpu` consumer of D-1: `openGraphicsForSurface` over the
  source `io.window` registered, configure, acquire, present/discard and
  device-loss recovery. Native only. It depends on DS-2 of the device
  track, and it measures the main-thread acquire on macOS. DS-2 registers
  and leases the source and presents nothing, so the first frame `io.gpu`
  presents into a window is this milestone's acceptance. It adds the
  surface-source layouts that `wgpumemory.nupp` lacks.
- **GG-5.** Public shader path: re-export `ArtifactSet` from the `io.gpu`
  facade so hand-written WGSL is a supported input rather than an internal
  detail (`src/nupp/gpu/api.nupp` is `@!internal` today, and
  `src/io/gpu/init.nupp` calls shader source a compiler detail). Small,
  independently useful, and a prerequisite for Tecs authoring its own shaders
  through Nupp. Typed shader interfaces (see [Shaders](#shaders)) are the
  opt-in layer over it.
- **GG-6.** Browser provider raised to match: `OffscreenCanvas` launch and
  registration, per-context ordered GPU effect queue, binary command-packet
  validation/replay, dependency pins, error scopes and device-loss state.
  Blocked on a graph-to-Wasm backend being specified. Nothing emits Wasm
  and none is planned: the
  [SIMD and Wasm packs spec](../../../todo/testing/simd-and-wasm-packs.md#design)
  says its Wasm packs wait on a backend that is not yet specified, and the
  [owned-backend design](../../compiler/partial-evaluation-compiler/nupp-owned-backend.md#design)
  covers ARM64 and x86-64 only.
- **GG-7.** Tecs adopts the renderer. Tecs is on `io.window`, SDL3 input,
  `io.gamepad` and the SDL3 audio device by then, with its Rust renderer
  library holding the surface lease. GG-7 switches the lease holder to
  `io.gpu` over the passing GG-1 transport, and deletes the Rust renderer
  (about 12,000 lines at Tecs `479256d8`) and the packet files. Delete them
  only after rendering parity and the final native performance gate pass.
- **GG-8.** Tecs browser bring-up, gated on the browser providers for the
  window, input, gamepad and audio that the
  [device design](device-surface.md#decision) describes. Blocked with GG-6
  on a graph-to-Wasm backend being specified.

GG-1 is a native prototype plus a format check in JavaScript. GG-2 through
GG-5 are native-only and deliver a usable graphics API by themselves; GG-6
makes it a complete browser platform mirror.
Stopping after GG-5, or after GG-6 without the Tecs milestones, leaves
something coherent rather than half a bridge.

### Verification

- GG-1's counter verdict is the first gate and the completed GG-7 renderer
  reruns the whole gate as the final one. Record workload, machine, raw
  samples with execution tier and call mechanism, equivalence margin,
  verdicts, allocations, packet bytes, C crossings, command counts and queue
  submissions in this file. At GG-7, `unchanged` or `improved` is required;
  `inconclusive` and `regressed` both stop native adoption.
- The packet has byte-level golden tests that need no GPU: encoding the
  fixture's command stream produces the stored bytes, and the decoder
  refuses each malformed form by name.
- Existing native compute benchmarks cover `io.gpu.device.open()`, generated-kernel
  dispatch and synchronization. They must remain `unchanged` or `improved`
  once `gpu-map-kernels` restores that path; until then the provider-level
  compute tests and `gpu-conformance` stand in, as the native performance
  contract says. Graphics setup may not leak into the headless path.
- Element-exact rendering parity for GG-7. The existing Tecs render tests
  (`drawtests`, `shadowtests`, `culltests`, `lightingtests` and
  `pipelinetests`, 3,568 lines) are the reference for *what* must be
  proved, but they cannot serve as the test suite unchanged: they run end to
  end on a real device while calling Rust internals directly
  (`crate::graphics::{build_passes, cast_source, instance_source, Layouts}`,
  `crate::graph::parse_graph`). A Nupp-driven renderer has no such internals,
  so they must be rewritten in Nupp against the new surface. Budget that as
  part of GG-7 rather than discovering it there. Capture reference images from
  the Rust renderer first, so the rewritten tests compare against pixels rather
  than against themselves.
- Two comparison rules, not one. WebGPU permits machine-specific rasterization
  and precision differences, so exact cross-machine equality is not a property
  to assert. Use exact comparison for deterministic fixtures: integer formats,
  offscreen targets, compute results, and the culling and binning passes whose
  outputs are indices and counts. Use a documented tolerance, or a perceptual
  comparison, for rendered scenes with filtering, blending and depth. Write the
  tolerance down; an undocumented one silently becomes whatever made the suite
  green.
- A machine with no adapter skips these rather than failing, as the Rust tests
  already do. That means a green local run is not evidence; GG-7 needs a run on
  hardware, and CI's `gpu-linux` and `gpu-windows` jobs are where that happens.
- Native performance runs use the same machine and execute serially.
  Parallel runs give numbers that are wrong by a factor of two to four.
- Browser: the same scene rendering correctly is the first bar; frame time is
  the second and is where the command-buffer design is proved or disproved.
- Browser ordering tests yield concurrent coroutines that create, submit and
  release on one context in adversarial batches. The observed order must match
  effect arrival, while operations on two contexts may overlap.
- Lifetime tests cover texture/view and surface-texture/view borrows, use after
  release, stale generations, pass/encoder exclusivity, double finish, command
  buffer resubmission, present/discard exactly once, and delayed destruction
  while a submission is in flight.
- Error tests cover WGSL compilation diagnostics with source positions,
  pipeline validation attribution, an uncaptured error, device loss, terminal
  context behavior and reopening with a new source. No backend callback enters
  Nupp directly.
- `nupp fixpoint` where `src/` changes, and the stage-zero rule throughout.
  The provider modules are `src/`, so they use only what the pinned release
  understands.

### Open questions

1. Bind group layouts start unchecked against their shaders, because
   nothing in Nupp parses WGSL. The answer is not reflection. It is the two
   steps under [Shaders](#shaders): typed shader interfaces generate the
   WGSL declarations, the layout entries and the packer from one Nupp
   struct, and later a checked Nupp function is the entry point itself.
   Hand-written WGSL that opts into neither stays unchecked until the
   provider validates the pipeline.
2. Whether the existing compute `Kernel` and `Binding` should become affine.
   Graphics needs affine state transitions now; changing the working generated
   compute surface is a separate compatibility decision.
3. Whether Tecs's render graph should stay a Tecs concept or whether a
   general pass and target graph belongs beside the GPU surface. This
   design keeps it in Tecs. But `tecs/src/tecs/gpu/passes.nupp` is 772
   lines of declaration and validation that any WebGPU program would want,
   and this is the most plausible place for the line to be argued.
4. The loop that drives a window is settled except for the questions the
   [window design](window-design.md#open-questions) lists.
5. Whether the browser GPU packet is a kind on the `os.host` channel
   instead of a second format with its own promise queue. `os.host`
   already moves one binary record batch per frame and orders it; a GPU
   kind would reuse that ordering, and a separate queue would duplicate it.
6. Whether an `io.gpu` frame body may acquire on the main thread on macOS,
   or whether the acquire moves to another thread as in the Tecs host.
   GG-4 measures it.

## Implementation

This spec provides design or historical context. Its implementation work is tracked in the owning spec.
