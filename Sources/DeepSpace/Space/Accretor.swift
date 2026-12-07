import Foundation
import simd

/// The small blue-white companion star and the accretion disc round it. The
/// disc is a thin slab in the orbit plane: its gas turns with Kepler shear, a
/// two-armed tidal spiral turns with the line between the stars, and a hot
/// spot marks where the stream from the giant lands on the rim.
final class Accretor: Layer {
    // MARK: tunables for the art direction

    /// seconds for a texture copy's clock to run before it resets; the two copies are half a period apart
    private static let period: Float = 24
    /// the disc's half-thickness at the rim, as a share of the separation (thinner inside)
    private static let halfRim: Float = 0.015
    /// the corona reaches this far out, in star radii
    private static let reach: Float = 2.5
    /// overall brightness of the gas
    private static let gain: Float = 1.6
    /// the glow on the backdrop reaches this far, in disc radii
    private static let glowReach: Float = 3

    /// the disc's glyphs: light and open, the heavy ones only at the brightest
    private let discRamp: [UInt8] = Array(".:-=+*oO0".utf8)
    private let starRamp: [UInt8] = Array(".:-=+*oO0".utf8)
    private let whiteGold = rgb(255, 244, 214)
    private let whiteBlue = rgb(232, 244, 255)
    /// a per-seed shift of the disc's noise, so two seeds do not look alike
    private let texOffset: V3
    /// per-seed offset of the corona's cell hash
    private let salt: Int

    private let orbit: Orbit

    init(orbit: Orbit, seed: UInt64) {
        self.orbit = orbit
        var rng = RNG(seed)
        texOffset = V3(rng.range(0, 60), rng.range(0, 60), rng.range(0, 6))
        salt = Int(truncatingIfNeeded: rng.next() & 0xFFFF)
    }

    // MARK: layer

    func draw(_ buf: CellBuffer, _ f: Frame) {
        let cam = f.cam
        let o = cam.pos
        let a = orbit.accretor
        let sep = orbit.sep
        let rs = Roche.accretorRadius * sep
        let ri = Roche.discInner * sep, ro = Roche.discOuter * sep
        let hRim = Accretor.halfRim * sep
        let ez = orbit.ez
        let t = f.time

        guard let b = screenBox(f) else { return }
        let centre = cam.project(a)
        let starRows = rs * cam.focal / centre.z
        let depthA = centre.z
        // the giant's direction from the companion, for the warm tint on the near side
        let giantDir = norm(orbit.donor - a)
        // where the stream lands on the rim, as an angle in the orbit plane
        let hotPhi = Binary.angle(orbit.toWorld(Roche.hotSpot) - a)
        let hotGain = 0.8 + 0.2 * vnoise(t * 0.25, 4.3)
        let theta = orbit.theta

        for r in b.r0...b.r1 {
            let rowC = Float(r) + 0.5
            let dy = rowC - centre.y
            for col in b.c0...b.c1 {
                let i = r * f.cols + col
                let d = cam.ray(Float(col) + 0.5, rowC)

                var starT: Float = 0
                var starG: UInt8 = 0
                var starC = V3.zero
                var hitStar = false
                if let hit = raySphere(o, d, a, rs), hit.0 > 0 {
                    hitStar = true
                    starT = hit.0
                    let n = norm(o + d * hit.0 - a)
                    (starG, starC) = surface(n, norm(d), giantDir, t)
                }

                if hitStar { buf.put(i, starT, starG, starC) }

                if let dh = discCrossing(o, d, a, ri, ro, hRim, ez),
                   let dc = discColour(dh.r, dh.phi, dh.chord / sep, t, ri, ro, theta, hotPhi, hotGain) {
                    buf.put(i, dh.depth, dc.0, dc.1)
                }

                if !hitStar {
                    let dx = (Float(col) + 0.5 - centre.x) / cam.aspect
                    if let cc = corona(col, r, dx, dy, starRows, t) {
                        buf.put(i, depthA, cc.0, cc.1)
                    }
                }
            }
        }
    }

