import Foundation
import simd

/// Stars at real distances in a cube round the eye, drifting past with
/// parallax: near ones slide across the view, far ones barely move. The cube
/// repeats through space (`Deep.wrap`), and a star fades to nothing at the
/// cube's edge, so a star that pops to the other side is never seen to pop.
final class DeepStars: Layer {
    private struct Star {
        var pos: V3              // place in the cube, 0…Deep.box per axis
        var col: V3
        var b: Float             // intrinsic brightness, most faint and few bright
        var mid: UInt8           // glyph of a mid-bright star: ' or +
        var w1: Float, p1: Float // twinkle: two incommensurate sines
        var w2: Float, p2: Float
    }
    private let course: Course
    private var stars: [Star] = []

    /// stars in the cube; the view holds about one in thirty-five at a time
    private static let count = 8000
    /// distance at which a star looks as bright as its intrinsic brightness
    private static let r0: Float = 40

    init(course: Course, seed: UInt64) {
        self.course = course
        var rng = RNG(seed)
        stars.reserveCapacity(Self.count)
        for _ in 0..<Self.count {
            let pos = V3(rng.range(0, Deep.box), rng.range(0, Deep.box), rng.range(0, Deep.box))
            let b = 0.22 + 0.78 * pow(rng.uni(), 6)
            // colours as in Starfield: mostly white, some cyan, gold, magenta
            let k = rng.uni()
            let col: V3
            if k < 0.12 {
                col = mix(Palette.star, Palette.cyan, 0.6)
            } else if k < 0.22 {
                col = mix(Palette.star, Palette.gold, 0.7)
            } else if k < 0.235 {
                col = mix(Palette.star, Palette.magenta, 0.6)
            } else {
                col = Palette.star
            }
            let mid: UInt8 = rng.uni() < 0.5 ? ch("'") : ch("+")
            stars.append(Star(pos: pos, col: col, b: b, mid: mid,
                              w1: rng.range(0.3, 1.4), p1: rng.range(0, TAU),
                              w2: rng.range(0.3, 1.4), p2: rng.range(0, TAU)))
        }
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        let eye = course.local
        let half = Deep.box / 2
        let fadeFrom = 0.35 * Deep.box
        for s in stars {
            // the nearest copy of the star to the eye, in world units
            let rel = Deep.wrap(s.pos - eye)
            let p = f.cam.pos + rel
            guard f.cam.depth(p) > 0.3 else { continue }

            // fades to 0 at the cube's edge, where the star pops to the other side
            let a = V3(Swift.abs(rel.x), Swift.abs(rel.y), Swift.abs(rel.z))
            let m = max(a.x, max(a.y, a.z))
            let edge = 1 - smooth(fadeFrom, half, m)

            // the nearer, the brighter (1/d), and very near ones fade out
            // so nothing huge fills the screen
            let d = simd_length(rel)
            let near = smooth(0.5, 1.2, d)
            let base = min(s.b * clampf(Self.r0 / d, 0.35, 1.8) * edge * near, 1)
            guard base > 0.01 else { continue }

            // the glyph follows the brightness without the twinkle, so it does not flicker
            let glyph: UInt8 = base < 0.3 ? ch(".") : base < 0.6 ? s.mid : ch("*")
            // calm: never below 0.75 of the brightness
            let tw = 0.875 + 0.125 * sin(f.time * s.w1 + s.p1) * sin(f.time * s.w2 + s.p2)
            let val = min(base * tw, 1)
            let q = f.cam.project(p)
            buf.plot(q, glyph, s.col * val)

            // a star closer than about 3 units gets a faint cross, sized in cells
            let arm = (1 - smooth(2, 3, d)) * 0.5 * val
            if arm > 0.01 {
                let across = max(Int((1.5 * f.density).rounded()), 1)
                let up = max(Int((0.75 * f.density).rounded()), 1)
                let c = s.col * arm
                for j in 1...across {
                    let x = Float(j)
                    buf.plot(V3(q.x - x, q.y, q.z), ch("-"), c)
                    buf.plot(V3(q.x + x, q.y, q.z), ch("-"), c)
                }
                for j in 1...up {
                    let y = Float(j)
                    buf.plot(V3(q.x, q.y - y, q.z), ch("|"), c)
                    buf.plot(V3(q.x, q.y + y, q.z), ch("|"), c)
                }
            }
        }
    }
}
