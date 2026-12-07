import Foundation
import simd

/// The asteroid belt: rocks going round the star between the inner and the outer
/// planets. Each rock's place is worked out from its orbit at the time, so nothing
/// steps. The inner rocks are quicker (Kepler), so the belt shears over the minutes.
final class Belt: Layer {
    private struct Rock {
        let a: Float          // orbit radius
        let omega: Float      // angular speed, radians per second
        let phase: Float      // angle at time 0
        let sinInc: Float     // sine of the inclination of the orbit
        let node: Float       // where the orbit crosses the plane y = 0
        let glyph: UInt8
        let base: Float       // brightness before the light, 0.15…0.5
        let tint: V3          // dusty tan towards amber
        let wobble: Float     // tumble speed, radians per second
        let wobblePhase: Float
    }

    private var rocks: [Rock] = []

    init(seed: UInt64, count: Int) {
        var rng = RNG(seed)
        rocks.reserveCapacity(count)
        for _ in 0..<count {
            // denser towards the middle of the belt: the mean of two draws
            let a = lerp(Solar.beltInner, Solar.beltOuter, (rng.uni() + rng.uni()) / 2)
            let phase = rng.range(0, TAU)
            let inc = rng.range(0, 2.5) * .pi / 180
            let node = rng.range(0, TAU)
            // mostly small dots; a few bigger and brighter ones
            let u = rng.uni()
            let glyph: UInt8
            if u < 0.85 {
                glyph = ch(".")
            } else if u < 0.95 {
                glyph = rng.uni() < 0.5 ? ch(",") : ch("'")
            } else if u < 0.99 {
                glyph = ch(":")
            } else {
                glyph = ch("o")
            }
            let base = u >= 0.99 ? rng.range(0.4, 0.5) : rng.range(0.15, 0.5)
            let tint = mix(rgb(180, 150, 120), Palette.amber, rng.range(0.2, 0.8))
            rocks.append(Rock(a: a, omega: TAU / Solar.period(a), phase: phase,
                              sinInc: sin(inc), node: node, glyph: glyph, base: base,
                              tint: tint, wobble: rng.range(0.3, 1.2),
                              wobblePhase: rng.range(0, TAU)))
        }
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        let t = f.time
        let eye = f.cam.pos
        for r in rocks {
            let th = r.phase + r.omega * t
            let p = V3(r.a * cos(th), r.a * r.sinInc * sin(th - r.node), r.a * sin(th))
            let s = f.cam.project(p)
            if s.z <= 0.1 { continue }
            // a rock between the eye and the star shows its dark side
            let lit = 0.5 + 0.5 * simd_dot(Solar.toStar(p), norm(eye - p))
            let tumble = 0.8 + 0.2 * sin(t * r.wobble + r.wobblePhase)
            let k = min(1.6 * r.base * (0.3 + 0.7 * lit) * tumble, 0.75)
            let col = mix(r.tint, Palette.deepBlue, 0.6 * (1 - lit)) * k
            buf.plot(s, r.glyph, col)
        }
    }
}
