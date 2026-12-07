import Foundation
import simd

/// The star in the middle of the solar system: a glowing, textured disc with a
/// few sunspots that turn with its surface, and a dotted corona of characters
/// just outside its limb. It is the light of the scene, so it is drawn, not lit.
final class Star: Layer {
    /// A sunspot, fixed in the star's turning frame.
    private struct Spot {
        let dir: V3        // where it sits on the surface (unit)
        let cosR: Float    // cosine of its angular radius
    }

    private let spots: [Spot]
    /// one turn of the surface in about 25 minutes
    private let spinRate: Float = TAU / 1500
    /// the corona reaches this far out, in star radii
    private let reach: Float = 1.9
    /// per-seed offset of the corona's cell hash, so two seeds dot it differently
    private let salt: Int

    init(seed: UInt64) {
        var rng = RNG(seed)
        var list: [Spot] = []
        for _ in 0..<3 {
            let lat = rng.range(-0.45, 0.45), lon = rng.range(0, TAU)
            let r = rng.range(0.13, 0.2)
            list.append(Spot(dir: V3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon)), cosR: cos(r)))
        }
        spots = list
        salt = Int(truncatingIfNeeded: seed & 0xFFFF)
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        guard let b = screenBox(f) else { return }
        let cam = f.cam
        let o = cam.pos
        let R = Solar.starRadius
        let (x, y, radius) = disc(f)
        let depth = cam.depth(.zero) + R
        let t = f.time
        let spin = -t * spinRate
        for r in b.r0...b.r1 {
            let dy = Float(r) + 0.5 - y
            for col in b.c0...b.c1 {
                let i = r * f.cols + col
                let d = cam.ray(Float(col) + 0.5, Float(r) + 0.5)
                if let hit = raySphere(o, d, .zero, R), hit.0 > 0 {
                    let n = norm(o + d * hit.0)
                    let (g, colour) = surface(n, norm(d), spin, t)
                    buf.put(i, hit.0, g, colour)
                } else {
                    let dx = (Float(col) + 0.5 - x) / cam.aspect
                    corona(buf, i, col, r, dx, dy, radius, t, depth)
                }
            }
        }
    }

    /// Soft warm light on the backdrop round the star: strong near it, fading
    /// out to about 4 radii, from gold to amber. Kept under 0.15.
    func light(_ backdrop: inout [V3], _ f: Frame) {
        let (x, y, radius) = disc(f)
        let aspect = f.cam.aspect
        let reachRows = 4 * radius
        let c0 = Int(clampf((x - reachRows * aspect).rounded(.down), 0, Float(f.cols - 1)))
        let c1 = Int(clampf((x + reachRows * aspect).rounded(.up), 0, Float(f.cols - 1)))
        let r0 = Int(clampf((y - reachRows).rounded(.down), 0, Float(f.rows - 1)))
        let r1 = Int(clampf((y + reachRows).rounded(.up), 0, Float(f.rows - 1)))
        for r in r0...r1 {
            let dy = Float(r) + 0.5 - y
            for col in c0...c1 {
                // distances in rows: columns are divided by the aspect
                let dx = (Float(col) + 0.5 - x) / aspect
                let dist = (dx * dx + dy * dy).squareRoot()
                let i = r * f.cols + col
                if dist < radius {
                    backdrop[i] += Palette.gold * 0.10
                } else {
                    let xx = dist / reachRows
                    if xx < 1 {
                        let fall = (1 - xx) * (1 - xx)
                        backdrop[i] += mix(Palette.gold, Palette.amber, smooth(0.2, 1, xx)) * (0.13 * fall)
                    }
                }
            }
        }
    }

    // MARK: disc

    /// Where the star's centre is on screen, and its radius in rows.
    /// Cells are twice as tall as they are wide, so columns are rows times the aspect.
    private func disc(_ f: Frame) -> (x: Float, y: Float, radius: Float) {
        let s = f.cam.project(.zero)
        return (s.x, s.y, Solar.starRadius * f.cam.focal / s.z)
    }

    /// Glyph and colour of the surface at unit normal `n`, seen along the unit ray `nd`.
    private func surface(_ n: V3, _ nd: V3, _ spin: Float, _ t: Float) -> (UInt8, V3) {
        // granules and spots turn with the surface: sample them in the turning frame
        let nt = turn(n, spin)
        let facing = clamp01(-simd_dot(n, nd))
        // limb darkening: 0.5 at the edge, 1 in the middle
        let limb = 0.5 + 0.5 * pow(facing, 0.6)
        // granulation drifts slowly; it varies brightness by about ±15%
        let gran = fbm3(nt * 5 + V3(0, 0, t * 0.01), octaves: 3)
        let gf = 1 + 0.6 * (gran - 0.5)
        var spot: Float = 0
        for s in spots { spot = max(spot, smooth(s.cosR - 0.03, s.cosR + 0.03, simd_dot(nt, s.dir))) }

        // colour: cream in the middle, gold, amber, and deep orange at the limb;
        // hot granules sit a little closer to the middle
        let u = clamp01(1 - facing - 0.4 * (gran - 0.5))
        var c = mix(rgb(255, 236, 190), Palette.gold, smooth(0, 0.3, u))
        c = mix(c, Palette.amber, smooth(0.3, 0.65, u))
        c = mix(c, rgb(214, 96, 24), smooth(0.65, 1, u))
        c = mix(c, rgb(200, 70, 20), 0.5 * spot)

        // brightness peaks at 0.92, so the middle never blows out to white
        let bright = 0.9 * limb * gf * (1 - 0.5 * spot)
        let colour = pointwiseMin(c * bright, V3(repeating: 0.92))
        let v = clamp01(0.45 * facing + 0.3 * gran - 0.2 * spot)
        return (glyph(0.15 + 0.85 * v, Ramp.planet), colour)
    }

    /// Sparse characters in the ring just outside the limb: streamers that
    /// move slowly round the star. Each cell has a fixed hashed threshold, so
    /// the corona is dotted, not filled, and nothing flickers from frame to frame.
    private func corona(_ buf: CellBuffer, _ i: Int, _ col: Int, _ row: Int,
                        _ dx: Float, _ dy: Float, _ radius: Float, _ t: Float, _ depth: Float) {
        let q = (dx * dx + dy * dy).squareRoot() / radius   // 1 at the limb
        if q <= 1 || q > reach { return }
        // noise on a circle round the star, so that there is no seam at the far left
        let a = atan2(dy, dx)
        let ca = cos(a), sa = sin(a)
        let n = 0.65 * vnoise3(ca * 1.6, sa * 1.6, t * 0.02) + 0.35 * vnoise3(ca * 4 + 9.1, sa * 4 - 3.3, t * 0.03)
        let fall = 1 - (q - 1) / (reach - 1)   // 1 at the limb, 0 at the outer edge
        let str = n * n * 1.7 * fall * fall
        let h = hash01(col &+ salt, row)
        let vis = smooth(h, h + 0.1, str)
        if vis <= 0.01 { return }

        let h2 = hash01(col &* 3 &+ salt, row &+ 11)
        let g: UInt8
        if fall > 0.6 && h2 > 0.93 {
            g = ch("*")
        } else if fall > 0.45 {
            g = ch(":")
        } else {
            g = h2 > 0.5 ? ch("'") : ch(".")
        }
        // gold at the limb, amber, then magenta at the outer edge
        let k = (q - 1) / (reach - 1)
        var c = mix(Palette.gold, Palette.amber, smooth(0, 0.35, k))
        c = mix(c, Palette.magenta, smooth(0.5, 1, k))
        let level = (0.2 + 0.4 * clamp01(str)) * vis
        buf.put(i, depth, g, c * level)
    }

    /// `v` turned about the y axis (the star's spin axis) by `a` radians.
    @inline(__always) private func turn(_ v: V3, _ a: Float) -> V3 {
        let c = cos(a), s = sin(a)
        return V3(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
    }

    // MARK: box

    /// The cells the star and its corona can cover this frame. Nil if off the screen.
    private func screenBox(_ f: Frame) -> (c0: Int, c1: Int, r0: Int, r1: Int)? {
        let (x, y, radius) = disc(f)
        let padCols = reach * radius * f.cam.aspect + 2
        let padRows = reach * radius + 2
        if x + padCols < 0 || y + padRows < 0 || x - padCols >= Float(f.cols) || y - padRows >= Float(f.rows) {
            return nil
        }
        let c0 = Int(clampf((x - padCols).rounded(.down), 0, Float(f.cols - 1)))
        let c1 = Int(clampf((x + padCols).rounded(.up), 0, Float(f.cols - 1)))
        let r0 = Int(clampf((y - padRows).rounded(.down), 0, Float(f.rows - 1)))
        let r1 = Int(clampf((y + padRows).rounded(.up), 0, Float(f.rows - 1)))
        return (c0, c1, r0, r1)
    }
}
