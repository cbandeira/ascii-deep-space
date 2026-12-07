import Foundation
import simd

// MARK: look

/// The colours of Deep Space: black sky, violet and magenta gas, cyan and deep
/// blue shadow, amber and gold light. Linear 0…1.
enum Palette {
    static let void = rgb(4, 3, 10)
    static let violet = rgb(124, 62, 214)
    static let magenta = rgb(222, 64, 196)
    static let cyan = rgb(64, 204, 236)
    static let deepBlue = rgb(26, 50, 146)
    static let amber = rgb(244, 148, 36)
    static let gold = rgb(255, 208, 96)
    static let star = rgb(238, 232, 255)
}

/// Characters from light to heavy. Pick with `glyph(_:_:)`.
enum Ramp {
    /// filled surfaces: a planet's face, a moon
    static let surface: [UInt8] = Array(".:-=+*oO0#%@".utf8)
    /// a gas giant's face: round, even characters that let the colour carry the bands
    static let planet: [UInt8] = Array(".:;oO08@".utf8)
    /// gas and dust: light and open
    static let gas: [UInt8] = Array(".:oO0%".utf8)
    /// small bright things
    static let spark: [UInt8] = Array(".'+*".utf8)
}

/// The character of `ramp` for a coverage `v` in 0…1 (0 is the lightest one, not blank).
@inline(__always) func glyph(_ v: Float, _ ramp: [UInt8]) -> UInt8 {
    let k = Int(clamp01(v) * Float(ramp.count - 1) + 0.5)
    return ramp[min(max(k, 0), ramp.count - 1)]
}

// MARK: layers

/// What every layer needs to draw one frame.
struct Frame {
    let cam: Camera
    let cols: Int
    let rows: Int
    /// cells along a line for each one at the default character size: 2 with
    /// characters half as wide. Things measured in cells scale by it.
    let density: Float
    /// seconds since the scene began
    let time: Float
    /// unit vector from anywhere in the scene towards the sun
    let sun: V3
}

/// One part of a scene: the planet, the stars, the dust. Layers draw into the
/// shared depth buffer, so the order they are drawn in does not matter for
/// what hides what; nearer depth wins.
protocol Layer: AnyObject {
    /// Moves time on by `dt` seconds (fixed steps of 1/60 s). `time` is after the step.
    func step(dt: Float, time: Float)
    /// Puts characters into `buf`, with `buf.put`, `buf.plot` or `buf.stroke`
    /// and the depth `f.cam.depth(point)` of what they show.
    func draw(_ buf: CellBuffer, _ f: Frame)
    /// Soft light behind the characters, added per cell (cols * rows, row-major,
    /// linear colour). It is blurred by the screen, not by you; keep it dim (≤ 0.15).
    func light(_ backdrop: inout [V3], _ f: Frame)
}

extension Layer {
    func step(dt: Float, time: Float) {}
    func light(_ backdrop: inout [V3], _ f: Frame) {}
}

/// Depth for what is infinitely far: behind anything in the scene.
enum Far {
    static let nebula: Float = 1e6
    static let stars: Float = 9e5
}

// MARK: the giant planet, as others need to know it

/// Where the ringed planet is and how it lies: the moons go round it, the
/// dust and the astronaut keep out of it, and its shadow falls on them.
struct GiantGeometry {
    var center = V3.zero
    var radius: Float = 1
    /// the spin axis, which is also the normal of the ring plane (unit)
    var axis = V3(0, 1, 0)
    var ringInner: Float = 1.28
    var ringOuter: Float = 2.36
    /// false for a body that shines itself (a star): then nothing is in its shadow
    var castsShadow = true

    /// How much of the sun the planet hides from `p`: 0 in full light, 1 in
    /// its shadow, with a narrow soft edge.
    func shadow(_ p: V3, sun: V3) -> Float {
        if !castsShadow { return 0 }
        let rel = p - center
        let along = simd_dot(rel, sun)
        if along > 0 { return 0 }  // on the sunny side
        let off = simd_length(rel - sun * along)
        return 1 - smooth(radius * 0.97, radius * 1.03, off)
    }

    /// Where a ray `o + t d` crosses the ring plane: depth parameter `t` and
    /// distance from the centre, or nil if it runs along the plane or crosses behind the eye.
    func ringHit(_ o: V3, _ d: V3) -> (t: Float, r: Float, p: V3)? {
        let den = simd_dot(d, axis)
        if abs(den) < 1e-6 { return nil }
        let t = simd_dot(center - o, axis) / den
        if t <= 0 { return nil }
        let p = o + d * t
        return (t, simd_length(p - center), p)
    }
}

// MARK: a scene

