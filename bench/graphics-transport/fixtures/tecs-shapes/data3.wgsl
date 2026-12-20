// The contract a material implements.
//
// A material decides what color a fragment is and whether the fragment exists
// at all. It does not decide where the geometry is: that is the instance's
// transform, which is the same for every material, which is why they can all
// share one cull, one compaction and one draw.

struct MaterialInput {
    // Position within the quad, -0.5 to 0.5 on both axes. A distance field is
    // evaluated against this.
    local: vec2<f32>,
    // Image coordinates, for a material that samples.
    uv: vec2<f32>,
    // The instance's tint.
    color: vec4<f32>,
    // The instance's material parameter, 0 to 1. What it means is the
    // material's business; a rounded rectangle reads it as a corner radius.
    param: f32,
    // Whether the fragment reaches a pass that blends it, which is the forward
    // pass and no other. A material that resolves an edge by discarding,
    // because replace cannot hold partial coverage, keeps the edge in alpha
    // instead when this is set.
    blended: bool,
}

struct MaterialOutput {
    albedo: vec4<f32>,
    // Which way the surface faces, in the quad's own space: X and Y along the
    // quad's own axes and +Z out of it, towards the viewer. The fragment shader
    // turns it by the instance's rotation, so a material says what its shape
    // means and never what the entity is doing with it.
    //
    // Flat is the honest default. A 2D sprite genuinely has no normal: it is a
    // picture of a surface rather than a surface, and inventing a curve for it
    // would light every sprite as though it bulged towards the viewer. So a
    // material claims a shape only where its own silhouette is one: a circle is
    // a dome because a circle is what a dome looks like, and a rectangle is
    // flat because a rectangle is what a wall looks like.
    normal: vec3<f32>,
    // Surface properties the lighting resolve reads: red is ambient occlusion,
    // green is roughness, blue is metallic, and alpha is reserved. The neutral
    // default is fully unoccluded, medium roughness and non-metallic.
    orm: vec4<f32>,
    // Zero leaves the fragment out of the lighting pass entirely, so it draws
    // at its own color. Whether a thing takes light is what it is rather than
    // where it is, so the material answers here.
    lit: f32,
    // Light the surface gives off rather than receives: rgb its color, alpha
    // how much of it. The resolve adds the product on top of whatever lighting
    // produced, so it survives darkness and a shadow both.
    //
    // A color and a strength rather than one premultiplied color, because the
    // attachment is eight bits a channel: premultiplying a dim warm glow
    // quantises its hue away.
    emission: vec4<f32>,
    // At or below zero the fragment is discarded. Coverage rather than alpha
    // because the G-buffer pass writes with replace rather than blend, so a
    // partly covered fragment would overwrite what is behind it instead of
    // blending into it.
    coverage: f32,
}

// What a material starts from, so a field it never mentions has a value.
//
// Every material begins here rather than declaring a bare `MaterialOutput`,
// which is what lets the contract grow a field without every material in every
// root having to learn about it on the same day.
fn materialDefaults() -> MaterialOutput {
    var result: MaterialOutput;
    result.albedo = vec4<f32>(1.0);
    result.normal = vec3<f32>(0.0, 0.0, 1.0);
    result.orm = vec4<f32>(1.0, 0.5, 0.0, 1.0);
    result.lit = 1.0;
    result.emission = vec4<f32>(0.0);
    result.coverage = 1.0;
    return result;
}

// The normal of a dome over a flat field, from how far out the fragment is.
//
// `rim` is the fragment's position across the shape's own radius, zero at the
// middle and unit length at the silhouette, so a circle passes its local
// coordinate doubled and an ellipse divides by its two radii. What comes back
// is already unit length: the height is the leg that makes it so, which is also
// what makes the surface a hemisphere rather than a cone.
fn domeNormal(rim: vec2<f32>) -> vec3<f32> {
    return vec3<f32>(rim, sqrt(max(1.0 - dot(rim, rim), 0.0)));
}

// Signed distance to a rounded box, negative inside. Here rather than in each
// material that wants it, since a rectangle, a circle and a capsule are the
// same function at different radii.
fn sdRoundedBox(p: vec2<f32>, extent: vec2<f32>, radius: f32) -> f32 {
    let q = abs(p) - extent + radius;
    return length(max(q, vec2<f32>(0.0))) + min(max(q.x, q.y), 0.0) - radius;
}

