---
repo: nupp
category: Graphics
---

# GPU graphics surface

## Design

Status: proposed; ready for GG-0 and GG-1. GG-1 is the viability gate before
production graphics work.

Date: 2026-09-20

Source baseline: Nupp `3182575387693a9ab2145404247a459a7df11d63`,
Tecs `282df34a181e18b45eef17aadd3c3c2e6b9a1f90`

Current source basis: [the core compute provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/provider/wgpu.nupp) uses checked calls to pinned wgpu-native. Graphics and presentation remain proposed. Use native core measurements for the viability gate and check the currently pinned Tecs control.

Relationship to other plans:

- GPU fusion and residency (removed 2026-11-13; it built on the AOT
  backend that `core-dev` deleted; see Git history) evolved the *compute*
  path into a planner. This plan adds a *graphics* path beside it. They share
  the device, the buffer type and the provider selection, and nothing else.
  Neither blocks the other.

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

Tecs provides the first measured frame. Its prototype used storage
buffers for vertex data, so vertex layout descriptors can wait for a
consumer. Count live commands and resource creation before freezing
the public shape. Keep the native compute route headless and measure
it after adding graphics.

### Transport is provider-specific

This is the finding that shapes the design, and it is not visible from the API
surface.

Every browser GPU operation today is a JSON effect through the suspension
channel: `response.await("gpu", {operation = "runtime-create-buffer", ...})` at
`src/nupp/runtime/browser/webgpu/internal.nupp:201`, and the same shape at
`:237`, `:315`, `:343`, `:357`. The effects layer states the contract at
`src/nupp/runtime/browser/effects.g.nupp:4`: "Browser effects cross the one
yieldable Lua/Wasm boundary as JSON."

Bulk data already avoids JSON — uploads take a linear-memory lease
(`:309-323`) — but every *call* is a round trip with a park. A render frame
with ten passes and a handful of pipeline and bind-group changes each is on the
order of a hundred crossings; at 60Hz that is thousands of JSON round trips per
second through a yield boundary. Per-call WebGPU over the current effect
channel will not hold a frame rate.

The public `CommandEncoder` model is portable; its transport is deliberately
not. WebGPU is record-then-submit, but forcing both providers through the same
byte encoding would add encode, decode and handle-lookup work to native before
it had earned its place.

The browser provider therefore splits the surface as follows:

- **Resource creation** — buffers, textures, samplers, shader modules, bind
  group layouts, bind groups, pipelines — stays per-call. It happens at load
  time and on graph changes, not per frame. The existing effect channel is fine
  for it.
- **Command recording** — `begin_render_pass`, `set_pipeline`, `set_bind_group`,
  `draw`, `dispatch_workgroups`, `finish`, `submit` — is recorded into a
  Nupp-owned binary packet and crosses once per submit. JavaScript validates and
  decodes it into WebGPU calls.

Native starts with two measured prototypes, not a predetermined transport:

- **Direct builder ABI.** The native provider owns the wgpu encoder and pass
  state; Nupp methods make narrow ABI calls that mutate it without building or
  decoding an intermediate packet.
- **Binary packet.** Nupp records the same compact packet the browser needs;
  native validates and replays it once per submit.

GG-1 compares both with the current Tecs path, which already builds one
Tecs-specific frame packet in Nupp and decodes it in Rust. The cheaper native
route wins only if the full frame is unchanged or faster under the native
performance gate below. If neither does, Tecs keeps its current Rust renderer;
the browser packet is not imposed on native for architectural symmetry.

On the browser, ordering is part of correctness. `handleBrowserEffects`
currently dispatches one yielded batch through `Promise.all`
(`runtime/wasm/app-runtime.mjs:638`), so resource creation, release and submit
can otherwise overtake one another across coroutines. Every GPU operation for
one context — create, write, release, packet replay, submit, acquire and present
— is appended to a per-context promise queue in effect-arrival order.
Independent contexts may progress independently. Handles are generation
checked, and releasing a resource only makes its handle unavailable; physical
destruction waits until dependent objects and in-flight submissions have
finished.

For Tecs, the old frame packet disappears only after a native candidate passes
the gate. The replacement may be a generic Nupp command packet or direct ABI
calls. Either way Tecs can delete `framepacket.nupp` (1,345 lines),
`meshpacket.nupp` (271), `viewpacket.nupp` (131) and `packet.rs` (1,549) only
after parity and performance are proved. This is not a zero-crossing renderer.

### Native performance contract

