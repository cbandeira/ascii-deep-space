import Foundation
import simd

/// The ringed gas giant, the centrepiece: a banded planet turning slowly with a
/// drifting oval storm, and a dotted ring system whose clumps stream round it.
/// Each cell of its screen box is ray cast, so the planet and the rings share
/// the depth buffer with everything else.
final class Giant: Layer {
    private let geo: GiantGeometry
    /// two unit vectors in the equator plane (also the ring plane): longitude
    /// and the ring angle are measured from e1 towards e2
    private let e1: V3
    private let e2: V3
    /// random phases of the three sines that make up the bands
    private let bandPhase: V3
    /// the oval storm, in the turbulence frame: it is carried round by its band
    private let stormLat: Float
    private let stormLon: Float
    /// spin in rad/s: one turn in about 9 minutes
    private let spin: Float = TAU / 540
    /// ring orbit in rad/s is ringSpin0 / r^1.5, so the inner edge goes round in about 4 minutes
    private let ringSpin0: Float

    init(geometry: GiantGeometry, seed: UInt64) {
        geo = geometry
        let first = norm(simd_cross(geometry.axis, V3(0, 0, 1)))
        e1 = first
        e2 = simd_cross(geometry.axis, first)
        var rng = RNG(seed)
        bandPhase = V3(rng.range(0, TAU), rng.range(0, TAU), rng.range(0, TAU))
        stormLat = rng.range(-0.42, -0.26)
        stormLon = rng.range(0, TAU)
        ringSpin0 = TAU / 240 * pow(geometry.ringInner, 1.5)
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        guard let b = screenBox(f) else { return }
        let cam = f.cam
        let o = cam.pos
        let c = geo.center
        let R = geo.radius
        for r in b.r0...b.r1 {
            for col in b.c0...b.c1 {
                let d = cam.ray(Float(col) + 0.5, Float(r) + 0.5)
                let i = r * f.cols + col
                if let hit = raySphere(o, d, c, R), hit.0 > 0 {
                    let p = o + d * hit.0
                    let (g, colour) = planetCell(norm((p - c) / R), p, d, f)
                    buf.put(i, hit.0, g, colour)
                }
            }
        }
        drawRings(buf, f)
    }

    /// Soft halo round the planet and a faint warm wash over its lit disc.
    func light(_ backdrop: inout [V3], _ f: Frame) {
        guard let b = screenBox(f) else { return }
        let cam = f.cam
        let o = cam.pos
        let c = geo.center
        let R = geo.radius
        let deepCyan = mix(Palette.deepBlue, Palette.cyan, 0.5)
        for r in b.r0...b.r1 {
            for col in b.c0...b.c1 {
                let nd = norm(cam.ray(Float(col) + 0.5, Float(r) + 0.5))
                let along = simd_dot(c - o, nd)
                let q = o + nd * along          // the point of the ray nearest the centre
                let m = simd_length(q - c)      // how far the ray passes from the centre
                let i = r * f.cols + col
                if m < R {
                    let t0 = along - (R * R - m * m).squareRoot()
                    let ndl = simd_dot(norm(o + nd * t0 - c), f.sun)
                    backdrop[i] += Palette.gold * (0.04 * smooth(-0.2, 0.8, ndl))
                } else if m < 1.12 * R {
                    let fall = 1 - (m - R) / (0.12 * R)
                    let warm = smooth(-0.3, 0.5, simd_dot(norm(q - c), f.sun))
                    backdrop[i] += mix(deepCyan, Palette.amber, warm) * (0.07 * fall * fall)
                }
            }
        }
    }

    // MARK: planet

