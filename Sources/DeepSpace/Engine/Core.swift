import Foundation
import simd

typealias V3 = SIMD3<Float>

let TAU: Float = 2 * .pi

@inline(__always) func clamp01(_ x: Float) -> Float { min(max(x, 0), 1) }
@inline(__always) func clampf(_ x: Float, _ a: Float, _ b: Float) -> Float { min(max(x, a), b) }
@inline(__always) func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) func lerp(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * t }
/// Division that rounds down for negative numbers too, as `>>` does.
@inline(__always) func floorDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : -((-a + b - 1) / b) }

@inline(__always) func smooth(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = clamp01((x - e0) / (e1 - e0))
    return t * t * (3 - 2 * t)
}

@inline(__always) func rgb(_ r: Float, _ g: Float, _ b: Float) -> V3 { V3(r, g, b) / 255 }

@inline(__always) func norm(_ v: V3, _ fallback: V3 = V3(0, 1, 0)) -> V3 {
    let l2 = simd_length_squared(v)
    return l2 > 1e-12 ? v / l2.squareRoot() : fallback
}

@inline(__always) func wrapAngle(_ a: Float) -> Float {
    var x = a
    while x > .pi { x -= TAU }
    while x < -.pi { x += TAU }
    return x
}

@inline(__always) func ch(_ s: Unicode.Scalar) -> UInt8 { UInt8(s.value) }

/// Small deterministic generator (xorshift64*).
struct RNG {
    private var s: UInt64

    init(_ seed: UInt64) {
        s = (seed &+ 0x9E37_79B9_7F4A_7C15) | 1
        for _ in 0..<8 { _ = next() }
    }

    mutating func next() -> UInt64 {
        s ^= s >> 12
        s ^= s << 25
        s ^= s >> 27
        return s &* 2_685_821_657_736_338_717
    }

    mutating func uni() -> Float { Float(next() >> 40) / 16_777_216 }
    mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * uni() }
    mutating func int(_ n: Int) -> Int { Int(next() >> 33) % max(n, 1) }

    mutating func normal() -> Float {
        let u = max(uni(), 1e-6)
        let v = uni()
        return (-2 * log(u)).squareRoot() * cos(TAU * v)
    }
}

@inline(__always) func hash01(_ x: Int, _ y: Int) -> Float {
    var h = UInt32(truncatingIfNeeded: x) &* 0x85EB_CA6B
    h ^= UInt32(truncatingIfNeeded: y) &* 0xC2B2_AE35
    h ^= h >> 15
    h = h &* 0x2C1B_3C6D
    h ^= h >> 12
    h = h &* 0x297A_2D39
    h ^= h >> 15
    return Float(h >> 8) / 16_777_216
}

/// Value noise in [0, 1].
func vnoise(_ x: Float, _ y: Float) -> Float {
    let xi = x.rounded(.down), yi = y.rounded(.down)
    let fx = x - xi, fy = y - yi
    let ix = Int(xi), iy = Int(yi)
    let u = fx * fx * (3 - 2 * fx)
    let v = fy * fy * (3 - 2 * fy)
    let a = lerp(hash01(ix, iy), hash01(ix + 1, iy), u)
    let b = lerp(hash01(ix, iy + 1), hash01(ix + 1, iy + 1), u)
    return lerp(a, b, v)
}

/// The eye of the scene. Screen space is the character grid: x in columns,
/// y in rows (down), z is the distance along the view axis.
struct Camera {
    var pos = V3(0, 0.45, 5.6)
    var right = V3(1, 0, 0)
    var up = V3(0, 1, 0)
    var fwd = V3(0, 0, -1)
    var focal: Float = 100  // rows per world unit at distance 1
    var aspect: Float = 2   // cell height / cell width
    var cx: Float = 0
    var cy: Float = 0
    /// how far from the eye the water starts to dim things
    var hazeFrom: Float = 4.7

    @inline(__always) func project(_ p: V3) -> V3 {
        let d = p - pos
        let z = max(simd_dot(d, fwd), 0.05)
        let k = focal / z
        return V3(cx + simd_dot(d, right) * k * aspect, cy - simd_dot(d, up) * k, z)
    }

    /// Things further from the eye sink into the dark water.
    @inline(__always) func fog(_ z: Float) -> Float { clampf(1 - (z - hazeFrom) * 0.3, 0.3, 1) }
}

/// Value noise in [0, 1], in three dimensions.
func vnoise3(_ x: Float, _ y: Float, _ z: Float) -> Float {
    let xi = x.rounded(.down), yi = y.rounded(.down), zi = z.rounded(.down)
    let fx = x - xi, fy = y - yi, fz = z - zi
    let ix = Int(xi), iy = Int(yi), iz = Int(zi)
    let u = fx * fx * (3 - 2 * fx), v = fy * fy * (3 - 2 * fy), w = fz * fz * (3 - 2 * fz)
    @inline(__always) func h(_ a: Int, _ b: Int, _ c: Int) -> Float { hash01(a &+ c &* 7919, b &- c &* 104_729) }
    let a = lerp(lerp(h(ix, iy, iz), h(ix + 1, iy, iz), u), lerp(h(ix, iy + 1, iz), h(ix + 1, iy + 1, iz), u), v)
    let b = lerp(lerp(h(ix, iy, iz + 1), h(ix + 1, iy, iz + 1), u), lerp(h(ix, iy + 1, iz + 1), h(ix + 1, iy + 1, iz + 1), u), v)
    return lerp(a, b, w)
}

/// Fractal value noise in about [0, 1]: `octaves` layers, each twice as fine and half as strong.
func fbm3(_ p: V3, octaves: Int = 4) -> Float {
    var sum: Float = 0, amp: Float = 0.5, q = p, norm: Float = 0
    for _ in 0..<octaves {
        sum += amp * vnoise3(q.x, q.y, q.z)
        norm += amp
        q = q * 2.03 + V3(17.1, -9.3, 5.7)
        amp *= 0.5
    }
    return sum / norm
}

@inline(__always) func mix(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * t }

extension Camera {
    /// The ray through the middle of a cell, scaled so that its length along
    /// the view axis is 1: a point at `pos + t * ray` is `t` deep.
    @inline(__always) func ray(_ col: Float, _ row: Float) -> V3 {
        fwd + right * ((col - cx) / (focal * aspect)) + up * ((cy - row) / focal)
    }

    /// How deep a point is, as the depth buffer counts it.
    @inline(__always) func depth(_ p: V3) -> Float { simd_dot(p - pos, fwd) }
}

/// Where a ray `o + t d` enters and leaves a sphere, if it does.
@inline(__always) func raySphere(_ o: V3, _ d: V3, _ c: V3, _ r: Float) -> (Float, Float)? {
    let oc = o - c
    let a = simd_dot(d, d), b = simd_dot(oc, d), k = simd_dot(oc, oc) - r * r
    let disc = b * b - a * k
    if disc < 0 { return nil }
    let s = disc.squareRoot()
    return ((-b - s) / a, (-b + s) / a)
}
