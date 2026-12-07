import Foundation
import simd

/// A hot spot: a blob that rides an orbit at a fixed radius, and fades in and out.
private struct Spot {
    var alive = false
    var age: Float = 0
    var life: Float = 30
    var r: Float = 7
    var phi: Float = 0
}

/// The accretion disc, seen through the lens: each cell's list of disc crossings
/// (direct and bent images) is composited front to back. Also the photon ring
/// just outside the shadow, a hot spot now and then, and a clump of gas that
/// spirals in every few minutes.
final class Disc: Layer {
    // MARK: tunables for the art direction

    /// seconds for a texture copy's clock to run before it resets; the two copies are half a period apart
    static let period: Float = 40
    /// brightness falls as (inner edge / r)^falloff
    static let falloff: Float = 1.2
    /// overall brightness of the gas, before the Doppler factor
    static let gain: Float = 1.3
    /// texture: streaks per radian of orbit (across the orbit is the fine direction) and per unit of ln r
    static let angularScale: Float = 1.6
    static let radialScale: Float = 9
    /// photon ring: peak emission, and its radius as a multiple of the shadow radius
    static let ringGain: Float = 0.6
    static let ringPeakFactor: Float = 1.02
    /// Doppler factor g^dopplerPower, clamped so the receding side stays visible
    static let dopplerPower: Float = 1.6
    static let dopplerMin: Float = 0.42
    static let dopplerMax: Float = 1.6
    /// brightness of the second and third images of the disc
    static let order1: Float = 0.7
    static let order2: Float = 0.5
    /// seconds between hot spots, and between clumps
    static let spotGap: ClosedRange<Float> = 40...120
    static let clumpGap: ClosedRange<Float> = 180...480
    static let clumpLife: Float = 90
    /// the clump's trail: samples every `trailStep` seconds, the last `trailLength` of them
    static let trailStep: Float = 0.6
    static let trailLength = 24

    static let whiteGold = rgb(255, 244, 214)
    static let redOrange = rgb(236, 96, 40)
    /// what the gas coming towards the eye turns to: blue-white, not green
    static let blueWhite = rgb(176, 214, 255)
    static let ringColour = V3(1.0, 0.93, 0.78)

    // MARK: state

    private let lens: Lens
    private var rng: RNG
    private var cols = 0, rows = 0
    /// the light each cell gives to the backdrop, set by draw
    private var glow: [V3] = []
    private let ramp: [UInt8] = Array(".:-=+*oO0".utf8)

    private var spots = [Spot](repeating: Spot(), count: 3)
    private var spotTimer: Float
    /// 0 none, 1 falling in, 2 only the trail left
    private var clumpPhase = 0
    private var clumpAge: Float = 0
    private var clumpR: Float = 22
    private var clumpPhi: Float = 0
    private var clumpTimer: Float
    private var trailTimer: Float = 0
    /// past positions of the clump: (r, phi, age when recorded), a ring buffer
    private var trail = [V3](repeating: .zero, count: Disc.trailLength)
    private var trailHead = 0
    private var trailCount = 0

    init(lens: Lens, seed: UInt64) {
        self.lens = lens
        var g = RNG(seed)
        spotTimer = g.range(8, 30)
        clumpTimer = g.range(60, 200)
        rng = g
    }

    // MARK: events

    func step(dt: Float, time: Float) {
        for k in spots.indices where spots[k].alive {
            spots[k].age += dt
            spots[k].phi += Hole.omega(spots[k].r) * dt
            if spots[k].age >= spots[k].life { spots[k].alive = false }
        }
        spotTimer -= dt
        if spotTimer <= 0 {
            spotTimer = rng.range(Disc.spotGap.lowerBound, Disc.spotGap.upperBound)
            if let k = spots.firstIndex(where: { !$0.alive }) {
                spots[k] = Spot(alive: true, age: 0, life: rng.range(20, 40),
                                r: rng.range(6.3, 8), phi: rng.range(0, TAU))
            }
        }

        switch clumpPhase {
        case 1:
            clumpAge += dt
            // from r = 22 to r = 6, slowing down as it nears the edge; the angle goes at the orbital speed
            let u = clampf(clumpAge / Disc.clumpLife, 0, 1)
            clumpR = 6 + 16 * (1 - u) * (1 - u)
            clumpPhi += Hole.omega(clumpR) * dt
            trailTimer -= dt
            if trailTimer <= 0 {
                trailTimer = Disc.trailStep
                trail[trailHead] = V3(clumpR, clumpPhi, clumpAge)
                trailHead = (trailHead + 1) % Disc.trailLength
                trailCount = min(trailCount + 1, Disc.trailLength)
            }
            if clumpAge >= Disc.clumpLife { clumpPhase = 2 }
        case 2:
            // the head is gone; the trail fades out on its own
            clumpAge += dt
            if clumpAge >= Disc.clumpLife + 20 { clumpPhase = 0 }
        default:
            clumpTimer -= dt
            if clumpTimer <= 0 {
                clumpTimer = rng.range(Disc.clumpGap.lowerBound, Disc.clumpGap.upperBound)
                clumpPhase = 1
                clumpAge = 0
                clumpR = 22
                clumpPhi = rng.range(0, TAU)
                trailCount = 0
                trailTimer = 0
            }
        }
    }