Native performance is a hard constraint, not a benchmark deferred until the
port is complete. The baseline is the Tecs Rust renderer at the source commit
named above, including its existing Nupp frame-packet build and one Nupp-to-Rust
crossing. GG-1 uses the same representative scenes, warmed resources and
pipelines, adapter, build mode and machine for three native paths:

1. the current Tecs packet and Rust renderer;
2. the Nupp graphics API over a direct native builder ABI;
3. the Nupp graphics API over binary packet encode, validation and replay.

The co-primary metrics are CPU frame time from Tecs frame construction through
`queue.submit` and steady-state presented frame time. GPU timestamps and queue
completion are recorded separately so changed queue depth cannot disguise cost
on either processor. Report command-build, boundary, decode/replay and submit
time separately, plus allocations, bytes encoded, ABI crossings, command count
and queue submissions per frame. Both primary metrics must pass.

Runs are warmed, serialized and interleaved. Before the comparison, declare a
practical equivalence margin from the product tolerance, capped at 1%; pilot
noise determines the sample count, not the margin. Exact equality cannot be
proved with noisy timings, so "no performance hit" means an `unchanged` or
`improved` duration verdict inside that narrow declared bound, no increase in
steady-state allocations, and no additional queue submission. `Inconclusive`
is not a pass. A statistically detected regression of any size, or an interval
that permits more than the margin, rejects the candidate.

GG-7 may start only with a passing transport. The same gate is rerun after the
complete port because the prototype cannot represent all core-side engine
work. A failed gate retains the existing renderer until a passing transport
is available. Existing native compute
benchmarks also remain unchanged, since the graphics path is additive and may
not slow `io.gpu.open()`, kernel dispatch or synchronization.

### Surfaces and windows

The [current native compute provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/provider/wgpu.nupp)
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

On native, Tecs retains its `Arc<Window>` and owned display handle. D-1 below
defines the runtime-scoped host registration ABI that lets `nupp-native-gpu`
use their raw platform handles without exposing them to Nupp or passing Rust
wgpu objects across a binary boundary.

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
                setIndexBuffer, setViewport, draw, drawIndirect,
                drawIndexedIndirect, finish(takes self)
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
`tecs/native/rust/winit-host/src/graphics.rs:1928`: suboptimal draws and flags a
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

#### Adapter capabilities and device requests

Both graphics open functions take a public `DeviceRequest`. Tecs requests
`INDIRECT_FIRST_INSTANCE`, `TEXTURE_COMPRESSION_BC`, `TEXTURE_BINDING_ARRAY`
and `SAMPLED_TEXTURE_AND_STORAGE_BUFFER_ARRAY_NON_UNIFORM_INDEXING`, plus
raised `max_storage_buffer_binding_size`, `max_buffer_size`,
`max_binding_array_elements_per_shader_stage` and
`max_storage_buffers_per_shader_stage`
(`tecs/native/rust/winit-host/src/graphics.rs:573`).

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
wgpu/naga or WebGPU `getCompilationInfo()`. Browser pipeline creation uses the
asynchronous validation path; native and browser both use error scopes so an
authored error is attributed to the call that caused it.

Backends never invoke Nupp from a driver callback. They record uncaptured errors
and device loss in a context-owned queue. Every public GPU boundary drains
the oldest pending error before doing more work, and `pollError()` exposes the
same queue for an application that wants an explicit frame boundary. Device
loss changes the context to a terminal `lost` state carrying reason and message;
all operations except `status`, `pollError`, `driver`, `capabilities` and `drop`
then raise. Recovery means dropping the context and reopening it; a surface
context reacquires a source lease from the host registry. Handles from the lost
generation cannot be reused.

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

No vertex buffer layout types: all ten Tecs render pipelines declare
`buffers: &[]` and pull geometry from storage buffers.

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
| `TextureSampleType` | `Float`, `Depth` |
| `SamplerBindingType` | `Filtering`, `NonFiltering`, `Comparison` |
| `BufferBindingType` | `Uniform`, `Storage` |

No `PrimitiveTopology` variant appears — every pipeline takes the default
triangle list. No storage-texture access, no query sets, no render bundles.

Ship the complete WebGPU enumerations anyway. They are a closed standard set
and a hand-picked subset means revisiting this list for every new consumer.
What the measured column decides is the *validation* burden: these are the
values that must be exercised.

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

