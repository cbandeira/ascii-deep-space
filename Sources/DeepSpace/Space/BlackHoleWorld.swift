import Foundation
import simd

/// What can be changed about the black hole scene.
struct BlackHoleOptions: Equatable {
    /// shooting stars in the far sky now and then
    var meteors = true
    /// an astronaut drifting by, now and then
    var astronaut = true
    /// dust drifting between the eye and the hole
    var dust = true
}

/// A black hole with a disc of hot gas round it, bending the light of the
/// stars behind it, seen from a little above the disc while the eye goes
/// round it very slowly.
final class BlackHoleWorld: World {
    private(set) var cam = Camera()
    /// The disc lights itself; this is only the direction from the hole to
    /// the eye, for the layers that want one.
    private(set) var sun = V3(0, 0, 1)
    let layers: [Layer]
    /// how far the eye is from the hole, in units of its mass
    private let distance: Float = 70
    private let yaw0: Float
    private let phase: Float
    let lens = Lens()

    var status: String { "black hole" }

    init(cols: Int, rows: Int, cellAspect: Float, density: Float, seed: UInt64, options: BlackHoleOptions) {
        var rng = RNG(seed ^ 0xB1AC)
        yaw0 = rng.range(0, TAU)
        phase = rng.range(0, TAU)
        cam.aspect = cellAspect
        cam.hazeFrom = 1e9
        cam.cx = Float(cols) / 2
        cam.cy = Float(rows) / 2
        // the disc's outer edge reaches about 40% of the width from the middle,
        // and the shadow is never more than 30% of the height across
        let wide = 0.46 * Float(cols) * distance / (Hole.discOuter * cellAspect)
        let tall = 0.30 * Float(rows) * distance / (2 * Hole.shadowB)
        cam.focal = min(wide, tall)
        let area = Float(cols * rows)

        // the hole as the shared layers see it: something small to keep out of
        var hole = GiantGeometry()
        hole.radius = Hole.shadowB
        hole.ringInner = 0
        hole.ringOuter = 0
        hole.castsShadow = false

        var all: [Layer] = [
            lens,   // first: the others read what it traced this frame
            LensedSky(lens: lens, seed: seed ^ 0x5C1E, count: Int(area / 45)),
            Disc(lens: lens, seed: seed ^ 0xD15C),
        ]
        if options.dust { all.append(Dust(seed: seed ^ 0xD057, count: Int(area / 180), around: hole)) }
        if options.meteors { all.append(Meteors(seed: seed ^ 0x3E7E)) }
        if options.astronaut { all.append(Astronaut(geometry: hole, seed: seed ^ 0xA57A, depth: 18)) }
        layers = all
        place(0)
    }

    func step(dt: Float, time: Float) { place(time) }

    /// Where the eye is at time `t`: once round the hole in 40 minutes, 4° to
    /// 14° above the disc, so the bent image of the far side changes shape over
    /// minutes; the picture leans a little one way and the other.
    private func place(_ t: Float) {
        let yaw = yaw0 + t * TAU / 2400
        let el = (9 + 5 * sin(t * 0.0031 + phase)) * .pi / 180
        let d = distance + 3 * sin(t * 0.0023 + 1.3 * phase)
        cam.pos = V3(sin(yaw) * cos(el), sin(el), cos(yaw) * cos(el)) * d
        cam.fwd = norm(-cam.pos)
        let right = norm(simd_cross(cam.fwd, Hole.discNormal))
        let up = simd_cross(right, cam.fwd)
        let roll = (7 * sin(t * 0.0019 + 2 * phase)) * .pi / 180
        cam.right = right * cos(roll) + up * sin(roll)
        cam.up = up * cos(roll) - right * sin(roll)
        sun = norm(cam.pos)
    }
}
