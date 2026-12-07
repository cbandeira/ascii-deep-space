import Foundation
import simd

/// Faint interstellar gas on the eye's way. The gas is a field fixed in world
/// space: a coarse noise says where there are patches at all (about a fifth of
/// space), a finer one gives their shape. Each ray is sampled at a few depths
/// and the light the gas gives off is added front to back.
///
/// The field is evaluated on a lattice of every fourth cell, once per sample
/// depth, and each cell interpolates it. The gas varies over tens of units, so
/// that is smooth on screen, and it keeps the noise within budget. Nothing is
/// cached across frames: near gas moves quickly on screen, and a cache would tear.
final class GasDrift: Layer {
    /// offsets into the noise, from the seed: another seed, other patches
    private let base: V3
    private let coarseBase: V3
    /// jitter and dither salt, from the seed
    private let salt: Int

    /// sample depths: a geometric series from `near` to `far`, six samples
    private static let near: Float = 6
    private static let samples = 6
    /// ratio of neighbouring sample depths: 15 over six steps, so 6 … 90
    private static let logRatio: Float = log(15) / 6
    /// stratum width per unit depth: the stratum runs half a step either side
    private static let widthK: Float = 2 * sinh(logRatio / 2)
    /// lattice spacing in cells
    private static let lattice = 8
    /// lattice cells of the fine and the coarse noise, in world units: 40 and 150
    private static let detailK: Float = 1 / 40
    private static let coarseK: Float = 1 / 150
    /// the coarse mask: about a fifth of space has gas
    private static let maskLo: Float = 0.66
    private static let maskHi: Float = 0.78
    /// light emitted per unit of density and length, and how much the gas dims what is behind
    private static let emitK: Float = 0.04
    private static let absorbK: Float = 0.02
    /// from thin gas to the densest: `o` only where the gas is thickest
    private static let ramp: [UInt8] = Array(".:;o".utf8)

    private var cols = 0, rows = 0
    /// lattice size
    private var lc = 0, lr = 0
    /// depth of each sample before the jitter
    private let sampleDepth: [Float]
    // per lattice point, from this frame: density (faded) at each sample depth, and hue
    private var latDens: [Float] = []   // sample k of point p at k * lc * lr + p
    private var latHue: [Float] = []
    // per lattice column, for the row being composed: the field interpolated down to the row
    private var rowDens: [Float] = []   // sample k of column i at k * lc + i
    private var rowHue: [Float] = []
    // per cell, from this frame
    private var kind: [UInt8] = []      // 0 nothing, 1 a character
    private var glyphs: [UInt8] = []
    private var depths: [Float] = []
    private var colours: [V3] = []
    private var haze: [V3] = []

    init(course: Course, seed: UInt64) {
        var rng = RNG(seed)
        base = V3(rng.range(0, 500), rng.range(0, 500), rng.range(0, 500))
        coarseBase = V3(rng.range(0, 500), rng.range(0, 500), rng.range(0, 500))
        salt = rng.int(1 << 20)
        sampleDepth = (0..<GasDrift.samples).map { GasDrift.near * exp(GasDrift.logRatio * Float($0)) }
    }

    /// Gas density 0…1 at a world point; `drift` moves the field very slowly.
    @inline(__always) private func density(_ p: V3, _ drift: V3) -> Float {
        let mask = smooth(GasDrift.maskLo, GasDrift.maskHi,
                          vnoise3(p.x * GasDrift.coarseK + coarseBase.x + drift.x * 0.5,
                                  p.y * GasDrift.coarseK + coarseBase.y + drift.y * 0.5,
                                  p.z * GasDrift.coarseK + coarseBase.z + drift.z * 0.5))
        if mask <= 0 { return 0 }
        let q = p * GasDrift.detailK + base + drift
        return mask * smooth(0.4, 0.72, fbm3(q, octaves: 3))
    }

