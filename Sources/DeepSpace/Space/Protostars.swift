import Foundation
import simd

/// The young stars inside the nebula, shining through its gas: each one a
/// glowing core with diffraction spikes and a soft halo, dimmed by the gas
/// between it and the eye.
final class Protostars: Layer {
    /// One star with its own slow twinkle and spike breathing.
    private struct Glint {
        let star: NebulaStar
        let w1: Float, p1: Float   // twinkle: two incommensurate sines, periods 5–15 s
        let w2: Float, p2: Float
        let wb: Float, pb: Float   // breathing of the spikes, period 20–40 s
    }

    /// What `draw` worked out for a star this frame, for `light` to reuse.
    private struct Seen {
        let pos: V3        // projected core: column, row, depth
        let vis: Float     // visibility through the gas, 0.08…1
    }

    private let field: NebulaField
    private let glints: [Glint]
    private var seen: [Seen?]

    init(field: NebulaField, seed: UInt64) {
        self.field = field
        var rng = RNG(seed)
        glints = field.stars.map { star in
            Glint(star: star,
                  w1: TAU / rng.range(5, 15), p1: rng.range(0, TAU),
                  w2: TAU / rng.range(5, 15), p2: rng.range(0, TAU),
                  wb: TAU / rng.range(20, 40), pb: rng.range(0, TAU))
        }
        seen = [Seen?](repeating: nil, count: glints.count)
    }

    /// Calm brightness factor between 0.85 and 1: no flashing.
    @inline(__always) private func twinkle(_ g: Glint, _ t: Float) -> Float {
        0.85 + 0.15 * (0.5 + 0.25 * sin(t * g.w1 + g.p1) + 0.25 * sin(t * g.w2 + g.p2))
    }

    /// Writes one character at a cell, at the star's fixed depth, if the cell is on screen.
    @inline(__always) private func place(_ buf: CellBuffer, _ f: Frame, _ col: Int, _ row: Int,
                                         _ g: UInt8, _ c: V3) {
        guard col >= 0, row >= 0, col < f.cols, row < f.rows else { return }
        buf.put(row * f.cols + col, 1.0, g, c)
    }

    /// An arm of `n` cells from a core, stepping by (sc, sr) cells each time,
    /// fading from 0.6 at the core to 0.08 at its tip.
    private func arm(_ buf: CellBuffer, _ f: Frame, _ col: Int, _ row: Int,
                     _ sc: Int, _ sr: Int, _ n: Int, _ g: UInt8, _ c: V3) {
        guard n >= 1 else { return }
        for j in 1...n {
            let u = n > 1 ? Float(j - 1) / Float(n - 1) : 0
            place(buf, f, col + sc * j, row + sr * j, g, c * lerp(0.6, 0.08, u))
        }
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        for (k, g) in glints.enumerated() {
            seen[k] = nil
            let p = g.star.power
            let s = f.cam.project(g.star.pos)
            guard s.z >= 1 else { continue }

            // the spikes and the halo are the largest things drawn here
            let halo = (3 + 7 * p) * f.density
            let spike = (2 + 5 * p) * f.density * (0.975 + 0.125 * sin(f.time * g.wb + g.pb))
            let margin = max(halo, spike) + 2
            if s.x + margin * f.cam.aspect < 0 || s.x - margin * f.cam.aspect >= Float(f.cols)
                || s.y + margin < 0 || s.y - margin >= Float(f.rows) {
                continue
            }

            let vis = max(exp(-0.3 * field.opticalDepth(f.cam.pos, g.star.pos, f.time)), 0.2)
            seen[k] = Seen(pos: s, vis: vis)

            let c = mix(g.star.colour, Palette.star, 0.45)
            let b = min(0.7 + 0.3 * p, 0.97) * vis.squareRoot() * twinkle(g, f.time)
            let ci = Int(s.x.rounded(.down)), ri = Int(s.y.rounded(.down))

            // the core
            let glyph: UInt8 = p >= 0.9 ? ch("@") : p >= 0.45 ? ch("*") : ch("+")
            place(buf, f, ci, ri, glyph, c * b)

            // a small ring of dimmer cells round a hot core
            if p >= 0.6 {
                let r = c * (b * 0.55)
                place(buf, f, ci - 1, ri, ch(":"), r)
                place(buf, f, ci + 1, ri, ch(":"), r)
                place(buf, f, ci, ri - 1, ch("'"), r)
                place(buf, f, ci, ri + 1, ch("'"), r)
            }

            // spikes: horizontal arms, and vertical ones half as long (cells are twice as tall)
            let across = Int(spike.rounded())
            let up = Int((spike * 0.5).rounded())
            arm(buf, f, ci, ri, 1, 0, across, ch("-"), c * b)
            arm(buf, f, ci, ri, -1, 0, across, ch("-"), c * b)
            arm(buf, f, ci, ri, 0, 1, up, ch("|"), c * b)
            arm(buf, f, ci, ri, 0, -1, up, ch("|"), c * b)

            // the brightest star also has faint diagonal arms: 2 columns per row is 45° on screen
            if p >= 0.99 {
                let diag = Int((spike / 3).rounded())
                let dim = c * (b * 0.6)
                arm(buf, f, ci, ri, 2, -1, diag, ch("/"), dim)
                arm(buf, f, ci, ri, -2, 1, diag, ch("/"), dim)
                arm(buf, f, ci, ri, 2, 1, diag, ch("\\"), dim)
                arm(buf, f, ci, ri, -2, -1, diag, ch("\\"), dim)
            }
        }
    }

    /// Soft light in the backdrop round each star, fading out to its halo radius.
    /// Each star adds at most 0.16 per channel, and no cell goes above 0.16 from this layer.
    func light(_ backdrop: inout [V3], _ f: Frame) {
        for (k, g) in glints.enumerated() {
            guard let sn = seen[k] else { continue }
            let p = g.star.power
            let aspect = f.cam.aspect
            let halo = (3 + 7 * p) * f.density   // in rows
            let c0 = Int(clampf((sn.pos.x - halo * aspect).rounded(.down), 0, Float(f.cols - 1)))
            let c1 = Int(clampf((sn.pos.x + halo * aspect).rounded(.up), 0, Float(f.cols - 1)))
            let r0 = Int(clampf((sn.pos.y - halo).rounded(.down), 0, Float(f.rows - 1)))
            let r1 = Int(clampf((sn.pos.y + halo).rounded(.up), 0, Float(f.rows - 1)))
            for r in r0...r1 {
                let dy = Float(r) + 0.5 - sn.pos.y
                for col in c0...c1 {
                    // distances in rows: columns are divided by the aspect
                    let dx = (Float(col) + 0.5 - sn.pos.x) / aspect
                    let x = (dx * dx + dy * dy).squareRoot() / halo
                    if x >= 1 { continue }
                    let fall = (1 - x) * (1 - x)
                    let add = g.star.colour * (0.16 * p * sn.vis * fall)
                    let i = r * f.cols + col
                    let old = backdrop[i]
                    backdrop[i] = V3(min(old.x + add.x, max(old.x, 0.16)),
                                     min(old.y + add.y, max(old.y, 0.16)),
                                     min(old.z + add.z, max(old.z, 0.16)))
                }
            }
        }
    }
}
