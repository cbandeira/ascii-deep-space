# ASCII Deep Space: engine brief

A screen saver for Linux (SDL2), forked from ASCII Reef. A small universe that is
simulated and drawn every frame into a grid of text cells. It is never a video.
This file is the contract between the parts. Read it before you write a layer.

## Art direction

- Theme: space. The look is astronomy + ASCII art + retro-futurism: old sci-fi
  terminal screens, but with rich modern light and depth. Now and then a chubby
  amber astronaut drifts by.
- The background is almost black. Palette (`Palette` in `Engine/Space.swift`):
  violet, magenta, cyan, deep blue, amber, gold, and a pale star white.
- Characters glow softly, like phosphor. The engine blurs the characters' own
  colour into a halo for you. Bright colours glow more, so keep most things
  mid-bright and save full brightness for a few highlights.
- Contemplative, elegant, calm. No sudden changes, no flashes, no strobing. Every
  motion fades in and out. Brightness never jumps by more than ~15% from one
  frame to the next.
- Never visibly repetitive: use incommensurate periods (e.g. 37 s and 61.3 s),
  slow noise, and random events with random gaps.
- Only monospaced ASCII characters (codes 33–126). Density ramps such as
  `. : ; - = + * o O 0 # % @`; thin structures and trails use `/ \ | -`.

## The world

- Units are world units. The giant planet has radius 1 at the origin. Its spin
  axis `geometry.axis` leans so that the rings rise to the right and are seen a
  little from above. Rings run from `ringInner` 1.28 to `ringOuter` 2.36.
- The camera sits about 9 units away (z ≈ +9), looking at the origin, and drifts
  very slowly (a few degrees over minutes). The planet's projected diameter is
  about 40% of the picture height, a bit left of centre.
- Sun: `f.sun`, a unit vector towards the light, ≈ normalize(-1, 0.22, 0.42).
  The light comes from the left and slightly from the front. Lit faces are amber
  and gold; faces in shadow are deep blue and cyan, dim but visible.
- Cells are twice as tall as they are wide. `Camera.project` and `Camera.ray`
  already account for that.

## The Solar System scene

- `Space/SolarWorld.swift`. The star, radius `Solar.starRadius` (1.15), sits at
  the origin and is the only light: a point at `p` is lit from
  `Solar.toStar(p)`, not from `f.sun`. Faces turned away from the star are deep
  blue and cyan, dim but visible, as in the ringed world.
- The orbits lie close to the plane y = 0 (`Solar.ecliptic` is its normal).
  Orbit radii run from about 2 to `Solar.outerOrbit` (8.6); the asteroid belt
  fills `Solar.beltInner`…`Solar.beltOuter` (5.5…6.3). Something on an orbit of
  radius `a` goes round in `Solar.period(a)` seconds (90 s at a = 2).
- The eye is 26 units from the star, about 24° above the plane, and goes round
  the system once in 40 minutes. The whole outermost orbit fits the picture:
  at 214×60 cells a world unit is about 10 columns and 5 rows wide at the star's
  distance, more on the near side, less on the far side.

## The Nebula scene

- `Space/NebulaWorld.swift`. There is no planet and no sun: the light comes
  from five young stars inside the cloud (`NebulaStar`: position, colour,
  power 0…1; two hot blue-white ones and three cooler gold ones).
- `Space/NebulaField.swift` is the gas as a field in space, shared by the
  layers. The cloud lies inside the ellipsoid `NebulaField.extent`
  (11, 5.5, 8.5) round the origin, and every ray that can meet gas passes
  through the sphere of radius `NebulaField.bound` (11.5).
  `sample(p, t)` gives the light the gas gives off and how much it dims what
  is behind it, per unit length; `opticalDepth(a, b, t)` is the dimming between
  two points. The shape changes slowly with `t`: a periodic noise volume,
  domain-warped by a drifting field.
- `Space/Cloud.swift` marches each cell's ray through the field, front to
  back, and caches the result: only a third of the rows is recomputed per frame.
  Dark dust puts blank cells at its depth, so it hides the stars behind it.
- `Space/Protostars.swift` draws the young stars at a fixed small depth, in
  front of the gas, dimmed by the optical depth between them and the eye.
- The eye goes round the cloud once an hour, 17 to 21 units away, a little
  above it. The cloud's height fills about 85% of the picture.

## The Black Hole scene

