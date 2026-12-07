import Foundation
import simd

/// Distant galaxies: spirals (most), ellipticals, and spirals seen edge-on. Each is
/// a cloud of particles in its own frame, set up once when it is spawned. They are
/// so far off that they only grow as the eye travels towards them. Each particle is
/// splatted into a per-cell light sum, so a big galaxy is a smooth glow and not a
/// scatter of dots.
final class Galaxies: Layer {
    private enum Kind { case spiral, elliptical, edgeOn }

    /// One galaxy. Slots are preallocated and refilled in place, so nothing is
    /// allocated while the scene runs.
    private struct Slot {
        var live = false
        var leaving = false
        var age: Float = 0           // seconds since it was spawned
        var life: Float = 400        // it starts to leave after this long
        var kind = Kind.spiral
        var centre = V3.zero
        var radius: Float = 0
        var count = 0
        var base = 0                 // first particle in the shared arrays
        var normal = V3(0, 1, 0)     // axis of the galaxy
        var ex = V3(1, 0, 0)         // in-plane basis, at spin 0
        var ey = V3(0, 0, 1)
        var spin0: Float = 0
        var spinRate: Float = 0      // radians a second: one turn in hours
        var meanLight: Float = 0.2   // mean light per cell over its disc
        var shadeSum: Float = 0      // total particle weight, to normalise by
        var tint = V3.zero           // colour of the faint glow round it
        var alpha: Float = 0         // fade, 0…1
        // where it was drawn in the last frame, for the glow in `light`
        var drawn = false
        var sx: Float = 0, sy: Float = 0, rx: Float = 0, ry: Float = 0
        var glow = V3.zero
    }

    static let maxGalaxies = 3
    private static let maxParticles = 4000
    /// light to heavy, as the galaxy's surface gets brighter
    private static let ramp: [UInt8] = Array(".:+*oO0@".utf8)

    private let course: Course
    private var rng: RNG
    private let salt: Int
    private var nextSpawn: Float
    private var slots = [Slot](repeating: Slot(), count: Galaxies.maxGalaxies)
    // particles of all slots, in units of the galaxy's radius
    private var pos = [V3](repeating: .zero, count: Galaxies.maxGalaxies * Galaxies.maxParticles)
    private var col = [V3](repeating: .zero, count: Galaxies.maxGalaxies * Galaxies.maxParticles)
    private var shade = [Float](repeating: 0, count: Galaxies.maxGalaxies * Galaxies.maxParticles)
    // light per cell, for the galaxy being drawn: colour × weight, and the weight
    private var cols = 0, rows = 0
    private var sumC: [V3] = []
    private var sumW: [Float] = []

    init(course: Course, seed: UInt64) {
        var r = RNG(seed)
        let s = r.int(1 << 20)
        let gap = r.range(150, 300)
        self.course = course
        rng = r
        salt = s
        nextSpawn = gap
        for i in slots.indices { slots[i].base = i * Galaxies.maxParticles }
        // one galaxy is already in view when the scene starts
        spawn(initial: true)
    }

    // MARK: life cycle

    func step(dt: Float, time: Float) {
        let eye = course.pos
        let fwd = course.fwd
        var live = 0
        for i in slots.indices where slots[i].live {
            let d = slots[i].centre - eye
            let dist = simd_length(d)
            slots[i].age += dt
            // leaving: the centre is more than 45° off the heading, the eye is
            // nearer than 2 radii, or it has been in view long enough
            if !slots[i].leaving && (simd_dot(d, fwd) < 0.7071 * dist || dist < 2 * slots[i].radius
                                     || slots[i].age > slots[i].life) {
                slots[i].leaving = true
            }
            if slots[i].leaving {
                slots[i].alpha -= dt / 15
                if slots[i].alpha <= 0 {
                    slots[i].alpha = 0
                    slots[i].live = false
                    continue
                }
            } else {
                slots[i].alpha = min(1, slots[i].alpha + dt / 20)
            }
            live += 1
        }
        if time >= nextSpawn {
            if live < Galaxies.maxGalaxies {
                spawn(initial: false)
                nextSpawn = time + rng.range(150, 300)
            } else {
                nextSpawn = time + 5   // all slots are in use: try again soon
            }
        }
    }

