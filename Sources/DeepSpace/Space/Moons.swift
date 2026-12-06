import Foundation
import simd

/// Moons going round the giant. Each has its own inclined orbit outside the
/// rings, is locked to the planet like a real moon, and is lit from the left.
/// A faint dotted trace shows each orbit.
final class Moons: Layer {
    private struct Moon {
        let orbit: Float          // radius of the orbit (world units)
        let omega: Float          // radians per second, round the normal
        let phase: Float
        let normal: V3            // normal of the orbit plane (unit)
        let e1: V3, e2: V3        // in-plane axes, e2 = normal × e1
        let radius: Float
        let tint: V3
        let texOff: V3            // where on the surface texture this moon starts
        let seed: Float           // varies the trace shimmer per moon
    }

    private let geo: GiantGeometry
    private var moons: [Moon] = []
    /// orbit angles for the dotted traces, evenly spaced
    private let traceAngle: [Float]
    private static let traceCount = 180

    init(geometry: GiantGeometry, count: Int, seed: UInt64) {
        geo = geometry
        var rng = RNG(seed)
        let n = min(max(count, 1), 3)

        // a basis for the ring plane, to tilt the orbits about a random direction in it
        let axis = geometry.axis
        let helper = abs(axis.x) < 0.9 ? V3(1, 0, 0) : V3(0, 1, 0)
        let px = norm(simd_cross(axis, helper))
        let py = simd_cross(axis, px)

        let amber = rgb(244, 148, 36), cream = rgb(255, 236, 200)
        let pale = mix(Palette.gold, Palette.star, 0.25)
        let coolGrey = rgb(150, 172, 206)

        for i in 0..<n {
            // distinct bands outside the rings (ringOuter 2.3), inner moon first
            let orbit = 2.7 + Float(i) * 0.45 + rng.range(0, 0.3)
            let inc = rng.range(4, 12) * .pi / 180
            let beta = rng.range(0, TAU)
            let u = px * cos(beta) + py * sin(beta)
            // the axis tilted by `inc` about u (Rodrigues; axis is perpendicular to u)
            let nrm = norm(axis * cos(inc) + simd_cross(u, axis) * sin(inc))
            let h2 = abs(nrm.x) < 0.9 ? V3(1, 0, 0) : V3(0, 1, 0)
            let e1 = norm(simd_cross(h2, nrm))
            let e2 = simd_cross(nrm, e1)

            // periods 3–8 minutes, banded so that no two moons share one
            let period: Float
            switch i {
            case 0: period = rng.range(180, 300)
            case 1: period = rng.range(240, 400)
            default: period = rng.range(330, 480)
            }
            let radius = i == 0 ? rng.range(0.12, 0.15) : rng.range(0.08, 0.12)

            let base: V3
            switch i {
            case 0: base = mix(amber, cream, 0.5)   // warm, like the small orange moon, but not the planet's amber
            case 1: base = coolGrey
            default: base = pale
            }
            let vary = 0.93 + 0.14 * rng.uni()
            moons.append(Moon(orbit: orbit, omega: TAU / period, phase: rng.range(0, TAU),
                              normal: nrm, e1: e1, e2: e2, radius: radius,
                              tint: clamp01V(base * vary),
                              texOff: V3(rng.range(0, 40), rng.range(0, 40), rng.range(0, 40)),
                              seed: Float(i) * 7.3 + rng.range(0, 3)))
        }

        traceAngle = (0..<Moons.traceCount).map { Float($0) * TAU / Float(Moons.traceCount) }
    }

    /// A point on a moon's orbit at angle `a` round its normal.
    @inline(__always) private func orbitPoint(_ m: Moon, _ a: Float) -> V3 {
        geo.center + (m.e1 * cos(a) + m.e2 * sin(a)) * m.orbit
    }

    /// round characters only: a moon is a few cells across, and `#` or `%` would make it a block
    private static let ramp: [UInt8] = Array(".:oO0@".utf8)

    func draw(_ buf: CellBuffer, _ f: Frame) {
        // traces first, so that the moons written after them are not hidden by them
        for m in moons { drawTrace(m, buf, f) }
        for m in moons { drawMoon(m, buf, f) }
    }