- `Space/BlackHoleWorld.swift`. Units are the hole's mass M (`Hole` in
  `Space/Lens.swift`): the horizon has radius 2, the shadow √27 ≈ 5.2. The
  accretion disc lies in the plane y = 0 from `Hole.discInner` (6) to
  `Hole.discOuter` (24) and turns towards larger `atan2(z, x)` at
  `Hole.omega(r)`, Kepler, 24 s a turn at the inner edge. There is no sun:
  the disc lights itself.
- `Space/Lens.swift` follows every cell's ray round the hole (the Schwarzschild
  orbit equation, integrated in the ray's plane) and caches, per cell: fell in
  or not, the direction it leaves to, its impact parameter, and up to three
  places where it crosses the disc (radius, angle, depth, Doppler shift,
  order). It is the first layer and draws nothing; a quarter of the rows is
  traced again each frame. Depth grows along the bent path.
- `Space/Disc.swift` shades those crossings (and the photon ring just outside
  the shadow); `Space/LensedSky.swift` looks the stars and a faint haze up in
  cube maps by the bent direction, and puts blank cells at the horizon, so the
  shadow hides what is at infinity. Layers that plot points (meteors, dust,
  the astronaut) are not bent.
- The eye is about 70 units from the hole, 4° to 14° above the disc, and goes
  round once in 40 minutes; the picture leans a few degrees. The disc's outer
  edge reaches about 40% of the width from the middle.

## The Deep Space scene

- `Space/DeepSpaceWorld.swift`. The eye moves forward at `Deep.speed` (1.5
  units a second) along a heading that turns very gently (`Course`, stepped by
  the world before the layers, so layers can read where the eye is in `step`).
  The view is about 70° across. `f.sun` is only a far light from a fixed
  direction, for a planet passing by.
- `Course.pos` grows without end; `Course.local` is the same place inside a
  cube of side `Deep.box` (160) that repeats through space, kept precise. The
  near stars (`Space/DeepStars.swift`) live in that cube: a star's offset from
  the eye is `Deep.wrap(star - course.local)`, so stars that fall behind come
  back far ahead, faded in.
- Galaxies (`Space/Galaxies.swift`) and passing stars or planets
  (`Space/Encounter.swift`) are spawned ahead of the eye in world space and
  freed once they are left behind. The gas (`Space/GasDrift.swift`) is a noise
  field fixed in world space, sampled along each cell's ray.

## The Binary Stars scene

- `Space/BinaryWorld.swift`. Two stars go round their barycentre (the world
  origin) in the plane y = 0 on a Kepler ellipse (`Binary`: 240 s per orbit,
  eccentricity 0.12, mean separation 5 units, the long axis turning once an
  hour). `Orbit`, stepped by the world before the layers, gives the centres
  (`donor`, `accretor`), the separation `sep` and the turning Roche frame.
- `Roche` describes the pair in Roche units (separation 1, total mass 1, the
  barycentre at 0, x from the giant to the companion, y the way the companion
  moves, z the orbit normal). The giant fills the region where `Roche.phi` <
  `Roche.phiL1`: a teardrop with its point at L1; `norm(Roche.grad(q))` is its
  surface normal. `Roche.stream` is the path of the gas from L1 to the rim of
  the companion's disc (`discInner`…`discOuter`), `Roche.hotSpot` where it
  lands. `orbit.toWorld`, `orbit.toRoche` and `orbit.dirToRoche` map between
  the frames; a ray mapped with them keeps its parameter `t`, so a hit found
  in Roche units has its depth.
- The stars light themselves; each lights the side of the other that faces
  it. `orbit.hidden(cam)` says how much of each star the other hides, for
  dimming its glow during an eclipse. The disc and the stream turn
  counter-clockwise seen from +y, the way of `Binary.angle`.
- The eye is 30 units from the barycentre, from 6° below the plane to 16°
  above it, and goes round once in 50 minutes.

## Engine API (Sources/DeepSpace/Engine — do not edit; ask the orchestrator)