    /// Puts a new galaxy into a free slot, ahead of the eye and beside its course.
    private func spawn(initial: Bool) {
        guard let i = slots.firstIndex(where: { !$0.live }) else { return }
        let eye = course.pos, fwd = course.fwd, right = course.right, up = course.up
        // very far and very large, so it grows only slowly as the eye travels:
        // at 1.5 units a second it takes minutes to get noticeably nearer
        let dist = rng.range(1300, 1800)
        let radius = initial ? rng.range(220, 300) : rng.range(180, 320)
        // a little off the heading, so the course never runs into it
        let angle = (initial ? rng.range(8, 14) : rng.range(6, 18)) * Float.pi / 180
        let dir: V3
        if initial {
            // a bit off the heading, to one side and a little up or down
            let side: Float = rng.uni() < 0.5 ? -1 : 1
            let beside = norm(right * side + up * rng.range(-0.3, 0.3))
            dir = norm(fwd * cos(angle) + beside * sin(angle))
        } else {
            // more often to the sides than above or below: the view is wider than tall
            let phi = (rng.uni() < 0.5 ? 0 : Float.pi) + rng.range(-0.7, 0.7)
            dir = norm(fwd * cos(angle) + (right * cos(phi) + up * sin(phi)) * sin(angle))
        }
        let centre = eye + dir * dist

        let u = rng.uni()
        let kind: Kind = u < 0.6 ? .spiral : (u < 0.8 ? .elliptical : .edgeOn)
        var n = unitVector()
        if kind == .edgeOn {
            // seen edge-on: the axis at right angles to the line of sight
            let toEye = norm(eye - centre)
            n = norm(n - toEye * simd_dot(n, toEye))
        }
        let helper = abs(n.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0)
        let ex = norm(simd_cross(n, helper))
        let ey = simd_cross(n, ex)

        var s = Slot()
        s.base = slots[i].base
        let count = Galaxies.particles(kind)
        s.shadeSum = fill(kind, base: s.base, n: count)
        switch kind {
        case .spiral:
            s.meanLight = rng.range(0.1, 0.15)
            s.tint = mix(Palette.violet, Palette.gold, 0.25)
        case .elliptical:
            s.meanLight = rng.range(0.16, 0.28)
            s.tint = Palette.amber
        case .edgeOn:
            s.meanLight = rng.range(0.1, 0.16)
            s.tint = mix(Palette.amber, Palette.star, 0.2)
        }
        let sign: Float = rng.uni() < 0.5 ? -1 : 1
        s.live = true
        s.kind = kind
        s.centre = centre
        s.radius = radius
        s.count = count
        s.normal = n
        s.ex = ex
        s.ey = ey
        s.spin0 = rng.range(0, TAU)
        s.spinRate = sign * TAU / (3600 * rng.range(2, 4))
        s.alpha = initial ? 1 : 0
        s.age = 0
        s.life = rng.range(300, 480)
        slots[i] = s
    }

    private func unitVector() -> V3 {
        let z = rng.range(-1, 1)
        let a = rng.range(0, TAU)
        let s = (1 - z * z).squareRoot()
        return V3(s * cos(a), z, s * sin(a))
    }

    private static func particles(_ kind: Kind) -> Int {
        switch kind {
        case .spiral: return 4000
        case .elliptical: return 2500
        case .edgeOn: return 3000
        }
    }

    // MARK: the particles of each kind, in units of the radius

    /// Fills `n` particles from `base` on; returns the sum of their weights.
    private func fill(_ kind: Kind, base: Int, n: Int) -> Float {
        switch kind {
        case .spiral: return fillSpiral(base: base, n: n)
        case .elliptical: return fillElliptical(base: base, n: n)
        case .edgeOn: return fillEdgeOn(base: base, n: n)
        }
    }