The generated-kernel path — `compileGenerated`, `bindKernel`, `dispatchWords`,
`dispatchPacked` — is untouched and keeps working. That does leave two ways to
run compute: positional slots for compiler-generated kernels, explicit bind
groups for hand-written ones. See the open questions.

### Browser embedding

The page owns the canvas, input and audio. The worker receives an
offscreen surface and a bounded transport for host effects. Preserve
resource generations and command ordering across the bridge.
Keep Tecs-specific event and asset policy in Tecs.

### Provider work and Tecs adoption

Keep Tecs's current renderer as the comparison until the viability and
behavior gates pass. Record the Tecs revision, command count, CPU frame
time and memory. Retain the shader and scene controls.

On native, extend the
[pinned wgpu-native provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/provider/wgpu.nupp)
through checked bindings. Keep graphics handle, surface and command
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

**Native forces an ordering.** `tecs/native/rust/winit-host/src/graphics.rs:559-571`
builds an instance carrying a display handle, then `create_surface(window)`,
then requests an adapter with `compatible_surface: Some(&surface)`. The surface
exists before the adapter is chosen. So "open a context, then ask it for a
surface" is not a valid sequence for the first surface — surface creation has
to precede or be part of context creation, and `context:surface(handle)` can
only ever mean an additional surface on an already-compatible adapter. wgpu
also retains the window source, and an unsafe raw handle must outlive the
surface, so the native registration ABI must carry a lifetime obligation rather
than returning an unretained raw handle.

**The browser needs launch-protocol work.** The app runs in a Worker, and
`runtime/wasm/browser-entry.mjs:25` posts `{id, type: "run", manifest}` with no
transfer list; `canvas` does not appear anywhere in `runtime/wasm/*.mjs`. A
canvas selector cannot resolve in a Worker. The HTML model requires
transferring an `OffscreenCanvas` into the Worker on the transfer list. GG-6
adds that documented host contract.

**Native registration is a runtime-scoped, versioned host ABI.** The host
registers one `NativeSurfaceSourceV1` containing:

- a tagged Nupp-owned representation of the platform window and display handles
  needed on AppKit, Win32, X11/XCB or Wayland;
- opaque host userdata plus non-throwing `retain` and `release` callbacks; and
- a registration label for diagnostics.

Registration copies the tagged handle payload, retains the userdata once and
returns an opaque registration token. `acquireSurfaceSource` leases that
runtime's registration. `openGraphicsForSurface` translates the copied payload
to `raw-window-handle` inside `nupp-native-gpu`, creates the surface with wgpu's
unsafe raw-handle entry point, and keeps the userdata retained through the
surface lifetime. Unregister marks the entry unavailable to new leases; actual
release waits for every lease and context to drop. Runtime teardown performs
the same deferred unregister. Registration and first open occur on the host
event thread where the platform requires it.

No Rust `Window`, `Arc`, wgpu object or raw-window-handle enum crosses the C ABI.
The only unsafe claim is localized in `nupp-native-gpu`: the copied OS handles
remain valid while the retained userdata lives. Tests pair every retain with one
release, cover unregister during an active context, reject an unknown ABI
version or platform tag, and verify that a failed surface/device open releases
its lease. GG-1 still uses an offscreen target; GG-2 and GG-3 remain headless.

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

GG-1 uses an offscreen target and an internal prototype builder. D-1 is
implemented in GG-4; D-2 is reflected in GG-3's signatures.

- **GG-0.** *Superseded by host channel (removed; see Git history) HC-2, which also
  generalizes it to native hosts.* Public browser effect channel: a supported way for a program to
  send a host effect of a kind it named and await the reply, replacing the
  `@!internal` `response.await`. Independent of everything below, useful on its
  own, and the prerequisite for Tecs owning its canvas, input and audio without
  Nupp growing any of them.
- **GG-1.** Measure before choosing the native transport.
  - Instrument a representative Tecs frame and count actual per-frame encoder
    commands and resource-creation calls separately.
  - In one throwaway harness, run the current Tecs renderer, a Nupp direct
    native builder ABI, and a Nupp binary-packet native replay against the same
    offscreen target. Apply the native performance contract above; record the
    raw samples, verdict, equivalence margin and deterministic counters here.
  - Exercise the same packet through a browser JavaScript decoder to establish
    its independent browser viability. Browser performance cannot make a
    failing native packet acceptable.

  The packet prototype carries what a real one would: bounds and alignment
  checks, schema/build identity, generation-checked handles, resource pinning,
  and decode errors naming the offending record. The direct prototype includes
  validation and handle lookup too; comparing an unsafe fast sketch with a
  checked packet would answer the wrong question.

  This milestone can conclude that the plan is not viable, and it is the
  cheapest place to learn that.