    /// Glyph and colour of the planet at `p` (unit normal `n`), seen along the ray `d`.
    private func planetCell(_ n: V3, _ p: V3, _ d: V3, _ f: Frame) -> (UInt8, V3) {
        let t = f.time
        let lat = asin(clampf(simd_dot(n, geo.axis), -1, 1))
        let lon = atan2(simd_dot(n, e2), simd_dot(n, e1))
        // differential spin: the equator turns a little faster than the poles
        let spinLon = lon + t * spin * (1 + 0.12 * cos(2 * lat))
        // slow turbulence moves the band edges; the drift keeps it from repeating
        let turb = fbm3(V3(cos(spinLon), sin(spinLon), lat * 4) * 1.7 + V3(0, 0, t * 0.003))
        let warpLat = lat + 0.06 * (turb - 0.5)
        let wave = 0.5 * sin(warpLat * 9 + bandPhase.x)
            + 0.3 * sin(warpLat * 17 + bandPhase.y)
            + 0.2 * sin(warpLat * 31 + bandPhase.z)
        let tone = clamp01(0.5 + 0.5 * wave)   // 0 darker band, 1 paler band

        // oval storm: an ellipse in latitude and longitude that rides its band
        var dl = spinLon - stormLon
        dl -= TAU * (dl / TAU).rounded()
        let dla = lat - stormLat
        let sq = ((dl / 0.40) * (dl / 0.40) + (dla / 0.10) * (dla / 0.10)).squareRoot()
        let storm = 1 - smooth(0.75, 1, sq)

        // dark bands a deep burnt amber, pale ones gold to cream
        var lit = mix(rgb(196, 92, 22), Palette.amber, smooth(0, 0.45, tone))
        lit = mix(lit, Palette.gold, smooth(0.4, 0.8, tone))
        lit = mix(lit, rgb(255, 228, 176), 0.7 * smooth(0.75, 1, tone))
        lit = mix(lit, rgb(200, 80, 30), 0.8 * storm)
        var shadow = mix(Palette.deepBlue, Palette.cyan, 0.5 + 0.4 * tone)
        shadow = mix(shadow, Palette.violet, 0.3 * storm)

        let ndl = simd_dot(n, f.sun)
        // the rings cast their shadow on the lit side
        var ringShade: Float = 1
        if let rh = geo.ringHit(p, f.sun), rh.r >= geo.ringInner, rh.r <= geo.ringOuter {
            ringShade = 1 - 0.6 * ringDensity(rh.r)
        }
        let litAmt = smooth(-0.12, 0.6, ndl) * ringShade
        let colour = mix(shadow, lit, litAmt)
        let facing = simd_dot(n, -norm(d))
        let limb = 0.55 + 0.45 * pow(max(facing, 0), 0.5)
        let bright = (0.36 + 0.64 * max(ndl, 0) * ringShade) * limb

        if abs(facing) < 0.18 {
            // the outermost cells: rim characters that follow the outline
            let sx = simd_dot(n, f.cam.right)
            let sy = -simd_dot(n, f.cam.up)
            return (rimGlyph(-sx, -sy, round: true), colour * bright)
        }
        // the bands show in the characters too, not only in their colour
        return (glyph(0.1 + 0.9 * (bright * 0.55 + tone * 0.45), Ramp.planet), colour * bright)
    }

    // MARK: rings

    /// The ringlets: radius and how dense each one is. Thin nested ellipses
    /// with dark lanes between, as the rings read best in characters.
    private static let ringlets: [(r: Float, dens: Float)] = [
        (1.42, 0.5), (1.68, 1.0), (1.79, 0.85), (2.08, 0.8), (2.32, 0.45),
    ]