    private func fillSpiral(base: Int, n: Int) -> Float {
        let arms = 2 + rng.int(3)
        let twist = rng.range(2.4, 3.6)
        let armPhase = rng.range(0, TAU)
        var sum: Float = 0
        for m in 0..<n {
            let u = rng.uni()
            let p: V3, c: V3
            var s: Float = 1
            if u < 0.07 {
                // the bulge: a 3D gaussian, gold and bright, but spread so it is not one white dot
                p = V3(rng.normal(), rng.normal(), 0.8 * rng.normal()) * 0.15
                c = mix(Palette.gold, Palette.amber, 0.3 * rng.uni())
                s = 4
            } else if u < 0.12 {
                // loose gold and amber disc between the arms
                let r = 0.9 * rng.uni()
                let a = rng.range(0, TAU)
                p = V3(r * cos(a), r * sin(a), 0.02 * rng.normal())
                c = mix(Palette.amber, Palette.violet, 0.3)
                s = 0.4
            } else {
                // an arm: logarithmic spiral, denser inside; the width grows outwards
                // the arms start outside the gold core, so the core stays gold
                let r = 0.12 + 0.88 * pow(rng.uni(), 1.8)
                let knot = rng.uni() < 0.06
                let w = (0.02 + 0.1 * r) * (knot ? 0.4 : 1)
                let across = rng.normal()
                let a = Float(rng.int(arms)) * TAU / Float(arms) + armPhase
                    + twist * log(1 + r / 0.08) + across * w / r
                let rr = r + 0.35 * rng.normal() * w
                p = V3(rr * cos(a), rr * sin(a), 0.015 * rng.normal())
                if knot {
                    // star-forming knots: magenta or blue-white, a little brighter
                    c = rng.uni() < 0.5 ? Palette.magenta : rgb(170, 210, 255)
                    s = 2.5
                } else {
                    c = rng.uni() < 0.3 ? mix(Palette.star, Palette.cyan, 0.5)
                        : mix(Palette.violet, Palette.cyan, rng.uni())
                    // dust on the inner (concave) edge of the arm: dim it strongly
                    if across < -0.35 && rng.uni() < 0.75 { s = 0.12 }
                }
            }
            pos[base + m] = p
            col[base + m] = c
            shade[base + m] = s
            sum += s
        }
        return sum
    }

    private func fillElliptical(base: Int, n: Int) -> Float {
        var sum: Float = 0
        for m in 0..<n {
            var p = V3(0.42 * rng.normal(), 0.3 * rng.normal(), 0.24 * rng.normal())
            let r = simd_length(p)
            if r > 1.3 { p *= 1.3 / r }
            // gold at the centre, amber at the edge
            let c = mix(Palette.gold, Palette.amber, smooth(0, 0.9, simd_length(p)))
            pos[base + m] = p
            col[base + m] = c
            shade[base + m] = 1
            sum += 1
        }
        return sum
    }

    private func fillEdgeOn(base: Int, n: Int) -> Float {
        var sum: Float = 0
        for m in 0..<n {
            let p: V3, c: V3
            var s: Float = 1
            if rng.uni() < 0.2 {
                // the central bulge
                p = V3(0.14 * rng.normal(), 0.14 * rng.normal(), 0.11 * rng.normal())
                c = mix(Palette.gold, Palette.amber, 0.4 * rng.uni())
                s = 1.5
            } else {
                // the thin bright disc, exponential in radius
                let r = min(-0.3 * log(max(rng.uni(), 1e-4)), 1.1)
                let a = rng.range(0, TAU)
                let z = 0.035 * rng.normal()
                p = V3(r * cos(a), r * sin(a), z)
                c = rng.uni() < 0.5 ? mix(Palette.star, Palette.cyan, 0.4)
                    : mix(Palette.violet, Palette.magenta, 0.3)
                // dust lane along the middle of the disc
                if abs(z) < 0.02 && rng.uni() < 0.8 { s = 0.08 }
            }
            pos[base + m] = p
            col[base + m] = c
            shade[base + m] = s
            sum += s
        }
        return sum
    }

    // MARK: drawing

    func draw(_ buf: CellBuffer, _ f: Frame) {
        if f.cols != cols || f.rows != rows {
            cols = f.cols
            rows = f.rows
            sumC = [V3](repeating: .zero, count: cols * rows)
            sumW = [Float](repeating: 0, count: cols * rows)
        }
        for i in slots.indices {
            slots[i].drawn = false
            guard slots[i].live, slots[i].alpha > 0.002 else { continue }
            drawGalaxy(i, buf, f)
        }
    }

