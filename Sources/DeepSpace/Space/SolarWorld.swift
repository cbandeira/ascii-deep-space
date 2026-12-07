import Foundation
import simd

/// What can be changed about the solar system.
struct SolarOptions: Equatable {
    /// the asteroid belt between the inner and the outer planets
    var belt = true
    /// a comet on a long ellipse, swinging round the star now and then
    var comet = true
    /// shooting stars in the far sky now and then
    var meteors = true
    /// an astronaut drifting by, now and then
    var astronaut = true
    /// dust drifting between the eye and the system
    var dust = true
    /// how bright the nebula is, 0…2
    var nebula: Float = 0.35
}

/// The facts of the solar system every layer of it shares.
enum Solar {
    /// The star sits at the origin and has this radius. It is the only light.
    static let starRadius: Float = 1.15
    /// The orbit of the outermost planet. The picture is framed to hold it.
    static let outerOrbit: Float = 8.6
    /// The asteroid belt, between the fourth and the fifth planet.
    static let beltInner: Float = 5.5
    static let beltOuter: Float = 6.3
    /// Kepler's third law: the period in seconds of an orbit of radius (or
    /// semi-major axis) `a`. An orbit at 2 takes 90 s; the outermost about 13 min.
    @inline(__always) static func period(_ a: Float) -> Float { 31.8 * a * a.squareRoot() }
    /// Unit vector from `p` towards the star.
    @inline(__always) static func toStar(_ p: V3) -> V3 { norm(-p) }
    /// The orbits lie close to this plane (y = 0); this is its normal.
    static let ecliptic = V3(0, 1, 0)
}

/// A star in the middle and its planets on their own orbits, seen from a
/// little above the plane they move in, the eye slowly going round them.
final class SolarWorld: World {
    private(set) var cam = Camera()
    /// The star lights each thing from where it is (`Solar.toStar`); this is
    /// only the direction from the star to the eye, for the layers that need one.
    private(set) var sun = V3(0, 0, 1)
    let layers: [Layer]
    private let distance: Float = 26
    /// how high above the plane the eye looks from, and how much that sways
    private let elevation: Float = 24 * .pi / 180
    private let sway: Float = 3 * .pi / 180
    private let yaw0: Float

    var status: String { "solar system   planets 6" }

    init(cols: Int, rows: Int, cellAspect: Float, density: Float, seed: UInt64, options: SolarOptions) {
        var rng = RNG(seed ^ 0x501A)
        yaw0 = rng.range(0, TAU)
        cam.aspect = cellAspect
        cam.hazeFrom = 1e9
        let area = Float(cols * rows)

        var star = GiantGeometry()
        star.radius = Solar.starRadius
        star.axis = Solar.ecliptic
        star.ringInner = 0
        star.ringOuter = 0
        star.castsShadow = false

        var all: [Layer] = [
            Nebula(seed: seed ^ 0x4E42, intensity: min(max(options.nebula, 0), 2)),
            Starfield(seed: seed ^ 0x57A2, count: Int(area / 55)),
            Star(seed: seed ^ 0x5745),
            Planets(seed: seed ^ 0x9A4E),
        ]
        if options.belt { all.append(Belt(seed: seed ^ 0xBE17, count: Int(area / 12))) }
        if options.comet { all.append(Comet(seed: seed ^ 0xC0E7)) }
        if options.dust { all.append(Dust(seed: seed ^ 0xD057, count: Int(area / 120), around: star)) }
        if options.meteors { all.append(Meteors(seed: seed ^ 0x3E7E, comets: !options.comet)) }
        if options.astronaut { all.append(Astronaut(geometry: star, seed: seed ^ 0xA57A)) }
        layers = all
        frame(cols: cols, rows: rows)
        place(0)
    }

    func step(dt: Float, time: Float) { place(time) }

    /// Where the eye is at time `t`: going round the system once in 40 minutes,
    /// rising and sinking a few degrees.
    private func pose(_ t: Float) -> (yaw: Float, el: Float) {
        (yaw0 + t * TAU / 2400, elevation + sway * sin(t * 0.0087 + 0.6))
    }

    private func place(_ t: Float) {
        let (yaw, el) = pose(t)
        look(yaw: yaw, el: el)
        sun = norm(cam.pos)
    }

    private func look(yaw: Float, el: Float) {
        cam.pos = V3(sin(yaw) * cos(el), sin(el), cos(yaw) * cos(el)) * distance
        cam.fwd = norm(-cam.pos)
        cam.right = norm(simd_cross(cam.fwd, Solar.ecliptic))
        cam.up = simd_cross(cam.right, cam.fwd)
    }

    /// Sizes the picture so that the outermost orbit, and the planet on it,
    /// fit at every height the eye goes to, with the orbits centred on the screen.
    /// The orbits are circles round the star, so the turning eye does not change their outline.
    private func frame(cols: Int, rows: Int) {
        cam.focal = 1
        cam.cx = 0
        cam.cy = 0
        let reach = Solar.outerOrbit + 1.0   // the ice giant's ring
        var lo = V3(repeating: .greatestFiniteMagnitude), hi = -lo
        var midSum: Float = 0
        for el in [elevation - sway, elevation, elevation + sway] {
            look(yaw: 0, el: el)
            var top = Float.greatestFiniteMagnitude, bottom = -top
            for k in 0..<96 {
                let a = TAU * Float(k) / 96
                let s = cam.project(V3(cos(a), 0, sin(a)) * reach)
                lo = pointwiseMin(lo, s)
                hi = pointwiseMax(hi, s)
                top = min(top, s.y)
                bottom = max(bottom, s.y)
            }
            if el == elevation { midSum = (top + bottom) / 2 }
        }
        cam.focal = min(0.95 * Float(cols) / (hi.x - lo.x), 0.90 * Float(rows) / (hi.y - lo.y))
        cam.cx = Float(cols) / 2
        cam.cy = Float(rows) / 2 - midSum * cam.focal
    }
}
