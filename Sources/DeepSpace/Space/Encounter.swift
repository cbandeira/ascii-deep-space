import Foundation
import simd

/// Now and then a lone star or a small planet passes close by. It sits still in
/// the world, ahead of the eye: the eye comes up to it, it grows, slides out of
/// the picture at the side, and is gone once it is behind the eye.
final class Encounter: Layer {
    private enum Kind { case star, rocky, banded }

    /// One passing object. Fixed for the whole pass.
    private struct Body {
        let kind: Kind
        let pos: V3          // world position (fixed)
        let radius: Float    // world units
        let tint: V3         // star: its colour; rocky planet: its base colour
        let axis: V3         // planet: spin axis (bands run round it, the ring lies across it)
        let ring: Bool
        let texOff: V3       // where on the surface noise the object starts
        let salt: Int        // per-object hash offset for the corona and the ringlets
        let spawn: Float     // time it appeared, s
    }

    private let course: Course
    private var rng: RNG
    private var body: Body?
    /// when the next object is due, while none is passing
    private var nextAt: Float

    /// how far ahead of the eye an object appears, in world units
    private static let ahead: Float = 120
    /// an object is dropped beyond this distance
    private static let farLimit: Float = 150
    private static let starTints: [V3] = [Palette.gold, Palette.amber, rgb(200, 222, 255), rgb(236, 96, 40)]
    /// the shadowed side of anything, deep blue and dim but visible
    private static let night = V3(0.06, 0.11, 0.27)
    /// grey-amber rock
    private static let rock = rgb(176, 150, 120)

    init(course: Course, seed: UInt64) {
        self.course = course
        var g = RNG(seed)
        nextAt = g.range(40, 90)
        rng = g
    }

    func step(dt: Float, time: Float) {
        if let b = body {
            let rel = b.pos - course.pos
            if simd_dot(rel, course.fwd) < 0 || simd_length(rel) > Encounter.farLimit {
                body = nil
                nextAt = time + rng.range(120, 300)
            }
            return
        }
        if time >= nextAt { body = spawn(time) }
    }

