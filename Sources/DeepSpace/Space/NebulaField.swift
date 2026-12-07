import Foundation
import simd

/// The gas and dust of the nebula, as a field in space that slowly changes
/// shape. Shared by the cloud (which draws it) and the stars inside it (which
/// shine through it).
///
/// The shape comes from one periodic noise volume that tiles in every
/// direction, read at offsets that differ per use. Its only moving part is a
/// domain warp that drifts very slowly with time.
final class NebulaField {
    /// The cloud lies inside this ellipsoid round the origin (semi-axes).
    static let extent = V3(11, 5.5, 8.5)
    /// Every ray that can meet gas passes through the sphere of this radius round the origin.
    static let bound: Float = 11.5

    /// Voxels per side of the noise volume.
    static let n = 48
    /// One tile of the volume is this many world units.
    private static let unitsPerTile: Float = 14
    /// Gas light per unit of density, before the ionisation terms.
    private static let brightness: Float = 0.5

    /// The young stars inside, from the world.
    let stars: [NebulaStar]

    /// Periodic fractal noise in 0…1, `n` voxels a side, indexed (z * n + y) * n + x.
    /// A raw buffer, so that the hot lookups skip bounds checks; freed in `deinit`.
    private let volume: UnsafeMutablePointer<Float>
    /// Fixed offsets in tiles, one per use of the noise, from the seed.
    private let off: [V3]
    /// Dark Bok globules: centre and radius, in world units.
    private let globules: [(c: V3, r: Float)]

    init(seed: UInt64, stars: [NebulaStar]) {
        self.stars = stars
        let v = NebulaField.makeVolume(seed: seed)
        volume = UnsafeMutablePointer<Float>.allocate(capacity: v.count)
        volume.initialize(from: v, count: v.count)
        var rng = RNG(seed ^ 0x0FF5)
        off = (0..<8).map { _ in V3(rng.uni(), rng.uni(), rng.uni()) }
        globules = NebulaField.makeGlobules(seed: seed, stars: stars)
    }

    deinit {
        volume.deinitialize(count: NebulaField.n * NebulaField.n * NebulaField.n)
        volume.deallocate()
    }

    /// The noise volume at `q` (in tiles), trilinear with wrap-around.
    @inline(__always) func tex(_ q: V3) -> Float {
        let nf = Float(NebulaField.n)
        let x = q.x * nf, y = q.y * nf, z = q.z * nf
        let fx = x.rounded(.down), fy = y.rounded(.down), fz = z.rounded(.down)
        let tx = x - fx, ty = y - fy, tz = z - fz
        let x0 = NebulaField.wrapN(Int(fx)), x1 = NebulaField.wrapN(Int(fx) + 1)
        let y0 = NebulaField.wrapN(Int(fy)), y1 = NebulaField.wrapN(Int(fy) + 1)
        let z0 = NebulaField.wrapN(Int(fz)), z1 = NebulaField.wrapN(Int(fz) + 1)
        let n = NebulaField.n
        @inline(__always) func v(_ a: Int, _ b: Int, _ c: Int) -> Float { volume[(c * n + b) * n + a] }
        let c00 = lerp(v(x0, y0, z0), v(x1, y0, z0), tx)
        let c10 = lerp(v(x0, y1, z0), v(x1, y1, z0), tx)
        let c01 = lerp(v(x0, y0, z1), v(x1, y0, z1), tx)
        let c11 = lerp(v(x0, y1, z1), v(x1, y1, z1), tx)
        return lerp(lerp(c00, c10, ty), lerp(c01, c11, ty), tz)
    }