@group(1) @binding(0) var image: texture_2d<f32>;
@group(1) @binding(1) var imageSampler: sampler;

@group(1) @binding(2) var normalMap: texture_2d<f32>;
@group(1) @binding(3) var emissionMap: texture_2d<f32>;
@group(1) @binding(4) var ormMap: texture_2d<f32>;

// Generated from the material roots. Do not edit.

// textured (id 0)
// The default: the quad, sampled from its image.
//
// An entity with no `Sprite` still lands here and samples the white fallback,
// so textured and untextured geometry share one path.

fn material_textured(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    let texel = textureSample(image, imageSampler, frag.uv);
    result.albedo = texel * frag.color;
    result.normal = normalize(textureSample(normalMap, imageSampler, frag.uv).rgb * 2.0 - vec3<f32>(1.0));
    result.orm = textureSample(ormMap, imageSampler, frag.uv);
    result.emission = textureSample(emissionMap, imageSampler, frag.uv);

    // Membership is the texture's silhouette, not the quad's. This pass writes
    // depth, so a fragment that survives rejects whatever is behind it: a
    // cut-out sprite that covered its whole quad would hide the scene inside
    // its bounding rectangle as well as painting it.
    //
    // Tested on the texel's own alpha rather than on the product, so the tint
    // stays a color: an entity with no `Sprite` samples the opaque white
    // fallback and draws whatever its tint alpha is.
    //
    // Half is the threshold wherever coverage is a yes or no. A pass that
    // writes with replace lands a texel kept at low alpha at full strength as a
    // dark fringe, and one dropped at high alpha eats into the silhouette, so
    // the halfway point is the split that puts the edge where the artwork drew
    // it.
    //
    // The forward pass blends, so there is nothing to split there: a texel is
    // part of the shape wherever the artwork put any ink at all, and how much
    // of it lands is the alpha above. That is the whole difference between a
    // smoke puff drawn at a third alpha throughout and the same puff vanishing
    // because every texel of it fell below the cut.
    result.coverage = select(texel.a - 0.5, texel.a, frag.blended);
    result.lit = 1.0;
    return result;
}

// capsule (id 1)
// A stadium: a bar the full width of the quad, with semicircular caps. `param`
// is its thickness as a fraction of the quad's height, so at one the caps meet
// and it is a circle. Rotation stands it on end.

fn material_capsule(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    result.albedo = textureSample(image, imageSampler, frag.uv) * frag.color;

    // Distance to the segment the caps are centered on. Folding X collapses the
    // two caps into one and leaves the flat middle at zero, so a single length
    // covers all three parts of the shape.
    let radius = 0.5 * frag.param;
    let offset = vec2<f32>(max(abs(frag.local.x) - (0.5 - radius), 0.0), frag.local.y);
    result.coverage = radius - length(offset);

    // A cylinder with hemispherical caps, which is the capsule's silhouette
    // swept about its own segment. The fold that collapsed the two caps threw
    // the sign of X away and the normal needs it back, since a normal is a
    // direction rather than a distance: without it both caps would face the
    // same way and one of them would light from behind.
    let rim = vec2<f32>(sign(frag.local.x) * offset.x, offset.y) / max(radius, 1e-6);
    result.normal = domeNormal(rim);

    result.lit = 1.0;
    return result;
}

// circle (id 2)
// A circle inscribed in the quad.
//
// Evaluated rather than sampled, so it stays a circle at any scale instead of
// becoming a texture that pixelates, and costs no atlas space.

fn material_circle(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    result.albedo = textureSample(image, imageSampler, frag.uv) * frag.color;
    result.coverage = -(length(frag.local) - 0.5);
    // A dome, because a filled circle is what a dome looks like from directly
    // above and a flat disc under a moving light reads as a hole rather than as
    // a ball. The local coordinate runs to a half at the silhouette, so
    // doubling it is the fraction of the radius.
    result.normal = domeNormal(frag.local * 2.0);
    result.lit = 1.0;
    return result;
}

// ellipse (id 3)
// An ellipse filling the quad's width. `param` is its height as a fraction of
// the quad's, so one is the quad's full extent and a non-square scale then
// draws a genuine ellipse rather than a squashed disc.
//
// A circle already stretches with the quad, so a shape that only did that would
// be the circle under another name. The parameter is what this adds: an entity
// scaled evenly, which is most of them, can still be an ellipse, and tweening
// the parameter squashes it without touching the transform.