- **GG-2.** Native graphics resources: textures, samplers, bind groups and
  layouts, pipeline layouts, shader modules, render and compute pipelines.
  Add device negotiation, normalized validation/shader errors, dependency
  retention and generation-checked registries. Extend the compute ABI without
  changing the no-argument compute `open()` path.
- **GG-3.** Command encoding over the native transport selected by GG-1:
  render and compute passes, draws including indirect, viewport, copies,
  affine transitions, submit and in-flight resource pins. Do not implement both
  production transports merely because both were prototyped.
- **GG-4.** Implement the D-1 native surface-source registration ABI, then
  `openGraphicsForSurface`, configure, acquire, present/discard and device-loss
  recovery. Native only.
- **GG-5.** Public shader path: re-export `ArtifactSet` from the `io.gpu`
  facade so hand-written WGSL is a supported input rather than an internal
  detail (`src/nupp/gpu/api.nupp` is `@!internal` today, and
  `src/io/gpu/init.nupp` calls shader source a compiler detail). Small,
  independently useful, and a prerequisite for Tecs authoring its own shaders
  through Nupp.
- **GG-6.** Browser provider raised to match: `OffscreenCanvas` launch and
  registration, per-context ordered GPU effect queue, binary command-packet
  validation/replay, dependency pins, error scopes and device-loss state.
- **GG-7.** Tecs native adoption: drive the renderer from Nupp over the passing
  GG-1 transport and keep winit for window and input. Delete the old packet only
  after rendering parity and the final native performance gate pass.
- **GG-8.** Tecs browser bring-up, gated on the non-GPU capabilities above
  existing.

GG-0 stands alone. GG-1 is a cross-provider prototype. GG-2 through GG-5 are
native-only and deliver a usable graphics API by themselves; GG-6 makes it a
complete browser platform mirror.
Stopping after GG-5, or after GG-6 without the Tecs milestones, leaves
something coherent rather than half a bridge.

### Verification

- GG-1's native comparison is the first gate and the completed GG-7 renderer
  reruns it as the final gate. Record workload, machine, raw samples,
  equivalence margin, verdicts, allocations, bytes, ABI crossings, command
  counts and queue submissions in this file. `Unchanged` or `improved` is
  required; `inconclusive` and `regressed` both stop native adoption.
- Existing native compute benchmarks cover `io.gpu.open()`, generated-kernel
  dispatch and synchronization. They must remain `unchanged` or `improved`;
  graphics setup may not leak into the headless path.
- Element-exact rendering parity for GG-7. The existing Tecs render tests
  (`drawtests.rs`, `shadowtests.rs`, `culltests.rs`, `lightingtests.rs`,
  `pipelinetests.rs` — 3,568 lines) are the reference for *what* must be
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

1. Whether the browser command-packet format is versioned and stable, or an
   internal detail both sides of one build agree on. Internal is simpler and
   correct for a single repository; versioned is required the moment a Nupp
   program targets a runtime it was not built with. If GG-1 selects packet
   replay on native, it uses the same answer rather than a second format.
2. Whether bind group layouts should be inferred from shader reflection rather
   than declared. Nothing in Nupp parses WGSL — `wgslemit.nupp` only emits it —
   so declarations start unchecked against their shaders. naga is already a
   dependency of the native gpu crate and could supply reflection; the browser
   has no equivalent, which makes this asymmetric.
3. Whether the existing compute `Kernel` and `Binding` should become affine.
   Graphics needs affine state transitions now; changing the working generated
   compute surface is a separate compatibility decision.
4. Whether the two compute paths should be reconciled. After this work,
   `compileGenerated`/`bindKernel` binds positionally for compiler-generated
   kernels while `computePipeline` binds through explicit bind groups. The
   generated path could in principle be re-expressed over the explicit one,
   leaving one mechanism; whether that is worth disturbing a working path is a
   separate question from whether both should exist.
5. Whether Tecs's render graph should stay a Tecs concept or whether a general
   pass/target graph belongs beside the GPU surface. Per the scope section above,
   it stays in Tecs — but `tecs/src/tecs/gpu/passes.nupp` is 772 lines of
   declaration-and-validation that any WebGPU program would want, and this is
   the most plausible place for the line to be argued.

## Implementation

This spec provides design or historical context. Its implementation work is tracked in the owning spec.