    /// Soft blue-white glow on the backdrop round the companion, reaching about
    /// three disc radii on screen. It fades out in an eclipse. Kept under 0.12.
    func light(_ backdrop: inout [V3], _ f: Frame) {
        let k = 1 - orbit.hidden(f.cam).accretor
        if k <= 0 { return }
        let s = f.cam.project(orbit.accretor)
        let aspect = f.cam.aspect
        let discRows = orbit.sep * Roche.discOuter * f.cam.focal / s.z
        let reachRows = Accretor.glowReach * discRows
        let c0 = Int(clampf((s.x - reachRows * aspect).rounded(.down), 0, Float(f.cols - 1)))
        let c1 = Int(clampf((s.x + reachRows * aspect).rounded(.up), 0, Float(f.cols - 1)))
        let r0 = Int(clampf((s.y - reachRows).rounded(.down), 0, Float(f.rows - 1)))
        let r1 = Int(clampf((s.y + reachRows).rounded(.up), 0, Float(f.rows - 1)))
        if c1 < c0 || r1 < r0 { return }
        let glow = mix(Binary.accretorColor, Palette.cyan, 0.4)
        for r in r0...r1 {
            let dy = Float(r) + 0.5 - s.y
            for col in c0...c1 {
                // distances in rows: columns are divided by the aspect
                let dx = (Float(col) + 0.5 - s.x) / aspect
                let xx = (dx * dx + dy * dy).squareRoot() / reachRows
                if xx < 1 {
                    let fall = (1 - xx) * (1 - xx)
                    backdrop[r * f.cols + col] += glow * (0.12 * k * fall)
                }
            }
        }
    }

    // MARK: star

    /// Glyph and colour of the companion's surface at unit normal `n`, seen along the unit ray `nd`.
    private func surface(_ n: V3, _ nd: V3, _ giantDir: V3, _ t: Float) -> (UInt8, V3) {
        let facing = clamp01(-simd_dot(n, nd))
        // limb darkening: dimmer at the edge
        let limb = 0.45 + 0.55 * pow(facing, 0.5)
        // faint granulation that drifts slowly
        let gran = fbm3(n * 6 + V3(0, 0, t * 0.01), octaves: 3)
        let gf = 0.85 + 0.3 * gran
        // blue-white at the edge, whiter in the middle
        var c = mix(Binary.accretorColor, V3(1, 1, 1), 0.75 * facing)
        c = mix(c, Palette.gold, 0.2 * smooth(0.2, 1, clamp01(simd_dot(n, giantDir))))
        // the hottest thing in the scene: it should read as white, not grey
        let bright = 1.25 * limb * gf
        let colour = pointwiseMin(c * bright, V3(repeating: 0.97))
        return (glyph(0.5 + 0.5 * facing, starRamp), colour)
    }

    /// Sparse dots of cyan just outside the limb. Each cell has a fixed hashed
    /// threshold, so the corona is dotted and nothing flickers.
    private func corona(_ col: Int, _ row: Int, _ dx: Float, _ dy: Float,
                        _ radius: Float, _ t: Float) -> (UInt8, V3)? {
        let q = (dx * dx + dy * dy).squareRoot() / radius   // 1 at the limb
        if q <= 1 || q > Accretor.reach { return nil }
        // slow noise round the star, so there is no seam at the far left
        let a = atan2(dy, dx)
        let ca = cos(a), sa = sin(a)
        let n = vnoise3(ca * 2, sa * 2, t * 0.015)
        let fall = 1 - (q - 1) / (Accretor.reach - 1)   // 1 at the limb, 0 at the outer edge
        let str = n * n * 1.6 * fall * fall
        let h = hash01(col &+ salt, row)
        let vis = smooth(h, h + 0.1, str)
        if vis <= 0.01 { return nil }
        let h2 = hash01(col &* 3 &+ salt, row &+ 11)
        let g: UInt8 = h2 > 0.93 ? ch("*") : (h2 > 0.6 ? ch("'") : ch("."))
        return (g, Palette.cyan * ((0.25 + 0.4 * clamp01(str)) * vis))
    }

    // MARK: disc