// Signed distance to an axis-aligned ellipse, negative inside. The implicit
// form divided by its own gradient, which puts the zero exactly on the curve
// and makes the falloff a distance rather than a ratio, so an edge is the same
// width at any size. The exact distance is a quartic root and this is within a
// fraction of a pixel of it everywhere the edge is.
fn ellipseDistance(point: vec2<f32>, radii: vec2<f32>) -> f32 {
    let scaled = length(point / radii);
    let gradient = length(point / (radii * radii));
    return (scaled - 1.0) * scaled / max(gradient, 1e-6);
}

fn material_ellipse(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    result.albedo = textureSample(image, imageSampler, frag.uv) * frag.color;
    // A height of exactly zero divides by it, and the result compares false
    // against the discard, so the quad would fill rather than empty. Held at a
    // hairline instead, which is what a vanishing ellipse should look like.
    let radii = vec2<f32>(0.5, max(0.5 * frag.param, 1e-4));
    result.coverage = -ellipseDistance(frag.local, radii);
    // The circle's dome, squashed the way the silhouette is: dividing by the
    // two radii puts the rim at unit length on both axes, so a wide flat
    // ellipse domes gently across and steeply up rather than bulging into a
    // sphere that its own outline does not describe.
    result.normal = domeNormal(frag.local / radii);
    result.lit = 1.0;
    return result;
}

// emissive (id 4)
// The quad, giving off its own color rather than only reflecting light.
//
// The lighting resolve adds emission on top of whatever the lighting produced,
// past the ambient, past every light and past the drop shadow, so a surface that
// emits is as bright in the dark as it is under a lamp. That is the whole of
// what makes a glowing sign a sign, and nothing else in the material set can
// produce it: every other material leaves the emission attachment at zero.
//
// `param` is how much it gives off, from nothing at zero to its full color at
// one. It is separate from the albedo, which stays what the surface looks like
// when a light falls on it: a lamp's glass is grey and glows warm.

fn material_emissive(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    let texel = textureSample(image, imageSampler, frag.uv);
    result.albedo = texel * frag.color;
    result.emission = vec4<f32>(result.albedo.rgb, frag.param);
    result.coverage = select(texel.a - 0.5, texel.a, frag.blended);
    return result;
}

// frame (id 5)
// The quad's outline: a rectangle with a rectangular hole. `param` is the
// border's thickness as a fraction of the quad's half extent, so at one it is
// solid.
//
// The rectangle's answer to the ring, and what a panel edge, a selection box or
// a health bar's surround is. Drawing one as four quads costs four entities and
// puts a seam at each corner.

fn material_frame(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    result.albedo = textureSample(image, imageSampler, frag.uv) * frag.color;

    let thickness = 0.5 * frag.param;
    let outer = sdRoundedBox(frag.local, vec2<f32>(0.5), 0.0);
    let inner = sdRoundedBox(frag.local, vec2<f32>(0.5 - thickness), 0.0);
    // Inside the quad and outside the hole, which is the nearer of the two
    // boundaries once the hole's distance is turned inside out.
    result.coverage = min(-outer, inner);

    result.lit = 1.0;
    return result;
}

// glyph (id 6)
// A glyph from a single-channel signed distance field.

// Bilinear reconstruction, done here because the shared sampler may read
// nearest, so the field reconstructs its alpha rather than trusting the filter.
fn glyphField(coordinate: vec2<f32>) -> f32 {
    let size = vec2<f32>(textureDimensions(image, 0));
    let texel = coordinate * size - vec2<f32>(0.5);
    let base = floor(texel);
    let fraction = texel - base;
    let origin = (base + vec2<f32>(0.5)) / size;
    let stride = vec2<f32>(1.0) / size;

    let a = textureSampleLevel(image, imageSampler, origin, 0.0).a;
    let b = textureSampleLevel(image, imageSampler, vec2<f32>(origin.x + stride.x, origin.y), 0.0).a;
    let c = textureSampleLevel(image, imageSampler, vec2<f32>(origin.x, origin.y + stride.y), 0.0).a;
    let d = textureSampleLevel(image, imageSampler, origin + stride, 0.0).a;
    return mix(mix(a, b, fraction.x), mix(c, d, fraction.x), fraction.y);
}

