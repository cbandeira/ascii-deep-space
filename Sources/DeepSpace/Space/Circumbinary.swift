import Foundation
import simd

/// A faint ring of dust round both stars, and a planet far out going round them.
/// Both lie in the orbit plane, tilted a few degrees, and are lit by the two stars.
final class Circumbinary: Layer {
    /// one grain of dust in the ring
    private struct Grain {
        let r: Float          // orbit radius, before the lopsided bulge
        let omega: Float      // radians per second, Kepler
        let phase: Float      // angle at time 0
        let lift: Float       // height above the plane
        let base: Float       // brightness before the light, 0.08…0.3
        let glyph: UInt8
    }

    private static let ringInner: Float = 11
    private static let ringOuter: Float = 14
    /// about the middle of the ring, where the light is taken as 1
    private static let refSq: Float = 12.5 * 12.5
    /// the number of grains; fixed, so nothing is allocated while drawing
    private static let grainCount = 1100
    private static let planetOrbit: Float = 16
    private static let planetRadius: Float = 0.5
    /// the dusty tint of the ring, mixed into the light
    private static let dust: V3 = mix(Palette.violet, Palette.deepBlue, 0.5)
    /// the night side of the planet: deep blue to cyan, dim but visible (as in Planets.swift)
    private static let night: V3 = mix(Palette.deepBlue, Palette.cyan, 0.35) * 0.36

    /// one lap of a body at radius `r` round the pair, Kepler's third law
    private static func lap(_ r: Float) -> Float { Binary.period * pow(r / Binary.semiMajor, 1.5) }

    private let orbit: Orbit
    private let ring: Bool
    private let planet: Bool
    private var grains: [Grain] = []
    /// the tilted orbit plane: two axes in it and its normal
    private let ex: V3, ez: V3, normal: V3
    /// the ring bulges by a few per cent towards this angle, in place
    private let bulge: Float
    private let planetPhase: Float
    private let planetOmega: Float
    private let spinPhase: Float
    private let spinRate: Float
    private let texOff: V3

    init(orbit: Orbit, seed: UInt64, ring: Bool, planet: Bool) {
        self.orbit = orbit
        self.ring = ring
        self.planet = planet
        var rng = RNG(seed)

        // tilt the plane by 2–4° about a random line in it
        let axisAngle = rng.range(0, TAU)
        let u = V3(cos(axisAngle), 0, sin(axisAngle))
        let tilt = rng.range(2, 4) * .pi / 180
        func tip(_ v: V3) -> V3 {
            // Rodrigues' rotation of v about u
            v * cos(tilt) + simd_cross(u, v) * sin(tilt) + u * (simd_dot(u, v) * (1 - cos(tilt)))
        }
        ex = tip(V3(1, 0, 0))
        ez = tip(V3(0, 0, -1))
        normal = tip(V3(0, 1, 0))

        bulge = rng.range(0, TAU)
        planetPhase = rng.range(0, TAU)
        planetOmega = TAU / Circumbinary.lap(Circumbinary.planetOrbit)
        spinPhase = rng.range(0, TAU)
        spinRate = TAU / rng.range(80, 160)
        texOff = V3(rng.range(0, 40), rng.range(0, 40), rng.range(0, 40))

        // denser towards the middle of the ring: the mean of two draws
        var list: [Grain] = []
        list.reserveCapacity(Circumbinary.grainCount)
        for _ in 0..<Circumbinary.grainCount {
            let r = lerp(Circumbinary.ringInner, Circumbinary.ringOuter, (rng.uni() + rng.uni()) / 2)
            // mostly small dots and dashes; a few brighter ones
            let g = rng.uni()
            let glyph: UInt8
            if g < 0.55 {
                glyph = ch(".")
            } else if g < 0.7 {
                glyph = ch(",")
            } else if g < 0.82 {
                glyph = ch("'")
            } else if g < 0.92 {
                glyph = ch("`")
            } else {
                glyph = ch(":")
            }
            list.append(Grain(r: r, omega: TAU / Circumbinary.lap(r), phase: rng.range(0, TAU),
                              lift: rng.range(-0.15, 0.15), base: rng.range(0.08, 0.3), glyph: glyph))
        }
        grains = list
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        if ring { drawRing(buf, f) }
        if planet { drawPlanet(buf, f) }
    }