    /// The gas at world point `p` at time `t` (seconds):
    /// - `glow`: light it gives off per unit length, linear colour;
    /// - `absorb`: how much it dims what is behind it, per unit length.
    func sample(_ p: V3, _ t: Float) -> (glow: V3, absorb: Float) {
        let q = p / NebulaField.unitsPerTile
        // the ragged edge of the ellipsoid
        let r = simd_length(p / NebulaField.extent)
        let env = smooth(1.0, 0.55, r + 0.35 * (tex(q * 0.7 + off[0]) - 0.5))
        if env < 0.004 { return (.zero, 0) }

        // domain warp: each channel drifts on its own axis, so the shape changes over minutes
        let qw = q * 0.5
        let w = V3(tex(qw + off[1] + V3(t * 0.0009, 0, 0)),
                   tex(qw + off[2] + V3(0, t * 0.0007, 0)),
                   tex(qw + off[3] + V3(0, 0, t * 0.0011))) - 0.5

        let g = tex(q + w * 0.55 + off[4])
        // finer structure inside the dense gas, so that it reads as wisps and not one block
        let fine = tex(q * 2.9 + w * 0.8 + off[2] * 1.7)
        let dens0 = smooth(0.5, 0.8, g) * env * (0.45 + 0.75 * fine)
        var dust = smooth(0.55, 0.78, tex(q * 1.9 + w * 0.3 + off[5])) * env

        // Bok globules: dense, dark knots
        for b in globules {
            let d = simd_length(p - b.c) / b.r
            if d < 1.4 {
                dust += 1.2 * smooth(1, 0.6, d + 0.25 * (tex(q * 3 + off[7]) - 0.5))
            }
        }
        dust = min(dust, 1.5)

        // bubbles blown by the stars: the gas is cleared inside, and a rim is ionised at the wall
        var clear: Float = 1, rimTot: Float = 0, ionTot: Float = 0
        var hotW: Float = 0, coolW: Float = 0
        // rim light, by kind of star; the weight is sqrt(power) so the cooler rims still show
        var rimHot: Float = 0, rimCool: Float = 0
        for s in stars {
            let dist = simd_length(p - s.pos)
            let rad = 1.2 + 1.6 * s.power
            clear *= smooth(0.55 * rad, rad, dist)
            let rimS = (1 - smooth(0, 0.5, abs(dist - rad)))
            rimTot += rimS * s.power
            let ion = s.power / (1 + pow(dist / (2.2 + 2 * s.power), 2))
            ionTot += ion
            if s.colour.z > s.colour.x {
                hotW += ion
                rimHot += rimS * s.power.squareRoot()
            } else {
                coolW += ion
                rimCool += rimS * s.power.squareRoot()
            }
        }
        let dens = dens0 * clear
        dust *= clear

        // colour: violet to magenta, thin gas towards deep blue, ionised gas towards the stars' light
        // the hue only shows where there is gas to glow: skip the lookup elsewhere
        let h = dens > 0.001 ? tex(q * 1.3 + off[6]) : 0.5
        let thin = 1 - smooth(0.1, 0.4, dens)
        var base = mix(Palette.violet, Palette.magenta, smooth(0.3, 0.7, h))
        base = mix(base, Palette.deepBlue, 0.6 * thin)
        let hotCol = mix(Palette.cyan, Palette.star, 0.5)
        let coolCol = mix(Palette.gold, Palette.amber, 0.4)
        var ionCol = base
        if hotW + coolW > 0 { ionCol = (hotCol * hotW + coolCol * coolW) / (hotW + coolW) }
        let colour = mix(base, ionCol, clamp01(ionTot * 0.5))

        let lit = dens * (0.35 + 1.4 * ionTot) * (1 + 2.5 * rimTot)
        var glow = colour * (lit * NebulaField.brightness)
        // the rims: an ionisation front, so it glows only where there is gas
        // to light up, which breaks the shell into bright tatters
        let front = smooth(0.35, 0.75, g) * env
        glow += (hotCol * rimHot + coolCol * rimCool) * (front * 1.6 * NebulaField.brightness)
        // dust lanes: they give off less light, and block what is behind them
        glow *= 1 - 0.9 * clamp01(dust)
        let absorb = 0.12 * dens + 1.6 * dust
        return (glow, absorb)
    }