fn material_glyph(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();

    let inside = glyphField(frag.uv) - 0.5;

    // Derivatives make the transition one screen pixel wide at every scale.
    let width = max(fwidth(inside), 1.0 / 255.0);
    let edge = smoothstep(-width, width, inside);
    result.albedo = vec4<f32>(frag.color.rgb, frag.color.a * edge);
    result.coverage = inside;
    // Text draws at its own color. A caption that a scene's lights happen to
    // leave in the dark reads as broken rather than as unlit, and text is
    // written to be read. A label that should take the light is a material of
    // its own, which is what `materials.addRoot` is for.
    result.lit = 0.0;
    return result;
}

// glyphalpha (id 7)
// A directly rasterized grayscale glyph.

// The shared image sampler may read nearest. Reconstruct the coverage here so a
// hinted glyph retains its antialiased edge without growing a second sampler.
fn alphaGlyphCoverage(coordinate: vec2<f32>) -> f32 {
    let size = vec2<f32>(textureDimensions(image, 0));
    let texel = coordinate * size - vec2<f32>(0.5);
    let base = floor(texel);
    let fraction = texel - base;
    let origin = (base + vec2<f32>(0.5)) / size;
    let stride = vec2<f32>(1.0) / size;

    let a = textureSampleLevel(image, imageSampler, origin, 0.0).a;
    let b = textureSampleLevel(image, imageSampler, vec2<f32>(origin.x + stride.x, origin.y), 0.0).a;
    let c = textureSampleLevel(image, imageSampler, vec2<f32>(origin.x, origin.y + stride.y), 0.0).a;
    let d = textureSampleLevel(image, imageSampler, origin + stride, 0.0).a;
    return mix(mix(a, b, fraction.x), mix(c, d, fraction.x), fraction.y);
}

fn material_glyphalpha(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    let coverage = alphaGlyphCoverage(frag.uv);
    result.albedo = vec4<f32>(frag.color.rgb, frag.color.a * coverage);
    result.coverage = coverage;
    result.lit = 0.0;
    return result;
}

// line (id 8)
// A thick line with round caps, drawn along the quad's diagonal. `param` is its
// thickness as a fraction of the quad.
//
// The diagonal rather than an axis, because that is what makes a line an
// entity: place it at the midpoint of the two points it joins and scale it by
// their signed difference, and it draws the segment between them. A negative
// scale mirrors the quad, which takes the diagonal with it, so either direction
// works without the material knowing which.
//
// The caps are pulled in by their own radius so a thick line stays inside its
// quad instead of being cut off at the corner.

// Half the quad's diagonal, which is also the unit vector along it.
const LINE_DIAGONAL: f32 = 0.7071068;

fn material_line(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    result.albedo = textureSample(image, imageSampler, frag.uv) * frag.color;

    let radius = 0.5 * frag.param;
    let end = vec2<f32>(LINE_DIAGONAL) * max(LINE_DIAGONAL - radius, 0.0);
    // The segment runs from -end to +end, so one clamp covers both halves.
    let along = clamp(dot(frag.local, end) / max(dot(end, end), 1e-6), -1.0, 1.0);
    result.coverage = radius - length(frag.local - end * along);

    result.lit = 1.0;
    return result;
}

// pie (id 9)
// A wedge of a circle, opening about the quad's -Y axis, which is up on screen
// for an unrotated entity. `param` is the sweep as a fraction of a full turn,
// so a quarter is a quadrant and rotation aims it.

// Signed distance to the wedge, negative inside: the disc, cut by the two
// half-planes the aperture opens between. The sweep is symmetric, so folding X
// leaves one plane to test.
fn pieDistance(point: vec2<f32>, halfAperture: f32, radius: f32) -> f32 {
    // Y is negated so the wedge opens upwards on screen.
    let folded = vec2<f32>(abs(point.x), -point.y);
    let edge = vec2<f32>(sin(halfAperture), cos(halfAperture));
    let disc = length(folded) - radius;
    // Distance to the straight side, which is the segment from the center out
    // to the rim along the aperture.
    let side = length(folded - edge * clamp(dot(folded, edge), 0.0, radius));
    return max(disc, side * sign(edge.y * folded.x - edge.x * folded.y));
}

