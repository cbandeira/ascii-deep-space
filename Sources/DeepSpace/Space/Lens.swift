import Foundation
import simd

/// The facts of the black hole every layer of the scene shares. Units are the
/// hole's mass M (G = c = 1): the horizon has radius 2, the shadow seen from
/// far away has radius √27 ≈ 5.2, light can circle the hole at radius 3.
enum Hole {
    /// the event horizon: a ray that comes this close is gone
    static let horizon: Float = 2
    /// the photon sphere, where light can go round the hole
    static let photonSphere: Float = 3
    /// the impact parameter of the light that just grazes the photon sphere:
    /// the radius of the shadow as seen from far away
    static let shadowB: Float = Float(27).squareRoot()
    /// the accretion disc lies in the plane y = 0 round the hole, from the
    /// innermost stable orbit out to this radius
    static let discInner: Float = 6
    static let discOuter: Float = 24
    static let discNormal = V3(0, 1, 0)
    /// seconds for one turn of the gas at the disc's inner edge
    static let innerPeriod: Float = 24

    /// Angular speed (radians per second, counter-clockwise seen from +y, that
    /// is towards larger `atan2(z, x)`) of the gas at radius `r`: Kepler, the
    /// inner edge turning much faster than the outer one.
    @inline(__always) static func omega(_ r: Float) -> Float {
        TAU / innerPeriod * pow(discInner / max(r, discInner), 1.5)
    }

    /// The angle of a point of the disc plane round the hole, 0…2π.
    @inline(__always) static func angle(_ p: V3) -> Float {
        let a = atan2(p.z, p.x)
        return a < 0 ? a + TAU : a
    }

    /// How much the light from the disc at `p` is shifted on its way to the
    /// eye, when it leaves `p` along the unit direction `toEye`: above 1 it
    /// arrives bluer and brighter (gas coming towards the eye), below 1
    /// redder and dimmer. Orbital speed and the pull of the hole both count.
    @inline(__always) static func shift(_ p: V3, toEye: V3) -> Float {
        let r = max(simd_length(p), discInner)
        // the speed of a circular orbit, as a static observer there measures it
        let beta = min((1 / (r - 2)).squareRoot(), 0.7)
        let gamma = 1 / (1 - beta * beta).squareRoot()
        // the gas moves towards larger angle: (-sin a, 0, cos a)
        let a = atan2(p.z, p.x)
        let v = V3(-sin(a), 0, cos(a))
        let cosT = simd_dot(v, toEye)
        return (1 - 2 / r).squareRoot() / (gamma * (1 - beta * cosT))
    }
}

/// One place where a cell's ray crosses the disc.
struct DiscHit {
    /// distance from the hole
    var r: Float = 0
    /// angle round the hole in the disc plane, `Hole.angle`
    var phi: Float = 0
    /// the depth to put it at (grows along the ray, even after the ray bends)
    var depth: Float = 0
    /// `Hole.shift` of the light that reaches the eye from there
    var g: Float = 1
    /// 0 for the first crossing along the ray (the direct image), 1 for the
    /// next one (the image bent over or under the hole), 2 for the third
    var order: UInt8 = 0
}

/// Where the ray of every cell goes once the hole has bent it: into the hole,
/// or out to the sky in some direction, and where it crosses the disc on the
/// way. Shared by the disc and the sky. It is drawn first and draws nothing
/// itself: it only brings the cache up to date. Tracing a ray is costly, so
/// each cell is traced once and cached; a quarter of the rows is traced again
/// each frame, which is plenty for a camera that moves this slowly.
final class Lens: Layer {
    /// the most disc crossings kept per cell
    static let maxHits = 3
    /// the most steps a ray may take before it counts as captured
    private static let maxSteps = 600

    private(set) var cols = 0, rows = 0
    private var frame = 0
    // per cell, row-major
    /// the ray fell into the hole
    private(set) var captured: [Bool] = []
    /// the world direction the ray leaves to, unit, when not captured
    private(set) var escape: [V3] = []
    /// the ray's impact parameter: its distance from the hole before it bends
    private(set) var impact: [Float] = []
    /// the depth where a captured ray reaches the horizon
    private(set) var horizonDepth: [Float] = []
    /// how many of the cell's `maxHits` slots in `hits` are used
    private(set) var hitCount: [UInt8] = []
    /// disc crossings, `maxHits` slots per cell, nearest first
    private(set) var hits: [DiscHit] = []

    init() {}

    func draw(_ buf: CellBuffer, _ f: Frame) {
        if f.cols != cols || f.rows != rows {
            cols = f.cols
            rows = f.rows
            let n = cols * rows
            captured = [Bool](repeating: false, count: n)
            escape = [V3](repeating: V3(0, 0, 1), count: n)
            impact = [Float](repeating: 0, count: n)
            horizonDepth = [Float](repeating: 0, count: n)
            hitCount = [UInt8](repeating: 0, count: n)
            hits = [DiscHit](repeating: DiscHit(), count: n * Lens.maxHits)
            for r in 0..<rows { refresh(f, row: r) }
        } else {
            for r in 0..<rows where r % 4 == frame % 4 { refresh(f, row: r) }
        }
        frame &+= 1
    }

    private func refresh(_ f: Frame, row r: Int) {
        for c in 0..<cols {
            let d = f.cam.ray(Float(c) + 0.5, Float(r) + 0.5)
            let len = simd_length(d)
            trace(r * cols + c, f.cam.pos, d / len, depthPerLength: 1 / len)
        }
    }

