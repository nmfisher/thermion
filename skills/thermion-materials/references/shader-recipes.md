# Building a finish that survives motion

Start with the shape and light. Put one broad, bright band in the reflected
environment, angle the key across the surface, and provide a darker opposing
region. Lock exposure. On a turntable the highlight should describe the curvature.
If a neutral rough sphere looks flat, fix the setup before adding shader complexity.

## Rules shared by these recipes

- For lit surfaces assign tangent-space `material.normal` and any coat normal
  **before** `prepareMaterial(material)`. Call it once. Use world-space normals
  with world-space view and light vectors after preparation. Tangent +Z is flat.
- Carry object coordinates through `variables` as in [the paint shader](layered_paint.mat)
  for flecks that travel with a rigid mesh. Use UVs for painted marks on a skinned
  character. Use world coordinates for a shared water plane or height field.
  Test translation, rotation and nonuniform scale. Object-space frequency changes
  with scale. Recenter large coordinates before evaluating small details.
- Differentiate continuous coordinates before `floor` or `fract` and outside
  divergent branches. On mobile use `highp` for positions, hashes and phase.
  Guard normalization near zero, clamp dot products before fractional powers and
  keep `smoothstep` edges increasing. Invert with `1.0 - smoothstep(lo, hi, x)`.
- For lit opaque materials leave alpha at 1. For Filament transparent blending
  premultiply the final RGB by coverage exactly once. Inspect the result over
  black, white and another transparent surface. Test culling and back faces.
- Expose small controls with meaningful units. Set every uniform from Dart before
  drawing. Compare a material with its feature disabled to a version that omits
  the expensive code entirely when measuring cost. A zero weight can still execute
  the noise, texture samples and branches.

## Automotive paint

Use the bundled material on a smooth, bevelled panel. Set `density` to the number
of flake cells per local mesh unit. Each cell has a stable jittered center. Its
coverage tilts the substrate normal and lowers roughness slightly. A flat coat
normal preserves the continuous studio stripe. Animate the camera or panel to
reveal glints. Randomizing the seed per frame makes the paint sparkle like noise.

For a color-shifting finish blend two linear pigments with
`1.0 - smoothstep(0.15, 0.85, NoV)`, where
`NoV = clamp(dot(getWorldGeometricNormalVector(), getWorldViewVector()), 0.0, 1.0)`.
Keep the change subtle in the midtones. At distance fade the flakes, then switch
to a prefiltered normal/roughness map or plain coated PBR. Inspect a slow dolly
for moiré and a stationary camera for noise.

## Wet stone and puddles

Store porosity or basin height in a spare linear channel. With height `h`, rain
level `r` and a positive transition width `w`, use
`wet = 1.0 - smoothstep(r-w, r+w, h)`. Multiply by an upward-facing mask for
standing water. Compute that mask from the unperturbed world normal or bake it.
Darken porous diffuse color and reduce roughness progressively. Level the normal
only inside deep pools and add a smooth coat. Keep stone dielectric. For mobile,
pack wetness into an existing texture and omit a second ripple layer. Check dry,
half-wet and flooded states under grazing light. Walls should drain.

## Water

Start with an opaque lit plane, a deep absorption tint and IBL. In an XZ grid
with +Y up, sum two differently directed waves. For each wave with normalized
direction `d` use `q = k * dot(d, xz) - phase`, height `A * sin(q)` and gradient
`A * k * d * cos(q)`, where `k = 2π / wavelength`. The object-space normal is
`normalize(vec3(-grad.x, 1.0, -grad.y))`. Transform it into the mesh tangent
frame before assigning a material normal. For tangent +X and bitangent −Z the
tangent-space vector is `normalize(vec3(-grad.x, grad.y, 1.0))`.

Use the same phase for displacement and shading. Tessellate only enough for
the silhouette and expand bounds by the sum of amplitudes. In the distance
keep just the normal variation. For a cheaper loop scroll two mipmapped normal
maps by whole UV periods and combine slopes. Check the horizon in motion.
Real shoreline foam needs depth or a shoreline mask. A lit shader has no
implicit scene-depth or scene-color sampler.

## Frosted ice

Use a coarse baked thickness map and a fine crack mask. Approximate the transmitted
tint as `exp(-absorptionRGB * max(thickness, 0.0))` with absorption in inverse
mesh units. Give red a higher coefficient for a cool core. Increase roughness
on frost, break the surface normal along fissures, and keep polished edges.
For true sight through the object choose a supported transmission/refraction
path and verify the background, screen edges and overlapping layers. Screen-space
samples cannot recover off-screen objects. For low bandwidth use opaque tinted
PBR with baked internal streaks. Label this as simulated depth.

## Wax, jade and skin

Use a thickness map, independent of the albedo, to distinguish thin tips from
the dense core. For an artistic approximation pass the direction **towards** the
key light as a normalized world-space uniform. After preparation evaluate
`back = max(dot(-N, L), 0.0)` and scale a warm tint by
`back * exp(-density * thickness)`. Keep the contribution small and disable
it with the key. This approximation has no automatic light visibility or shadow
test. Check it in occlusion. For actual subsurface response evaluate Filament's
`subsurface` shading model with thickness, subsurface color and power. On small
objects bake the tint and keep a broad rough specular lobe.

## Ferrofluid

Displace a dense surface along its rest normals. On a sphere, evaluate a periodic
field on the unit rest direction to avoid a UV seam. Shape peaks with
`pow(max(field, 0.0), sharpness)`. Bound amplitude, keep valleys connected and
recompute normals from displaced tangents or an analytic gradient. A sharp
silhouette with unchanged sphere normals gives away the effect. Use a dark,
reflective base and long bright studio strips. Check shadows and frustum edges
at maximum amplitude. On coarse meshes reduce peak frequency before reducing
vertex count. For distant droplets animate only normals.

## Invisibility cloak

For a lightweight reveal, combine a stable mask with an animated threshold.
Compute signed distance `s = mask - threshold` and `w = max(fwidth(s), 0.001)`.
Use `smoothstep(-w, w, s)` for coverage and
`1.0 - smoothstep(w, 3.0*w, abs(s))` for a narrow transition band. Move the
threshold past both ends for a complete reveal and hide. Add restrained rim
color from the grazing angle. Prefer a masked cutout when partial transparency
is unnecessary. Background distortion requires an explicit refraction or
separate input pass. Never sample the current color attachment while writing it.
Test a moving checkerboard behind the cloak and inspect the shadow when hidden.

## Volumetric clouds

Intersect the ray with a bounded slab, clip to the visible interval and skip
misses. Handle near-parallel rays explicitly. Start with one coarse shape
noise texture and height falloff. March front to back with a fixed maximum
step count. For step length `ds`, extinction `sigma` and nonnegative density `rho`,
accumulate premultiplied light using the following recurrence.

```glsl
// Start with T = 1.0 and C = vec3(0.0).
float a = 1.0 - exp(-sigma * rho * ds);
C += T * a * sampleLight;
T *= 1.0 - a;
// Stop when T < 0.01. Output vec4(C, 1.0 - T) for premultiplied blending.
```

Recompute `ds` when changing the step count so total opacity stays comparable.
Use a stable jitter seed for stills. Changing it every frame needs temporal
integration. Compare 8, 16 and 32 steps at the same camera and record GPU time.
Bound screen coverage, reduce the pass resolution if a separate target exists,
or replace it with scrolling cloud cards. Inspect the horizon and banding after
tone mapping. A sky layer behind opaque geometry is simpler than a volume
that must intersect foreground objects.