/// A whole scene: its camera, its sun and its layers.
protocol World: AnyObject {
    var cam: Camera { get }
    var sun: V3 { get }
    var layers: [Layer] { get }
    /// Moves what belongs to the world itself (the camera's drift) on by `dt`.
    func step(dt: Float, time: Float)
    /// A few words for the status line.
    var status: String { get }
}

enum SpaceKind: String, CaseIterable {
    case ringed, solar, nebula, blackhole, deepspace, binary
}

/// Runs a world and turns each frame into what the renderer shows: a character
/// and colour per cell, the glow around them and the light behind them.
final class SpaceScene {
    let cols: Int
    let rows: Int
    let kind: SpaceKind
    let density: Float
    let buf: CellBuffer
    let world: World
    private(set) var time: Float = 0
    var showHUD = false
    var fps: Float = 0
    private(set) var hudLine: String?
    static let hudTint = V3(0.52, 0.46, 0.66)
    /// where the status line starts, in cells of the default size
    static let hudAt = (col: 4, row: 2)

    /// rgb + glyph index (0 = nothing, otherwise ASCII code - 32), one per cell
    private(set) var cells: [UInt8]
    /// soft light around the characters, rgba per cell
    private(set) var glow: [UInt8]
    /// light on what is behind the characters, rgba per cell
    private(set) var backdrop: [UInt8]
    /// the sky behind everything, at the top of the picture and at its bottom
    let water: (top: V3, deep: V3) = (rgb(6, 4, 14), rgb(1, 1, 4))

    private var acc: Float = 0
    private var glowA: [V3]
    private var glowB: [V3]
    private var lit: [V3]
    private let blurAcross: (Int, Int)
    private let blurDown: Int
    private(set) var charCount = 0

    init(cols: Int, rows: Int, cellAspect: Float, seed: UInt64, kind: SpaceKind = .ringed, density: Float = 1,
         options: RingedOptions = RingedOptions(), solar: SolarOptions = SolarOptions(),
         nebula: NebulaOptions = NebulaOptions(), blackhole: BlackHoleOptions = BlackHoleOptions(),
         deepspace: DeepSpaceOptions = DeepSpaceOptions(), binary: BinaryOptions = BinaryOptions()) {
        self.cols = max(cols, 8)
        self.rows = max(rows, 4)
        self.kind = kind
        self.density = density
        buf = CellBuffer(cols: self.cols, rows: self.rows)
        cells = [UInt8](repeating: 0, count: self.cols * self.rows * 4)
        glow = cells
        backdrop = cells
        glowA = [V3](repeating: .zero, count: self.cols * self.rows)
        glowB = glowA
        lit = glowA
        blurAcross = (max(Int((3 * density).rounded()), 1), max(Int((2 * density).rounded()), 1))
        blurDown = max(Int(density.rounded()), 1)
        switch kind {
        case .ringed:
            world = RingedWorld(cols: self.cols, rows: self.rows, cellAspect: cellAspect, density: density,
                                seed: seed, options: options)
        case .solar:
            world = SolarWorld(cols: self.cols, rows: self.rows, cellAspect: cellAspect, density: density,
                               seed: seed, options: solar)
        case .nebula:
            world = NebulaWorld(cols: self.cols, rows: self.rows, cellAspect: cellAspect, density: density,
                                seed: seed, options: nebula)
        case .blackhole:
            world = BlackHoleWorld(cols: self.cols, rows: self.rows, cellAspect: cellAspect, density: density,
                                   seed: seed, options: blackhole)
        case .deepspace:
            world = DeepSpaceWorld(cols: self.cols, rows: self.rows, cellAspect: cellAspect, density: density,
                                   seed: seed, options: deepspace)
        case .binary:
            world = BinaryWorld(cols: self.cols, rows: self.rows, cellAspect: cellAspect, density: density,
                                seed: seed, options: binary)
        }
        // let everything find its feet before the first frame
        for _ in 0..<60 { tick(1 / 60) }
    }

    func advance(_ dt: Float) {
        acc += min(max(dt, 0), 0.1)
        let h: Float = 1 / 60
        while acc >= h {
            acc -= h
            tick(h)
        }
    }

    private func tick(_ h: Float) {
        time += h
        world.step(dt: h, time: time)
        for l in world.layers { l.step(dt: h, time: time) }
    }

    private var frame: Frame {
        Frame(cam: world.cam, cols: cols, rows: rows, density: density, time: time, sun: world.sun)
    }

    func render() {
        let f = frame
        buf.clear()
        for l in world.layers { l.draw(buf, f) }
        for i in lit.indices { lit[i] = .zero }
        for l in world.layers { l.light(&lit, f) }
        var n = 0
        for g in buf.glyph where g > 32 { n += 1 }
        charCount = n
        hudLine = nil
        if showHUD { drawHUD() }
        pack()
    }