    /// The right-hand side of the photon orbit in the plane, with `u` = 1/r
    /// and `p` = du/dφ: returns (du/dφ, dp/dφ, ds/dφ). The path length `s`
    /// grows by sqrt(r² + (dr/dφ)²) per radian.
    @inline(__always) private static func rhs(_ u: Double, _ p: Double) -> (Double, Double, Double) {
        (p, 3 * u * u - u, (u * u + p * p).squareRoot() / (u * u))
    }

    /// Cubic Hermite interpolation of `y` between two steps of length `h`.
    @inline(__always) private static func hermite(_ y0: Double, _ m0: Double, _ y1: Double,
                                                  _ m1: Double, _ t: Double, _ h: Double) -> Double {
        let t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * y0 + (t3 - 2 * t2 + t) * h * m0
            + (3 * t2 - 2 * t3) * y1 + (t3 - t2) * h * m1
    }

    /// Follows one ray from the eye `o` along the unit direction `dir` and
    /// stores what it does in cell `i`. A length `s` along the path is put
    /// at depth `s * depthPerLength`.
    ///
    /// The ray bends in the plane through the hole, the eye and the ray. There
    /// the light obeys u'' + u = 3u² (u = 1/r, φ the angle round the hole),
    /// which is exact for Schwarzschild. It is integrated in φ with RK4, with
    /// short steps near the hole and where the ray turns sharply. The disc
    /// plane cuts that orbit plane along a fixed line, so the disc crossings
    /// are at known angles.
    private func trace(_ i: Int, _ o: V3, _ dir: V3, depthPerLength k: Float) {
        impact[i] = simd_length(simd_cross(o, dir))
        hitCount[i] = 0
        captured[i] = false
        let r0 = simd_length(o)
        let e1 = o / r0
        let L = Double(impact[i])
        if L < 1e-4 {
            // straight at the hole's centre, or straight away from it
            if simd_dot(o, dir) < 0 {
                captured[i] = true
                horizonDepth[i] = max(r0 - Hole.horizon, 0) * k
            } else {
                escape[i] = dir
            }
            return
        }
        // the orbit plane: e1 towards the eye, e2 the way the ray turns
        let e2 = norm(dir - e1 * simd_dot(dir, e1))
        // e1.y cos φ + e2.y sin φ = R cos(φ - δ) is zero at δ + π/2 + kπ
        let delta = atan2(Double(e2.y), Double(e1.y))
        var nc = (Double.pi / 2 + delta).truncatingRemainder(dividingBy: .pi)
        if nc <= 0 { nc += .pi }

        let uCap = 1 / (Double(Hole.horizon) + 0.05)   // inside 2.05: captured
        let uFar = 1 / 90.0                            // beyond r = 90: escaped
        var u = 1 / Double(r0)
        var p = -Double(simd_dot(dir, e1)) / L
        var s = 0.0, phi = 0.0
        var steps = 0
        while steps < Lens.maxSteps {
            // the step: 0.08 radian per unit of r - 2 near the hole, at most 0.3,
            // and at most 0.4 of the way u takes to change
            var h = min(0.3, max(0.02, 0.08 * (1 / u - 2)))
            if abs(p) > 1e-9 { h = min(h, 0.4 * u / abs(p)) }
            let a = Lens.rhs(u, p)
            let b = Lens.rhs(u + 0.5 * h * a.0, p + 0.5 * h * a.1)
            let c = Lens.rhs(u + 0.5 * h * b.0, p + 0.5 * h * b.1)
            let d = Lens.rhs(u + h * c.0, p + h * c.1)
            let u1 = u + h / 6 * (a.0 + 2 * b.0 + 2 * c.0 + d.0)
            let p1 = p + h / 6 * (a.1 + 2 * b.1 + 2 * c.1 + d.1)
            let s1 = s + h / 6 * (a.2 + 2 * b.2 + 2 * c.2 + d.2)
            let phi1 = phi + h
            steps += 1

            // disc crossings inside this step
            while nc <= phi1 {
                let n = Int(hitCount[i])
                if n < Lens.maxHits {
                    let t = (nc - phi) / h
                    let uc = Lens.hermite(u, p, u1, p1, t, h)
                    let sc = Lens.hermite(s, a.2, s1, Lens.rhs(u1, p1).2, t, h)
                    let pc = p + (p1 - p) * t
                    let r = 1 / uc
                    let cs = Float(cos(nc)), sn = Float(sin(nc))
                    let rhat = e1 * cs + e2 * sn
                    let phat = e2 * cs - e1 * sn
                    let pos = rhat * Float(r)
                    let v = norm(rhat * Float(-L * pc) + phat * Float(L * uc))
                    if r >= Double(Hole.discInner), r <= Double(Hole.discOuter) {
                        hits[i * Lens.maxHits + n] = DiscHit(
                            r: Float(r), phi: Hole.angle(pos), depth: Float(sc) * k,
                            g: Hole.shift(pos, toEye: -v), order: UInt8(n))
                        hitCount[i] = UInt8(n + 1)
                    }
                }
                nc += .pi
            }

            u = u1; p = p1; s = s1; phi = phi1
            if u > uCap {
                captured[i] = true
                horizonDepth[i] = Float(s) * k
                return
            }
            if u < uFar, p < 0 {
                // past r = 90 the orbit is a straight line: its asymptote is
                // the angle φ + asin(L u) further on
                let out = phi + asin(min(1, L * u))
                escape[i] = norm(e1 * Float(cos(out)) + e2 * Float(sin(out)))
                return
            }
        }
        // it went round the hole too often: taken as captured
        captured[i] = true
        horizonDepth[i] = Float(s) * k
    }
}