    /// The optical depth of the gas and dust between `a` and `b` at time `t`:
    /// light from `b` reaches `a` dimmed by exp(-opticalDepth).
    func opticalDepth(_ a: V3, _ b: V3, _ t: Float) -> Float {
        var sum: Float = 0
        let n = 10
        let step = (b - a) / Float(n)
        let len = simd_length(step)
        for k in 0..<n { sum += sample(a + step * (Float(k) + 0.5), t).absorb * len }
        return sum
    }

    @inline(__always) private static func wrapN(_ i: Int) -> Int {
        let r = i % n
        return r < 0 ? r + n : r
    }

    @inline(__always) private static func wrapLattice(_ i: Int, _ period: Int) -> Int {
        let r = i % period
        return r < 0 ? r + period : r
    }

    /// Value noise in [0, 1] on a lattice of `period` cells per unit of `u` that wraps
    /// round, so it repeats every `period` units.
    private static func periodicNoise(_ u: V3, _ period: Int, _ salt: Int) -> Float {
        let f = u.rounded(.down)
        let t = u - f
        let s = t * t * (3 - 2 * t)
        let x0 = wrapLattice(Int(f.x), period), x1 = wrapLattice(Int(f.x) + 1, period)
        let y0 = wrapLattice(Int(f.y), period), y1 = wrapLattice(Int(f.y) + 1, period)
        let z0 = wrapLattice(Int(f.z), period), z1 = wrapLattice(Int(f.z) + 1, period)
        @inline(__always) func h(_ x: Int, _ y: Int, _ z: Int) -> Float {
            hash01(x &+ z &* 7919 &+ salt &* 31, y &- z &* 104_729)
        }
        let c00 = lerp(h(x0, y0, z0), h(x1, y0, z0), s.x)
        let c10 = lerp(h(x0, y1, z0), h(x1, y1, z0), s.x)
        let c01 = lerp(h(x0, y0, z1), h(x1, y0, z1), s.x)
        let c11 = lerp(h(x0, y1, z1), h(x1, y1, z1), s.x)
        return lerp(lerp(c00, c10, s.y), lerp(c01, c11, s.y), s.z)
    }

    /// Four octaves of periodic value noise, 4 to 32 lattice cells per tile, stretched to 0…1.
    private static func makeVolume(seed: UInt64) -> [Float] {
        let n = NebulaField.n
        var rng = RNG(seed ^ 0x701)
        var vol = [Float](repeating: 0, count: n * n * n)
        var amp: Float = 1
        for oct in 0..<4 {
            let period = 4 << oct
            let salt = rng.int(1 << 30)
            let scale = Float(period) / Float(n)
            for z in 0..<n {
                for y in 0..<n {
                    for x in 0..<n {
                        let u = V3(Float(x), Float(y), Float(z)) * scale
                        vol[(z * n + y) * n + x] += amp * periodicNoise(u, period, salt)
                    }
                }
            }
            amp *= 0.5
        }
        // the fbm sits near the middle; stretch it so the thresholds have contrast to work with
        let lo = vol.min() ?? 0, hi = vol.max() ?? 1
        let k = 1 / max(hi - lo, 1e-6)
        for i in vol.indices { vol[i] = (vol[i] - lo) * k }
        return vol
    }

    /// Three dark globules inside the middle of the cloud, away from the stars.
    private static func makeGlobules(seed: UInt64, stars: [NebulaStar]) -> [(c: V3, r: Float)] {
        var rng = RNG(seed ^ 0xB0C)
        var list: [(c: V3, r: Float)] = []
        let box = extent * 0.7
        for _ in 0..<3 {
            for _ in 0..<60 {
                let p = V3(rng.range(-1, 1) * box.x, rng.range(-1, 1) * box.y, rng.range(-1, 1) * box.z)
                if simd_length(p / extent) > 0.7 { continue }
                if stars.allSatisfy({ simd_length($0.pos - p) > 2.5 }) {
                    list.append((p, rng.range(0.7, 1.4)))
                    break
                }
            }
        }
        return list
    }
}
