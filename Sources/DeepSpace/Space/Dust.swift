import Foundation
import simd

/// Cosmic dust drifting in a box round the scene. Near motes cross the screen
/// faster than far ones, which gives the parallax.
final class Dust: Layer {
    private struct Mote {
        var pos: V3
        var vel: V3
        var size: Int      // 0 small … 2 large
        var glyph: UInt8
        var tint: V3
        var b: Float       // base brightness 0.12…0.45
    }
    private static let lo = V3(-7, -4.5, -6)
    private static let hi = V3(7, 4.5, 6.5)
    /// the shared drift: to the left and slightly down
    private static let drift = V3(-0.05, -0.012, 0)
    private var motes: [Mote] = []
    private let around: GiantGeometry

    init(seed: UInt64, count: Int, around: GiantGeometry) {
        self.around = around
        var rng = RNG(seed)
        motes.reserveCapacity(count)
        for _ in 0..<count {
            let pos = V3(rng.range(Dust.lo.x, Dust.hi.x), rng.range(Dust.lo.y, Dust.hi.y),
                         rng.range(Dust.lo.z, Dust.hi.z))
            let vel = Dust.drift * rng.range(0.6, 1.4)   // individual variation ±40%
            let u = rng.uni()
            let size = u < 0.75 ? 0 : (u < 0.97 ? 1 : 2)
            let pick = rng.int(3)
            let glyph: UInt8
            switch size {
            case 0: glyph = ch(".")
            case 1: glyph = pick == 0 ? ch(",") : (pick == 1 ? ch("'") : ch("`"))
            default: glyph = pick == 0 ? ch(":") : ch("*")
            }
            let tint = pick == 0 ? Palette.violet : (pick == 1 ? Palette.cyan : Palette.gold)
            motes.append(Mote(pos: pos, vel: vel, size: size, glyph: glyph, tint: tint,
                              b: rng.range(0.12, 0.45)))
        }
    }

    func step(dt: Float, time: Float) {
        let span = Dust.hi - Dust.lo
        for i in motes.indices {
            var p = motes[i].pos + motes[i].vel * dt
            // wrap round the box; the fade in draw hides the jump
            if p.x < Dust.lo.x { p.x += span.x } else if p.x > Dust.hi.x { p.x -= span.x }
            if p.y < Dust.lo.y { p.y += span.y } else if p.y > Dust.hi.y { p.y -= span.y }
            if p.z < Dust.lo.z { p.z += span.z } else if p.z > Dust.hi.z { p.z -= span.z }
            motes[i].pos = p
        }
    }

    /// 0 at the box edges, 1 well inside: motes fade out before they wrap.
    @inline(__always) private func edgeFade(_ p: V3) -> Float {
        let fx = smooth(0, 1.5, Dust.hi.x - abs(p.x))
        let fy = smooth(0, 1.0, Dust.hi.y - abs(p.y))
        let fz = smooth(0, 1.5, min(p.z - Dust.lo.z, Dust.hi.z - p.z))
        return fx * fy * fz
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        let c = around.center
        let inside = around.radius * 1.02
        for m in motes {
            if simd_length(m.pos - c) < inside { continue }
            let s = f.cam.project(m.pos)
            if s.z < 0.5 { continue }
            let fade = edgeFade(m.pos)
            if fade <= 0 { continue }
            // in the planet's shadow: dimmer and bluer
            let sh = around.shadow(m.pos, sun: f.sun)
            let warm = mix(m.tint, Palette.gold, 0.25 * (1 - sh))
            let col = mix(warm, Palette.deepBlue, 0.4 * sh)
            let k = m.b * fade * (1 - 0.45 * sh)
            // the nearest and largest few are starred
            let g = (m.size == 2 && s.z < 5) ? ch("*") : m.glyph
            buf.plot(s, g, col * k)
        }
    }
}
