import Foundation
import simd

/// The six planets going round the star, each on its own orbit and spinning
/// with its own surface, lit by the star from where it is. Planet 3 has a moon,
/// planet 5 two, and planet 6 a thin ring. A faint dotted trace shows each orbit.
final class Planets: Layer {
    /// how a planet's surface is painted
    private enum Kind { case rocky, clouds, ocean, desert, gas, ice }

    /// One sphere, a planet or a moon, with its own spin and surface.
    private struct Ball {
        let radius: Float
        let kind: Kind
        let tint: V3              // mean colour, for a dot smaller than a cell
        let off: V3               // where on the texture it starts
        let bands: V3             // random phases of the gas bands
        let stormLat: Float       // the oval storm, in the spun frame
        let stormLon: Float
        let sx: V3, sy: V3, axis: V3   // body frame: the equator and the spin axis
        let spinRate: Float       // rad/s, 0 when locked
        let spinPhase: Float
    }

    private struct Moon {
        let orbit: Float
        let rate: Float           // rad/s round the planet
        let phase: Float
        let e1: V3, e2: V3        // in the planet's equator plane
        let ball: Ball
    }

    private struct Body {
        let a: Float              // orbit radius
        let phase: Float          // orbit angle at time 0
        let e1: V3, e2: V3        // in the orbit plane
        let ball: Ball
        let moons: [Moon]
        let ring: Bool
    }

    private let bodies: [Body]
    /// the ring of planet 6, in world units from its centre
    private static let ringRadii: [Float] = [0.84, 0.92, 1.0]
    /// round characters only: a small planet or moon must not show as a block
    private static let smallRamp: [UInt8] = Array(".:oO0@".utf8)
    /// the dark side: deep blue to cyan, dim but visible
    private static let dark: V3 = mix(Palette.deepBlue, Palette.cyan, 0.35) * 0.36

    init(seed: UInt64) {
        var rng = RNG(seed)
        var all: [Body] = []
        all.append(Planets.makeBody(&rng, a: 2.2, radius: 0.26, kind: .rocky,
                                    tint: rgb(150, 160, 182), tilt: (5, 28)))
        all.append(Planets.makeBody(&rng, a: 3.1, radius: 0.38, kind: .clouds,
                                    tint: rgb(200, 150, 240), tilt: (5, 28)))
        all.append(Planets.makeBody(&rng, a: 4.0, radius: 0.40, kind: .ocean,
                                    tint: rgb(60, 140, 200), tilt: (5, 28),
                                    moons: [(0.72, 40, 0.09, rgb(160, 160, 168))]))
        all.append(Planets.makeBody(&rng, a: 4.9, radius: 0.31, kind: .desert,
                                    tint: rgb(200, 110, 50), tilt: (5, 28)))
        all.append(Planets.makeBody(&rng, a: 7.2, radius: 0.84, kind: .gas,
                                    tint: rgb(240, 190, 100), tilt: (5, 28),
                                    moons: [(1.2, 70, 0.12, rgb(176, 160, 140)),
                                            (1.5, 110, 0.09, rgb(240, 205, 140))]))
        all.append(Planets.makeBody(&rng, a: 8.6, radius: 0.54, kind: .ice,
                                    tint: rgb(70, 200, 220), tilt: (60, 60), ring: true))
        bodies = all
    }

    /// A unit vector `angle` away from the ecliptic normal, in the direction `beta`
    /// (a random horizontal line): the orbit normals and spin axes are made this way.
    private static func tilted(_ angle: Float, _ beta: Float) -> V3 {
        let u = V3(cos(beta), 0, sin(beta))
        let y = V3(0, 1, 0)
        return y * cos(angle) + simd_cross(u, y) * sin(angle)
    }

    /// Two unit vectors in the plane of normal `n`, the second 90° on from the first.
    private static func planeBasis(_ n: V3) -> (V3, V3) {
        let helper = abs(n.x) < 0.9 ? V3(1, 0, 0) : V3(0, 1, 0)
        let e1 = norm(simd_cross(helper, n))
        return (e1, simd_cross(n, e1))
    }