    /// Brightness of the hot spot and of the clump (head and trail) at (r, phi).
    @inline(__always) private func events(_ r: Float, _ phi: Float) -> (hot: Float, clump: Float) {
        var hot: Float = 0
        for s in spots where s.alive {
            let env = smooth(0, 5, s.age) * (1 - smooth(s.life - 5, s.life, s.age))
            hot += 0.7 * env * blob(r, phi, s.r, s.phi, 0.3, 0.12)
        }
        var clump: Float = 0
        if clumpPhase == 1 {
            let env = smooth(0, 4, clumpAge) * (1 - smooth(Disc.clumpLife - 6, Disc.clumpLife, clumpAge))
            clump += 0.7 * env * blob(r, phi, clumpR, clumpPhi, 0.4, 0.14)
        }
        for k in 0..<trailCount {
            let s = trail[(trailHead - 1 - k + Disc.trailLength) % Disc.trailLength]
            clump += 0.4 * exp(-(clumpAge - s.z) / 6) * blob(r, phi, s.x, s.y, 0.4, 0.14)
        }
        return (hot, clump)
    }

    /// A gaussian in (r, phi): sigma `sr` in world units, `sp` in radians.
    @inline(__always) private func blob(_ r: Float, _ phi: Float, _ r0: Float, _ p0: Float,
                                        _ sr: Float, _ sp: Float) -> Float {
        let dr = (r - r0) / sr
        if abs(dr) > 3 { return 0 }
        let d = phi - p0
        let dp = (d - TAU * (d / TAU).rounded()) / sp
        if abs(dp) > 3 { return 0 }
        return exp(-0.5 * (dr * dr + dp * dp))
    }

    // MARK: the gas

    /// The gas texture at (r, phi) at time t, 0…1. Two copies of the turbulence,
    /// each sheared by the orbit for its own clock. Each copy's clock runs over
    /// `period`, and the copies are cross-faded with triangle weights that are
    /// zero at each reset, so the shear stays bounded and nothing pops.
    @inline(__always) private func texture(_ r: Float, _ phi: Float, _ t: Float, _ omega: Float) -> Float {
        let lr = log(r) * Disc.radialScale
        var sum: Float = 0
        for k in 0..<2 {
            let tk = t + Float(k) * Disc.period * 0.5
            let cycle = (tk / Disc.period).rounded(.down)
            let s = tk - cycle * Disc.period
            let w = 1 - abs(2 * s / Disc.period - 1)
            // the angle is taken as a point on a circle, so there is no seam at 2π;
            // each cycle has its own noise offset, so the pattern never repeats
            let th = phi - omega * s
            let ci = Int(cycle)
            let off = V3(hash01(ci, 3 + k) * 40, hash01(ci, 7 + k) * 40, Float(k) * 5)
            let p = V3(cos(th) * Disc.angularScale, sin(th) * Disc.angularScale, lr) + off
            sum += w * fbm3(p, octaves: 2)
        }
        return sum
    }

    /// Colour by radius: white-gold at the inner edge, then gold, amber, magenta, violet.
    @inline(__always) private func radialColour(_ r: Float) -> V3 {
        if r < 9 { return mix(Disc.whiteGold, Palette.gold, smooth(6, 9, r)) }
        if r < 13 { return mix(Palette.gold, Palette.amber, smooth(9, 13, r)) }
        if r < 18 { return mix(Palette.amber, Palette.magenta, smooth(13, 18, r)) }
        return mix(Palette.magenta, Palette.violet, smooth(18, 24, r))
    }

    /// One disc crossing as the lens shows it: its alpha, its colour and, for
    /// thin outer gas, the streak character that runs along the orbit (0 if none).
    @inline(__always) private func crossing(_ h: DiscHit, _ t: Float, _ f: Frame,
                                            _ clumpCol: V3) -> (a: Float, col: V3, streak: UInt8) {
        let r = h.r
        let tex = clamp01(0.2 + 1.6 * (texture(r, h.phi, t, Hole.omega(r)) - 0.3))
        let prof = pow(Hole.discInner / r, Disc.falloff)
            * smooth(Hole.discInner, Hole.discInner + 0.6, r)   // soft inner edge
            * (1 - smooth(18, Hole.discOuter, r))               // gone by the outer edge
        let base = Disc.gain * prof * tex
        let (eH, eC) = events(r, h.phi)
        let sum = base + eH + eC
        if sum < 1e-5 { return (0, .zero, 0) }

        var col = (base * radialColour(r) + eH * Disc.whiteGold + eC * clumpCol) / sum
        // Doppler: towards the eye bluer, away redder
        col = mix(col, Disc.blueWhite, 0.6 * smooth(1.0, 1.35, h.g))
        col = mix(col, Disc.redOrange, 0.5 * smooth(1.0, 0.7, h.g))
        let dop = clampf(pow(max(h.g, 0.01), Disc.dopplerPower), Disc.dopplerMin, Disc.dopplerMax)
        let order: Float = h.order == 0 ? 1 : (h.order == 1 ? Disc.order1 : Disc.order2)
        let a = clamp01(sum * dop * order * 1.2)

        var streak: UInt8 = 0
        if r > 15 && tex < 0.42 {
            // the orbit's tangent on screen, for a thin streak
            let v = V3(-sin(h.phi), 0, cos(h.phi))
            streak = strokeGlyph(simd_dot(v, f.cam.right), -simd_dot(v, f.cam.up) * f.cam.aspect)
        }
        return (a, col, streak)
    }