fn material_pie(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    result.albedo = textureSample(image, imageSampler, frag.uv) * frag.color;
    result.coverage = -pieDistance(frag.local, 3.14159265 * frag.param, 0.5);
    result.lit = 1.0;
    return result;
}

// ring (id 10)
// A circle with a hole. `param` is the hole's radius as a fraction of the outer
// one, so zero is a disc, a half is a broad band and most of one is a hairline.

fn material_ring(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    result.albedo = textureSample(image, imageSampler, frag.uv) * frag.color;

    // The band is a circle of the mean radius, thickened by half the
    // difference: the distance to it is the distance to the ring.
    let inner = 0.5 * frag.param;
    let middle = 0.5 * (0.5 + inner);
    let thickness = 0.5 * (0.5 - inner);
    result.coverage = thickness - abs(length(frag.local) - middle);

    result.lit = 1.0;
    return result;
}

// rounded (id 11)
// A rectangle with rounded corners. `param` is the radius, as a fraction of the
// quad, so half of it is a circle.

fn material_rounded(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    result.albedo = textureSample(image, imageSampler, frag.uv) * frag.color;
    result.coverage = -sdRoundedBox(frag.local, vec2<f32>(0.5), frag.param);
    result.lit = 1.0;
    return result;
}

// star (id 12)
// A five-pointed star with a tip at the quad's -Y axis, which is up on screen
// for an unrotated entity. `param` is the radius of the valleys between the
// tips as a fraction of the tips' own, so a small value is a sharp star and a
// large one approaches a ten-sided polygon.
//
// Here because it is the shape a 2D game reaches for that no combination of the
// others produces: a rating, a pickup, a sparkle. The point count is fixed
// because a count is not a ratio, and the parameter is a ratio; how deep the
// valleys cut is the part of a star that is continuous, and it is the part
// worth tweening.

// Signed distance to the nearest edge, negative inside. The point is folded
// into one tip's sector and mirrored across its axis, so ten edges are one
// segment from a tip to the valley beside it.
fn starDistance(point: vec2<f32>, outer: f32, inner: f32) -> f32 {
    let sector = 3.14159265 / 5.0;
    // Measured from -Y so a tip points up. WGSL has no `mod`, so the wrap is
    // written out; it is the same fold the GLSL original used.
    let raw = atan2(point.x, -point.y) + sector;
    let angle = raw - 2.0 * sector * floor(raw / (2.0 * sector)) - sector;
    let folded = length(point) * vec2<f32>(cos(angle), abs(sin(angle)));

    let tip = vec2<f32>(outer, 0.0);
    let edge = inner * vec2<f32>(cos(sector), sin(sector)) - tip;
    let offset = folded - tip;
    let along = clamp(dot(offset, edge) / dot(edge, edge), 0.0, 1.0);
    // The cross product is positive on the side the center is on, so it is the
    // sign the distance takes.
    let side = sign(edge.x * offset.y - edge.y * offset.x);
    return -side * length(offset - edge * along);
}

fn material_star(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    result.albedo = textureSample(image, imageSampler, frag.uv) * frag.color;
    result.coverage = -starDistance(frag.local, 0.5, 0.5 * frag.param);
    result.lit = 1.0;
    return result;
}

// triangle (id 13)
// A triangle inscribed in the quad: its apex at the middle of the -Y edge,
// which is up on screen for an unrotated entity, and its base the whole +Y
// edge.
//
// The one shape here that takes no parameter. The quad's scale already sets its
// width and height independently and rotation aims it, which is everything a
// triangle has; giving the parameter a meaning would only be a second way to
// say what the transform says.

fn material_triangle(frag: MaterialInput) -> MaterialOutput {
    var result = materialDefaults();
    result.albedo = textureSample(image, imageSampler, frag.uv) * frag.color;

    // Three half-planes, folded about X so the two slanted sides are one. The
    // normals are unit length, so the largest of the three is a distance.
    let folded = vec2<f32>(abs(frag.local.x), frag.local.y);
    // The slanted side runs from the apex at (0, -0.5) to (0.5, 0.5), so its
    // outward normal is (2, -1) normalized.
    let side = dot(normalize(vec2<f32>(2.0, -1.0)), folded - vec2<f32>(0.0, -0.5));
    let base = folded.y - 0.5;
    result.coverage = -max(side, base);

    result.lit = 1.0;
    return result;
}

