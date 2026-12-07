import Foundation
import simd

/// The giant star, filling its Roche lobe: a teardrop pointed at its companion.
/// Its surface is found by ray marching the Roche potential, then shaded like
/// the solar star, with gravity darkening towards the point, a little light from
/// the companion, and a dotted corona just outside the limb. It lights itself.
final class Donor: Layer {
    private let orbit: Orbit
    /// gravity at the back of the star, where it is strongest on the near side;
    /// gravity darkening is measured against it
    private let gBack: Float
    /// per-seed offset of the granulation, so two seeds have different surfaces
    private let grain: V3
    /// per-seed offsets of the corona's noise and of its cell hash
    private let phase: V3
    private let salt: Int

    /// L1 and the potential there, copied so the march does not reach into `Roche`
    private let limL1 = Roche.l1, limPhi = Roche.phiL1
    /// semi-axes of an ellipsoid round the giant's centre that holds the whole
    /// lobe, in Roche units: tighter than a sphere, so fewer rays are marched
    private let bound: V3
    /// the lobe is marched in this many steps across the bounding ellipsoid
    private let steps = 12
    /// the corona reaches this far out, in units of the giant's volume radius
    private let reach: Float = 1.4

    init(orbit: Orbit, seed: UInt64) {
        self.orbit = orbit
        var rng = RNG(seed)
        grain = V3(rng.range(0, 50), rng.range(0, 50), rng.range(0, 50))
        phase = V3(rng.range(0, 50), rng.range(0, 50), rng.range(0, 50))
        salt = Int(truncatingIfNeeded: seed & 0xFFFF)
        gBack = Donor.backGravity()
        bound = Donor.boundingAxes()
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        guard let b = screenBox(f) else { return }
        let cam = f.cam
        let s = cam.project(orbit.donor)
        let o = orbit.toRoche(cam.pos)
        let t = f.time
        // the granulation drifts slowly over the star
        let drift = V3(0, 0, t * 0.01)
        for r in b.r0...b.r1 {
            for col in b.c0...b.c1 {
                let i = r * f.cols + col
                let d = cam.ray(Float(col) + 0.5, Float(r) + 0.5)
                let rd = orbit.dirToRoche(d)
                if let depth = march(o, rd) {
                    let (g, colour) = surface(o + rd * depth, d, drift)
                    buf.put(i, depth, g, colour)
                } else {
                    let dx = (Float(col) + 0.5 - s.x) / cam.aspect
                    let dy = Float(r) + 0.5 - s.y
                    corona(buf, i, col, r, dx, dy, o, rd, t)
                }
            }
        }
    }

    /// Soft warm light on the backdrop round the giant, as Star.light does, reaching
    /// about 3.5 radii. The companion's eclipses dim it. Kept under 0.13.
    func light(_ backdrop: inout [V3], _ f: Frame) {
        let fade = 1 - orbit.hidden(f.cam).donor
        if fade <= 0 { return }
        let s = f.cam.project(orbit.donor)
        let radius = Roche.donorRadius * orbit.sep * f.cam.focal / s.z
        let aspect = f.cam.aspect
        let reachRows = 3.5 * radius
        let c0 = Int(clampf((s.x - reachRows * aspect).rounded(.down), 0, Float(f.cols - 1)))
        let c1 = Int(clampf((s.x + reachRows * aspect).rounded(.up), 0, Float(f.cols - 1)))
        let r0 = Int(clampf((s.y - reachRows).rounded(.down), 0, Float(f.rows - 1)))
        let r1 = Int(clampf((s.y + reachRows).rounded(.up), 0, Float(f.rows - 1)))
        for r in r0...r1 {
            let dy = Float(r) + 0.5 - s.y
            for col in c0...c1 {
                // distances in rows: columns are divided by the aspect
                let dx = (Float(col) + 0.5 - s.x) / aspect
                let dist = (dx * dx + dy * dy).squareRoot()
                let i = r * f.cols + col
                if dist < radius {
                    backdrop[i] += Binary.donorColor * (0.10 * fade)
                } else {
                    let xx = dist / reachRows
                    if xx < 1 {
                        let fall = (1 - xx) * (1 - xx)
                        backdrop[i] += mix(Binary.donorColor, Palette.amber, smooth(0.2, 1, xx)) * (0.13 * fall * fade)
                    }
                }
            }
        }
    }

    // MARK: the lobe