    /// Evaluates the field at every lattice point, at each sample depth.
    private func sampleLattice(_ f: Frame, _ drift: V3) {
        let o = f.cam.pos
        let n = lc * lr
        let step = GasDrift.lattice
        for j in 0..<lr {
            for i in 0..<lc {
                let p = j * lc + i
                // the ray through the centre of the cell (i * step, j * step)
                let d = f.cam.ray(Float(i * step) + 0.5, Float(j * step) + 0.5)
                // a fixed jitter per point: the sample planes slide by a fraction of a step,
                // so banding turns into grain
                let jf = exp(GasDrift.logRatio * hash01(i &+ salt, j))
                for k in 0..<GasDrift.samples {
                    let t = sampleDepth[k] * jf
                    // near samples fade in with depth, far ones fade out
                    let w = smooth(4, 14, t) * (1 - smooth(50, 90, t))
                    latDens[k * n + p] = w > 0 ? density(o + d * t, drift) * w : 0
                }
                // the hue comes from the middle of the gas, not from each sample
                let m = o + d * 15
                latHue[p] = vnoise3(m.x / 90 + coarseBase.x, m.y / 90 + coarseBase.y, m.z / 90 + coarseBase.z)
            }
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
            lc = (cols - 1) / GasDrift.lattice + 2
            lr = (rows - 1) / GasDrift.lattice + 2
            latDens = [Float](repeating: 0, count: GasDrift.samples * lc * lr)
            latHue = [Float](repeating: 0, count: lc * lr)
            rowDens = [Float](repeating: 0, count: GasDrift.samples * lc)
            rowHue = [Float](repeating: 0, count: lc)
        }
        // the field drifts very slowly, on top of the eye's own motion
        let t = f.time
        let drift = V3(t * 0.0006, t * 0.0004, -t * 0.0003)
        sampleLattice(f, drift)

        // the cell loop works on local copies: array properties of a class are
        // retained and checked on every access, which costs more than the maths
        let samples = GasDrift.samples, step = GasDrift.lattice
        let n = lc * lr
        var kind = self.kind, glyphs = self.glyphs, depths = self.depths
        var colours = self.colours, haze = self.haze
        var rowDens = self.rowDens, rowHue = self.rowHue
        self.kind = []; self.glyphs = []; self.depths = []; self.colours = []; self.haze = []
        self.rowDens = []; self.rowHue = []
        let latDens = self.latDens, latHue = self.latHue
        self.latDens = []; self.latHue = []
        let cols = self.cols, lc = self.lc
        let sampleDepth = self.sampleDepth
        let widthK = GasDrift.widthK, emitK = GasDrift.emitK, absorbK = GasDrift.absorbK
        let violet = Palette.violet, magenta = Palette.magenta, deepBlue = Palette.deepBlue
        let cyan = Palette.cyan, amber = Palette.amber, ramp = GasDrift.ramp

        for r in 0..<rows {
            // interpolate the lattice down to this row: the vertical part of the bilinear weights
            let j0 = r / step
            let ty = Float(r - j0 * step) / Float(step)
            for k in 0..<samples {
                for i in 0..<lc {
                    let a = k * n + j0 * lc + i
                    rowDens[k * lc + i] = latDens[a] + (latDens[a + lc] - latDens[a]) * ty
                }
            }
            for i in 0..<lc {
                let a = j0 * lc + i
                rowHue[i] = latHue[a] + (latHue[a + lc] - latHue[a]) * ty
            }

            for c in 0..<cols {
                let i = r * cols + c
                kind[i] = 0
                haze[i] = .zero
                let i0 = c / step
                let tx = Float(c - i0 * step) / Float(step)
                // world length per unit of depth
                let lenK = simd_length(f.cam.ray(Float(c) + 0.5, Float(r) + 0.5))

                // two passes over the samples: the light they emit in all, then where half of it is
                var T: Float = 1
                var E: Float = 0
                for k in 0..<samples {
                    let dens = rowDens[k * lc + i0] + (rowDens[k * lc + i0 + 1] - rowDens[k * lc + i0]) * tx
                    let seg = sampleDepth[k] * widthK * lenK
                    E += dens * seg * emitK * T
                    T *= max(1 - dens * seg * absorbK, 0)
                }
                // thinner than this is not visible
                if E < 0.02 { continue }

                T = 1
                var acc: Float = 0
                var depth = sampleDepth[samples - 1]
                for k in 0..<samples {
                    let dens = rowDens[k * lc + i0] + (rowDens[k * lc + i0 + 1] - rowDens[k * lc + i0]) * tx
                    let seg = sampleDepth[k] * widthK * lenK
                    acc += dens * seg * emitK * T
                    if acc >= 0.5 * E { depth = sampleDepth[k]; break }
                    T *= max(1 - dens * seg * absorbK, 0)
                }

                let v = 1 - exp(-E)
                // violet and magenta, thin gas slides towards deep blue
                let hue = rowHue[i0] + (rowHue[i0 + 1] - rowHue[i0]) * tx
                var col = mix(violet, magenta, smooth(0.35, 0.65, hue))
                col = mix(col, deepBlue, 0.6 * (1 - smooth(0.2, 0.7, v)))
                // rare patches with a cyan or amber tint
                if hue > 0.8 { col = mix(col, cyan, 0.7) } else if hue < 0.16 { col = mix(col, amber, 0.7) }

                // brightness 0.05…0.25: never competes with the stars and galaxies
                let shade = col * (0.05 + 0.2 * v)
                // backdrop light, capped so the gas only tints the screen
                let h = col * (0.06 * v)
                haze[i] = V3(min(h.x, 0.06), min(h.y, 0.06), min(h.z, 0.06))

                // dithered: thin gas is grain, only the thick parts get a character
                if v > 0.15 + 0.6 * hash01(c, r) {
                    kind[i] = 1
                    glyphs[i] = glyph(v, ramp)
                    depths[i] = depth
                    colours[i] = shade
                }
            }
        }

        // stars and galaxies are nearer or further by their own depth; the gas only fills what is free
        for i in kind.indices where kind[i] != 0 {
            buf.put(i, depths[i], glyphs[i], colours[i])
        }
        self.kind = kind; self.glyphs = glyphs; self.depths = depths
        self.colours = colours; self.haze = haze
        self.rowDens = rowDens; self.rowHue = rowHue
        self.latDens = latDens; self.latHue = latHue
    }

    func light(_ backdrop: inout [V3], _ f: Frame) {
        guard backdrop.count == haze.count else { return }
        for i in haze.indices { backdrop[i] += haze[i] }
    }
}