fn materialDispatch(id: u32, frag: MaterialInput) -> MaterialOutput {
    if (id == 0u) { return material_textured(frag); }
    if (id == 1u) { return material_capsule(frag); }
    if (id == 2u) { return material_circle(frag); }
    if (id == 3u) { return material_ellipse(frag); }
    if (id == 4u) { return material_emissive(frag); }
    if (id == 5u) { return material_frame(frag); }
    if (id == 6u) { return material_glyph(frag); }
    if (id == 7u) { return material_glyphalpha(frag); }
    if (id == 8u) { return material_line(frag); }
    if (id == 9u) { return material_pie(frag); }
    if (id == 10u) { return material_ring(frag); }
    if (id == 11u) { return material_rounded(frag); }
    if (id == 12u) { return material_star(frag); }
    if (id == 13u) { return material_triangle(frag); }
    var unknown = materialDefaults();
    unknown.albedo = vec4<f32>(1.0, 0.0, 1.0, 1.0);
    return unknown;
}

// The one draw every two-dimensional entity goes through.
//
// A vertex reads the instance the compaction chose rather than one the CPU
// bound, so the whole scene is a handful of indirect draws over one storage
// buffer. What a fragment looks like is a material's decision; this supplies
// the inputs and honors the coverage it gets back.
//
// The G-buffer entry point and the forward entry point differ in one input and
// one output: the forward pass blends, so it tells a material so and writes one
// color instead of four attachments.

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

struct Instance {
    // x, y, rotation, depth.
    position: vec4<f32>,
    // scaleX, scaleY, material parameter, caster height.
    scale: vec4<f32>,
    uvRect: vec4<f32>,
    color: vec4<f32>,
    material: u32,
    flags: u32,
    clipMin: u32,
    clipMax: u32,
}

struct BatchIndex {
    value: u32,
}

@group(0) @binding(0) var<uniform> scene: Scene;

@group(2) @binding(0) var<storage, read> instances: array<Instance>;
@group(2) @binding(1) var<storage, read> visible: array<u32>;
@group(2) @binding(2) var<storage, read> batchBase: array<u32>;
@group(2) @binding(3) var<uniform> batch: BatchIndex;

struct VertexOutput {
    @builtin(position) position: vec4<f32>,
    @location(0) color: vec4<f32>,
    @location(1) uv: vec2<f32>,
    @location(2) local: vec2<f32>,
    @location(3) @interpolate(flat) material: u32,
    @location(4) @interpolate(flat) param: f32,
    // Cosine and sine of the instance's rotation, which turns a material's
    // normal out of the quad's space and into the world's.
    @location(5) @interpolate(flat) basis: vec2<f32>,
    @location(6) @interpolate(flat) clipBounds: vec4<f32>,
    @location(7) @interpolate(flat) additive: u32,
}