    private static func makeBody(_ rng: inout RNG, a: Float, radius: Float, kind: Kind, tint: V3,
                                 tilt: (Float, Float), ring: Bool = false,
                                 moons: [(Float, Float, Float, V3)] = []) -> Body {
        // the orbit: a circle 0–3° from the ecliptic, with a random node and phase
        let inc = rng.range(0, 3) * .pi / 180
        let node = rng.range(0, TAU)
        let (e1, e2) = planeBasis(tilted(inc, node))
        let phase = rng.range(0, TAU)

        // the spin: the axis tilted from the ecliptic normal in a random direction
        let spinAxis = tilted(rng.range(tilt.0, tilt.1) * .pi / 180, rng.range(0, TAU))
        let (sx, sy) = planeBasis(spinAxis)
        let period = rng.range(40, 120)
        let off = V3(rng.range(0, 40), rng.range(0, 40), rng.range(0, 40))
        let bands = V3(rng.range(0, TAU), rng.range(0, TAU), rng.range(0, TAU))
        let stormLat = rng.range(-0.42, -0.26)
        let stormLon = rng.range(0, TAU)
        let spinPhase = rng.range(0, TAU)
        let ball = Ball(radius: radius, kind: kind, tint: tint, off: off, bands: bands,
                        stormLat: stormLat, stormLon: stormLon, sx: sx, sy: sy, axis: spinAxis,
                        spinRate: TAU / period, spinPhase: spinPhase)

        // moons go round in the planet's equator plane
        var ms: [Moon] = []
        for m in moons {
            let mOff = V3(rng.range(0, 40), rng.range(0, 40), rng.range(0, 40))
            let mPhase = rng.range(0, TAU)
            let mb = Ball(radius: m.2, kind: .rocky, tint: m.3, off: mOff, bands: V3(repeating: 0),
                          stormLat: 0, stormLon: 0, sx: sx, sy: sy, axis: spinAxis,
                          spinRate: 0, spinPhase: 0)
            ms.append(Moon(orbit: m.0, rate: TAU / m.1, phase: mPhase, e1: sx, e2: sy, ball: mb))
        }
        return Body(a: a, phase: phase, e1: e1, e2: e2, ball: ball, moons: ms, ring: ring)
    }

    /// Where a planet is at time `t`: one lap in `Solar.period(a)` seconds.
    @inline(__always) private func centre(_ b: Body, _ t: Float) -> V3 {
        let th = b.phase + TAU * t / Solar.period(b.a)
        return (b.e1 * cos(th) + b.e2 * sin(th)) * b.a
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        // traces first, so that the planets and moons drawn after them win where they overlap
        for (i, b) in bodies.enumerated() { drawTrace(b, i, buf, f) }
        for b in bodies {
            let c = centre(b, f.time)
            drawBall(b.ball, c, buf, f)
            for m in b.moons {
                let th = m.phase + m.rate * f.time
                drawBall(m.ball, c + (m.e1 * cos(th) + m.e2 * sin(th)) * m.orbit, buf, f)
            }
            if b.ring { drawRing(b, c, buf, f) }
        }
    }

    // MARK: orbit traces

    /// The dotted orbit: violet to magenta, faint, with a brighter wake behind the
    /// planet so that the way it moves can be seen. A gap is left round the planet.
    private func drawTrace(_ b: Body, _ idx: Int, _ buf: CellBuffer, _ f: Frame) {
        // a dot every cell and a half or so, so the dots read as a line
        let across = f.cam.focal * f.cam.aspect / max(f.cam.depth(.zero), 1)
        let steps = max(Int(TAU * b.a * across / 1.4), 90)
        let now = (b.phase + TAU * f.time / Solar.period(b.a)).truncatingRemainder(dividingBy: TAU)
        for k in 0..<steps {
            let th = TAU * Float(k) / Float(steps)
            let d = wrapAngle(th - now)
            let ad = abs(d)
            if ad < 0.15 { continue }
            let h = hash01(k, idx * 31 + 5)
            let g: UInt8 = h > 0.85 ? ch("'") : ch(".")
            // bright enough to draw the ellipse, dim enough to stay behind the planets
            let base = 0.5 + 0.16 * h
            // trailing (d < 0) and near the planet: up to 0.7, fading out by 0.9 rad
            let u = clampf(1 - ad / 0.9, 0, 1)
            let wake = d < 0 ? u * u : 0
            let shimmer = 0.85 + 0.3 * vnoise(f.time * 0.1, Float(k) * 0.05 + Float(idx))
            let mixed = mix(Palette.violet, Palette.magenta, hash01(k + 17, idx * 31 + 5))
            // a little paler than the pure colours, so the thin dots still read
            let tone = mix(mixed / max(mixed.x, max(mixed.y, mixed.z)), Palette.star, 0.25)
            let p = (b.e1 * cos(th) + b.e2 * sin(th)) * b.a
            buf.plot(f.cam.project(p), g, tone * ((base + (0.85 - base) * wake) * shimmer))
        }
    }

    // MARK: spheres