    private func drawHUD() {
        guard Float(rows) > 24 * density, Float(cols) > 60 * density else { return }
        let text = "\(world.status)   chars \(charCount)" + (fps > 0 ? String(format: "   %.0f fps", fps) : "")
        var col = SpaceScene.hudAt.col
        let row = SpaceScene.hudAt.row
        if density != 1 {
            // the renderer draws it at the default size; clear the cells under it
            hudLine = text
            let c0 = max(Int(Float(col) * density) - 1, 0)
            let c1 = min(Int((Float(col + text.utf8.count) * density).rounded(.up)) + 1, cols)
            let r0 = max(Int(Float(row) * density) - 1, 0)
            let r1 = min(Int((Float(row + 1) * density).rounded(.up)) + 1, rows)
            for r in r0..<max(r1, r0) {
                for c in c0..<max(c1, c0) { buf.glyph[r * cols + c] = 0 }
            }
            return
        }
        for b in text.utf8 {
            if col >= cols - 1 { break }
            let i = row * cols + col
            buf.glyph[i] = b == 32 ? 0 : b
            buf.color[i] = SpaceScene.hudTint
            col += 1
        }
    }

    /// How much of a cell a character covers, for its glow.
    @inline(__always) private func ink(_ g: UInt8) -> Float {
        switch g {
        case 0, 32: return 0
        case 46, 44, 39, 96: return 0.35           // . , ' `
        case 45, 95, 58, 59, 47, 92, 124, 40, 41, 43, 61, 42: return 0.65
        default: return 1
        }
    }

    private func pack() {
        let n = cols * rows
        for i in 0..<n {
            let g = buf.glyph[i]
            let c = buf.color[i]
            cells[i * 4] = UInt8(clamp01(c.x) * 255)
            cells[i * 4 + 1] = UInt8(clamp01(c.y) * 255)
            cells[i * 4 + 2] = UInt8(clamp01(c.z) * 255)
            cells[i * 4 + 3] = g > 32 && g < 127 ? g - 32 : 0
            glowA[i] = c * ink(g)
        }
        // blur: wide across, narrow down (cells are twice as tall as wide)
        blurH(&glowA, &glowB, blurAcross.0)
        blurH(&glowB, &glowA, blurAcross.1)
        blurV(&glowA, &glowB, blurDown)
        blurV(&glowB, &glowA, blurDown)
        for i in 0..<n {
            let c = glowA[i]
            glow[i * 4] = UInt8(clamp01(c.x) * 255)
            glow[i * 4 + 1] = UInt8(clamp01(c.y) * 255)
            glow[i * 4 + 2] = UInt8(clamp01(c.z) * 255)
            glow[i * 4 + 3] = 255
            let b = lit[i]
            backdrop[i * 4] = UInt8(clamp01(b.x) * 255)
            backdrop[i * 4 + 1] = UInt8(clamp01(b.y) * 255)
            backdrop[i * 4 + 2] = UInt8(clamp01(b.z) * 255)
            backdrop[i * 4 + 3] = 255
        }
    }

    private func blurH(_ src: inout [V3], _ dst: inout [V3], _ rad: Int) {
        let k = 1 / Float(2 * rad + 1)
        for r in 0..<rows {
            let o = r * cols
            var sum = V3.zero
            for c in -rad...rad { sum += src[o + min(max(c, 0), cols - 1)] }
            for c in 0..<cols {
                dst[o + c] = sum * k
                sum += src[o + min(c + rad + 1, cols - 1)] - src[o + max(c - rad, 0)]
            }
        }
    }

    private func blurV(_ src: inout [V3], _ dst: inout [V3], _ rad: Int) {
        let k = 1 / Float(2 * rad + 1)
        for c in 0..<cols {
            var sum = V3.zero
            for r in -rad...rad { sum += src[min(max(r, 0), rows - 1) * cols + c] }
            for r in 0..<rows {
                dst[r * cols + c] = sum * k
                sum += src[min(r + rad + 1, rows - 1) * cols + c] - src[max(r - rad, 0) * cols + c]
            }
        }
    }

    /// The frame as plain text (for tests and curiosity).
    func text() -> String {
        var out = ""
        for r in 0..<rows {
            var line = [UInt8]()
            for c in 0..<cols {
                let g = buf.glyph[r * cols + c]
                line.append(g > 32 && g < 127 ? g : 32)
            }
            out += String(decoding: line, as: UTF8.self) + "\n"
        }
        return out
    }
}
