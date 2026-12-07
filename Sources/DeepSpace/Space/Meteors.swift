import Foundation
import simd

/// Shooting stars and comets in the far sky, now and then. At most one of each
/// at a time. They sit at a great depth: behind the planet, in front of the
/// stars and the nebula.
final class Meteors: Layer {
    /// far enough to be behind the planet, nearer than the stars
    private static let far: Float = 5e5

    /// A shooting star, placed in fractions of the picture so that it fits any grid.
    private struct Streak {
        let start: Float, dur: Float
        let sx: Float, sy: Float      // head at the start, fraction of the picture
        let dx: Float, dy: Float      // unit direction in cells
        let len: Float                // path, fraction of the picture width
        let head: UInt8               // '*' or '+'
        let warm: Bool                // warm white or pale cyan
        let trail: Float              // trail, cells at the default size
        let bright: Float             // at most 0.85
    }

    /// A slow comet crossing the upper or lower third, head to the left, tail to the right.
    private struct Comet {
        let start: Float, dur: Float
        let y0: Float, slope: Float, bow: Float   // path, fraction of the rows
        let bend: Float               // how far the tail curves, rows at its end
        let tail: Float               // cells at the default size
        let nucleus: UInt8            // '@' or 'O'
    }

    private var rng: RNG
    private var nextStreak: Float
    private var nextComet: Float
    private var streak: Streak?
    private var comet: Comet?

    /// false where the scene has a comet of its own (the solar system)
    private let comets: Bool

    init(seed: UInt64, comets: Bool = true) {
        self.comets = comets
        rng = RNG(seed)
        // for testing: a meteor one second and a comet two seconds after the first
        // frame. The scene is already 1 s old when it is shown (its warm-up), hence 2 and 3.
        let forced = ProcessInfo.processInfo.environment["ASCII_DEEP_SPACE_EVENTS_NOW"] != nil
        nextStreak = forced ? 2 : rng.range(25, 80)
        nextComet = forced ? 3 : rng.range(60, 150)
    }

    func step(dt: Float, time: Float) {
        if let s = streak, time > s.start + s.dur { streak = nil }
        if let c = comet, time > c.start + c.dur { comet = nil }
        if streak == nil && time >= nextStreak {
            spawnStreak(time)
            nextStreak = time + rng.range(25, 80)
        }
        if comets && comet == nil && time >= nextComet {
            spawnComet(time)
            nextComet = time + rng.range(180, 420)
        }
    }

    private func spawnStreak(_ time: Float) {
        // mostly down and to the right, a little down and to the left
        let dir: Float = rng.uni() < 0.8 ? 1 : -1
        // steep enough that the trail takes the / and \ glyphs (cells are twice as tall)
        let a = rng.range(40, 55) * .pi / 180
        var dx = cos(a) * dir
        var dy = sin(a) * 0.5          // rows are twice as tall as columns
        let l = (dx * dx + dy * dy).squareRoot()
        dx /= l
        dy /= l
        streak = Streak(start: time, dur: rng.range(0.7, 1.4),
                        sx: dir > 0 ? rng.range(0.08, 0.55) : rng.range(0.45, 0.9),
                        sy: rng.range(0.02, 0.3), dx: dx, dy: dy,
                        len: rng.range(0.2, 0.4),
                        head: rng.uni() < 0.5 ? ch("*") : ch("+"),
                        warm: rng.uni() < 0.5, trail: rng.range(6, 14),
                        bright: rng.range(0.7, 0.85))
    }

    private func spawnComet(_ time: Float) {
        // upper third (above the planet) or lower third (below it)
        let upper = rng.uni() < 0.5
        comet = Comet(start: time, dur: rng.range(25, 45),
                      y0: upper ? rng.range(0.1, 0.24) : rng.range(0.82, 0.92),
                      slope: rng.range(-0.06, 0.06), bow: rng.range(-0.03, 0.03),
                      bend: rng.range(-3, 3), tail: rng.range(15, 30),
                      nucleus: rng.uni() < 0.5 ? ch("@") : ch("O"))
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        if let s = streak { drawStreak(s, buf, f) }
        if let c = comet { drawComet(c, buf, f) }
    }

