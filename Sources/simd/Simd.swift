// The handful of Apple `simd` functions the scene code uses, for Linux.
// This module is named `simd` so that `import simd` in Sources/AsciiReef
// resolves here unchanged. `SIMD2`/`SIMD3` themselves are in the stdlib.

public typealias simd_float2 = SIMD2<Float>
public typealias simd_float3 = SIMD3<Float>

@inlinable @inline(__always) public func simd_dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
@inlinable @inline(__always) public func simd_dot(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { (a * b).sum() }

@inlinable @inline(__always) public func simd_length_squared(_ a: SIMD3<Float>) -> Float { (a * a).sum() }
@inlinable @inline(__always) public func simd_length_squared(_ a: SIMD2<Float>) -> Float { (a * a).sum() }

@inlinable @inline(__always) public func simd_length(_ a: SIMD3<Float>) -> Float { (a * a).sum().squareRoot() }
@inlinable @inline(__always) public func simd_length(_ a: SIMD2<Float>) -> Float { (a * a).sum().squareRoot() }

@inlinable @inline(__always) public func simd_cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

@inlinable @inline(__always) public func simd_clamp(_ x: SIMD3<Float>, _ lo: SIMD3<Float>, _ hi: SIMD3<Float>) -> SIMD3<Float> {
    x.clamped(lowerBound: lo, upperBound: hi)
}
@inlinable @inline(__always) public func simd_clamp(_ x: SIMD2<Float>, _ lo: SIMD2<Float>, _ hi: SIMD2<Float>) -> SIMD2<Float> {
    x.clamped(lowerBound: lo, upperBound: hi)
}
@inlinable @inline(__always) public func simd_clamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float { min(max(x, lo), hi) }
