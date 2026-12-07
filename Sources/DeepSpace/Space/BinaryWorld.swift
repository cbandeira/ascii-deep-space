import Foundation
import simd

/// What can be changed about the binary stars scene.
struct BinaryOptions: Equatable {
    /// a faint ring of dust round both stars
    var ring = true
    /// a planet far out, going round both stars
    var planet = true
    /// shooting stars in the far sky now and then
    var meteors = true
    /// an astronaut drifting by, now and then
    var astronaut = true
    /// how bright the nebula is, 0…2
    var nebula: Float = 0.3
}

/// The shape of the pair in Roche units: the distance between the two stars
/// is 1, their total mass is 1, the line between them turns at 1 radian per
/// unit of time, and the barycentre is the origin. In these units the shapes
/// do not depend on the size of the orbit; `Orbit` maps them into the world.
///
/// Axes: x from the giant (the donor) towards its small companion (the
/// accretor), y the way the companion moves along its orbit, z the normal of
/// the orbit plane. Everything in the frame turns with the pair.
enum Roche {
    /// the companion's share of the mass; the giant has the rest
    static let mu: Float = 0.4
    /// where the two centres are
    static let donor = V3(-mu, 0, 0)
    static let accretor = V3(1 - mu, 0, 0)
    /// the companion's radius: a small, hot star
    static let accretorRadius: Float = 0.07
    /// the accretion disc round the companion, in its orbit plane (z = 0)
    static let discInner: Float = 0.075
    static let discOuter: Float = 0.2
    /// the radius of a sphere with the giant's volume (Eggleton), for the
    /// eclipses and anything that wants the giant as a ball
    static let donorRadius: Float = 0.414

    /// The potential of gravity and of the turning frame together. The giant
    /// fills the region round it where `phi` < `phiL1`: a teardrop with its
    /// point at the inner Lagrange point L1, towards the companion.
    @inline(__always) static func phi(_ q: V3) -> Float {
        let r1 = simd_length(q - donor), r2 = simd_length(q - accretor)
        return -(1 - mu) / r1 - mu / r2 - 0.5 * (q.x * q.x + q.y * q.y)
    }

    /// The gradient of `phi`: on the giant's surface it points outwards, so
    /// `norm(grad(q))` is the surface normal. Its length is the local gravity,
    /// smallest near the point (gravity darkening).
    @inline(__always) static func grad(_ q: V3) -> V3 {
        let a = q - donor, b = q - accretor
        let r1 = simd_length(a), r2 = simd_length(b)
        return a * ((1 - mu) / (r1 * r1 * r1)) + b * (mu / (r2 * r2 * r2)) - V3(q.x, q.y, 0)
    }

    /// x of L1, where the pulls of the two stars and of the turning frame
    /// balance on the line between them.
    static let l1: Float = {
        var lo = -mu + 1e-3, hi = 1 - mu - 1e-3
        for _ in 0..<60 {
            let m = (lo + hi) / 2
            if grad(V3(m, 0, 0)).x > 0 { lo = m } else { hi = m }
        }
        return (lo + hi) / 2
    }()
    static let phiL1: Float = phi(V3(l1, 0, 0))
    /// from the giant's centre to L1: the furthest its surface reaches (the
    /// back and the sides reach about 0.39…0.44)
    static let donorReach: Float = l1 + mu

    /// The stream of gas that leaves the giant at L1 and falls towards the
    /// companion, bent by the turning frame, until it hits the rim of the
    /// disc: points in the orbit plane (z = 0), equally spaced in time,
    /// `streamStep` units of time apart. The first is at L1, the last on the
    /// disc's rim (the hot spot).
    static let streamStep: Float = 0.02
    static let stream: [V3] = {
        // ballistic in the turning frame: gravity, the centrifugal pull and the
        // Coriolis force, integrated with RK4 in small steps
        func acc(_ p: SIMD2<Double>, _ v: SIMD2<Double>) -> SIMD2<Double> {
            let g = grad(V3(Float(p.x), Float(p.y), 0))
            return SIMD2(2 * v.y - Double(g.x), -2 * v.x - Double(g.y))
        }
        let h = 0.0005
        let every = Int((Double(streamStep) / h).rounded())
        var p = SIMD2(Double(l1) + 0.003, 0), v = SIMD2<Double>(0, 0)
        let a = SIMD2(Double(accretor.x), 0)
        var out: [V3] = [V3(l1, 0, 0)]
        var i = 0
        while i < 400_000 {
            let k1v = acc(p, v), k1p = v
            let k2v = acc(p + 0.5 * h * k1p, v + 0.5 * h * k1v), k2p = v + 0.5 * h * k1v
            let k3v = acc(p + 0.5 * h * k2p, v + 0.5 * h * k2v), k3p = v + 0.5 * h * k2v
            let k4v = acc(p + h * k3p, v + h * k3v), k4p = v + h * k3v
            p += h / 6 * (k1p + 2 * k2p + 2 * k3p + k4p)
            v += h / 6 * (k1v + 2 * k2v + 2 * k3v + k4v)
            i += 1
            let d = p - a
            if (d.x * d.x + d.y * d.y).squareRoot() <= Double(discOuter) {
                out.append(V3(Float(p.x), Float(p.y), 0))
                break
            }
            if i % every == 0 { out.append(V3(Float(p.x), Float(p.y), 0)) }
        }
        return out
    }()
    /// where the stream hits the disc's rim
    static var hotSpot: V3 { stream[stream.count - 1] }
}