    /// Each ringlet is walked round in steps of about half a cell and its
    /// particles are put where they fall; clumps stream round at the local orbital rate.
    private func drawRings(_ buf: CellBuffer, _ f: Frame) {
        let cam = f.cam
        let sun = f.sun
        let litCol = mix(mix(Palette.gold, Palette.amber, 0.35), rgb(240, 215, 170), 0.3)
        let shadowCol = mix(Palette.deepBlue, Palette.cyan, 0.45)
        // cells per world unit across, at the planet's distance
        let across = cam.focal * cam.aspect / max(cam.depth(geo.center), 1)
        for (k, ring) in Giant.ringlets.enumerated() {
            let rr = ring.r
            let steps = max(Int(TAU * rr * across * 2), 64)
            let drift = ringSpin0 / (rr * rr.squareRoot()) * f.time
            let lane = Float(k) * 7.3
            for j in 0..<steps {
                let theta = TAU * Float(j) / Float(steps)
                let phi = theta - drift
                // clumps along the ringlet: gaps between them move round with the ring
                let clump = vnoise(phi * rr * 9 + 40, lane)
                let cover = ring.dens * (0.3 + 0.9 * clump)
                if cover < 0.42 { continue }
                let p = geo.center + (e1 * cos(theta) + e2 * sin(theta)) * rr
                let sp = cam.project(p)
                let g: UInt8 = cover > 0.95 ? ch("0") : cover > 0.75 ? ch("o") : cover > 0.58 ? ch(":") : ch(".")
                let q = p - geo.center
                let ringLight = 0.45 + 0.55 * clamp01(simd_dot(q / rr, sun) * 0.5 + 0.5)
                let sh = geo.shadow(p, sun: sun)
                let sparkle = 0.85 + 0.3 * vnoise(phi * 20 + f.time * 0.4, lane + 3)
                let bright = (0.3 + 0.62 * ringLight) * (1 - 0.75 * sh) * sparkle * (0.6 + 0.4 * ring.dens)
                buf.plot(sp, g, mix(shadowCol, litCol, 1 - sh) * bright)
            }
        }
    }

    /// Opacity of the rings at radius `r`: the C, B and A rings, the Cassini
    /// gap between B and A, and a thin Encke gap near 2.22.
    private func ringDensity(_ r: Float) -> Float {
        // the shadow the ringlets cast on the planet, as a smooth band
        0.4 * band(r, 1.38, 1.46) + 0.85 * band(r, 1.62, 1.84) + 0.6 * band(r, 2.03, 2.35)
    }

    /// 1 from a to b, with soft edges.
    private func band(_ r: Float, _ a: Float, _ b: Float) -> Float {
        smooth(a, a + 0.01, r) * (1 - smooth(b - 0.01, b, r))
    }

    // MARK: box

    /// The cells the giant can cover this frame: the ring outline and the halo,
    /// padded by two cells. Nil if it is off the screen.
    private func screenBox(_ f: Frame) -> (c0: Int, c1: Int, r0: Int, r1: Int)? {
        let cam = f.cam
        let c = geo.center
        let halo = geo.radius * 1.12
        var lo = V3(repeating: Float.greatestFiniteMagnitude)
        var hi = V3(repeating: -Float.greatestFiniteMagnitude)
        // 48 points on the outer ring, and the four extremes of the planet's disc
        for k in 0..<52 {
            let p: V3
            if k < 48 {
                let a = TAU * Float(k) / 48
                p = c + (e1 * cos(a) + e2 * sin(a)) * geo.ringOuter
            } else {
                let sign: Float = k % 2 == 0 ? 1 : -1
                let axis = k < 50 ? cam.right : cam.up
                p = c + axis * (sign * halo)
            }
            let s = cam.project(p)
            lo = V3(min(lo.x, s.x), min(lo.y, s.y), 0)
            hi = V3(max(hi.x, s.x), max(hi.y, s.y), 0)
        }
        if hi.x < -2 || hi.y < -2 || lo.x > Float(f.cols) + 2 || lo.y > Float(f.rows) + 2 { return nil }
        let x0 = Int(clampf(lo.x.rounded(.down) - 2, 0, Float(f.cols - 1)))
        let x1 = Int(clampf(hi.x.rounded(.up) + 2, 0, Float(f.cols - 1)))
        let y0 = Int(clampf(lo.y.rounded(.down) - 2, 0, Float(f.rows - 1)))
        let y1 = Int(clampf(hi.y.rounded(.up) + 2, 0, Float(f.rows - 1)))
        return (x0, x1, y0, y1)
    }
}
