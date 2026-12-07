import Foundation
import simd

/// A comet on a long ellipse round the star. Its tails point away from the star,
/// the ion tail straight and the dust tail curved back along its track. It is in
/// view for a few minutes round perihelion, then goes out and a new orbit starts.
final class Comet: Layer {
    private struct Orbit {
        let p: V3              // unit, towards perihelion
        let v: V3              // unit, 90 degrees ahead in the direction of travel
        let a: Float           // semi-major axis
        let e: Float           // eccentricity
        let b: Float           // semi-minor axis, a √(1−e²)
        let period: Float
        var tPeri: Float       // time of the last perihelion
        var tEnd: Float        // next aphelion: the orbit ends there
    }

    private var rng: RNG
    private var orbit: Orbit
    /// offsets the shimmer of the tails, so each comet looks different
    private let phase: Float

    init(seed: UInt64) {
        var g = RNG(seed)
        var o = Comet.randomOrbit(&g)
        // for testing: perihelion 25 s after the first frame (as in Meteors.init)
        if ProcessInfo.processInfo.environment["ASCII_DEEP_SPACE_EVENTS_NOW"] != nil {
            o.tPeri = 25
        } else {
            // a random point on the orbit now
            o.tPeri = -g.uni() * o.period
        }
        o.tEnd = o.tPeri + o.period / 2
        orbit = o
        phase = g.range(0, 50)
        rng = g
    }

    /// A new orbit: perihelion 1.9…2.6, aphelion 16…22, tilted 5…25°, any direction of travel.
    private static func randomOrbit(_ g: inout RNG) -> Orbit {
        let q = g.range(1.9, 2.6), bigQ = g.range(16, 22)
        let a = (q + bigQ) / 2, e = (bigQ - q) / (bigQ + q)
        let tilt = g.range(5, 25) * .pi / 180
        let node = g.range(0, TAU)
        // the line of nodes, and the plane's second axis (tilted from the xz plane by `tilt`)
        let e1 = V3(cos(node), 0, sin(node))
        let e2 = V3(-sin(node), 0, cos(node)) * cos(tilt) + V3(0, sin(tilt), 0)
        let w = g.range(0, TAU)
        let p = e1 * cos(w) + e2 * sin(w)
        let normal = norm(simd_cross(e1, e2))
        let sense: Float = g.uni() < 0.5 ? 1 : -1      // prograde or retrograde
        let v = norm(simd_cross(normal, p)) * sense
        return Orbit(p: p, v: v, a: a, e: e, b: a * (1 - e * e).squareRoot(),
                     period: Solar.period(a), tPeri: 0, tEnd: 0)
    }

    func step(dt: Float, time: Float) {
        // past aphelion: a new orbit, starting at this aphelion
        while time > orbit.tEnd {
            let ts = orbit.tEnd
            var o = Comet.randomOrbit(&rng)
            o.tPeri = ts - o.period / 2
            o.tEnd = ts + o.period
            orbit = o
        }
    }

    /// Where the comet is at time `t` (from the star), and the unit direction it moves in.
    private func state(_ t: Float) -> (V3, V3) {
        let o = orbit
        let m = TAU * (t - o.tPeri) / o.period
        let mm = m - TAU * (m / TAU).rounded()                     // mean anomaly, −π…π
        // solve Kepler's equation E − e sin E = M by Newton
        var ea = o.e > 0.8 ? Float.pi : mm
        for _ in 0..<8 { ea -= (ea - o.e * sin(ea) - mm) / (1 - o.e * cos(ea)) }
        let pos = o.p * (o.a * (cos(ea) - o.e)) + o.v * (o.b * sin(ea))
        let vel = o.p * (-o.a * sin(ea)) + o.v * (o.b * cos(ea))
        return (pos, norm(vel))
    }

