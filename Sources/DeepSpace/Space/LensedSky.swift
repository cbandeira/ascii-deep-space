import Foundation
import simd

/// The sky behind the hole, seen through its lens. Stars and the faint nebula
/// are kept in cube maps by direction, not plotted as points: each cell looks
/// up the direction its ray leaves to (`Lens.escape`). Near the hole the lens
/// stretches that lookup, so stars smear into arcs and get a mirrored second
/// image without any extra work here.
final class LensedSky: Layer {
    /// largest star-map face side, texels
    private static let maxFace = 1024
    /// largest haze-map face side, texels
    private static let maxHaze = 128

    private let lens: Lens
    private let count: Int
    private let seed: UInt64
    /// star colours by kind: 0 white, 1 cyan-ish, 2 gold-ish, 3 magenta-ish
    private let starColours: [V3]
    /// the haze band is a great circle through the view centre; its normal is
    /// set in build from the view, `bandTilt` (seed-based) picks which way it runs
    private var bandNormal = V3(0, 1, 0)
    private let bandTilt: V3
    /// offset into the noise, from the seed: another seed, another haze
    private let base: V3
    private let salt: Int

    private var cols = 0, rows = 0
    /// texels per face side of the star map and of the haze map
    private var side = 0, hazeSide = 0
    // star map, six faces; glyph 0 means no star
    private var starGlyph: [UInt8] = []
    private var starLevel: [UInt8] = []     // brightness 0…255
    private var starKind: [UInt8] = []
    // haze map, six faces
    private var hazeDensity: [Float] = []   // 0…1
    private var hazeColour: [V3] = []
    /// backdrop light per cell, set in draw and read by light()
    private var backLight: [V3] = []

    init(lens: Lens, seed: UInt64, count: Int) {
        self.lens = lens
        self.count = count
        self.seed = seed
        var rng = RNG(seed ^ 0x4A2E)
        bandTilt = norm(V3(rng.range(-1, 1), rng.range(-0.35, 0.35), rng.range(-1, 1)))
        base = V3(rng.range(0, 40), rng.range(0, 40), rng.range(0, 40))
        salt = rng.int(1 << 20)
        starColours = [Palette.star,
                       mix(Palette.star, Palette.cyan, 0.6),
                       mix(Palette.star, Palette.gold, 0.7),
                       mix(Palette.star, Palette.magenta, 0.6)]
    }

    /// The cube-map index of direction `d` on a map with `n` texels a side:
    /// the face is the axis of largest size, then the texel in that face.
    @inline(__always) private static func cubeIndex(_ d: V3, _ n: Int) -> Int {
        let ax = abs(d.x), ay = abs(d.y), az = abs(d.z)
        let face: Int, u: Float, v: Float, ma: Float
        if ax >= ay && ax >= az {
            face = d.x > 0 ? 0 : 1
            u = d.x > 0 ? -d.z : d.z
            v = -d.y
            ma = ax
        } else if ay >= az {
            face = d.y > 0 ? 2 : 3
            u = d.x
            v = d.y > 0 ? d.z : -d.z
            ma = ay
        } else {
            face = d.z > 0 ? 4 : 5
            u = d.z > 0 ? d.x : -d.x
            v = -d.y
            ma = az
        }
        let s = min(max(Int((u / ma + 1) * 0.5 * Float(n)), 0), n - 1)
        let t = min(max(Int((v / ma + 1) * 0.5 * Float(n)), 0), n - 1)
        return (face * n + t) * n + s
    }

    /// The unit direction through the centre of texel (s, t) of `face`: the inverse of `cubeIndex`.
    private static func cubeDir(_ face: Int, _ s: Int, _ t: Int, _ n: Int) -> V3 {
        let u = 2 * (Float(s) + 0.5) / Float(n) - 1
        let v = 2 * (Float(t) + 0.5) / Float(n) - 1
        let d: V3
        switch face {
        case 0: d = V3(1, -v, -u)
        case 1: d = V3(-1, -v, u)
        case 2: d = V3(u, 1, v)
        case 3: d = V3(u, -1, -v)
        case 4: d = V3(u, -v, 1)
        default: d = V3(-u, -v, -1)
        }
        return norm(d)
    }

    /// Haze density 0…1 and its colour in direction `dir`: a soft band across the sky.
    private func haze(_ dir: V3) -> (Float, V3) {
        // the band, with a gentle curve
        let curve = 0.15 * (fbm3(dir * 2 + base, octaves: 3) - 0.5)
        let x = (simd_dot(dir, bandNormal) + curve) / 0.19
        let env = exp(-x * x)
        if env < 0.03 { return (0, .zero) }
        let body = smooth(0.3, 0.6, fbm3(dir * 3 + base + V3(5.2, 1.3, 2.8), octaves: 3))
        let d = clamp01(env * body)
        let hue = smooth(0.3, 0.7, fbm3(dir * 2 + base + V3(9.1, 4.4, 7.7), octaves: 2))
        var c = mix(Palette.violet, Palette.magenta, hue)
        // thin haze slides towards deep blue
        c = mix(c, Palette.deepBlue, 0.6 * (1 - smooth(0.1, 0.4, d)))
        return (d, c)
    }

