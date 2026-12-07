import Foundation
import simd

/// Fixed stars behind everything, with a few that twinkle and a few sparkles.
/// The stars cover the whole sky, as thick as `count` stars in one view, so
/// a camera that turns right round (the solar system's) never runs out of them.
/// They are laid out once the view size is known.
final class Starfield: Layer {
    private struct Star {
        var dir: V3                  // world direction
        var col: V3
        var b: Float                 // base brightness 0.15…1
        var glyph: UInt8
        var w1: Float, p1: Float     // twinkle: two incommensurate sines
        var w2: Float, p2: Float
        var sparkle: Float           // phase of the sparkle arms, or -1 for none
    }
    private var stars: [Star] = []
    private var cols = 0, rows = 0
    private let seed: UInt64
    /// stars in one view
    private let count: Int

    init(seed: UInt64, count: Int) {
        self.seed = seed
        self.count = count
    }

    /// Lays the stars out over the whole sky, as many as keep `count` in a view of this size.
    private func place(_ f: Frame) {
        cols = f.cols
        rows = f.rows
        // the view's solid angle, from its half-widths at distance 1
        let hx = Float(f.cols) / (2 * f.cam.focal * f.cam.aspect)
        let hy = Float(f.rows) / (2 * f.cam.focal)
        let view = 4 * asin(hx * hy / ((1 + hx * hx) * (1 + hy * hy)).squareRoot())
        // (the field used to be 1.5 views across each way; keep its density)
        let n = min(Int(Float(count) / 2.25 * 4 * .pi / max(view, 1e-3)), 80_000)
        var rng = RNG(seed)
        var list: [Star] = []
        list.reserveCapacity(n)
        for _ in 0..<n {
            // uniform on the sphere
            let z = rng.range(-1, 1), a = rng.range(0, TAU)
            let r = (1 - z * z).squareRoot()
            let dir = V3(r * cos(a), z, r * sin(a))
            // most faint, few bright
            let b = 0.22 + 0.78 * pow(rng.uni(), 6)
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
            let glyph: UInt8 = b < 0.4 ? (rng.uni() < 0.7 ? ch(".") : ch("'")) : b < 0.75 ? ch("+") : ch("*")
            list.append(Star(dir: dir, col: col, b: b, glyph: glyph,
                             w1: rng.range(0.3, 1.4), p1: rng.range(0, TAU),
                             w2: rng.range(0.3, 1.4), p2: rng.range(0, TAU), sparkle: -1))
        }
        // the brightest 1% get sparkle arms
        list.sort { $0.b > $1.b }
        for i in 0..<min(max(list.count / 100, 1), list.count) { list[i].sparkle = rng.range(0, TAU) }
        stars = list
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        if f.cols != cols || f.rows != rows { place(f) }
        let fwd = f.cam.fwd
        for s in stars where simd_dot(s.dir, fwd) > 0.05 {
            // calm, smooth, never below half: no flashing
            let b = s.b * (0.75 + 0.25 * sin(f.time * s.w1 + s.p1) * sin(f.time * s.w2 + s.p2))
            let p = f.cam.project(f.cam.pos + s.dir * 1000)
            buf.plot(V3(p.x, p.y, Far.stars), s.glyph, s.col * b)
            if s.sparkle >= 0 {
                // four faint arms whose length breathes slowly; cells are twice as
                // tall as wide, so the vertical arms are half as long in cells
                let len = (1.6 + 1.0 * sin(f.time * 0.05 + s.sparkle)) * f.density
                let across = max(Int(len.rounded()), 1)
                let up = max(Int((len * 0.5).rounded()), 1)
                let c = s.col * (0.4 * b)
                for j in 1...across {
                    let d = Float(j)
                    buf.plot(V3(p.x - d, p.y, Far.stars), ch("-"), c)
                    buf.plot(V3(p.x + d, p.y, Far.stars), ch("-"), c)
                }
                for j in 1...up {
                    let d = Float(j)
                    buf.plot(V3(p.x, p.y - d, Far.stars), ch("|"), c)
                    buf.plot(V3(p.x, p.y + d, Far.stars), ch("|"), c)
                }
            }
        }
    }
}