    /// Ray casts a sphere: every cell of its screen box that it covers gets its
    /// surface colour and a character, and a sphere smaller than a cell is one dot.
    private func drawBall(_ bl: Ball, _ c: V3, _ buf: CellBuffer, _ f: Frame) {
        let cam = f.cam
        let s = cam.project(c)
        guard s.z > 0.05 else { return }
        let rRows = bl.radius * cam.focal / s.z
        let rCols = rRows * cam.aspect

        // bounding box of the disc, padded by a cell
        let x0 = s.x - rCols - 1, x1 = s.x + rCols + 1
        let y0 = s.y - rRows - 1, y1 = s.y + rRows + 1
        if x1 < 0 || y1 < 0 || x0 >= Float(f.cols) || y0 >= Float(f.rows) { return }
        let c0 = max(0, Int(max(x0, 0))), c1 = min(f.cols - 1, Int(min(x1, Float(f.cols))))
        let r0 = max(0, Int(max(y0, 0))), r1 = min(f.rows - 1, Int(min(y1, Float(f.rows))))
        guard c0 <= c1, r0 <= r1 else { return }

        let ramp = rCols < 4 ? Planets.smallRamp : Ramp.planet
        let spin = bl.spinPhase + bl.spinRate * f.time
        let cs = cos(spin), sn = sin(spin)
        var hits = 0
        for r in r0...r1 {
            for cc in c0...c1 {
                let d = cam.ray(Float(cc) + 0.5, Float(r) + 0.5)
                guard let hit = raySphere(cam.pos, d, c, bl.radius) else { continue }
                let t0 = hit.0
                let p = cam.pos + d * t0
                let n = (p - c) / bl.radius
                // the surface point in the spun frame: the texture turns with the body
                let x = simd_dot(n, bl.sx), y = simd_dot(n, bl.sy), z = simd_dot(n, bl.axis)
                let b = V3(x * cs - y * sn, x * sn + y * cs, z)
                let (tex, tone) = Planets.surface(bl, b)
                let facing = clampf(-simd_dot(n, norm(d)), 0, 1)
                let lam = simd_dot(n, Solar.toStar(p))
                let (col, shade) = Planets.lit(tex, tone, lam, facing)
                buf.put(r * f.cols + cc, t0, glyph(0.12 + 0.88 * shade, ramp), col)
                hits += 1
            }
        }

        // a sphere smaller than a cell still shows as one dot, in its lit colour
        if hits == 0 && s.x >= 0 && s.y >= 0 && s.x < Float(f.cols) && s.y < Float(f.rows) {
            let view = norm(cam.pos - c)
            let lam = simd_dot(view, Solar.toStar(c + view * bl.radius))
            let (col, _) = Planets.lit(bl.tint, 0.5, lam, 1)
            buf.put(Int(s.y) * f.cols + Int(s.x), s.z, rRows < 0.35 ? ch(".") : ch("o"), col)
        }
    }

    /// Colour and brightness of the surface at `b` (a point on the unit sphere, in
    /// the spun frame). The second value is how bright the texture is, 0…1.
    private static func surface(_ bl: Ball, _ b: V3) -> (V3, Float) {
        let off = bl.off
        switch bl.kind {
        case .rocky:
            return rock(bl.tint, off, b)
        case .clouds:
            // warped fbm: swirling violet-magenta bands, pale lilac where the cloud is thick
            let w = fbm3(b * 1.6 + off, octaves: 3)
            let v = fbm3(b * 3.2 + V3(w, w, w) * 2.5, octaves: 3)
            let bands = 0.5 + 0.5 * sin(b.z * 6 + w * 5)
            let swirl = clampf(0.55 * v + 0.45 * bands, 0, 1)
            let violetMagenta = mix(Palette.violet, Palette.magenta, smooth(0.3, 0.7, w))
            return (mix(violetMagenta, rgb(200, 150, 240), smooth(0.45, 0.85, swirl)), swirl)
        case .ocean:
            // continents by a noise threshold, oceans from deep blue to cyan, pale cloud wisps
            let land = fbm3(b * 2.0 + off, octaves: 4)
            let coast = smooth(0.5, 0.53, land)
            let sea = mix(rgb(40, 110, 200), Palette.cyan, 0.4 * smooth(0.3, 0.7, fbm3(b * 5 + off * 1.3, octaves: 2)))
            let ground = mix(Palette.amber, Palette.gold, clampf((land - 0.5) * 4, 0, 1))
            let cloud = smooth(0.56, 0.72, fbm3(b * 4 + off * 1.7, octaves: 3))
            let col = mix(mix(sea, ground, coast), rgb(230, 235, 245), 0.7 * cloud)
            return (col, 0.35 + 0.35 * coast + 0.3 * cloud)
        case .desert:
            // rust to amber, darker patches, and a small pale polar cap
            let f = fbm3(b * 2.4 + off, octaves: 3)
            let dune = smooth(0.5, 0.68, fbm3(b * 3.5 + off * 0.5, octaves: 3))
            var col = mix(rgb(200, 90, 40), Palette.amber, smooth(0.35, 0.7, f))
            col = mix(col, rgb(120, 46, 26), 0.7 * dune)
            let cap = smooth(0.78, 0.9, abs(b.z))
            col = mix(col, rgb(236, 226, 218), cap)
            return (col, clampf(0.4 + 0.4 * f - 0.2 * dune + 0.4 * cap, 0, 1))
        case .gas:
            return gas(bl, b, off)
        case .ice:
            // cyan to teal, with soft faint bands
            let lat = asin(clampf(b.z, -1, 1))
            let wave = sin(lat * 6 + bl.bands.x + 0.8 * fbm3(b * 1.5 + off, octaves: 2))
            let col = mix(rgb(40, 140, 160), rgb(70, 200, 220), 0.45 + 0.2 * wave)
            return (col, 0.5 + 0.15 * wave)
        }
    }

