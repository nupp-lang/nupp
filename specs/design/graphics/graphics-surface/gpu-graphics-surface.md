---
repo: nupp
category: Graphics
---

# GPU graphics surface

## Design

Status: proposed; ready for GG-1. GG-1 is the viability gate before
production graphics work.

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
scheduled for deletion by the `delete-cemit` task of the
[compiler plan](../../../todo/compiler/partial-evaluation-compiler.md#tasks).
Graphics and presentation remain proposed.

Relationship to other plans:

- GPU fusion and residency (removed 2026-11-13; it built on the AOT
  backend that `core-dev` deleted; see Git history) evolved the *compute*
  path into a planner. This plan adds a *graphics* path beside it. They share
  the device, the buffer type and the provider selection, and nothing else.
  Neither blocks the other.
- The compiler plan's `gpu-map-kernels` task rebuilds the WGSL emitter over
  the evaluator's graph. That emitter is the shared shader emitter: the
  generated-kernel compute path returns with it, and the typed shader work
  under [Shaders](#shaders) builds on it.

### Decision

Extend `io.gpu` with the WebGPU graphics subset — textures, samplers, bind
groups, render pipelines, command encoding, render passes, draws, and surface
presentation — across both the native wgpu provider and the browser WebGPU
provider.

This completes a platform API Nupp already exposes half of. Browser Tecs is the
first consumer and the proof that the surface is real, not the reason for it.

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

- **Resource creation** — buffers, textures, samplers, shader modules, bind
  group layouts, bind groups, pipelines — stays per-call. It happens at load
  time and on graph changes, not per frame. The existing effect channel is fine
  for it.
- **Command recording** — `begin_render_pass`, `set_pipeline`, `set_bind_group`,
  `draw`, `dispatch_workgroups`, `finish`, `submit` — is recorded into a
  Nupp-owned binary packet and crosses once per submit. JavaScript validates and
  decodes it into WebGPU calls.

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
must justify them. GG-1 compares both candidates with the current Tecs
path, which builds one Tecs-specific frame packet in Nupp and decodes it in
Tecs's Rust renderer. If direct calls do not justify a second code path,
native ships packet replay alone. If only direct calls pass the gate
against the control, native ships direct calls for the frame path and keeps
the replayer for capture, replay and tests. If neither passes, Tecs keeps
its current Rust renderer.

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
(`runtime/wasm/app-runtime.mjs`), so resource creation, release and submit
can otherwise overtake one another across coroutines. Every GPU operation for
one context — create, write, release, packet replay, submit, acquire and present
— is appended to a per-context promise queue in effect-arrival order.
Independent contexts may progress independently. Handles are generation
checked, and releasing a resource only makes its handle unavailable; physical
destruction waits until dependent objects and in-flight submissions have
finished.

For Tecs, the old frame packet disappears only after a native candidate passes
the gate. The replacement may be the Nupp command packet or direct calls. Either way Tecs can delete `framepacket.nupp` (1,345 lines),
`meshpacket.nupp` (271), `viewpacket.nupp` (131) and `packet` (1,549) only
after parity and performance are proved. This is not a zero-crossing renderer.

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
path is additive and may not slow `io.gpu.open()`, kernel dispatch or
synchronization. On this tree that gate has a narrower meaning. Nothing
emits a shader, native `io.gpu.open()` raises
(`src/nupp/runtime/provider/nativegpu.nupp`), and the generated-kernel path
returns with the compiler plan's `gpu-map-kernels` task. Until that task
lands, the gate is that the provider-level compute tests
(`tests/stdlib/io/gpu/gpudevicetest.lua`) and the `gpu-conformance` jobs
stay green, and that a compute-only program loads no graphics module. Once
`gpu-map-kernels` lands, the gate is the benchmark comparison as written.

### Surfaces and windows

The native compute provider (`src/nupp/runtime/provider/gpudevice.nupp`)
opens without a presentation surface. The proposed graphics provider
creates its first surface before selecting the adapter. Keep the
compute entry point available for headless use.

The window provider or application host registers a source. Native
hosts supply platform handles and browsers transfer an offscreen
canvas. That lifetime is part of the registration contract.

The embedding host registers one default surface source. Nupp obtains an affine
lease with `io.gpu.acquireSurfaceSource()`; it returns `nil` when the host supplied
none or while that registration is already leased. The lease is an opaque
`SurfaceSource`, not a raw window handle or selector.
`io.gpu.openGraphicsForSurface(takes source, request)` creates the first surface
before adapter selection and returns one `GraphicsContext`; there is no
`context:surface(handle)` in this scope. The context retains the source until it
is dropped, then releases the lease back to the host registry. The window/canvas
therefore cannot be invalidated underneath wgpu or WebGPU, and recovery can
acquire a fresh lease without retransferring a canvas. `io.gpu.openGraphics(request)`
is the separate headless entry point for offscreen rendering.
If surface or device creation raises, the consumed lease is released during
unwind; a failed open cannot strand the host's only source.

In the browser, the built-in launcher accepts an `OffscreenCanvas`, includes it
in the Worker transfer list, and registers it in the Worker's host registry. A
custom host may register an already-owned `OffscreenCanvas` through the same
host contract. A DOM selector is never accepted in the Worker.

On native, an embedding host such as Tecs keeps its window and display
objects. D-1 below defines the registration that lets the Nupp provider
build a wgpu-native surface from their platform handles without exposing
the handles to checked Nupp code.

The program presents. `SurfaceTexture:present` consumes the acquired
texture, and nothing else presents it. A window driver only requests the
next redraw; it never presents on the program's behalf. The
[window design](window-design.md#frames) and the
[device design](device-surface.md#presentation) say the same.

### The Nupp API surface

The existing compute `Context` remains unchanged. `GraphicsContext is Context`
adds the graphics methods so compute-only `io.gpu.open()` keeps its existing hot
path. `io.gpu.openGraphics(request)` selects a headless graphics device;
`io.gpu.openGraphicsForSurface(takes source, request)` performs the
surface-compatible selection.

#### Seventeen new interfaces

Nine are ordinary context-borrowed handles: `ShaderModule`, `Texture`,
`Sampler`, `BindGroupLayout`, `BindGroup`, `PipelineLayout`, `RenderPipeline`,
`ComputePipeline`, `Surface`. `TextureView` is instead a dependent view that
borrows its source `Texture` or `SurfaceTexture`. `SurfaceSource` is an affine
host token consumed by `openGraphicsForSurface`. `GraphicsContext` extends the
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
io.gpu.openGraphics(request: DeviceRequest) -> affine GraphicsContext
io.gpu.acquireSurfaceSource() -> affine SurfaceSource?
io.gpu.openGraphicsForSurface(takes source: SurfaceSource, request: DeviceRequest)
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
second adapter request. The existing no-argument `io.gpu.open()` retains its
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
context reacquires a source lease from the host registry. Every operation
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

No `PrimitiveTopology` variant appears — every pipeline takes the default
triangle list. No storage-texture access, no query sets, no render bundles.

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
   module creation and entry point selection have to separate — the entry point
   belongs on the pipeline stage, as it does in WebGPU.
3. **Graphics opening is separate from compute opening.** The existing
   `io.gpu.open()` stays unchanged. `openGraphics` is headless;
   `openGraphicsForSurface` creates the surface before requesting its compatible
   adapter. Both return the extended `GraphicsContext`.
4. **Byte buffers.** `Buffer<T>` is typed by `ctype<T>`; index, indirect and
   uniform buffers are frequently untyped bytes. Either `Buffer<uint8>` is
   blessed for this or a byte-buffer form is added.
5. **Public exports.** Publish the graphics interfaces, records and
   enumerations through `io.gpu`. Keep implementation declarations in
   `nupp.gpu.api`, the private module.

The generated-kernel path (`compileGenerated`, `bindKernel`,
`dispatchwords`, `dispatchpacked`) keeps its API, and nothing drives it on
this tree. The WGSL, SPIR-V and kernel emitters are gone, so nothing emits a
shader, and native `io.gpu.open()` raises
(`src/nupp/runtime/provider/nativegpu.nupp`). The path returns with the
compiler plan's `gpu-map-kernels` task. Graphics work does not change its
declarations. That leaves two ways to bind compute: positional slots for
compiler-generated kernels, explicit bind groups for hand-written ones. See
open question 4.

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
   compute entry point is a checked Nupp function lowered to WGSL from the
   evaluator's graph. This is its own phase after `gpu-map-kernels`.

The shared emitter is the one the compiler plan's
[`gpu-map-kernels`](../../../todo/compiler/partial-evaluation-compiler.md#tasks)
task builds. It emits compute entry points first. Vertex and fragment entry
points are the follow-on phase this section names, and they reuse that
emitter and its verifier profile.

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

Keep Tecs's current renderer as the comparison until the viability and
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

The public shape is settled: the embedding host registers one source, Nupp
acquires an affine `SurfaceSource` lease, `openGraphicsForSurface` consumes and
retains it, and the surface exists before adapter selection. Additional surfaces
are out of scope. Browser launch transfers an `OffscreenCanvas`; no Worker
resolves a selector.

**Native forces an ordering.** `tecs/native/rust/winit-host/src/graphics:559-571`
builds an instance carrying a display handle, then `create_surface(window)`,
then requests an adapter with `compatible_surface: Some(&surface)`. The surface
exists before the adapter is chosen. So "open a context, then ask it for a
surface" is not a valid sequence for the first surface — surface creation has
to precede or be part of context creation, and `context:surface(handle)` can
only ever mean an additional surface on an already-compatible adapter. A
platform handle must also outlive the surface built from it, so the native
registration must carry a lifetime obligation instead of handing out an
unretained handle.

**The browser needs launch-protocol work.** The app runs in a Worker, and
`runtime/wasm/browser-entry.mjs` posts its `run` message with no transfer
list; `canvas` does not appear anywhere in `runtime/wasm/*.mjs`. A
canvas selector cannot resolve in a Worker. The HTML model requires
transferring an `OffscreenCanvas` into the Worker on the transfer list. GG-6
adds that documented host contract.

**Native registration is written over wgpu-native's C surface-source
descriptors.** wgpu-native creates a surface from a `WGPUSurfaceDescriptor`
whose chain names one platform source: `WGPUSurfaceSourceMetalLayer`,
`WGPUSurfaceSourceWindowsHWND`, `WGPUSurfaceSourceXlibWindow`,
`WGPUSurfaceSourceXCBWindow` or `WGPUSurfaceSourceWaylandSurface`. Their
layouts are declared as `cdef struct`s in
`src/nupp/runtime/provider/wgpumemory.nupp` beside the existing ones, and
the header layout probe (`tests/fixtures/wgpu/abi.c`) holds them to the
pinned headers. No Rust crate and no `raw-window-handle` type is involved.

The host registers one `NativeSurfaceSourceV1` containing:

- a platform tag and the handle fields of the matching surface-source
  descriptor;
- opaque host userdata plus non-throwing `retain` and `release` callbacks;
  and
- a registration label for diagnostics.

Registration copies the handle fields, retains the userdata once and
returns an opaque registration token. `acquireSurfaceSource` leases that
runtime's registration. `openGraphicsForSurface` fills the surface-source
descriptor from the copied fields, calls `wgpuInstanceCreateSurface`, and
keeps the userdata retained through the surface lifetime. Nupp provider
code holds that lifetime obligation: it releases the userdata only after
the surface is released. Unregister marks the entry unavailable to new
leases; actual release waits for every lease and context to drop. Runtime
teardown performs the same deferred unregister. Registration and first open
occur on the host event thread where the platform requires it.

No platform handle reaches checked Nupp code. The one unsafe claim sits in
the provider: the copied OS handles remain valid while the retained
userdata lives. Tests pair every retain with one release, cover unregister
during an active context, reject an unknown version or platform tag, and
verify that a failed surface or device open releases its lease. GG-1 still
uses an offscreen target; GG-2 and GG-3 remain headless.

**Who opens the window when `nupp run` is the host process is not yet
designed.** An embedding host such as Tecs registers a source it already
owns. A plain `nupp run` program has no host that owns a window, creates
the platform layer (a `CAMetalLayer` on macOS, for one) or runs the
platform event loop. The [window design](window-design.md#platform-driver)
names the provider criteria, and open question 6 records the gap.

#### D-2. Linear values in a module built on borrow-and-release

`io.gpu`'s compute half hands out context-borrowed resources with an explicit
`releaseX`. That remains right for reusable buffers, textures, samplers and
pipelines. It is unsound for encoders, passes, command buffers and acquired
frames: ordinary resources would let checked code finish an encoder twice,
mutate one while a pass is active, or resubmit a spent command buffer.

wgpu already expresses this — `finish` consumes the encoder, an active pass
holds it exclusively — and Nupp has the vocabulary to say so: `takes`,
`exclusive`, `borrows`, affine types. The shape is not in doubt: a pass
exclusively borrows its encoder, pass `finish` consumes the pass and releases
that borrow, encoder `finish` consumes the encoder, `submit` consumes its
command buffers, and `present` or discard consumes the acquired frame.

Decision: use the affine shape. The graphics half is deliberately different
from reusable compute resources because the underlying state machines are
different. Uniform naming is not worth making invalid transitions expressible.

Whether the compute half's `Kernel` and `Binding` should later become affine is
open question 3 and is not part of this work.

### Milestones

GG-1 uses an offscreen target and internal prototypes. D-1 is implemented
in GG-4; D-2 is reflected in GG-3's signatures.

The [todo spec](../../../todo/graphics/graphics-surface/graphics-surface.md#tasks)
schedules GG-1 only. GG-2 to GG-8 get tasks after the GG-1 decision,
because that decision fixes what they build.

- **GG-0.** A host channel exists. `os.host` (`src/os/host.nupp`) lets a
  program send a host request of a kind it named and await the answer, and
  in the browser it moves one binary record batch per frame
  (`src/nupp/runtime/browser/hostwire.nupp`). Nothing answers host requests
  on the VM runtime. Open question 7 asks whether the browser GPU packet is
  a kind on that channel.
- **GG-1.** Measure before choosing the native transport.
  - Pin the fixture: a representative Tecs scene at the Tecs baseline
    commit and its stored command stream, with per-frame encoder commands
    and resource-creation calls counted separately. Add a second, small
    fixture written directly against this API that uses a vertex buffer.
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
- **GG-4.** Implement the D-1 native surface-source registration ABI, then
  `openGraphicsForSurface`, configure, acquire, present/discard and device-loss
  recovery. Native only.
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
  [owned-backend design](../../compiler/single-ir-cfg/nupp-owned-backend.md#design)
  covers ARM64 and x86-64 only.
- **GG-7.** Tecs native adoption: drive the renderer from Nupp over the passing
  GG-1 transport, with SDL3 for window and input. Tecs is switching its
  windowing from winit to SDL3. Delete the old packet only
  after rendering parity and the final native performance gate pass.
- **GG-8.** Tecs browser bring-up, gated on the non-GPU capabilities above
  existing. Blocked with GG-6 on a graph-to-Wasm backend being specified.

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
- Existing native compute benchmarks cover `io.gpu.open()`, generated-kernel
  dispatch and synchronization. They must remain `unchanged` or `improved`
  once `gpu-map-kernels` restores that path; until then the provider-level
  compute tests and `gpu-conformance` stand in, as the native performance
  contract says. Graphics setup may not leak into the headless path.
- Element-exact rendering parity for GG-7. The existing Tecs render tests
  (`drawtests`, `shadowtests`, `culltests`, `lightingtests`,
  `pipelinetests` — 3,568 lines) are the reference for *what* must be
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
  to assert. Use exact comparison for deterministic fixtures — integer formats,
  offscreen targets, compute results, and the culling and binning passes whose
  outputs are indices and counts. Use a documented tolerance, or a perceptual
  comparison, for rendered scenes with filtering, blending and depth. Write the
  tolerance down; an undocumented one silently becomes whatever made the suite
  green.
- A machine with no adapter skips these rather than failing, as the Rust tests
  already do. That means a green local run is not evidence; GG-7 needs a run on
  hardware, and CI's `gpu-linux` and `gpu-windows` jobs are where that happens.
- Native performance runs use the same machine and execute serially. Per
  Gate A of the optimizer roadmap (abandoned; removed),
  parallel runs gave 2-4x wrong numbers.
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
- `nupp fixpoint` where `src/` changes, and the stage-zero rule throughout —
  the provider modules are `src/`, so they use only what the pinned release
  understands.

### Open questions

1. Decided: the packet is a versioned format that can be written to a file
   with its WGSL source and required adapter features. See
   [The packet format](#the-packet-format). Native replay and browser
   replay read the same format.
2. Bind group layouts start unchecked against their shaders, because
   nothing in Nupp parses WGSL. The answer is not reflection. It is the two
   steps under [Shaders](#shaders): typed shader interfaces generate the
   WGSL declarations, the layout entries and the packer from one Nupp
   struct, and later a checked Nupp function is the entry point itself.
   Hand-written WGSL that opts into neither stays unchecked until the
   provider validates the pipeline.
3. Whether the existing compute `Kernel` and `Binding` should become affine.
   Graphics needs affine state transitions now; changing the working generated
   compute surface is a separate compatibility decision.
4. The direction for the two compute binding mechanisms is set. The
   emitter that `gpu-map-kernels` rebuilds targets explicit bind groups and
   per-stage entry points. Positional slots are kept only as a
   compatibility form of the existing compute API
   (`compileGenerated`/`bindKernel`), expressed over the explicit
   mechanism.
5. Whether Tecs's render graph should stay a Tecs concept or whether a general
   pass/target graph belongs beside the GPU surface. Per the scope section above,
   it stays in Tecs — but `tecs/src/tecs/gpu/passes.nupp` is 772 lines of
   declaration-and-validation that any WebGPU program would want, and this is
   the most plausible place for the line to be argued.
6. Who opens the window and creates the platform layer when `nupp run` is
   the host process. D-1 covers a host that already owns a window. Where
   the event loop lives in a plain `nupp run` program, and how it resumes a
   parked program, is not designed. SDL3, which Tecs is switching to for
   windowing, is the first candidate: it opens the window, polls events
   and exposes the native window handles the surface descriptors need.
7. Whether the browser GPU packet is a kind on the `os.host` channel
   instead of a second format with its own promise queue. `os.host`
   already moves one binary record batch per frame and orders it; a GPU
   kind would reuse that ordering, and a separate queue would duplicate it.
8. Whether graphics must wait on `landing-stage-2`. The todo spec's first
   task depends on it. Loosening that dependency is the owner's decision
   and is not made here.

## Implementation

This spec provides design or historical context. Its implementation work is tracked in the owning spec.