    private func drawGalaxy(_ i: Int, _ buf: CellBuffer, _ f: Frame) {
        let g = slots[i]
        let cam = f.cam
        let zc = cam.depth(g.centre)
        if zc < 0.5 { return }
        let R = g.radius
        let sc = cam.project(g.centre)
        // the disc's size on screen, in cells: across the columns and the rows
        let rx = cam.focal * cam.aspect * R / zc
        let ry = cam.focal * R / zc
        // the box it can reach, with room for the arms at its nearest edge
        let zNear = max(zc - 1.3 * R, 0.3)
        let bx = min(1.3 * cam.focal * cam.aspect * R / zNear, Float(cols))
        let by = min(1.3 * cam.focal * R / zNear, Float(rows))
        if sc.x + bx < 0 || sc.x - bx > Float(cols) || sc.y + by < 0 || sc.y - by > Float(rows) { return }
        let x0 = Int(clampf(sc.x - bx, 0, Float(cols - 1)))
        let x1 = Int(clampf(sc.x + bx, 0, Float(cols - 1)))
        let y0 = Int(clampf(sc.y - by, 0, Float(rows - 1)))
        let y1 = Int(clampf(sc.y + by, 0, Float(rows - 1)))

        // apparent area in cells, for the brightness per particle; a disc seen
        // edge-on is never less than a fifth of its face
        let facing = max(abs(simd_dot(g.normal, norm(g.centre - cam.pos))), 0.2)
        let area = Float.pi * rx * ry * facing
        // splat footprint: 2k × k cells, bigger for a bigger galaxy
        let k = 1 + Int(min(area.squareRoot() / 30, 2))
        let fw = 2 * k, fh = k
        let gain = g.meanLight * area * g.alpha / max(g.shadeSum, 1e-6) / Float(fw * fh)

        for r in y0...y1 {
            for c in x0...x1 {
                sumC[r * cols + c] = .zero
                sumW[r * cols + c] = 0
            }
        }

        // the disc turns about its axis, very slowly
        let spin = g.spin0 + g.spinRate * f.time
        let cs = cos(spin), sn = sin(spin)
        let e1 = (g.ex * cs + g.ey * sn) * R
        let e2 = (g.ey * cs - g.ex * sn) * R
        let e3 = g.normal * R
        let posA = pos, colA = col, shadeA = shade
        let base = g.base
        let fx0 = Float(x0), fx1 = Float(x1 + 1), fy0 = Float(y0), fy1 = Float(y1 + 1)
        for m in 0..<g.count {
            let q = posA[base + m]
            let s = cam.project(g.centre + e1 * q.x + e2 * q.y + e3 * q.z)
            if s.z < 0.3 { continue }   // behind the eye, or too near it
            if s.x < fx0 || s.x >= fx1 || s.y < fy0 || s.y >= fy1 { continue }
            let ix = Int(s.x), iy = Int(s.y)
            let w = shadeA[base + m] * gain
            let cw = colA[base + m] * w
            for dr in 0..<fh {
                let r = iy - fh / 2 + dr
                if r < y0 || r > y1 { continue }
                for dc in 0..<fw {
                    let c = ix - k + dc
                    if c < x0 || c > x1 { continue }
                    sumC[r * cols + c] += cw
                    sumW[r * cols + c] += w
                }
            }
        }

        // the characters: density ramp, dithered so thin parts are grain, not blocks
        for r in y0...y1 {
            for c in x0...x1 {
                let j = r * cols + c
                let v = sumW[j]
                if v < 0.02 { continue }
                let level = min(v, 0.85)
                let h = hash01(c &+ salt, r)
                if level < 0.25 * h { continue }
                let gl = glyph(level + (h - 0.5) * 0.2, Galaxies.ramp)
                // the hue at full strength, so faint arms keep their colour
                let avg = sumC[j] / v
                let hue = avg / max(max(avg.x, avg.y), max(avg.z, 1e-3))
                buf.put(j, zc, gl, hue * level)
            }
        }

        slots[i].drawn = true
        slots[i].sx = sc.x
        slots[i].sy = sc.y
        slots[i].rx = rx
        slots[i].ry = ry
        slots[i].glow = g.tint * (0.07 * g.alpha)
    }

    /// A soft glow of the galaxy's colour behind its characters, dim and fading to
    /// nothing at the edge of the box.
    func light(_ backdrop: inout [V3], _ f: Frame) {
        guard backdrop.count == cols * rows else { return }
        for g in slots where g.drawn {
            let x0 = Int(clampf(g.sx - 1.6 * g.rx, 0, Float(cols - 1)))
            let x1 = Int(clampf(g.sx + 1.6 * g.rx, 0, Float(cols - 1)))
            let y0 = Int(clampf(g.sy - 1.6 * g.ry, 0, Float(rows - 1)))
            let y1 = Int(clampf(g.sy + 1.6 * g.ry, 0, Float(rows - 1)))
            let rx = max(g.rx, 0.5), ry = max(g.ry, 0.5)
            for r in y0...y1 {
                let dy = (Float(r) + 0.5 - g.sy) / ry
                for c in x0...x1 {
                    let dx = (Float(c) + 0.5 - g.sx) / rx
                    let q = dx * dx + dy * dy
                    if q >= 1 { continue }
                    let e = 1 - q
                    backdrop[r * cols + c] += g.glow * (e * e)
                }
            }
        }
    }
}