    /// Lays out the star map and the haze map for the current grid size.
    private func build(_ f: Frame) {
        cols = f.cols
        rows = f.rows
        // a texel about one cell column wide (the smaller angle); a face spans 2 texels' worth of tangent
        side = min(max(Int((2 * f.cam.focal * f.cam.aspect).rounded(.up)), 64), LensedSky.maxFace)
        hazeSide = min(max(side / 4, 16), LensedSky.maxHaze)
        // normal ⊥ view axis: the band crosses the middle of the first view
        bandNormal = norm(simd_cross(f.cam.fwd, bandTilt))

        let texels = 6 * side * side
        starGlyph = [UInt8](repeating: 0, count: texels)
        starLevel = [UInt8](repeating: 0, count: texels)
        starKind = [UInt8](repeating: 0, count: texels)

        // stars per view-sized solid angle, as in Starfield
        let hx = Float(cols) / (2 * f.cam.focal * f.cam.aspect)
        let hy = Float(rows) / (2 * f.cam.focal)
        let view = 4 * asin(hx * hy / ((1 + hx * hx) * (1 + hy * hy)).squareRoot())
        let total = min(Int(Float(count) * 4 * .pi / max(view, 1e-3)), 60_000)
        var rng = RNG(seed)
        for _ in 0..<total {
            // uniform on the sphere
            let z = rng.range(-1, 1), a = rng.range(0, TAU)
            let r = (1 - z * z).squareRoot()
            let dir = V3(r * cos(a), z, r * sin(a))
            // most faint, few bright
            let b = 0.22 + 0.78 * pow(rng.uni(), 6)
            let k = rng.uni()
            let kind: UInt8 = k < 0.12 ? 1 : k < 0.22 ? 2 : k < 0.235 ? 3 : 0
            let g: UInt8 = b < 0.4 ? (rng.uni() < 0.7 ? ch(".") : ch("'")) : b < 0.75 ? ch("+") : ch("*")
            let i = LensedSky.cubeIndex(dir, side)
            starGlyph[i] = g
            starLevel[i] = UInt8((b * 255).rounded())
            starKind[i] = kind
        }

        let hazeTexels = 6 * hazeSide * hazeSide
        hazeDensity = [Float](repeating: 0, count: hazeTexels)
        hazeColour = [V3](repeating: .zero, count: hazeTexels)
        for face in 0..<6 {
            for t in 0..<hazeSide {
                for s in 0..<hazeSide {
                    let i = (face * hazeSide + t) * hazeSide + s
                    let (d, c) = haze(LensedSky.cubeDir(face, s, t, hazeSide))
                    hazeDensity[i] = d
                    hazeColour[i] = c
                }
            }
        }
        backLight = [V3](repeating: .zero, count: cols * rows)
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        if f.cols != cols || f.rows != rows { build(f) }
        let n = cols * rows
        for i in 0..<n {
            if lens.captured[i] {
                // the black shadow: hides everything at infinity behind it
                buf.put(i, lens.horizonDepth[i], 0, .zero)
                backLight[i] = .zero
                continue
            }
            let dir = lens.escape[i]
            let si = LensedSky.cubeIndex(dir, side)
            let g = starGlyph[si]
            if g != 0 {
                // stars just outside the shadow are mapped chaotically: fade them smoothly
                let edge = 0.7 + 0.3 * smooth(0, 1.5, abs(lens.impact[i] - Hole.shadowB))
                // calm twinkle, never below 0.75; phases from the texel so each star has its own
                let w1 = 0.3 + 1.1 * hash01(si, 11), p1 = TAU * hash01(si, 12)
                let w2 = 0.3 + 1.1 * hash01(si, 13), p2 = TAU * hash01(si, 14)
                let tw = 0.875 + 0.125 * sin(f.time * w1 + p1) * sin(f.time * w2 + p2)
                let b = Float(starLevel[si]) / 255 * edge * tw
                buf.put(i, Far.stars, g, starColours[Int(starKind[si])] * b)
                backLight[i] = .zero
                continue
            }
            // the haze, dithered so it is grain, not blocks
            let hi = LensedSky.cubeIndex(dir, hazeSide)
            let dens = hazeDensity[hi]
            let col = hazeColour[hi]
            backLight[i] = col * (dens * 0.05)
            let c = i % cols, r = i / cols
            if dens > 0.15 + 0.45 * hash01(c &+ salt, r) {
                buf.put(i, Far.nebula, dens > 0.5 ? ch(":") : ch("."), col * (0.06 + 0.14 * dens))
            }
        }
    }

    func light(_ backdrop: inout [V3], _ f: Frame) {
        guard backdrop.count == backLight.count else { return }
        for i in backLight.indices { backdrop[i] += backLight[i] }
    }
}