    /// A new object ahead of the eye, 4.5 to 10 units to one side of its path, so
    /// the closest part of the pass is still on screen.
    private func spawn(_ time: Float) -> Body {
        // mostly to the sides (near the right or left axis), sometimes above or below
        let side = rng.uni() < 0.7
        let a = side ? (rng.int(2) == 0 ? 0 : Float.pi) + rng.range(-0.5, 0.5) : rng.range(0, TAU)
        let lateral = rng.range(4.5, 10)
        let dir = course.right * cos(a) + course.up * sin(a)
        let pos = course.pos + course.fwd * Encounter.ahead + dir * lateral

        let isStar = rng.uni() < 0.55
        let kind: Kind
        let tint: V3
        if isStar {
            kind = .star
            tint = Encounter.starTints[rng.int(Encounter.starTints.count)]
        } else {
            kind = rng.uni() < 0.5 ? .rocky : .banded
            tint = Encounter.rock
        }
        let radius = isStar ? rng.range(0.5, 1.1) : rng.range(0.5, 1.0)
        let axis = norm(V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1)))
        let ring = !isStar && rng.uni() < 0.3
        let texOff = V3(rng.range(0, 40), rng.range(0, 40), rng.range(0, 40))
        let salt = Int(truncatingIfNeeded: rng.next() & 0xFFFF)
        return Body(kind: kind, pos: pos, radius: radius, tint: tint, axis: axis, ring: ring,
                    texOff: texOff, salt: salt, spawn: time)
    }

    /// Fades in over the first 10 s, and out as it comes within 6 units of the eye.
    @inline(__always) private func fadeOf(_ b: Body, _ z: Float, _ t: Float) -> Float {
        smooth(0, 10, t - b.spawn) * smooth(0, 6, z)
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        guard let b = body else { return }
        let cam = f.cam
        let z = simd_dot(b.pos - cam.pos, cam.fwd)
        let fade = fadeOf(b, z, f.time)
        if fade <= 0 || z <= 0.05 { return }
        let s = cam.project(b.pos)
        let rR = b.radius * cam.focal / s.z      // apparent radius, in rows
        if rR < 1 {
            // far away: one character, brighter as it grows, so it emerges from a point
            let toEye = norm(cam.pos - b.pos)
            if b.kind == .star {
                let (_, c) = starFace(b, toEye, 1, f.time, 1)
                buf.plot(s, ch("*"), c * (rR.squareRoot() * fade))
            } else {
                let (_, c) = planetFace(b, toEye, 1, f.sun, 1)
                buf.plot(s, ch("o"), c * (rR.squareRoot() * fade))
            }
            return
        }
        disc(buf, b, f, s, rR, fade)
    }

    /// The object as a disc of cells: the lit face, and the corona (a star) or
    /// the ring (a planet). Only the cells its disc and corona can cover are tested.
    private func disc(_ buf: CellBuffer, _ b: Body, _ f: Frame, _ s: V3, _ rR: Float, _ fade: Float) {
        let cam = f.cam
        let aspect = cam.aspect
        let o = cam.pos
        let t = f.time
        let oct = rR > 20 ? 1 : 3          // fewer octaves when the disc covers much of the screen
        let grow = smooth(1, 4, rR)        // corona and ring fade in as the disc grows
        let cw = 2.5 * f.density           // corona width, in rows
        let reach: Float = b.kind == .star ? rR + cw : (b.ring ? 2.4 * rR : rR) + 1
        let cx = s.x, cy = s.y
        if cx + reach * aspect < 0 || cx - reach * aspect >= Float(f.cols) || cy + reach < 0 || cy - reach >= Float(f.rows) {
            return
        }
        let c0 = Int(clampf((cx - reach * aspect).rounded(.down), 0, Float(f.cols - 1)))
        let c1 = Int(clampf((cx + reach * aspect).rounded(.up), 0, Float(f.cols - 1)))
        let r0 = Int(clampf((cy - reach).rounded(.down), 0, Float(f.rows - 1)))
        let r1 = Int(clampf((cy + reach).rounded(.up), 0, Float(f.rows - 1)))
        let sun = f.sun
        for r in r0...r1 {
            let dy = Float(r) + 0.5 - cy
            for c in c0...c1 {
                let dx = (Float(c) + 0.5 - cx) / aspect      // in rows
                let dist = (dx * dx + dy * dy).squareRoot()
                if dist > reach { continue }
                let i = r * f.cols + c
                let d = cam.ray(Float(c) + 0.5, Float(r) + 0.5)
                var surf = Float.greatestFiniteMagnitude
                var n = V3.zero
                if let hit = raySphere(o, d, b.pos, b.radius), hit.0 > 0 {
                    surf = hit.0
                    n = (o + d * hit.0 - b.pos) / b.radius
                }
                if b.kind == .star {
                    if surf < .greatestFiniteMagnitude {
                        let (g, col) = starFace(b, n, clamp01(-simd_dot(n, norm(d))), t, oct)
                        buf.put(i, surf, g, col * fade)
                    } else if dist < rR + cw {
                        corona(buf, b, i, c, r, dx, dy, dist, rR, cw, s.z, t, fade * grow)
                    }
                    continue
                }
                // a ring in front of the planet shows through; behind it, the planet hides it
                if b.ring, let ring = ringHit(b, o, d), ring.t < surf, ring.a > 0 {
                    let k = 0.3 + 0.7 * smooth(0, 0.6, abs(simd_dot(b.axis, sun)))
                    let col = mix(Encounter.night, rgb(214, 190, 150) * 0.8, k)
                    buf.put(i, ring.t, ring.a > 0.6 ? ch(":") : ch("."), col * (ring.a * 0.8 * grow * fade))
                    continue
                }
                if surf < .greatestFiniteMagnitude {
                    let (g, col) = planetFace(b, n, clamp01(-simd_dot(n, norm(d))), sun, oct)
                    buf.put(i, surf, g, col * fade)
                }
            }
        }
    }

    /// Light on the backdrop round a star: warm, strong near it, fading out to
    /// about 5 cells. Kept under 0.15.
    func light(_ backdrop: inout [V3], _ f: Frame) {
        guard let b = body, b.kind == .star else { return }
        let cam = f.cam
        let z = simd_dot(b.pos - cam.pos, cam.fwd)
        let fade = fadeOf(b, z, f.time)
        if fade <= 0 || z <= 0.05 { return }
        let s = cam.project(b.pos)
        let rR = b.radius * cam.focal / s.z
        let reach = rR + 5 * f.density
        let amp = 0.12 * fade * min(1, rR.squareRoot())
        let aspect = cam.aspect
        let c0 = Int(clampf((s.x - reach * aspect).rounded(.down), 0, Float(f.cols - 1)))
        let c1 = Int(clampf((s.x + reach * aspect).rounded(.up), 0, Float(f.cols - 1)))
        let r0 = Int(clampf((s.y - reach).rounded(.down), 0, Float(f.rows - 1)))
        let r1 = Int(clampf((s.y + reach).rounded(.up), 0, Float(f.rows - 1)))
        for r in r0...r1 {
            let dy = Float(r) + 0.5 - s.y
            for c in c0...c1 {
                let dx = (Float(c) + 0.5 - s.x) / aspect
                let dist = (dx * dx + dy * dy).squareRoot()
                if dist >= reach { continue }
                let x = dist / reach
                let fall = (1 - x) * (1 - x)
                backdrop[r * f.cols + c] += b.tint * (amp * fall)
            }
        }
    }

    /// Glyph and colour of a star at unit normal `n`, seen with `facing`
    /// (1 in the middle of the disc, 0 at the limb): a bright limb-darkened
    /// face with slow granulation.
    private func starFace(_ b: Body, _ n: V3, _ facing: Float, _ t: Float, _ oct: Int) -> (UInt8, V3) {
        let limb = 0.5 + 0.5 * pow(facing, 0.6)
        let gran = fbm3(n * 5 + V3(0, 0, t * 0.01), octaves: oct)
        let u = clamp01(1 - facing - 0.4 * (gran - 0.5))
        let centre = mix(b.tint, rgb(255, 250, 240), 0.5)
        let c = mix(centre, b.tint, smooth(0, 0.8, u))
        let bright = 0.85 * limb * (1 + 0.5 * (gran - 0.5))
        let colour = pointwiseMin(c * bright, V3(repeating: 0.9))
        let v = clamp01(0.45 * facing + 0.3 * gran)
        return (glyph(0.15 + 0.85 * v, Ramp.planet), colour)
    }

    /// Glyph and colour of a planet at unit normal `n`: lit from `sun` with a
    /// soft terminator, the night side deep blue. Rocky: patches; banded: bands.
    private func planetFace(_ b: Body, _ n: V3, _ facing: Float, _ sun: V3, _ oct: Int) -> (UInt8, V3) {
        let big = fbm3(n * 2.2 + b.texOff, octaves: oct)
        let albedo: Float
        let base: V3
        if b.kind == .banded {
            // wavy latitude bands in violet and cyan, some amber, as a small gas giant
            let s = sin(simd_dot(n, b.axis) * 15 + 3 * (big - 0.5))
            base = mix(mix(Palette.violet, Palette.cyan, smooth(-0.35, 0.35, s)), Palette.amber, smooth(0.5, 0.9, s))
            albedo = 0.85 + 0.15 * big
        } else {
            // darker patches where the noise is high
            let patch = smooth(0.5, 0.64, fbm3(n * 1.3 + b.texOff + V3(9, 3, 5), octaves: 2))
            albedo = clampf(0.85 + 0.3 * (big - 0.5) - 0.4 * patch, 0.3, 1)
            base = b.tint
        }
        let k = smooth(-0.12, 0.3, simd_dot(n, sun))      // soft terminator
        let shade = clamp01((0.22 + 0.75 * albedo * k) * (0.55 + 0.45 * smooth(0, 0.5, facing)))
        var col = mix(Encounter.night, base * (0.6 + 0.4 * albedo) * 0.9, k)
        col *= 0.75 + 0.25 * facing
        return (glyph(shade, Ramp.planet), col)
    }

    /// Where a ray meets the planet's ring: depth, and how dense the ringlet
    /// is there (0 in a gap). Nil if the ray misses the ring plane between the radii.
    @inline(__always) private func ringHit(_ b: Body, _ o: V3, _ d: V3) -> (t: Float, a: Float)? {
        let den = simd_dot(d, b.axis)
        if abs(den) < 1e-6 { return nil }
        let t = simd_dot(b.pos - o, b.axis) / den
        if t <= 0 { return nil }
        let rr = simd_length(o + d * t - b.pos) / b.radius      // in planet radii
        if rr < 1.3 || rr > 2.3 { return nil }
        // ringlets: a hashed value per 1/24 of a radius, soft at both edges
        let band = hash01(Int(rr * 24), b.salt)
        let edge = smooth(1.3, 1.36, rr) * (1 - smooth(2.22, 2.3, rr))
        return (t, smooth(0.3, 0.8, band) * edge)
    }

    /// The dotted corona of a star, a few cells wide just outside its disc. Each
    /// cell has a fixed hashed threshold, so it is dotted and does not flicker.
    @inline(__always) private func corona(_ buf: CellBuffer, _ b: Body, _ i: Int, _ c: Int, _ r: Int,
                                          _ dx: Float, _ dy: Float, _ dist: Float, _ rR: Float, _ cw: Float,
                                          _ z: Float, _ t: Float, _ level: Float) {
        let k = clamp01((dist - rR) / cw)     // 0 at the disc's edge, 1 at the outer edge
        let a = atan2(dy, dx)
        let ca = cos(a), sa = sin(a)
        // noise on a circle round the star, so that there is no seam
        let n = 0.65 * vnoise3(ca * 1.6, sa * 1.6, t * 0.02) + 0.35 * vnoise3(ca * 4 + 9.1, sa * 4 - 3.3, t * 0.03)
        let fall = 1 - k
        let str = n * n * 1.7 * fall * fall
        let h = hash01(c &+ b.salt, r)
        let vis = smooth(h, h + 0.1, str)
        if vis <= 0.01 { return }
        let h2 = hash01(c &* 3 &+ b.salt, r &+ 11)
        let g: UInt8
        if fall > 0.6 && h2 > 0.93 {
            g = ch("*")
        } else if fall > 0.45 {
            g = ch(":")
        } else {
            g = h2 > 0.5 ? ch("'") : ch(".")
        }
        // the star's colour at the limb, magenta at the outer edge
        let col = mix(b.tint, Palette.magenta, smooth(0.5, 1, k))
        buf.put(i, z, g, col * ((0.2 + 0.4 * clamp01(str)) * vis * level))
    }
}