@vertex
fn vertexMain(@builtin(vertex_index) vertexIndex: u32, @builtin(instance_index) drawIndex: u32) -> VertexOutput {
    // The batch's base is where its lane's visible list holds this batch's
    // survivors. The compaction preserves packet order, so a single-lane batch
    // is one contiguous run and the draw's own instance index indexes into it.
    let source = visible[batchBase[batch.value] + drawIndex];
    let instance = animatedInstance(tileInstance(instances[source], vertexIndex / 6u));

    var corners = array<vec2<f32>, 6>(
        vec2<f32>(-0.5, -0.5), vec2<f32>(0.5, -0.5), vec2<f32>(-0.5, 0.5),
        vec2<f32>(-0.5, 0.5), vec2<f32>(0.5, -0.5), vec2<f32>(0.5, 0.5),
    );
    let corner = corners[vertexIndex % 6u];
    let local = corner * instance.scale.xy;
    let sine = sin(instance.position.z);
    let cosine = cos(instance.position.z);
    let rotated = vec2<f32>(local.x * cosine - local.y * sine, local.x * sine + local.y * cosine);
    let world = instance.position.xy + rotated;

    // The world-to-clip matrix of `Camera2D.matrix`, applied without being
    // assembled. Y is negated once, here, because world y runs down; the
    // rotation is transposed so world offsets turn by minus the camera's
    // rotation and the negation above turns the scene back the other way.
    let sx = 2.0 * scene.zoom / scene.viewport.x;
    let sy = -2.0 * scene.zoom / scene.viewport.y;
    let c = cos(scene.rotation);
    let s = sin(scene.rotation);
    let offset = world - scene.camera;
    var clip = vec2<f32>(
        sx * c * offset.x + sx * s * offset.y,
        -sy * s * offset.x + sy * c * offset.y,
    );

    if ((instance.flags & 128u) != 0u) { clip = vec2<f32>(world.x * 2.0 / scene.viewport.x - 1.0, 1.0 - world.y * 2.0 / scene.viewport.y); }

    // The UV rectangle runs left to right and top to bottom, and the corner at
    // (-0.5, -0.5) is the top left one because world y runs down.
    let uvWeight = corner + vec2<f32>(0.5, 0.5);
    var output: VertexOutput;
    output.position = vec4<f32>(clip, instance.position.w, 1.0);
    output.color = instance.color;
    output.additive = instance.flags & 64u;
    output.uv = mix(instance.uvRect.xy, instance.uvRect.zw, uvWeight);
    output.local = corner;
    output.material = instance.material;
    output.param = instance.scale.z;
    output.basis = vec2<f32>(cosine, sine);
    output.clipBounds = vec4<f32>(0.0, 0.0, 65535.0, 65535.0);
    if ((instance.flags & 8u) != 0u) {
        output.clipBounds = vec4<f32>(f32(instance.clipMin & 65535u), f32(instance.clipMin >> 16u), f32(instance.clipMax & 65535u), f32(instance.clipMax >> 16u));
    }
    return output;
}

fn shade(input: VertexOutput, blended: bool) -> MaterialOutput {
    if (any(input.position.xy < input.clipBounds.xy) || any(input.position.xy >= input.clipBounds.zw)) {
        discard;
    }
    var frag: MaterialInput;
    frag.local = input.local;
    frag.uv = input.uv;
    frag.color = input.color;
    frag.param = input.param;
    frag.blended = blended;
    return materialDispatch(input.material, frag);
}

struct GBuffer {
    @location(0) albedo: vec4<f32>,
    @location(1) normal: vec4<f32>,
    @location(2) orm: vec4<f32>,
    @location(3) emission: vec4<f32>,
}

@fragment
fn geometryMain(input: VertexOutput) -> GBuffer {
    // This pass writes with replace, so a material that has an edge to resolve
    // has to resolve it by discarding.
    let shaded = shade(input, false);

    // Coverage decides membership, not opacity. A partly covered edge fragment
    // would overwrite what is behind it instead of blending into it, so smooth
    // edges belong in the forward lane.
    if (shaded.coverage <= 0.0) {
        discard;
    }

    // Out of the quad's space and into the world, which is where the lighting
    // pass works. Only the two in-plane axes turn: the quad lies in the XY
    // plane, so its perpendicular is unaffected by anything a 2x2 can do, and
    // the basis is a rotation, so what arrives unit length leaves unit length.
    let c = input.basis.x;
    let s = input.basis.y;
    let faced = vec3<f32>(
        shaded.normal.x * c - shaded.normal.y * s,
        shaded.normal.x * s + shaded.normal.y * c,
        shaded.normal.z,
    );

    var output: GBuffer;
    output.albedo = shaded.albedo;
    // Biased into unsigned range, since the attachment has no signed
    // representation, and the lighting pass undoes exactly this. The alpha
    // carries whether the fragment wants lighting.
    output.normal = vec4<f32>(faced * 0.5 + 0.5, shaded.lit);
    // Occlusion, roughness and metallic stay in their own target so the
    // lighting pass can use them without taking channels from the albedo or
    // normal. Alpha is reserved and carried unchanged.
    output.orm = shaded.orm;
    // What the surface gives off, kept out of the albedo so the resolve can add
    // it after the lighting rather than multiply it by it.
    output.emission = shaded.emission;
    return output;
}

@fragment
fn forwardMain(input: VertexOutput) -> @location(0) vec4<f32> {
    let shaded = shade(input, true);
    if (shaded.coverage <= 0.0) {
        discard;
    }

    // An instance in the blended lane adds its own emission to its own color
    // and reaches the emission attachment not at all, because this pass runs
    // after the G-buffer has been resolved. It therefore glows, and it does not
    // reach a later pass that reads the attachment.
    let emitted = shaded.emission.rgb * shaded.emission.a;
    return vec4<f32>((shaded.albedo.rgb + emitted) * shaded.albedo.a, select(shaded.albedo.a, 0.0, input.additive != 0u));
}

