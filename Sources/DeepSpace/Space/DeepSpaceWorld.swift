import Foundation
import simd

/// What can be changed about the deep space journey.
struct DeepSpaceOptions: Equatable {
    /// distant galaxies coming into view now and then
    var galaxies = true
    /// faint patches of gas the eye passes through
    var gas = true
    /// now and then a lone star or a small planet passing close by
    var encounters = true
    /// an astronaut drifting by, now and then
    var astronaut = true
}

/// The facts of the journey every layer of the scene shares.
enum Deep {
    /// how fast the eye moves forward, in world units per second
    static let speed: Float = 1.5
    /// the near stars live in a cube of this side that repeats through space,
    /// so stars that fall behind come back far ahead (see `Course.local`)
    static let box: Float = 160

    /// `d` wrapped into -box/2 … box/2 on each axis: the nearest copy of an
    /// offset in the repeating cube.
    @inline(__always) static func wrap(_ d: V3) -> V3 {
        d - box * (d / box).rounded(.toNearestOrAwayFromZero)
    }
}

/// The path of the eye: always forward at `Deep.speed`, the heading turning
/// very gently over minutes so the view never settles into one direction.
/// The world steps it before the layers step, so they can read where the eye
/// is in `step` as well as in `draw`.
final class Course {
    /// where the eye is, in world units (it grows without end)
    private(set) var pos = V3.zero
    /// the same place inside the repeating cube, 0…box on each axis, kept
    /// precise for the near stars however far the eye has gone
    private(set) var local = V3.zero
    private(set) var fwd = V3(0, 0, -1)
    private(set) var right = V3(1, 0, 0)
    private(set) var up = V3(0, 1, 0)
    private let yaw0: Float
    private let p: [Float]

    init(seed: UInt64) {
        var rng = RNG(seed)
        yaw0 = rng.range(0, TAU)
        p = (0..<6).map { _ in rng.range(0, TAU) }
        orient(0)
        local = V3(rng.range(0, Deep.box), rng.range(0, Deep.box), rng.range(0, Deep.box))
    }

    func step(dt: Float, time: Float) {
        orient(time)
        let move = fwd * (Deep.speed * dt)
        pos += move
        local += move
        // keep `local` inside the cube
        local -= Deep.box * (local / Deep.box).rounded(.down)
    }

    /// The heading and the lean at time `t`: sums of slow sines with periods
    /// that do not divide each other, turning at most about 0.2° a second.
    private func orient(_ t: Float) {
        let yaw = yaw0 + 0.6 * sin(t * 0.0019 + p[0]) + 0.35 * sin(t * 0.0047 + p[1])
        let pitch = 0.25 * sin(t * 0.0026 + p[2]) + 0.1 * sin(t * 0.0061 + p[3])
        let roll = 0.08 * sin(t * 0.0033 + p[4]) + 0.04 * sin(t * 0.0071 + p[5])
        fwd = V3(sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
        let r = norm(simd_cross(fwd, V3(0, 1, 0)))
        let u = simd_cross(r, fwd)
        right = r * cos(roll) + u * sin(roll)
        up = u * cos(roll) - r * sin(roll)
    }
}

/// A slow journey forward through space: near stars sliding past with
/// parallax, distant galaxies growing very slowly, faint gas, and now and
/// then a lone star or a small planet passing close by.
final class DeepSpaceWorld: World {
    private(set) var cam = Camera()
    /// a far light from a fixed direction in the world, for a planet passing by
    private(set) var sun: V3
    let layers: [Layer]
    let course: Course

    var status: String { "deep space" }

    init(cols: Int, rows: Int, cellAspect: Float, density: Float, seed: UInt64, options: DeepSpaceOptions) {
        var rng = RNG(seed ^ 0xDEE9)
        course = Course(seed: seed ^ 0xC025)
        sun = norm(V3(rng.range(-1, 1), rng.range(0.2, 0.8), rng.range(-1, 1)))
        cam.aspect = cellAspect
        cam.hazeFrom = 1e9
        cam.cx = Float(cols) / 2
        cam.cy = Float(rows) / 2
        // about 70° across
        cam.focal = Float(cols) / (2 * tan(35 * Float.pi / 180) * cellAspect)
        let area = Float(cols * rows)

        var none = GiantGeometry()
        none.radius = 0
        none.ringInner = 0
        none.ringOuter = 0
        none.castsShadow = false

        var all: [Layer] = [
            Starfield(seed: seed ^ 0x57A2, count: Int(area / 110)),
            DeepStars(course: course, seed: seed ^ 0xD5A5),
        ]
        if options.galaxies { all.append(Galaxies(course: course, seed: seed ^ 0x6A1A)) }
        if options.gas { all.append(GasDrift(course: course, seed: seed ^ 0x6A55)) }
        if options.encounters { all.append(Encounter(course: course, seed: seed ^ 0xE4C0)) }
        if options.astronaut { all.append(Astronaut(geometry: none, seed: seed ^ 0xA57A, depth: 6)) }
        layers = all
        place()
    }

    func step(dt: Float, time: Float) {
        course.step(dt: dt, time: time)
        place()
    }

    private func place() {
        cam.pos = course.pos
        cam.fwd = course.fwd
        cam.right = course.right
        cam.up = course.up
    }
}