    // MARK: layer

    func draw(_ buf: CellBuffer, _ f: Frame) {
        let n = f.cols * f.rows
        if f.cols != cols || f.rows != rows {
            cols = f.cols
            rows = f.rows
            glow = [V3](repeating: .zero, count: n)
        }
        for i in 0..<n { glow[i] = .zero }
        guard lens.cols == f.cols, lens.rows == f.rows else { return }

        let cam = f.cam
        let aspect = cam.aspect
        let depth0 = cam.depth(.zero)                       // the hole's depth
        let cellWorld = depth0 / (cam.focal * aspect)       // world units across one column, at the hole
        let hc = cam.project(.zero)
        // the side where the gas comes towards the eye: velocity · eye is largest at angle eye - π/2
        let appAngle = atan2(cam.pos.z, cam.pos.x) - .pi / 2
        let appDir = V3(cos(appAngle), 0, sin(appAngle))
        let appX = simd_dot(appDir, cam.right), appY = simd_dot(appDir, cam.up)
        let appLen = max((appX * appX + appY * appY).squareRoot(), 1e-6)
        let ringR = Hole.shadowB * Disc.ringPeakFactor
        let ringW = 0.6 * cellWorld
        let clumpCol = mix(Palette.magenta, Palette.gold, smooth(0.15, 0.9, clumpAge / Disc.clumpLife))

        let hits = lens.hits, hitCount = lens.hitCount, captured = lens.captured, impact = lens.impact
        let t = f.time
        for r in 0..<f.rows {
            let dy = (Float(r) + 0.5 - hc.y) * aspect       // column units, down positive
            for c in 0..<f.cols {
                let i = r * f.cols + c
                let dx = Float(c) + 0.5 - hc.x
                var C = V3.zero
                var T: Float = 1
                var depthOut: Float = .infinity
                var stroke: UInt8 = 0
                let nh = Int(hitCount[i])
                for k in 0..<nh {
                    let h = hits[i * Lens.maxHits + k]
                    let (a, col, streak) = crossing(h, t, f, clumpCol)
                    if a <= 0 { continue }
                    let w = T * a
                    C += w * col
                    T *= 1 - a
                    if depthOut == .infinity && w * max(col.x, max(col.y, col.z)) > 0.02 {
                        depthOut = h.depth
                        stroke = streak
                    }
                }

                // the photon ring: light from further off, so it goes behind the disc hits
                if !captured[i] {
                    let db = impact[i] - ringR
                    if abs(db) < 0.35 {
                        let len = max((dx * dx + dy * dy).squareRoot(), 1e-6)
                        let cosSide = (dx * appX - dy * appY) / (len * appLen)
                        let e = Disc.ringGain * exp(-0.5 * (db / ringW) * (db / ringW)) * (0.75 + 0.25 * cosSide)
                        let a = clamp01(e * 1.2)
                        if a > 0 {
                            let w = T * a
                            C += w * Disc.ringColour
                            T *= 1 - a
                            if depthOut == .infinity && w > 0.02 {
                                depthOut = depth0
                                stroke = strokeGlyph(-dy, dx)   // along the ring
                            }
                        }
                    }
                }

                let v = max(C.x, max(C.y, C.z))
                if v < 0.06 { continue }     // too faint: the stars behind show through
                glow[i] = minSIMD(C * 0.08, V3(repeating: 0.12))
                if depthOut == .infinity { depthOut = nh > 0 ? hits[i * Lens.maxHits].depth : depth0 }
                let g = stroke != 0 ? stroke : glyph(v, ramp)
                buf.put(i, depthOut, g, minSIMD(C, V3(repeating: 1)))
            }
        }
    }

    func light(_ backdrop: inout [V3], _ f: Frame) {
        guard backdrop.count == glow.count else { return }
        for i in glow.indices { backdrop[i] += glow[i] }
    }
}

@inline(__always) private func minSIMD(_ a: V3, _ b: V3) -> V3 { V3(min(a.x, b.x), min(a.y, b.y), min(a.z, b.z)) }