    /// Whether a point (Roche units) is inside the giant's lobe, on its own side of L1.
    @inline(__always) private static func isInside(_ q: V3, _ l1: Float, _ phiL1: Float) -> Bool {
        q.x <= l1 && Roche.phi(q) < phiL1
    }

    /// The depth where the ray `o + t rd` (Roche units) first enters the giant,
    /// or nil if it misses. Marches the bounding ellipsoid, then bisects the edge.
    @inline(__always) private func march(_ o: V3, _ rd: V3) -> Float? {
        // the ellipsoid is a sphere once each axis is scaled to unit length; t is unchanged
        let oe = (o - Roche.donor) / bound, de = rd / bound
        guard let hit = raySphere(oe, de, .zero, 1) else { return nil }
        let t0 = max(hit.0, 0), t1 = hit.1
        if t1 <= t0 { return nil }
        let l1 = limL1, phiL1 = limPhi
        if Donor.isInside(o + rd * t0, l1, phiL1) { return t0 }
        let dt = (t1 - t0) / Float(steps)
        for i in 1...steps {
            let t = t0 + dt * Float(i)
            if Donor.isInside(o + rd * t, l1, phiL1) {
                // refine the entry between the last outside step and this one
                var lo = t - dt, hi = t
                for _ in 0..<5 {
                    let m = (lo + hi) / 2
                    if Donor.isInside(o + rd * m, l1, phiL1) { hi = m } else { lo = m }
                }
                return hi
            }
        }
        return nil
    }

    /// Semi-axes of an ellipsoid round the giant's centre that holds its whole
    /// lobe. Surface points are found along a grid of directions; the box of
    /// their extents is then scaled up until every point is inside the ellipsoid.
    private static func boundingAxes() -> V3 {
        let nTheta = 32, nPhi = 64
        func surfacePoint(_ i: Int, _ j: Int) -> V3 {
            let th = Float.pi * (Float(i) + 0.5) / Float(nTheta)
            let ph = TAU * Float(j) / Float(nPhi)
            let u = V3(sin(th) * cos(ph), sin(th) * sin(ph), cos(th))
            var lo: Float = 0, hi: Float = 1
            for _ in 0..<30 {
                let m = (lo + hi) / 2
                if isInside(Roche.donor + u * m, Roche.l1, Roche.phiL1) { lo = m } else { hi = m }
            }
            return u * lo
        }
        var ext = V3.zero
        for i in 0..<nTheta {
            for j in 0..<nPhi {
                let p = surfacePoint(i, j)
                ext = pointwiseMax(ext, V3(abs(p.x), abs(p.y), abs(p.z)))
            }
        }
        var worst: Float = 0
        for i in 0..<nTheta {
            for j in 0..<nPhi {
                let p = surfacePoint(i, j)
                worst = max(worst, simd_length_squared(p / ext))
            }
        }
        return ext * (worst.squareRoot() * 1.03)
    }

    /// Gravity at the back of the giant: the surface on the axis away from the
    /// companion, found by stepping out from the centre and bisecting.
    private static func backGravity() -> Float {
        var inside = Roche.donor.x - 0.01
        var outside = inside
        for _ in 0..<2000 {
            outside -= 0.002
            if !isInside(V3(outside, 0, 0), Roche.l1, Roche.phiL1) { break }
            inside = outside
        }
        for _ in 0..<30 {
            let m = (inside + outside) / 2
            if isInside(V3(m, 0, 0), Roche.l1, Roche.phiL1) { inside = m } else { outside = m }
        }
        return max(simd_length(Roche.grad(V3(inside, 0, 0))), 1e-6)
    }

    // MARK: shading

