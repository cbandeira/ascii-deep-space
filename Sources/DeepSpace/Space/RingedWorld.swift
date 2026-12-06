import Foundation
import simd

/// What can be changed about the ringed world.
struct RingedOptions: Equatable {
    /// moons going round the planet, 0…3
    var moons = 2
    /// meteors, comets and shooting stars now and then
    var meteors = true
    /// an astronaut drifting by, now and then
    var astronaut = true
    /// dust drifting between the eye and the planet
    var dust = true
    /// how bright the nebula is, 0…2
    var nebula: Float = 1
}

/// A gas giant with rings and moons, off the centre of the picture, in front of
/// a band of nebula across the stars.
final class RingedWorld: World {
    private(set) var cam = Camera()
    /// from the left and a little from the front: the face towards the eye is
    /// lit on its left, in shadow on its right
    let sun: V3 = norm(V3(-1, 0.22, 0.42))
    let layers: [Layer]
    let geometry: GiantGeometry
    private let distance: Float = 9
    private let moonCount: Int

    var status: String { "ringed world   moons \(moonCount)" }

    init(cols: Int, rows: Int, cellAspect: Float, density: Float, seed: UInt64, options: RingedOptions) {
        var geo = GiantGeometry()
        // the rings rise to the right and are seen a little from above
        let lean: Float = 11 * .pi / 180, rise: Float = 25 * .pi / 180
        geo.axis = norm(V3(-sin(lean) * cos(rise), cos(lean) * cos(rise), sin(rise)))
        geometry = geo
        moonCount = min(max(options.moons, 0), 3)

        // the planet about 40% of the height across, the rings well inside the width
        cam.aspect = cellAspect
        let byHeight = 0.40 * Float(rows) * distance / (2 * geo.radius)
        let byWidth = 0.78 * Float(cols) * distance / (2 * geo.ringOuter * cellAspect)
        cam.focal = min(byHeight, byWidth)
        cam.cx = Float(cols) * 0.46
        cam.cy = Float(rows) * 0.52
        cam.hazeFrom = 1e9

        let area = Float(cols * rows)
        var all: [Layer] = [
            Nebula(seed: seed ^ 0x4E42, intensity: min(max(options.nebula, 0), 2)),
            Starfield(seed: seed ^ 0x57A2, count: Int(area / 55)),
            Giant(geometry: geo, seed: seed ^ 0x6147),
        ]
        if moonCount > 0 { all.append(Moons(geometry: geo, count: moonCount, seed: seed ^ 0x300D)) }
        if options.dust { all.append(Dust(seed: seed ^ 0xD057, count: Int(area / 90), around: geo)) }
        if options.meteors { all.append(Meteors(seed: seed ^ 0x3E7E)) }
        if options.astronaut { all.append(Astronaut(geometry: geo, seed: seed ^ 0xA57A)) }
        layers = all
        place(0)
    }

    func step(dt: Float, time: Float) { place(time) }

    /// The eye drifts very slowly round the planet, never quite the same way:
    /// enough for the dust and the moons to slide against the stars.
    private func place(_ t: Float) {
        let yaw = 0.05 * sin(t * 0.0131) + 0.03 * sin(t * 0.0071 + 1.3)
        let pitch = 0.02 * sin(t * 0.0093 + 0.4)
        let pos = V3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
        cam.pos = geometry.center + pos
        cam.fwd = norm(geometry.center - cam.pos)
        cam.right = norm(simd_cross(cam.fwd, V3(0, 1, 0)))
        cam.up = simd_cross(cam.right, cam.fwd)
    }
}