    // MARK: ring

    /// Grains of dust going round, faint: the light of both stars, the giant's
    /// colour and the companion's, falls off with the square of the distance.
    private func drawRing(_ buf: CellBuffer, _ f: Frame) {
        let t = f.time
        let donor = orbit.donor, accretor = orbit.accretor
        for g in grains {
            let a = g.phase + g.omega * t
            let r = g.r * (1 + 0.03 * cos(a - bulge))
            let p = ex * (r * cos(a)) + ez * (r * sin(a)) + normal * g.lift
            let s = f.cam.project(p)
            // behind the eye (project clamps the depth, so this is the test)
            if s.z <= 0.1 { continue }
            let id = min(Circumbinary.refSq / simd_length_squared(p - donor), 4)
            let ia = min(Binary.accretorPower * Circumbinary.refSq / simd_length_squared(p - accretor), 3)
            let lum = min(0.6 * (id + ia), 1.5)
            let light = (Binary.donorColor * id + Binary.accretorColor * ia) / (id + ia)
            let col = mix(light, Circumbinary.dust, 0.4) * (g.base * lum)
            buf.plot(s, g.glyph, col)
        }
    }

    // MARK: planet

    /// The planet on its circular orbit, ray cast over its own box on the screen only.
    /// Each star lights its own side: a crescent in each colour, the night side deep blue.
    private func drawPlanet(_ buf: CellBuffer, _ f: Frame) {
        let cam = f.cam
        let t = f.time
        let th = planetPhase + planetOmega * t
        let c = (ex * cos(th) + ez * sin(th)) * Circumbinary.planetOrbit
        let s = cam.project(c)
        if s.z <= 0.1 { return }
        let rr = Circumbinary.planetRadius
        let rRows = rr * cam.focal / s.z
        let rCols = rRows * cam.aspect

        // bounding box of the disc, padded by a cell
        let x0 = s.x - rCols - 1, x1 = s.x + rCols + 1
        let y0 = s.y - rRows - 1, y1 = s.y + rRows + 1
        if x1 < 0 || y1 < 0 || x0 >= Float(f.cols) || y0 >= Float(f.rows) { return }
        let c0 = max(0, Int(max(x0, 0))), c1 = min(f.cols - 1, Int(min(x1, Float(f.cols))))
        let r0 = max(0, Int(max(y0, 0))), r1 = min(f.rows - 1, Int(min(y1, Float(f.rows))))
        guard c0 <= c1, r0 <= r1 else { return }

        // the surface turns with the planet, about its own normal
        let spin = spinPhase + spinRate * t
        let cs = cos(spin), sn = sin(spin)
        for r in r0...r1 {
            for cc in c0...c1 {
                let d = cam.ray(Float(cc) + 0.5, Float(r) + 0.5)
                guard let hit = raySphere(cam.pos, d, c, rr), hit.0 > 0 else { continue }
                let t0 = hit.0
                let p = cam.pos + d * t0
                let n = (p - c) / rr
                let x = simd_dot(n, ex), y = simd_dot(n, ez), z = simd_dot(n, normal)
                let tex = Circumbinary.texture(V3(x * cs - y * sn, x * sn + y * cs, z), texOff)

                let lamD = max(simd_dot(n, norm(orbit.donor - p)), 0)
                let lamA = max(simd_dot(n, norm(orbit.accretor - p)), 0) * Binary.accretorPower
                let day = min(lamD + lamA, 1)
                var col = tex * (Binary.donorColor * lamD + Binary.accretorColor * lamA) * 0.9
                col += Circumbinary.night * (1 - day)
                col = pointwiseMin(col, V3(repeating: 0.9))
                buf.put(r * f.cols + cc, t0, glyph(0.1 + 0.6 * day, Ramp.surface), col)
            }
        }
    }

    /// Blue-grey bands with violet mottling, on the unit sphere `q` in the spun frame.
    private static func texture(_ q: V3, _ off: V3) -> V3 {
        let m = fbm3(q * 2.2 + off, octaves: 3)
        let bands = 0.5 + 0.5 * sin(q.z * 9 + 2.5 * m)
        let violet = clampf(0.55 * m + 0.25 * bands, 0, 1)
        return mix(rgb(120, 134, 160), rgb(150, 112, 206), violet) * (0.8 + 0.2 * bands)
    }
}