    /// The dotted orbit, faint, hidden behind the planet, with a gap where the moon is.
    private func drawTrace(_ m: Moon, _ buf: CellBuffer, _ f: Frame) {
        let now = (m.phase + m.omega * f.time).truncatingRemainder(dividingBy: TAU)
        for (k, a) in traceAngle.enumerated() {
            if abs(wrapAngle(a - now)) < 0.25 { continue }
            let s = f.cam.project(orbitPoint(m, a))
            guard s.x >= 0, s.y >= 0, s.x < Float(f.cols), s.y < Float(f.rows) else { continue }
            let i = Int(s.y) * f.cols + Int(s.x)
            // only where nothing nearer (the planet, the ring) is in front
            if s.z >= buf.depth[i] { continue }

            let h = hash01(k, Int(m.seed * 100))
            let g: UInt8 = h > 0.85 ? ch("'") : ch(".")
            let shimmer = 0.85 + 0.3 * vnoise(f.time * 0.1, Float(k) * 0.05 + m.seed)
            // violet to magenta, dim: channels normalised, then scaled by 0.10–0.22
            let mixed = mix(Palette.violet, Palette.magenta, hash01(k + 17, Int(m.seed * 100)))
            let base = mixed / max(mixed.x, max(mixed.y, mixed.z))
            let b = (0.10 + 0.12 * h) * shimmer
            buf.glyph[i] = g
            buf.color[i] = base * b
        }
    }

    private func drawMoon(_ m: Moon, _ buf: CellBuffer, _ f: Frame) {
        let P = orbitPoint(m, m.phase + m.omega * f.time)
        let s = f.cam.project(P)
        guard s.z > 0.05 else { return }
        let rRows = m.radius * f.cam.focal / s.z
        let rCols = rRows * f.cam.aspect

        // bounding box of the disc, padded by a cell
        let x0 = s.x - rCols - 1, x1 = s.x + rCols + 1
        let y0 = s.y - rRows - 1, y1 = s.y + rRows + 1
        if x1 < 0 || y1 < 0 || x0 >= Float(f.cols) || y0 >= Float(f.rows) { return }
        let c0 = max(0, Int(max(x0, 0))), c1 = min(f.cols - 1, Int(min(x1, Float(f.cols))))
        let r0 = max(0, Int(max(y0, 0))), r1 = min(f.rows - 1, Int(min(y1, Float(f.rows))))

        // the surface is locked to the planet: its frame has the planet in one direction
        let towardPlanet = norm(geo.center - P)
        let w = m.normal
        let tang = simd_cross(w, towardPlanet)

        var hits = 0
        for r in r0...r1 {
            for cc in c0...c1 {
                let d = f.cam.ray(Float(cc) + 0.5, Float(r) + 0.5)
                guard let hit = raySphere(f.cam.pos, d, P, m.radius) else { continue }
                let t0 = hit.0
                let p = f.cam.pos + d * t0
                let n = (p - P) / m.radius
                let facing = clamp01(-simd_dot(n, norm(d)))   // 1 at the middle of the disc, 0 at the limb

                // craters and maria on the locked frame
                let q = V3(simd_dot(n, towardPlanet), simd_dot(n, w), simd_dot(n, tang)) * 2.2 + m.texOff
                let big = fbm3(q, octaves: 3)
                let mare = smooth(0.46, 0.6, fbm3(q * 0.6 + V3(9, 3, 5), octaves: 2))
                let crater = smooth(0.7, 0.86, vnoise3(q.x * 4.5, q.y * 4.5, q.z * 4.5))
                let albedo = clampf(0.82 + 0.25 * (big - 0.5) - 0.32 * mare - 0.18 * crater, 0.3, 1)

                // soft terminator, planet shadow, and the dark side kept faintly visible
                let lam = simd_dot(n, f.sun)
                let lf = smooth(-0.12, 0.3, lam)
                let sh = geo.shadow(p, sun: f.sun)
                let k = lf * (1 - 0.9 * sh)
                let shade = clamp01((0.22 + 0.75 * albedo * k) * (0.55 + 0.45 * smooth(0, 0.5, facing)))

                // lit parts take the moon's tint, the dark side deep blue, eclipse bluish
                let shadowCol = V3(0.06, 0.11, 0.27)
                let litCol = m.tint * (0.6 + 0.4 * albedo) * 0.9
                var col = mix(shadowCol, litCol, k)
                col = mix(col, rgb(64, 204, 236) * 0.35, sh * 0.6)
                col *= 0.75 + 0.25 * facing

                let i = r * f.cols + cc
                buf.put(i, t0, glyph(shade, Moons.ramp), col)
                hits += 1
            }
        }

        // a moon smaller than a cell still shows as a dot
        if hits == 0 && s.x >= 0 && s.y >= 0 && s.x < Float(f.cols) && s.y < Float(f.rows) {
            buf.put(Int(s.y) * f.cols + Int(s.x), s.z, ch("o"), m.tint * 0.4)
        }
    }
}

@inline(__always) private func clamp01V(_ v: V3) -> V3 { V3(clamp01(v.x), clamp01(v.y), clamp01(v.z)) }