    /// Where the disc is crossed by the ray `o + t d`: the depth where it enters
    /// the slab, and the radius and angle at the middle of the crossing.
    /// The slab is the orbit plane through `c`, thicker outside. A ray that
    /// lies nearly in the plane has a long crossing, so the middle is taken
    /// inside the annulus, not at the plane.
    @inline(__always)
    private func discCrossing(_ o: V3, _ d: V3, _ c: V3, _ ri: Float, _ ro: Float,
                              _ hRim: Float, _ ez: V3) -> (depth: Float, r: Float, phi: Float, chord: Float)? {
        let po = o - c
        let y0 = simd_dot(po, ez), dy = simd_dot(d, ez)
        let p0 = po - ez * y0, dp = d - ez * dy
        // the in-plane distance from the centre is sqrt(a t² + b t + k)
        let a = simd_dot(dp, dp)
        if a < 1e-10 { return nil }
        let b = 2 * simd_dot(p0, dp), k = simd_dot(p0, p0)
        guard let out = span(a, b, k - ro * ro) else { return nil }
        let inner = span(a, b, k - ri * ri)

        // the annulus is the outer span less the inner one: up to two pieces
        let lo1 = out.0, hi1 = min(out.1, inner?.0 ?? out.1)
        let lo2 = max(out.0, inner?.1 ?? out.0), hi2 = out.1
        let hasSecond = inner != nil

        // thickness grows with the radius: use the radius of the first guess, then again
        var slice = slab(lo1, hi1, y0, dy, hRim)
        if slice == nil && hasSecond { slice = slab(lo2, hi2, y0, dy, hRim) }
        guard let s1 = slice else { return nil }
        let rm1 = simd_length(p0 + dp * (0.5 * (s1.0 + s1.1)))
        let h2 = hRim * clampf(rm1 / ro, 0.3, 1)
        var s = slab(lo1, hi1, y0, dy, h2)
        if s == nil && hasSecond { s = slab(lo2, hi2, y0, dy, h2) }
        let fin = s ?? s1

        let mid = 0.5 * (fin.0 + fin.1)
        let p = p0 + dp * mid
        return (fin.0, simd_length(p), Binary.angle(p), fin.1 - fin.0)
    }

    /// The span of t where a t² + b t + k <= 0, or nil if there is none.
    @inline(__always) private func span(_ a: Float, _ b: Float, _ k: Float) -> (Float, Float)? {
        let disc = b * b - 4 * a * k
        if disc < 0 { return nil }
        let s = disc.squareRoot()
        return ((-b - s) / (2 * a), (-b + s) / (2 * a))
    }

    /// The part of [u0, u1] (in front of the eye) where |y0 + t dy| <= h, or nil.
    @inline(__always) private func slab(_ u0: Float, _ u1: Float, _ y0: Float, _ dy: Float, _ h: Float) -> (Float, Float)? {
        var lo = max(u0, 0), hi = u1
        if abs(dy) < 1e-6 {
            if abs(y0) > h { return nil }
        } else {
            let ta = (-h - y0) / dy, tb = (h - y0) / dy
            lo = max(lo, min(ta, tb))
            hi = min(hi, max(ta, tb))
        }
        return hi > lo ? (lo, hi) : nil
    }

    /// Glyph and colour of the disc at radius `r` and angle `phi` (world), seen
    /// through a path of `chordRel` (its length in separations), or nil if too faint.
    @inline(__always)
    private func discColour(_ r: Float, _ phi: Float, _ chordRel: Float, _ t: Float,
                            _ ri: Float, _ ro: Float, _ theta: Float,
                            _ hotPhi: Float, _ hotGain: Float) -> (UInt8, V3)? {
        // brightness falls outward; the outer edge fades out
        let prof = pow(r / ri, -0.75) * (1 - smooth(0.85 * ro, ro, r))
        let tex = clamp01(0.25 + 1.5 * (texture(r, phi, t, ri) - 0.3))
        // two-armed tidal spiral, fixed relative to the line between the stars
        let spiral = 0.75 + 0.25 * cos(2 * (phi - theta) + 3 * log(r / ri))
        let base = Accretor.gain * prof * tex * spiral

        // the hot spot: a gold-white patch on the rim, a little downstream
        let dphi = wrapAngle(phi - hotPhi - 0.15)
        let dr = (r - 0.95 * ro) / (0.12 * ro)
        let dp = dphi / 0.35
        let hot = hotGain * exp(-0.5 * (dr * dr + dp * dp))

        let sum = base + hot
        // a longer path through the gas is more opaque: an edge-on disc shows as a bright line
        let op = 0.6 + 0.4 * (1 - exp(-chordRel * 20))
        let v = clamp01(sum * op)
        if v < 0.03 { return nil }

        // temperature: white-blue at the inner edge, cyan, violet, magenta at the rim
        let x = clamp01(log(r / ri) / log(ro / ri))
        var c = mix(whiteBlue, Palette.cyan, smooth(0, 0.35, x))
        c = mix(c, Palette.violet, smooth(0.35, 0.7, x))
        c = mix(c, Palette.magenta, smooth(0.7, 1, x))
        c = mix(c, whiteGold, hot / max(sum, 1e-6))
        return (glyph(v, discRamp), c * (0.95 * min(1, 1.3 * v)))
    }