    private func drawStreak(_ s: Streak, _ buf: CellBuffer, _ f: Frame) {
        let t = f.time - s.start
        guard t >= 0, t <= s.dur else { return }
        // fade in over 0.15 s, out over the last 0.3 s
        let env = smooth(0, 0.15, t) * (1 - smooth(s.dur - 0.3, s.dur, t))
        let cols = Float(f.cols), rows = Float(f.rows)
        let travelled = s.len * cols * clamp01(t / s.dur)
        let tint = s.warm ? V3(1, 0.95, 0.82) : V3(0.78, 0.95, 1)
        let n = max(Int((s.trail * f.density).rounded()), 1)
        let trailGlyph = strokeGlyph(s.dx, s.dy)

        // the head, then the trail going back along the path, fading to nothing
        for k in 0...n {
            let p = travelled - Float(k)
            if p < 0 { break }
            let c = Int((s.sx * cols + s.dx * p).rounded())
            let r = Int((s.sy * rows + s.dy * p).rounded())
            guard c >= 0, r >= 0, c < f.cols, r < f.rows else { continue }
            let fade: Float = k == 0 ? 1 : pow(1 - Float(k) / Float(n + 1), 1.6) * 0.6
            let g = k == 0 ? s.head : trailGlyph
            buf.put(r * f.cols + c, Meteors.far, g, tint * (s.bright * env * fade))
        }
    }

    private func drawComet(_ c: Comet, _ buf: CellBuffer, _ f: Frame) {
        let t = f.time - c.start
        guard t >= 0, t <= c.dur else { return }
        // fade the whole comet in and out over about 3 s at the ends
        let env = smooth(0, 3, t) * (1 - smooth(c.dur - 3, c.dur, t))
        guard env > 0 else { return }

        let cols = Float(f.cols), rows = Float(f.rows)
        let u = t / c.dur
        // from the right edge to the left, the head leading towards the sun
        let hx = lerp(1.06, -0.06, u) * cols
        let hy = (c.y0 + c.slope * u + c.bow * sin(.pi * u)) * rows

        let n = max(Int((c.tail * f.density).rounded()), 1)
        let nf = Float(n)
        let cyanBlue = V3(0.3, 0.62, 0.9), white = V3(0.85, 0.95, 1)

        // tail: away from the sun, so to the right of the head, curving
        for k in 1...n {
            let kf = Float(k)
            let t01 = kf / nf
            let c0 = Int((hx + kf).rounded())
            let r0 = Int((hy + c.bend * t01 * t01 * f.density).rounded())
            guard c0 >= 0, r0 >= 0, c0 < f.cols, r0 < f.rows else { continue }
            let g: UInt8
            if t01 < 0.3 { g = ch("=") } else if hash01(k, Int(c.y0 * 1000)) > 0.7 { g = ch("~") } else if t01 > 0.75 { g = ch(".") } else { g = ch("-") }
            let core: Float = t01 < 0.35 ? 0.5 : 0      // whiter near the head
            let fade = pow(1 - t01, 1.3) * 0.5 * env
            buf.put(r0 * f.cols + c0, Meteors.far, g, mix(cyanBlue, white, core) * fade)
        }

        // coma round the nucleus, then the nucleus itself on top
        let nc = Int(hx.rounded()), nr = Int(hy.rounded())
        for dr in -1...1 {
            for dc in -1...1 where !(dr == 0 && dc == 0) {
                let c0 = nc + dc, r0 = nr + dr
                guard c0 >= 0, r0 >= 0, c0 < f.cols, r0 < f.rows else { continue }
                let g = dr == 0 ? ch("o") : ch(":")
                buf.put(r0 * f.cols + c0, Meteors.far - 1, g, cyanBlue * (0.4 * env))
            }
        }
        if nc >= 0, nr >= 0, nc < f.cols, nr < f.rows {
            buf.put(nr * f.cols + nc, Meteors.far - 2, c.nucleus, V3(0.8, 0.97, 1) * (0.7 * env))
        }
    }
}