/// The facts of the binary every layer of the scene shares, in world units
/// and seconds.
enum Binary {
    /// seconds for one orbit of the pair
    static let period: Float = 240
    /// how far the orbit is from a circle
    static let eccentricity: Float = 0.12
    /// the mean distance between the two centres, in world units
    static let semiMajor: Float = 5
    /// seconds for the orbit's long axis to turn once round (apsidal motion),
    /// so the closest approach is not always in the same direction
    static let apsidalPeriod: Float = 3600
    /// seconds per Roche unit of time: the pair turns 1 radian in this long
    static var rocheTime: Float { period / TAU }
    /// the colour of the giant's light and of the companion's
    static let donorColor = rgb(255, 196, 110)
    static let accretorColor = rgb(176, 214, 255)
    /// how strong the companion's light is next to the giant's (the giant is
    /// much bigger, the companion much hotter)
    static let accretorPower: Float = 0.6

    /// The angle of a direction in the orbit plane (world y = 0), 0…2π,
    /// growing the way the pair goes round.
    @inline(__always) static func angle(_ v: V3) -> Float {
        let a = atan2(-v.z, v.x)
        return a < 0 ? a + TAU : a
    }
}

/// Where the two stars are, and the turning Roche frame that the giant, the
/// stream and the disc are drawn in. The orbit plane is the world plane y = 0,
/// the barycentre the world origin. The world steps it before the layers step.
final class Orbit {
    /// the distance between the two centres now, in world units
    private(set) var sep: Float = Binary.semiMajor
    /// the angle of the line from the giant to the companion (`Binary.angle`)
    private(set) var theta: Float = 0
    /// the Roche axes in the world: x from the giant to the companion, y the
    /// way the companion moves, z the orbit normal (world up)
    private(set) var ex = V3(1, 0, 0)
    private(set) var ey = V3(0, 0, -1)
    let ez = V3(0, 1, 0)
    /// the centres of the two stars in the world
    private(set) var donor = V3.zero
    private(set) var accretor = V3.zero
    private let m0: Float
    private let w0: Float

    init(seed: UInt64) {
        var rng = RNG(seed)
        m0 = rng.range(0, TAU)
        w0 = rng.range(0, TAU)
        step(time: 0)
    }

    func step(time t: Float) {
        // Kepler: the mean anomaly grows evenly; solve for the eccentric one
        let e = Binary.eccentricity
        let m = (TAU * t / Binary.period + m0).truncatingRemainder(dividingBy: TAU)
        var ea = m
        for _ in 0..<6 { ea -= (ea - e * sin(ea) - m) / (1 - e * cos(ea)) }
        let nu = 2 * atan2((1 + e).squareRoot() * sin(ea / 2), (1 - e).squareRoot() * cos(ea / 2))
        sep = Binary.semiMajor * (1 - e * cos(ea))
        theta = nu + w0 + TAU * t / Binary.apsidalPeriod
        ex = V3(cos(theta), 0, -sin(theta))
        ey = simd_cross(ez, ex)
        donor = toWorld(Roche.donor)
        accretor = toWorld(Roche.accretor)
    }

    /// a point of the Roche frame in the world
    @inline(__always) func toWorld(_ q: V3) -> V3 { (ex * q.x + ey * q.y + ez * q.z) * sep }
    /// a world point in the Roche frame
    @inline(__always) func toRoche(_ p: V3) -> V3 {
        V3(simd_dot(p, ex), simd_dot(p, ey), simd_dot(p, ez)) / sep
    }
    /// A world direction (or ray step) in the Roche frame, scaled like the
    /// points: a ray `o + t d` in the world is `toRoche(o) + t dirToRoche(d)`
    /// with the same `t`, so a hit found in Roche units keeps its depth.
    @inline(__always) func dirToRoche(_ d: V3) -> V3 {
        V3(simd_dot(d, ex), simd_dot(d, ey), simd_dot(d, ez)) / sep
    }
    /// a Roche direction (a normal, say) in the world, unit length
    @inline(__always) func normalToWorld(_ n: V3) -> V3 { norm(ex * n.x + ey * n.y + ez * n.z) }

    /// How much of each star the other one hides from the eye, 0…1: the
    /// overlap of their discs on the screen, as a share of the farther one's
    /// disc. The giant counts as a ball of `Roche.donorRadius`.
    func hidden(_ cam: Camera) -> (donor: Float, accretor: Float) {
        let a = cam.project(donor), b = cam.project(accretor)
        let ra = Roche.donorRadius * sep * cam.focal / a.z
        let rb = Roche.accretorRadius * sep * cam.focal / b.z
        let dx = (a.x - b.x) / cam.aspect, dy = a.y - b.y
        let overlap = Orbit.lens((dx * dx + dy * dy).squareRoot(), ra, rb)
        if a.z < b.z {
            return (0, overlap / (Float.pi * rb * rb))
        }
        return (overlap / (Float.pi * ra * ra), 0)
    }