    /// Glyph and colour of the surface at Roche point `q`, seen along the ray `d`.
    private func surface(_ q: V3, _ d: V3, _ drift: V3) -> (UInt8, V3) {
        let gradQ = Roche.grad(q)
        let nR = norm(gradQ)
        let n = orbit.normalToWorld(nR)
        let facing = clamp01(-simd_dot(n, norm(d)))
        // limb darkening, as in Star
        let limb = 0.5 + 0.5 * pow(facing, 0.6)
        // granulation, sampled on the Roche frame so it stays on the star
        let gran = fbm3(q * 9 + grain + drift, octaves: 3)
        // the noise sits mostly near 0.5: stretch it, so the big convection
        // cells of a giant show as a coarse pattern of light and dark
        let gc = clamp01((gran - 0.5) * 2.4 + 0.5)
        let gf = 0.78 + 0.44 * gc
        // gravity darkening: weaker gravity is dimmer and redder, going to zero at L1
        let gn = simd_length(gradQ) / gBack
        let heat = smooth(0.1, 0.9, gn)
        // (floored, so the point stays visible and the teardrop reads)
        let gd = sqrt(sqrt(clampf(gn, 0.3, 1.5)))
        // irradiation: the face towards the companion is a little blue-white
        let toA = Roche.accretor - q
        let dist = simd_length(toA)
        let irr = clamp01(simd_dot(nR, toA / dist)) / (1 + 2 * dist * dist)

        // colour: cream in the middle, gold, amber, deep orange at the limb
        let u = clamp01(1 - facing - 0.25 * (gc - 0.5))
        var c = mix(rgb(255, 236, 190), Palette.gold, smooth(0, 0.3, u))
        c = mix(c, Palette.amber, smooth(0.3, 0.65, u))
        c = mix(c, rgb(214, 96, 24), smooth(0.65, 1, u))
        c = mix(c, rgb(200, 60, 20), 0.5 * (1 - heat))
        c = mix(c, Binary.accretorColor, 0.3 * irr)

        // brightness peaks at 0.9, so the middle never blows out
        let bright = 0.9 * limb * gf * gd * (1 + 0.15 * irr)
        let colour = pointwiseMin(c * bright, V3(repeating: 0.92))
        let v = clamp01(0.3 * facing + 0.6 * gc)
        return (glyph(0.08 + 0.92 * v, Ramp.planet), colour)
    }

    /// Sparse characters just outside the limb, dotted by a per-cell hash so that
    /// nothing flickers. Distance is the closest approach of the ray to the
    /// giant's centre; the side facing L1 is left to the stream.
    private func corona(_ buf: CellBuffer, _ i: Int, _ col: Int, _ row: Int,
                        _ dx: Float, _ dy: Float, _ o: V3, _ rd: V3, _ t: Float) {
        let w = o - Roche.donor
        let tc = -simd_dot(w, rd) / simd_length_squared(rd)
        if tc <= 0 { return }
        let p = o + rd * tc
        if p.x > Roche.l1 - 0.05 { return }
        let q = simd_length(p - Roche.donor) / Roche.donorRadius   // 1 at the limb
        if q <= 1 || q > reach { return }

        // noise on a circle round the giant, so there is no seam
        let a = atan2(dy, dx)
        let ca = cos(a), sa = sin(a)
        let n = 0.65 * vnoise3(ca * 1.6 + phase.x, sa * 1.6 + phase.y, t * 0.02)
            + 0.35 * vnoise3(ca * 4 + phase.z, sa * 4 - phase.x, t * 0.03)
        let fall = 1 - (q - 1) / (reach - 1)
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
        // gold at the limb, amber, then magenta at the outer edge; faint
        let k = (q - 1) / (reach - 1)
        var c = mix(Palette.gold, Palette.amber, smooth(0, 0.35, k))
        c = mix(c, Palette.magenta, smooth(0.5, 1, k))
        let level = min(0.5, (0.2 + 0.4 * clamp01(str)) * vis)
        buf.put(i, tc, g, c * level)
    }

    // MARK: box

    /// The cells the giant and its corona can cover this frame. Nil if off the screen.
    private func screenBox(_ f: Frame) -> (c0: Int, c1: Int, r0: Int, r1: Int)? {
        let s = f.cam.project(orbit.donor)
        let extent = max(max(bound.x, max(bound.y, bound.z)), Roche.donorRadius * reach)
        let padRows = extent * orbit.sep * f.cam.focal / s.z + 2
        let padCols = padRows * f.cam.aspect
        if s.x + padCols < 0 || s.y + padRows < 0 || s.x - padCols >= Float(f.cols) || s.y - padRows >= Float(f.rows) {
            return nil
        }
        let c0 = Int(clampf((s.x - padCols).rounded(.down), 0, Float(f.cols - 1)))
        let c1 = Int(clampf((s.x + padCols).rounded(.up), 0, Float(f.cols - 1)))
        let r0 = Int(clampf((s.y - padRows).rounded(.down), 0, Float(f.rows - 1)))
        let r1 = Int(clampf((s.y + padRows).rounded(.up), 0, Float(f.rows - 1)))
        return (c0, c1, r0, r1)
    }
}