    /// Craters on a grey or tinted rock, for planet 1 and the moons.
    private static func rock(_ tint: V3, _ off: V3, _ b: V3) -> (V3, Float) {
        let big = fbm3(b * 2.2 + off, octaves: 3)
        let q = b * 6 + off
        let crater = smooth(0.66, 0.82, vnoise3(q.x, q.y, q.z))
        let albedo = clampf(0.82 + 0.25 * (big - 0.5) - 0.25 * crater, 0.3, 1)
        return (tint * albedo, albedo)
    }

    /// Gold, cream and amber bands, paler than the giant's, and a small red oval storm.
    private static func gas(_ bl: Ball, _ b: V3, _ off: V3) -> (V3, Float) {
        let lat = asin(clampf(b.z, -1, 1))
        let lon = atan2(b.y, b.x)
        // slow turbulence moves the band edges
        let turb = fbm3(V3(cos(lon), sin(lon), lat * 4) * 1.7 + off, octaves: 2)
        let warp = lat + 0.05 * (turb - 0.5)
        let wave = 0.5 * sin(warp * 9 + bl.bands.x)
            + 0.3 * sin(warp * 17 + bl.bands.y)
            + 0.2 * sin(warp * 31 + bl.bands.z)
        let tone = clampf(0.5 + 0.5 * wave, 0, 1)
        var col = mix(rgb(206, 120, 44), Palette.amber, smooth(0, 0.45, tone))
        col = mix(col, Palette.gold, smooth(0.45, 0.85, tone))
        col = mix(col, rgb(255, 234, 186), 0.6 * smooth(0.8, 1, tone))
        // the oval storm: an ellipse in latitude and longitude, as on the giant
        var dl = lon - bl.stormLon
        dl -= TAU * (dl / TAU).rounded()
        let dla = lat - bl.stormLat
        let sq = ((dl / 0.40) * (dl / 0.40) + (dla / 0.10) * (dla / 0.10)).squareRoot()
        let storm = 1 - smooth(0.75, 1, sq)
        col = mix(col, rgb(196, 72, 36), 0.85 * storm)
        return (col, tone)
    }

    /// Colour and shade of a surface cell. `tex` is its texture colour, `tone` how
    /// bright the texture is, `lam` the light from the star and `facing` 1 at the
    /// middle of the disc. The colour is capped so that no channel goes above 0.9.
    @inline(__always) private static func lit(_ tex: V3, _ tone: Float, _ lam: Float, _ facing: Float) -> (V3, Float) {
        let k = smooth(-0.12, 0.35, lam)
        let sunLit = 0.45 + 0.5 * max(lam, 0)
        var col = mix(dark, tex * sunLit, k) * (0.7 + 0.3 * facing)
        col = pointwiseMin(col, V3(repeating: 0.9))
        let bright = k * sunLit + (1 - k) * 0.1
        let shade = clampf((0.6 * bright + 0.4 * tone) * (0.7 + 0.3 * facing), 0, 1)
        return (col, shade)
    }

    // MARK: ring

    /// The thin ring of planet 6, in its equator plane: sparse dots, the lit side brighter.
    /// The planet hides the far half by the depth buffer, as the cells are drawn after it.
    private func drawRing(_ b: Body, _ c: V3, _ buf: CellBuffer, _ f: Frame) {
        let across = f.cam.focal * f.cam.aspect / max(f.cam.depth(c), 1)
        let toStar = Solar.toStar(c)
        for (k, rr) in Planets.ringRadii.enumerated() {
            let steps = max(Int(TAU * rr * across * 2), 64)
            for j in 0..<steps {
                let h = hash01(j, k * 97 + 3)
                if h > 0.4 { continue }
                let th = TAU * Float(j) / Float(steps)
                let p = c + (b.ball.sx * cos(th) + b.ball.sy * sin(th)) * rr
                let lit = smooth(-0.3, 0.6, simd_dot(norm(p - c), toStar))
                let col = mix(rgb(60, 80, 92), rgb(200, 220, 226), lit) * (0.22 + 0.2 * lit)
                let g: UInt8 = h < 0.15 ? ch(":") : ch(".")
                buf.plot(f.cam.project(p), g, col)
            }
        }
    }
}