// One compact grid per chunk; the vertex stage expands only visible chunks.
struct TileChunk {
    atlas: array<f32, 12>,
    cells: array<u32, 256>,
}
@group(1) @binding(5) var<storage, read> tileChunks: array<TileChunk>;

fn tileInstance(source: Instance, cell: u32) -> Instance {
    if ((source.flags & 16u) == 0u) { return source; }
    let slot = u32(source.uvRect.x);
    let encoded = tileChunks[slot].cells[cell];
    var result = source;
    if ((encoded & 0x1fffffffu) == 0u) {
        result.scale.x = 0.0;
        result.scale.y = 0.0;
        return result;
    }
    let w = tileChunks[slot].atlas[0];
    let h = tileChunks[slot].atlas[1];
    let columns = u32(tileChunks[slot].atlas[2]);
    let spacing = tileChunks[slot].atlas[3];
    let margin = tileChunks[slot].atlas[4];
    let cw = tileChunks[slot].atlas[5];
    let ch = tileChunks[slot].atlas[6];
    let dx = f32(cell % 16u) * cw + w * 0.5 + tileChunks[slot].atlas[7];
    let dy = f32(cell / 16u + 1u) * ch - h * 0.5 + tileChunks[slot].atlas[8];
    let p = vec2<f32>(dx, dy) * source.scale.xy;
    let c = cos(source.position.z);
    let s = sin(source.position.z);
    result.position.x += p.x * c - p.y * s;
    result.position.y += p.x * s + p.y * c;
    result.scale.x *= w;
    result.scale.y *= h;
    let flipH = (encoded & 0x80000000u) != 0u;
    let flipV = (encoded & 0x40000000u) != 0u;
    if ((encoded & 0x20000000u) != 0u) {
        result.position.z += 1.5707963267948966;
        result.scale.y *= select(-1.0, 1.0, flipH);
        result.scale.x *= select(1.0, -1.0, flipV);
    } else {
        result.scale.x *= select(1.0, -1.0, flipH);
        result.scale.y *= select(1.0, -1.0, flipV);
    }
    let id = (encoded & 0x1fffffffu) - 1u;
    let uv = vec2<f32>(margin) + vec2<f32>(f32(id % columns), f32(id / columns)) * (vec2<f32>(w, h) + vec2<f32>(spacing));
    let imageSize = vec2<f32>(tileChunks[slot].atlas[9], tileChunks[slot].atlas[10]);
    result.uvRect = vec4<f32>(uv / imageSize, (uv + vec2<f32>(w, h)) / imageSize);
    return result;
}

// Original millisecond directory lookup, shared by geometry and shadow passes.
@group(1) @binding(6) var<storage, read> frameTable: array<f32>;
fn animatedInstance(source: Instance) -> Instance {
    if (source.uvRect.x >= 0.0 || (source.flags & 16u) != 0u) { return source; }
    let id = u32(-source.uvRect.x + 0.5);
    if (id == 0u || id > u32(frameTable[0])) { return source; }
    let directory = 1u + (id - 1u) * 4u;
    let entryBase = u32(frameTable[directory]);
    let tickBase = u32(frameTable[directory + 1u]);
    let count = frameTable[directory + 2u];
    var tick = source.uvRect.y;
    if (source.uvRect.z > 0.0) { tick = (scene.reserved.x - tick) * source.uvRect.z; }
    if (source.uvRect.w != 0.0) { tick = tick - floor(tick / count) * count; }
    tick = clamp(floor(tick), 0.0, count - 1.0);
    let at = entryBase + u32(frameTable[tickBase + u32(tick)]) * 8u;
    var result = source;
    result.uvRect = vec4<f32>(frameTable[at], frameTable[at+1u], frameTable[at+2u], frameTable[at+3u]);
    let offset = -vec2<f32>(frameTable[at+5u], frameTable[at+6u]) * source.scale.xy;
    let c = cos(source.position.z); let s = sin(source.position.z);
    result.position.x += offset.x * c - offset.y * s;
    result.position.y += offset.x * s + offset.y * c;
    return result;
}