```swift
typealias V3 = SIMD3<Float>
// Core.swift
clamp01, clampf(x, a, b), lerp(a, b, t), smooth(e0, e1, x) /* smoothstep */, rgb(r, g, b) /* 0…255 → V3 */,
norm(v) /* normalize */, mix(a: V3, b: V3, t), wrapAngle, ch("x") /* UInt8 */
simd_dot, simd_length, simd_cross, simd_length_squared   // import simd
struct RNG { init(seed); next(); uni() /* 0…1 */; range(a, b); int(n); normal() }   // deterministic xorshift
hash01(x: Int, y: Int) -> Float          // 0…1, stable
vnoise(x, y), vnoise3(x, y, z), fbm3(V3, octaves:)   // smooth value noise 0…1
struct Camera { pos, right, up, fwd, focal, aspect, cx, cy
    project(_ p: V3) -> V3       // (column, row, depth) of a world point
    ray(_ col: Float, _ row: Float) -> V3   // ray through a screen point, scaled so that its component along fwd is 1
    depth(_ p: V3) -> Float      // depth of a world point
}
raySphere(o, d, center, r) -> (t0, t1)?   // with d = cam.ray(...), t IS the depth
// CellBuffer.swift: the frame
final class CellBuffer { cols, rows; depth: [Float]; glyph: [UInt8]; color: [V3]
    put(_ i: Int, _ z: Float, _ g: UInt8, _ c: V3) -> Bool   // cell index i = row*cols+col; depth-tested (smaller z is nearer)
    plot(_ s: V3, _ g: UInt8, _ c: V3)   // s = cam.project(p): column, row, depth; bounds- and depth-checked
    stroke(_ a: V3, _ b: V3, _ c: V3, glyph: UInt8 = 0)  // line between projected points, direction glyph if 0
}
strokeGlyph(dx, dy) -> UInt8                  // - | / \ for a direction on screen
// Space.swift
enum Palette { void, violet, magenta, cyan, deepBlue, amber, gold, star }
enum Ramp { surface, gas, spark }; func glyph(_ v: Float, _ ramp: [UInt8]) -> UInt8
struct Frame { cam, cols, rows, density, time, sun }
protocol Layer: AnyObject {
    func step(dt: Float, time: Float)          // fixed 1/60 s steps; optional
    func draw(_ buf: CellBuffer, _ f: Frame)   // every frame
    func light(_ backdrop: inout [V3], _ f: Frame)   // optional soft light behind the characters, ≤ 0.15, added
}
enum Far { nebula = 1e6, stars = 9e5 }        // depths for things at infinity
struct GiantGeometry { center, radius, axis, ringInner, ringOuter
    shadow(_ p: V3, sun: V3) -> Float         // 0 lit … 1 in the planet's shadow
    ringHit(_ o: V3, _ d: V3) -> (t, r, p)?   // where a ray crosses the ring plane
}
```

To raycast a cell: `let d = f.cam.ray(Float(c) + 0.5, Float(r) + 0.5)`, origin
`f.cam.pos`. A hit at parameter `t` has depth `t`, so call
`buf.put(r * f.cols + c, t, glyph, colour)`.

Colours are linear 0…1 per channel. The final pixel is the character in that colour
over the soft glow and backdrop, so a colour of 0.2 is a faint character and 0.9
a bright one.

`f.density`: 1 at the default character size, 2 when characters are half as
wide (finer grid). Anything you size in cells (sprites, trail lengths, blur)
should multiply by it. Anything you size in world units is automatic.

## Rules for code

- Swift 5 language mode, `import Foundation` and `import simd` only. One `final class` per layer, with
  exactly the `init` the orchestrator gives you (RingedWorld.swift calls it).
- No allocation in `draw` or `step` in the steady state: reserve arrays in
  `init`, or when the grid size first becomes known.
- Budget: the whole frame should take < 8 ms at 214×60 cells on an Intel i5
  (Alder Lake). A per-cell layer gets ~2 ms; only loop over the cells your
  object can cover (project a bounding box first).
- All randomness comes from `RNG(seed)` owned by the layer. Never use
  `Float.random`.
- Short comments in English that say what and why, in the style of the existing files.

## Build and look

```sh
. ~/.local/share/swiftly/env.sh
cd ~/Documents/code/ascii-deep-space
swift build -c release --scratch-path .build-<yourname> 2>&1 | grep -E "error|warning|Build"
.build-<yourname>/release/ascii-deep-space --frame /tmp/<yourname>.bmp --at 30
ffmpeg -loglevel error -y -i <that>.bmp <that>.png     # then open the PNG with the Read tool and look at it
.build-<yourname>/release/ascii-deep-space --text --at 30   # the frame as plain text
```

Several agents write different files at the same time. If the build fails only
because of errors in files that are not yours, ignore those errors. Your files must
have no errors and no warnings. Delete your `.build-<yourname>` when you are done. Do
not commit, and do not edit files that are not yours.