    /// The area two circles of radii `r1` and `r2` share when their centres are `d` apart.
    private static func lens(_ d: Float, _ r1: Float, _ r2: Float) -> Float {
        if d >= r1 + r2 { return 0 }
        let small = min(r1, r2), big = max(r1, r2)
        if d <= big - small { return Float.pi * small * small }
        let a1 = acos(clampf((d * d + r1 * r1 - r2 * r2) / (2 * d * r1), -1, 1))
        let a2 = acos(clampf((d * d + r2 * r2 - r1 * r1) / (2 * d * r2), -1, 1))
        let k = (-d + r1 + r2) * (d + r1 - r2) * (d - r1 + r2) * (d + r1 + r2)
        return r1 * r1 * a1 + r2 * r2 * a2 - 0.5 * max(k, 0).squareRoot()
    }
}

/// Two stars going round their common centre of mass: a large gold giant,
/// pulled into a teardrop by its small blue-white companion, losing gas in a
/// stream that spirals into a bright disc round the companion. Seen from
/// close to the orbit plane, so one star now and then passes in front of the
/// other; the eye drifts slowly round them, above and below the plane.
final class BinaryWorld: World {
    private(set) var cam = Camera()
    /// the direction from the barycentre to the giant, for the layers that
    /// want a single light (the astronaut)
    private(set) var sun = V3(1, 0, 0)
    let layers: [Layer]
    let orbit: Orbit
    /// how far the eye is from the barycentre
    private let distance: Float = 30
    private let yaw0: Float
    private let phase: Float

    var status: String { "binary stars" }

    init(cols: Int, rows: Int, cellAspect: Float, density: Float, seed: UInt64, options: BinaryOptions) {
        var rng = RNG(seed ^ 0xB12A)
        yaw0 = rng.range(0, TAU)
        phase = rng.range(0, TAU)
        orbit = Orbit(seed: seed ^ 0x0B17)
        cam.aspect = cellAspect
        cam.hazeFrom = 1e9
        cam.cx = Float(cols) / 2
        cam.cy = Float(rows) / 2
        // the pair, at its widest, reaches about 40% of the width from the
        // middle; the giant is never more than about half the height across
        let reach = Binary.semiMajor * (1 + Binary.eccentricity) * (1 - Roche.mu + Roche.discOuter)
        let wide = 0.40 * Float(cols) * distance / (reach * cellAspect)
        let tall = 0.26 * Float(rows) * distance / (Roche.donorRadius * Binary.semiMajor * (1 + Binary.eccentricity))
        cam.focal = min(wide, tall)
        let area = Float(cols * rows)

        // the giant as the shared layers see it
        var giant = GiantGeometry()
        giant.radius = Roche.donorRadius * Binary.semiMajor
        giant.ringInner = 0
        giant.ringOuter = 0
        giant.castsShadow = false

        var all: [Layer] = []
        let nebula = min(max(options.nebula, 0), 2)
        if nebula > 0 { all.append(Nebula(seed: seed ^ 0x4E42, intensity: nebula)) }
        all += [
            Starfield(seed: seed ^ 0x57A2, count: Int(area / 70)),
            Donor(orbit: orbit, seed: seed ^ 0xD090),
            Accretor(orbit: orbit, seed: seed ^ 0xACC2),
            Stream(orbit: orbit, seed: seed ^ 0x57E4),
        ]
        if options.ring || options.planet {
            all.append(Circumbinary(orbit: orbit, seed: seed ^ 0xC1BB, ring: options.ring, planet: options.planet))
        }
        if options.meteors { all.append(Meteors(seed: seed ^ 0x3E7E)) }
        if options.astronaut { all.append(Astronaut(geometry: giant, seed: seed ^ 0xA57A, depth: 12)) }
        layers = all
        place(0)
    }

    func step(dt: Float, time: Float) {
        orbit.step(time: time)
        place(time)
    }

    /// Where the eye is at time `t`: once round the pair in 50 minutes, from
    /// 6° below the orbit plane to 16° above it, so there are eclipses most
    /// of the time and the disc opens and closes; the picture leans a little.
    private func place(_ t: Float) {
        let yaw = yaw0 + t * TAU / 3000
        let el = (5 + 11 * sin(t * 0.0021 + phase)) * .pi / 180
        cam.pos = V3(sin(yaw) * cos(el), sin(el), cos(yaw) * cos(el)) * distance
        cam.fwd = norm(-cam.pos)
        let right = norm(simd_cross(cam.fwd, orbit.ez))
        let up = simd_cross(right, cam.fwd)
        let roll = (4 * sin(t * 0.0017 + 2 * phase)) * .pi / 180
        cam.right = right * cos(roll) + up * sin(roll)
        cam.up = up * cos(roll) - right * sin(roll)
        sun = norm(orbit.donor + V3(0, 1e-3, 0))
    }
}