    /// The gas texture at (r, phi) at time t, 0…1. Two copies of the turbulence,
    /// each sheared by the Kepler orbit for its own clock. The clocks reset in
    /// turn and the copies are cross-faded with triangle weights that are zero
    /// at each reset, so the shear never winds up.
    @inline(__always) private func texture(_ r: Float, _ phi: Float, _ t: Float, _ ri: Float) -> Float {
        // one turn in 6 s at the inner edge, slower outside
        let omega = TAU / 6 * pow(ri / r, 1.5)
        let lr = log(r / ri) * 6
        var sum: Float = 0
        for k in 0..<2 {
            let tk = t + Float(k) * Accretor.period * 0.5
            let cycle = (tk / Accretor.period).rounded(.down)
            let s = tk - cycle * Accretor.period
            let w = 1 - abs(2 * s / Accretor.period - 1)
            // the angle is taken as a point on a circle, so there is no seam at 2π;
            // each cycle has its own noise offset, so the pattern never repeats
            let th = phi - omega * s
            let ci = Int(cycle)
            let off = texOffset + V3(hash01(ci, 3 + k) * 40, hash01(ci, 7 + k) * 40, Float(k) * 5)
            let p = V3(cos(th) * 2.2, sin(th) * 2.2, lr) + off
            sum += w * fbm3(p, octaves: 2)
        }
        return sum
    }

    // MARK: box

    /// The cells the star, its corona and the disc can cover this frame. Nil if off the screen.
    private func screenBox(_ f: Frame) -> (c0: Int, c1: Int, r0: Int, r1: Int)? {
        let cam = f.cam
        let a = orbit.accretor
        let sep = orbit.sep
        var minC = Float.infinity, maxC = -Float.infinity
        var minR = Float.infinity, maxR = -Float.infinity

        // the disc: its outer rim, a little above and below the plane
        for k in 0..<16 {
            let ang = Float(k) * TAU / 16
            let rim = a + (orbit.ex * cos(ang) + orbit.ey * sin(ang)) * (Roche.discOuter * sep)
            for side in 0..<2 {
                let lift = (side == 0 ? -1 : 1) * Accretor.halfRim * sep
                let s = cam.project(rim + orbit.ez * lift)
                minC = min(minC, s.x); maxC = max(maxC, s.x)
                minR = min(minR, s.y); maxR = max(maxR, s.y)
            }
        }
        // the star and its corona
        let s = cam.project(a)
        let starRows = Roche.accretorRadius * sep * cam.focal / s.z * (1 + Accretor.reach)
        minC = min(minC, s.x - starRows * cam.aspect); maxC = max(maxC, s.x + starRows * cam.aspect)
        minR = min(minR, s.y - starRows); maxR = max(maxR, s.y + starRows)

        let pad: Float = 2
        if maxC + pad < 0 || maxR + pad < 0 || minC - pad >= Float(f.cols) || minR - pad >= Float(f.rows) {
            return nil
        }
        let c0 = Int(clampf((minC - pad).rounded(.down), 0, Float(f.cols - 1)))
        let c1 = Int(clampf((maxC + pad).rounded(.up), 0, Float(f.cols - 1)))
        let r0 = Int(clampf((minR - pad).rounded(.down), 0, Float(f.rows - 1)))
        let r1 = Int(clampf((maxR + pad).rounded(.up), 0, Float(f.rows - 1)))
        return (c0, c1, r0, r1)
    }
}