    /// Projected points along a line this many half-cells long, at most 96.
    @inline(__always) private func steps(_ from: V3, _ to: V3) -> Int {
        let d = simd_length(V3(to.x - from.x, to.y - from.y, 0))
        return min(max(Int((d * 2).rounded(.up)), 2), 96)
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        let (p, vd) = state(f.time)
        let r = simd_length(p)
        guard r <= 14 else { return }
        // 0 far out, 1 near the star
        let act = smooth(9, 2.5, r)
        let head = f.cam.project(p)
        guard head.z > 0.1 else { return }

        // head: a bright point, the nucleus
        buf.plot(head, act >= 0.4 ? ch("@") : ch("O"), rgb(220, 240, 255) * (0.35 + 0.5 * act))
        guard act > 0.02 else { return }

        // coma: eight dim cells round the head, 1–2 cells out
        let hx = head.x.rounded(.down), hy = head.y.rounded(.down)
        for k in 0..<8 {
            let ang = Float(k) * .pi / 4
            let rad = (1 + 0.5 * Float(k % 2)) * f.density
            let x = hx + (cos(ang) * rad).rounded()
            let y = hy + (sin(ang) * rad * 0.5).rounded()
            let g: UInt8 = k % 2 == 0 ? ch(":") : ch(".")
            buf.plot(V3(x, y, head.z), g, Palette.cyan * ((0.25 + 0.25 * hash01(k, 5)) * act))
        }

        // ion tail: straight, away from the star
        let dI = norm(p)
        let lenI = 0.6 + 5.4 * act
        let sideI = norm(simd_cross(dI, f.cam.fwd))
        let nI = steps(head, f.cam.project(p + dI * lenI))
        for k in 1...nI {
            let s = Float(k) / Float(nI)
            let wisp = (hash01(k, 21) * 2 - 1) * s * 0.06
            let q = f.cam.project(p + dI * (lenI * s) + sideI * wisp)
            // keep the head clear: a tail cell next to it is nearer the eye and would hide it
            guard q.z > 0.1, abs(q.x - head.x) > 1.5 || abs(q.y - head.y) > 1.5 else { continue }
            let shimmer = 0.7 + 0.6 * vnoise(s * 9, f.time * 0.6 + phase)
            let g: UInt8 = s < 0.2 ? ch(":") : (s < 0.55 ? ch("'") : ch("."))
            let col = mix(mix(Palette.cyan, Palette.star, 0.4), Palette.cyan, s) * (0.85 * act * pow(1 - s, 0.8) * shimmer)
            buf.plot(q, g, col)
        }

        // dust tail: wider and curved, bent back along the track
        let dD = norm(dI * 0.75 - vd * 0.25)
        let lenD = 0.5 + 3.5 * act
        let sideD = norm(simd_cross(dD, f.cam.fwd))
        let nD = steps(head, f.cam.project(p + dD * lenD - vd * (0.6 * lenD)))
        // three or four strands with hashed sideways offsets, so it reads as a fan
        for j in 0..<4 {
            let offset = (Float(j) - 1.5) * 0.6 + (hash01(j, 31) - 0.5) * 0.4
            let bright = 0.8 + 0.2 * hash01(j, 41)
            for k in 1...nD {
                let s = Float(k) / Float(nD)
                let w = p + dD * (lenD * s) - vd * (0.6 * lenD * s * s) + sideD * (offset * s * 0.25)
                let q = f.cam.project(w)
                guard q.z > 0.1, abs(q.x - head.x) > 1.5 || abs(q.y - head.y) > 1.5 else { continue }
                let g: UInt8 = s < 0.3 ? ch(":") : (s < 0.6 ? ch(",") : ch("."))
                let warm = s < 0.5 ? mix(Palette.gold, Palette.amber, s * 2)
                                   : mix(Palette.amber, rgb(120, 60, 30), (s - 0.5) * 2)
                buf.plot(q, g, warm * (0.6 * act * pow(1 - s, 1.0) * bright))
            }
        }
    }
}
