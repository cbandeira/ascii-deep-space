import Foundation
import simd

/// The violet and magenta gas band across the sky. It sits at infinity, so each
/// cell is set by its direction alone. The field is costly, so it is cached per
/// cell and only a sixth of the rows is recomputed each frame: the gas moves
/// too slowly for that to show.
final class Nebula: Layer {
    private let intensity: Float
    /// offset into the noise, from the seed: another seed, another nebula
    private let base: V3
    private let salt: Int
    /// the band's normal: the band runs from upper left to lower right through the view
    private let bandNormal = norm(V3(0.70, 0.70, 0.06))
    private var cols = 0, rows = 0
    private var frame = 0
    // per cell, from the last time its row was recomputed
    private var glyphs: [UInt8] = []
    private var shade: [V3] = []    // colour of the character, brightness included
    private var haze: [V3] = []     // glow into the backdrop

    init(seed: UInt64, intensity: Float) {
        self.intensity = clampf(intensity, 0, 2)
        var rng = RNG(seed)
        base = V3(rng.range(0, 40), rng.range(0, 40), rng.range(0, 40))
        salt = rng.int(1 << 20)
    }

    /// Gas density 0…1 and its colour in direction `dir` at time `t`.
    private func sample(_ dir: V3, _ t: Float) -> (Float, V3) {
        // the band, with a gentle curve
        let curve = 0.15 * (fbm3(dir * 2 + base, octaves: 3) - 0.5)
        let x = (simd_dot(dir, bandNormal) + 0.04 + curve) / 0.19
        let env = exp(-x * x)
        if env < 0.03 { return (0, .zero) }

        // domain-warped fbm: the shape of the gas
        let q = dir * 3.1 + base
        let warp = V3(fbm3(q + V3(5.2, 1.3, 2.8), octaves: 3),
                      fbm3(q + V3(9.1, 4.4, 7.7), octaves: 3),
                      fbm3(q + V3(1.7, 8.3, 6.1), octaves: 3)) - 0.5
        // the drift is so slow that the shape breathes over minutes and never repeats
        let drift = V3(t * 0.0015, -t * 0.001, t * 0.0012)
        let body = smooth(0.3, 0.8, fbm3(q + warp * 1.6 + drift, octaves: 4))
        // dark lanes, and a few denser knots
        let lanes = 0.55 + 0.45 * smooth(0.3, 0.7, fbm3(q * 1.7 + V3(3.3, 7.1, 2.2), octaves: 2))
        let knots = 1 + 0.6 * smooth(0.6, 0.8, fbm3(q * 2.6 + V3(12, 3, 8), octaves: 2))
        let d = clamp01(env * body * lanes * knots)

        let hue = smooth(0.3, 0.7, fbm3(q * 1.3 + warp, octaves: 3))
        var c = mix(Palette.violet, Palette.magenta, hue)
        // thin gas slides towards deep blue
        c = mix(c, Palette.deepBlue, 0.6 * (1 - smooth(0.1, 0.4, d)))
        // rare small knots of cyan or amber
        if d > 0.3, fbm3(q * 4.1 + V3(40, 12, 27), octaves: 2) > 0.72 {
            c = hue < 0.5 ? Palette.cyan : Palette.amber
        }
        return (d, c)
    }

    /// Recomputes the cached characters of one row of cells.
    private func refresh(_ f: Frame, row r: Int) {
        for c in 0..<cols {
            let i = r * cols + c
            let dir = norm(f.cam.ray(Float(c) + 0.5, Float(r) + 0.5))
            let (d, col) = sample(dir, f.time)
            // brightness 0.12…0.5 times the intensity: never competes with the planet
            shade[i] = col * ((0.08 + 0.30 * d) * intensity)
            let h = col * (d * 0.10 * intensity)
            haze[i] = V3(min(h.x, 0.12), min(h.y, 0.12), min(h.z, 0.12))
            // dithered: a cell gets a character only where the gas is thick enough
            glyphs[i] = d > 0.16 + 0.42 * hash01(c &+ salt, r) ? glyph(d, Ramp.gas) : 0
        }
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        if f.cols != cols || f.rows != rows {
            cols = f.cols
            rows = f.rows
            let n = cols * rows
            glyphs = [UInt8](repeating: 0, count: n)
            shade = [V3](repeating: .zero, count: n)
            haze = shade
            for r in 0..<rows { refresh(f, row: r) }
        } else {
            for r in 0..<rows where r % 6 == frame % 6 { refresh(f, row: r) }
        }
        frame &+= 1
        // stars and planet are nearer, so they win where they are
        for i in glyphs.indices where glyphs[i] != 0 {
            buf.put(i, Far.nebula, glyphs[i], shade[i])
        }
    }

    func light(_ backdrop: inout [V3], _ f: Frame) {
        guard backdrop.count == haze.count else { return }
        for i in haze.indices { backdrop[i] += haze[i] }
    }
}
