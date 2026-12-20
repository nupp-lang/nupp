// What every fullscreen pass shares: the scene uniform, the graph's sampler,
// and the one triangle a resolve draws.
//
// One triangle rather than two, so no fragment sits on a diagonal seam and the
// vertex shader needs no buffer at all. A pass's declared inputs are bound as
// fragment textures in declaration order starting at binding one, with the
// graph's own nearest clamped sampler at binding zero: a graph target is read
// at the resolution it was written. The backend appends one
// `@group(1) @binding(n) var inputN` line per declared input, so a pass's
// module declares exactly the bindings its pipeline layout provides.

// The scene uniform every pass reads, at group zero binding zero.
//
// One buffer for the whole frame, so a pass that wants the camera, the ambient
// term, the shadow tuning or the bloom tuning binds nothing of its own. The
// same thirty-two floats are declared in `instance.wgsl`, `resolve.wgsl` and
// `cast.wgsl`; WGSL has no include, so the three are one layout written three
// times and they only work while they agree.
struct Scene {
    // Render target size in pixels.
    viewport: vec2<f32>,
    // View center in world units.
    camera: vec2<f32>,
    zoom: f32,
    rotation: f32,
    reserved: vec2<f32>,
    // rgb the light every surface receives before any light entity, and a one
    // when the shadow lane ran this frame.
    ambient: vec4<f32>,
    // World rectangle the light tile grid covers: min xy then max xy. The same
    // rectangle the binning pass used, because a grid the two disagree about
    // puts a light in a tile nothing looks in.
    bounds: vec4<f32>,
    // World to occluder-mask UV, as the four components of a 2x2 in row order.
    // The mask's projection is the camera's own widened by the shadow margin,
    // so it is orthographic too and inverts to exactly this. At up to `steps`
    // samples per light per pixel that is two multiply-adds rather than a 4x4
    // by a vec4 on every one of them.
    maskXform: vec4<f32>,
    // xy the offset that goes with it, z how many steps a march at full
    // attenuation takes, w the world height a full-height occluder stands.
    maskParams: vec4<f32>,
    // x how dark a drop shadow is at full weight, y the longest one may be in
    // world units, z the shadow margin in world units, w the light count.
    shadowParams: vec4<f32>,
    // x threshold, y soft knee, z intensity, w one when bloom ran this frame.
    bloom: vec4<f32>,
}

@group(0) @binding(0) var<uniform> scene: Scene;
@group(1) @binding(0) var passSampler: sampler;

struct FullscreenOutput {
    @builtin(position) position: vec4<f32>,
    @location(0) uv: vec2<f32>,
}

@vertex
fn fullscreenMain(@builtin(vertex_index) vertexIndex: u32) -> FullscreenOutput {
    // A triangle twice the size of the viewport, clipped down to it.
    let uv = vec2<f32>(f32((vertexIndex << 1u) & 2u), f32(vertexIndex & 2u));
    var output: FullscreenOutput;
    output.position = vec4<f32>(uv * vec2<f32>(2.0, -2.0) + vec2<f32>(-1.0, 1.0), 0.0, 1.0);
    output.uv = uv;
    return output;
}

@group(1) @binding(1) var input0: texture_2d<f32>;

@group(2) @binding(0) var meshSampler: sampler;
@group(2) @binding(1) var meshColor: texture_2d<f32>;
// The three fullscreen filters: the occluder blur, the bloom threshold, and the
// bloom blur.
//
// One file and three entry points, because each is a fragment body over one
// declared input and the backend builds a module per pass from the entry it
// names. Each blur runs twice, across and then down, which is nine taps twice
// instead of eighty-one.
//
// Neither blur takes a uniform. The step along the axis is one texel of the
// input, which the shader reads from the texture it was handed, so a pass that
// blurs a half-scale target needs to be told nothing about the frame.

// Normalized nine-tap Gaussian kernel shared by both separable filters. Each
// entry point supplies its own edge policy and sampled channels.
const GAUSSIAN: array<f32, 5> = array<f32, 5>(
    0.2270270,
    0.1945946,
    0.1216216,
    0.0540541,
    0.0162162,
);

fn texelStep(horizontal: bool) -> vec2<f32> {
    let size = vec2<f32>(textureDimensions(input0, 0));
    if (horizontal) {
        return vec2<f32>(1.0 / max(size.x, 1.0), 0.0);
    }
    return vec2<f32>(0.0, 1.0 / max(size.y, 1.0));
}

// One axis of a separable blur over the occluder mask.
//
// What it buys is a soft edge on every shadow in the scene for two fullscreen
// passes rather than for anything per light: the raymarch samples the blurred
// mask, so the softness costs the march nothing at all.
//
// Only the height is blurred. The marker channel is taken from the center tap
// and passed through, because it is what tells the march an occluder from the
// halo this spreads around one, and a blurred marker would make every silhouette
// grow a skirt of shadow it does not cast.
fn occluderBlur(uv: vec2<f32>, horizontal: bool) -> vec4<f32> {
    let step = texelStep(horizontal);
    let center = textureSample(input0, passSampler, uv);
    var height = center.r * GAUSSIAN[0];
    for (var tap = 1; tap < 5; tap = tap + 1) {
        let offset = step * f32(tap);
        height = height + textureSample(input0, passSampler, uv + offset).r * GAUSSIAN[tap];
        height = height + textureSample(input0, passSampler, uv - offset).r * GAUSSIAN[tap];
    }
    return vec4<f32>(height, center.g, 0.0, 1.0);
}

@fragment
fn occluderBlurXMain(input: FullscreenOutput) -> @location(0) vec4<f32> {
    return occluderBlur(input.uv, true);
}

@fragment
fn occluderBlurYMain(input: FullscreenOutput) -> @location(0) vec4<f32> {
    return occluderBlur(input.uv, false);
}

// Extracts a soft brightness threshold from the resolved scene. Bloom runs on
// the lit target rather than on the composited one, so the forward pass's
// blended content and anything a game composites afterwards stay crisp.
@fragment
fn bloomExtractMain(input: FullscreenOutput) -> @location(0) vec4<f32> {
    let foreground = textureSample(input0, passSampler, input.uv); let background = textureSample(meshColor, meshSampler, input.uv); let color = foreground.rgb * foreground.a + background.rgb * (1.0 - foreground.a);
    let brightness = max(max(color.r, color.g), color.b);
    let knee = max(scene.bloom.y, 1e-4);
    var soft = clamp(brightness - scene.bloom.x + knee, 0.0, 2.0 * knee);
    soft = soft * soft / (4.0 * knee + 1e-4);
    let contribution = max(brightness - scene.bloom.x, soft) / max(brightness, 1e-4);
    return vec4<f32>(color * contribution * scene.bloom.z, 1.0);
}

fn bloomBlur(uv: vec2<f32>, horizontal: bool) -> vec4<f32> {
    let step = texelStep(horizontal);
    var color = textureSample(input0, passSampler, uv).rgb * GAUSSIAN[0];
    for (var tap = 1; tap < 5; tap = tap + 1) {
        let offset = step * f32(tap);
        color = color + textureSample(input0, passSampler, uv + offset).rgb * GAUSSIAN[tap];
        color = color + textureSample(input0, passSampler, uv - offset).rgb * GAUSSIAN[tap];
    }
    return vec4<f32>(color, 1.0);
}

@fragment
fn bloomBlurXMain(input: FullscreenOutput) -> @location(0) vec4<f32> {
    return bloomBlur(input.uv, true);
}

@fragment
fn bloomBlurYMain(input: FullscreenOutput) -> @location(0) vec4<f32> {
    return bloomBlur(input.uv, false);
}
