import Foundation
import simd

/// The stream of gas falling from the giant at L1 onto the companion's disc.
/// Parcels of gas ride along the path, each a little to one side of it, and a
/// faint amber line joins them so the stream reads even where they are sparse.
/// Where the gas lands, a few sparks splash along the rim.
final class Stream: Layer {
    private static let parcelCount = 200
    private static let sparkCount = 6
    /// the gas is sped up 2.5 times on screen
    private static let speedUp: Float = 2.5
    /// the stream's width in Roche units at L1 and at the hot spot
    private static let widthL1: Float = 0.006
    private static let widthEnd: Float = 0.015
    /// the colour of the gas where it lands
    private static let whiteGold = rgb(255, 244, 214)

    private let orbit: Orbit
    /// the path in Roche units, from L1 to the hot spot, equally spaced in time
    private let path: [V3]
    /// the unit normal of the path in the orbit plane, per point (Roche units)
    private let normals: [V3]
    /// the speed of the gas along each segment, Roche units per Roche time
    private let speed: [Float]
    private let fastest: Float
    /// the loop of each parcel along the path, in path fractions per second
    private let rate: Float
    /// per parcel: where it starts on the path, its offsets (−1…1) across and
    /// up, its brightness, and a fixed pick for its glyph
    private let phase: [Float]
    private let across: [Float]
    private let upward: [Float]
    private let bright: [Float]
    private let pick: [Float]
    /// per spark: its phase and period, how far along the rim it splashes, and its glyph
    private let sparkPhase: [Float]
    private let sparkPeriod: [Float]
    private let sparkSpread: [Float]
    private let sparkGlyph: [UInt8]
    /// the rim angle where the gas lands, in the Roche plane
    private let landing: Float
    /// the path in the world and on the screen for this frame, reserved once
    private var world: [V3]
    private var worldNormal: [V3]
    private var screen: [V3]

    init(orbit: Orbit, seed: UInt64) {
        self.orbit = orbit
        var rng = RNG(seed)
        let p = Roche.stream
        let n = p.count
        let segs = n - 1

        // the in-plane normal of the path, from the tangent of its neighbours
        var nr = [V3](repeating: V3(0, 1, 0), count: n)
        var sp = [Float](repeating: 0, count: max(segs, 1))
        for i in 0..<n {
            let a = p[max(i - 1, 0)], b = p[min(i + 1, n - 1)]
            let t = norm(V3(b.x - a.x, b.y - a.y, 0))
            nr[i] = V3(-t.y, t.x, 0)
        }
        for i in 0..<segs {
            sp[i] = simd_length(p[i + 1] - p[i]) / Roche.streamStep
        }
        path = p
        normals = nr
        speed = sp
        fastest = max(sp.max() ?? 1, 1e-6)
        // real gas time from L1 to the hot spot, sped up to about 20 s
        let travel = Float(segs) * Roche.streamStep * Binary.rocheTime
        rate = Stream.speedUp / max(travel, 1e-3)

        let m = Stream.parcelCount
        phase = (0..<m).map { _ in rng.uni() }
        across = (0..<m).map { _ in rng.range(-1, 1) }
        upward = (0..<m).map { _ in rng.range(-1, 1) }
        bright = (0..<m).map { _ in rng.range(0.8, 1) }
        pick = (0..<m).map { _ in rng.uni() }

        let k = Stream.sparkCount
        sparkPhase = (0..<k).map { _ in rng.uni() }
        sparkPeriod = (0..<k).map { _ in rng.range(4, 7) }
        sparkSpread = (0..<k).map { _ in rng.range(0.15, 0.5) }
        let sparkGlyphs: [UInt8] = [ch("*"), ch("+"), ch(".")]
        sparkGlyph = (0..<k).map { _ in sparkGlyphs[Int(rng.uni() * 2.99)] }

        let hot = Roche.hotSpot - Roche.accretor
        landing = atan2(hot.y, hot.x)

        world = [V3](repeating: .zero, count: n)
        worldNormal = [V3](repeating: .zero, count: n)
        screen = [V3](repeating: .zero, count: n)
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        let n = path.count
        let segs = n - 1
        guard segs >= 1 else { return }

        // the path this frame: the Roche frame turns and breathes with the orbit
        let zDir = orbit.toWorld(V3(0, 0, 1))
        for i in 0..<n {
            world[i] = orbit.toWorld(path[i])
            worldNormal[i] = orbit.toWorld(normals[i])
            screen[i] = f.cam.project(world[i])
        }

        // parcels first, so the faint core only fills the gaps between them
        let segsF = Float(segs)
        for k in 0..<Stream.parcelCount {
            var u = phase[k] + f.time * rate
            u -= u.rounded(.down)
            // fade in as the gas leaves the surface, and out as it lands
            let fadeIn = smooth(0, 0.04, u)
            let fadeOut = 1 - smooth(0.95, 1, u)
            let b = 0.85 * bright[k] * fadeIn * fadeOut * (0.45 + 0.55 * smooth(0, 1, u))
            if b < 0.01 { continue }

            // equal time steps along the path, so the spacing gives the speed
            let x = u * segsF
            let i = min(Int(x), segs - 1)
            let a = x - Float(i)
            let w = Stream.widthL1 + (Stream.widthEnd - Stream.widthL1) * u
            let pos = mix(world[i], world[i + 1], a)
                + mix(worldNormal[i], worldNormal[i + 1], a) * (across[k] * w)
                + zDir * (upward[k] * 0.3 * w)
            let s = f.cam.project(pos)

            let fast = smooth(0.25, 0.9, speed[i] / fastest)
            let h = pick[k]
            let g: UInt8
            if fast > 0.5 && h < 0.5 {
                // the flow on screen sets the direction glyph
                g = strokeGlyph(screen[i + 1].x - screen[i].x, screen[i + 1].y - screen[i].y)
            } else if fast > 0.25 {
                g = h < 0.6 ? ch("*") : ch("+")
            } else {
                g = h < 0.45 ? ch(".") : (h < 0.8 ? ch(":") : ch("'"))
            }

            // amber at L1, gold in the middle, near white-gold where it lands
            var c = mix(Palette.amber, Palette.gold, smooth(0, 0.45, u))
            c = mix(c, Stream.whiteGold, 0.8 * smooth(0.6, 1, u))
            buf.plot(s, g, c * b)
        }

        // a faint continuous core between the path points
        for i in 0..<segs {
            let u = Float(i) / segsF
            let fade = smooth(0, 0.04, u)
            let c = mix(Palette.amber, Palette.gold, smooth(0, 0.45, u)) * (0.2 * fade)
            buf.stroke(screen[i], screen[i + 1], c)
        }

        // sparks at the landing, splashing counter-clockwise along the rim
        let centre = Roche.accretor
        let rim = Roche.discOuter * 1.02
        for k in 0..<Stream.sparkCount {
            let x = f.time / sparkPeriod[k] + sparkPhase[k]
            let psi = x - x.rounded(.down)
            // each spark fades in and out, so it never jumps
            let b = 0.85 * smooth(0, 0.15, psi) * (1 - smooth(0.6, 1, psi))
            if b < 0.01 { continue }
            let ang = landing + sparkSpread[k] * psi
            let q = centre + V3(cos(ang), sin(ang), 0) * rim
            let s = f.cam.project(orbit.toWorld(q))
            buf.plot(s, sparkGlyph[k], mix(Palette.gold, Stream.whiteGold, 0.5) * b)
        }
    }
}
