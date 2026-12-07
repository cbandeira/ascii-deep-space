import Foundation
import simd

/// What can be changed about the nebula scene.
struct NebulaOptions: Equatable {
    /// shooting stars in the far sky now and then
    var meteors = true
    /// an astronaut drifting by, now and then
    var astronaut = true
    /// dust drifting between the eye and the cloud
    var dust = true
}

/// A young star inside the cloud. It lights the gas round it and blows a
/// bubble in it, with a bright rim where its light meets the gas.
struct NebulaStar {
    /// where it is, inside the cloud
    var pos: V3
    /// the colour of its light: blue-white for hot stars, gold for cooler ones
    var colour: V3
    /// how strong it is, 0…1: the brightest star is 1
    var power: Float
}

/// A cloud of glowing gas and dark dust round young stars, slowly changing
/// shape, seen from outside while the eye goes round it once an hour.
final class NebulaWorld: World {
    private(set) var cam = Camera()
    /// The stars light the gas from inside; this is only the direction from the
    /// cloud to the eye, for the layers that want one.
    private(set) var sun = V3(0, 0, 1)
    let layers: [Layer]
    private let distance: Float = 19
    private let yaw0: Float
    let field: NebulaField

    var status: String { "nebula   stars \(field.stars.count)" }

    init(cols: Int, rows: Int, cellAspect: Float, density: Float, seed: UInt64, options: NebulaOptions) {
        var rng = RNG(seed ^ 0x4EB1)
        yaw0 = rng.range(0, TAU)
        cam.aspect = cellAspect
        cam.hazeFrom = 1e9

        field = NebulaField(seed: seed ^ 0xF1E1, stars: NebulaWorld.makeStars(&rng))

        // the cloud's height about fills the picture from the mean distance (its edge is ragged)
        cam.focal = 1.0 * Float(rows) / 2 * distance / NebulaField.extent.y
        cam.cx = Float(cols) / 2
        cam.cy = Float(rows) / 2
        let area = Float(cols * rows)

        // no planet: a point that hides nothing and casts no shadow
        var none = GiantGeometry()
        none.radius = 0
        none.ringInner = 0
        none.ringOuter = 0
        none.castsShadow = false

        var all: [Layer] = [
            Starfield(seed: seed ^ 0x57A2, count: Int(area / 70)),
            Cloud(field: field, seed: seed ^ 0xC10D),
            Protostars(field: field, seed: seed ^ 0x9507),
        ]
        if options.dust { all.append(Dust(seed: seed ^ 0xD057, count: Int(area / 150), around: none)) }
        if options.meteors { all.append(Meteors(seed: seed ^ 0x3E7E)) }
        if options.astronaut { all.append(Astronaut(geometry: none, seed: seed ^ 0xA57A, depth: 4)) }
        layers = all
        place(0)
    }

    func step(dt: Float, time: Float) { place(time) }

    /// Where the eye is at time `t`: once round the cloud in an hour, a little
    /// above it, rising and sinking and coming nearer and going away slowly.
    /// The periods do not divide each other, so the path never quite repeats.
    private func place(_ t: Float) {
        let yaw = yaw0 + t * TAU / 3600
        let el = (8 + 6 * sin(t * 0.0041 + 0.7)) * .pi / 180
        let d = distance + 2 * sin(t * 0.0029 + 1.9)
        cam.pos = V3(sin(yaw) * cos(el), sin(el), cos(yaw) * cos(el)) * d
        // the eye looks near the middle, wandering a little
        let target = V3(0.8 * sin(t * 0.0053), 0.4 * sin(t * 0.0067 + 2.1), 0.8 * cos(t * 0.0047))
        cam.fwd = norm(target - cam.pos)
        cam.right = norm(simd_cross(cam.fwd, V3(0, 1, 0)))
        cam.up = simd_cross(cam.right, cam.fwd)
        sun = norm(cam.pos)
    }

    /// One hot blue-white star, a second smaller one, and three cooler gold
    /// ones, well apart, in the middle part of the cloud.
    private static func makeStars(_ rng: inout RNG) -> [NebulaStar] {
        let kinds: [(V3, Float)] = [
            (mix(Palette.cyan, Palette.star, 0.55), 1.0),
            (mix(Palette.cyan, Palette.star, 0.7), 0.7),
            (mix(Palette.gold, Palette.star, 0.3), 0.5),
            (mix(Palette.amber, Palette.gold, 0.5), 0.42),
            (mix(Palette.gold, Palette.amber, 0.3), 0.35),
        ]
        var list: [NebulaStar] = []
        let e = NebulaField.extent * 0.55
        for (colour, power) in kinds {
            var best = V3.zero, bestGap: Float = -1
            // keep the place furthest from the others out of a few tries
            for _ in 0..<24 {
                let p = V3(rng.range(-1, 1) * e.x, rng.range(-1, 1) * e.y, rng.range(-1, 1) * e.z)
                let gap = list.map { simd_length($0.pos - p) }.min() ?? 99
                if gap > bestGap { best = p; bestGap = gap }
            }
            list.append(NebulaStar(pos: best, colour: colour, power: power))
        }
        return list
    }
}
