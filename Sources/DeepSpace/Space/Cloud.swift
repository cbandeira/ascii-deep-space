import Foundation
import simd

/// The nebula's gas, drawn by marching each cell's ray through the field.
/// Each cell is marched once and cached; only a sixth of the rows are marched
/// each frame, and the gas changes too slowly for that to show. The start of
/// each ray is jittered by a value fixed per cell, so banding turns into grain
/// that does not flicker.
final class Cloud: Layer {
    private let field: NebulaField
    /// the dither threshold of each cell comes from this, from the seed
    private let salt: Int
    /// samples along each ray through the cloud
    private let steps = 20
    /// from thin gas to the densest: more steps than `Ramp.gas`, so dense gas is not one solid block
    private static let ramp: [UInt8] = Array(".:+*oO0%".utf8)
    /// characters per unit of emitted light: the brightest rims reach about 1
    private let gain: Float = 0.5
    /// how much of the emitted light is spread as haze behind the characters
    private let hazeK: Float = 0.04
    private var cols = 0, rows = 0
    private var frame = 0
    // per cell, from the last time its row was marched
    /// 0 nothing, 1 a character, 2 a blank that hides what is behind (dust in front)
    private var kind: [UInt8] = []
    private var glyphs: [UInt8] = []
    private var depths: [Float] = []
    private var colours: [V3] = []
    private var haze: [V3] = []

    init(field: NebulaField, seed: UInt64) {
        self.field = field
        var rng = RNG(seed)
        salt = rng.int(1 << 20)
    }

    /// Marches the rays of one row of cells and stores what they show.
    private func refresh(_ f: Frame, row r: Int) {
        for c in 0..<cols {
            let i = r * cols + c
            kind[i] = 0
            haze[i] = .zero
            colours[i] = .zero
            let o = f.cam.pos
            let d = f.cam.ray(Float(c) + 0.5, Float(r) + 0.5)
            // only the part of the ray inside the bound sphere can meet gas
            guard let hit = raySphere(o, d, .zero, NebulaField.bound), hit.1 > 0.3 else { continue }
            let t0 = max(hit.0, 0.3), t1 = hit.1
            let dt = (t1 - t0) / Float(steps)
            let len = dt * simd_length(d)
            let jitter = hash01(c, r)

            var T: Float = 1
            var E = V3.zero
            var bestT = t0, bestW: Float = -1
            var blockT: Float = -1
            for k in 0..<steps {
                // distance along the ray: depth equals t, as the ray is unit depth per t
                let t = t0 + (Float(k) + jitter) * dt
                let (g, a) = field.sample(o + d * t, f.time)
                let e = g * (T * len)
                E += e
                let m = simd_length(e)
                if m > bestW { bestW = m; bestT = t }
                T *= exp(-a * len)
                if blockT < 0 && T < 0.5 { blockT = t }
                if T < 0.02 { break }
            }

            let lum = max(E.x, max(E.y, E.z))
            // soft shoulder: bright rims keep some texture instead of one solid block
            let v = 1 - exp(-2.2 * lum * gain)
            // where the front of the gas is: the cell's depth, for the stars behind
            let depth = blockT > 0 ? blockT : bestT
            depths[i] = depth
            // dithered like the far nebula: thin gas is sparse
            if lum > 1e-4 && v > 0.1 + 0.55 * hash01(c &+ salt, r) {
                kind[i] = 1
                glyphs[i] = glyph(v, Cloud.ramp)
                colours[i] = E / lum * min(0.14 + 0.85 * v, 0.85)
            } else if T < 0.4 {
                kind[i] = 2
            }
            let h = E * hazeK
            haze[i] = V3(min(h.x, 0.15), min(h.y, 0.15), min(h.z, 0.15))
        }
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        if f.cols != cols || f.rows != rows {
            cols = f.cols
            rows = f.rows
            let n = cols * rows
            kind = [UInt8](repeating: 0, count: n)
            glyphs = kind
            depths = [Float](repeating: 0, count: n)
            colours = [V3](repeating: .zero, count: n)
            haze = colours
            for r in 0..<rows { refresh(f, row: r) }
        } else {
            for r in 0..<rows where r % 6 == frame % 6 { refresh(f, row: r) }
        }
        frame &+= 1
        // stars and planet are nearer, so they win where they are
        for i in kind.indices where kind[i] != 0 {
            buf.put(i, depths[i], kind[i] == 1 ? glyphs[i] : 0, colours[i])
        }
    }

    func light(_ backdrop: inout [V3], _ f: Frame) {
        guard backdrop.count == haze.count else { return }
        for i in haze.indices { backdrop[i] += haze[i] }
    }
}
