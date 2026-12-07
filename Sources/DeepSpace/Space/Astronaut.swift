import Foundation
import simd

/// An astronaut, drifting far behind the planet now and then: a chubby
/// amber astronaut with a bottle in each raised hand, and four sparkles.
final class Astronaut: Layer {
    private static let w = 29
    private static let h = 15

    /// Offset antenna, star eye, two raised bottles and boots pointing outwards.
    private static let pose: [String] = [
        "          o      +           ",
        "     _    | _____      _     ",
        "    //  .-''     ''-.  \\\\    ",
        "  _//  /  .-------.  \\  \\\\_  ",
        " /  \\ |  /         \\  | /  \\ ",
        "| # ( | (   o   *   ) | ) # |",
        " \\_/ \\ \\ \\_________/ / / \\_/ ",
        "    \\   '._________.'   /    ",
        "     '-./     |     \\.-'     ",
        "       ||     |  O  ||       ",
        "       |'-._______.-'|       ",
        "       .-==\\_____/==-.       ",
        "    .-'  /-'     '-\\  '-.    ",
        "   (___  /         \\  ___)   ",
        "    \\===/           \\===/    ",
    ]
    /// Amber suit, gold trim, cream highlights, copper glass and a cyan/violet visor.
    private static let colours: [String] = [
        "          r      g           ",
        "     g    a rrrrr      g     ",
        "    hg  rrrr     rrrr  gh    ",
        "  ghg  g  ccccvvvvv  g  ghg  ",
        " g  h g  c         v  g h  g ",
        "h r a g v   r   c   v g a r h",
        " hhh a g vvvvvvvvvvv g a hhh ",
        "    a   ggaaaaaaaaagg   a    ",
        "     aaag     g     gaaa     ",
        "       ha     g  r  ah       ",
        "       haaaaaaaaaaaaah       ",
        "       aagghhhhhhhggaa       ",
        "    ggg  aaa     aaa  ggg    ",
        "   aaaa  g         g  aaaa   ",
        "    ahhha           ahhha    ",
    ]
    /// The antenna lights up and both bottle caps glint.
    private static let poseChanges: [(x: Int, y: Int, g: UInt8)] = [
        (10, 0, UInt8(ascii: "*")), (5, 1, UInt8(ascii: "=")), (23, 1, UInt8(ascii: "=")),
    ]
    /// Sparkles round the sprite: offset in cells from its centre, twinkle period (s), phase.
    private static let sparks: [(dx: Float, dy: Float, period: Float, phase: Float)] = [
        (-18, -4, 7.3, 0.0), (18, -5, 9.1, 2.0), (-16, 4, 8.2, 4.1), (16, 3, 6.4, 1.1),
    ]

    private let geometry: GiantGeometry
    private let fixedDepth: Float?
    private var rng: RNG
    private let forceFirst: Bool
    private let glyphA: [UInt8]
    private let glyphB: [UInt8]
    private let tone: [UInt8]
    /// blank cells inside the outline, which hide what is behind the suit
    private let inside: [Bool]
    /// colour per letter, indexed by letter - 'a'
    private let tints: [V3]

    // timing of the appearances
    private var nextStart: Float
    private var appearances = 0
    private var active = false
    private var start: Float = 0
    private var duration: Float = 90
    private var dir: Float = 1          // +1 from left to right
    private var rowFrac: Float = 0.15   // height of the centre, in rows of the picture
    private var bow: Float = 0          // how far the path bulges, in rows
    private var depthOff: Float = 8.5   // behind the planet's centre
    private var brightness: Float = 0.7
    private var poseB = false
    private var nextPose: Float = 0

    /// `depth`: a fixed depth to drift at, in front of a scene with no planet
    /// to pass behind; nil for behind the planet.
    init(geometry: GiantGeometry, seed: UInt64, depth: Float? = nil) {
        self.geometry = geometry
        fixedDepth = depth
        rng = RNG(seed)
        // for testing: the first appearance starts at once
        forceFirst = ProcessInfo.processInfo.environment["ASCII_DEEP_SPACE_ASTRONAUT_NOW"] != nil
        let a = Astronaut.pose.flatMap { Array($0.utf8) }
        glyphA = a
        var b = a
        for c in Astronaut.poseChanges { b[c.y * Astronaut.w + c.x] = c.g }
        glyphB = b
        tone = Astronaut.colours.flatMap { Array($0.utf8) }
        // blank cells enclosed by the outline (not reachable from the border
        // through blanks): the inside of the suit, drawn opaque
        let w = Astronaut.w, h = Astronaut.h
        var outside = [Bool](repeating: false, count: w * h)
        var stack: [Int] = []
        for i in 0..<(w * h) where a[i] <= 32 {
            let x = i % w, y = i / w
            if x == 0 || y == 0 || x == w - 1 || y == h - 1 { stack.append(i) }
        }
        while let i = stack.popLast() {
            if outside[i] || a[i] > 32 { continue }
            outside[i] = true
            let x = i % w, y = i / w
            if x > 0 { stack.append(i - 1) }
            if x < w - 1 { stack.append(i + 1) }
            if y > 0 { stack.append(i - w) }
            if y < h - 1 { stack.append(i + w) }
        }
        inside = (0..<(w * h)).map { a[$0] <= 32 && !outside[$0] }
        var t = [V3](repeating: .zero, count: 26)
        let named: [(Character, V3)] = [
            ("a", Palette.amber), ("g", Palette.gold), ("r", rgb(255, 222, 170)),
            ("c", Palette.cyan), ("v", rgb(162, 139, 255)), ("h", rgb(214, 117, 51)),
        ]
        for (k, v) in named { t[Int(k.asciiValue ?? 97) - 97] = v }
        tints = t
        nextStart = forceFirst ? 0 : rng.range(50, 100)
    }

    func step(dt: Float, time: Float) {
        if active {
            if time - start >= duration {
                active = false
            } else if time >= nextPose {
                poseB.toggle()
                nextPose = time + rng.range(6, 10)
            }
        } else if time >= nextStart {
            begin(time)
        }
    }

    private func begin(_ time: Float) {
        active = true
        start = time
        duration = (appearances == 0 && forceFirst) ? 75 : rng.range(70, 110)
        dir = appearances % 2 == 0 ? 1 : -1
        // upper or lower part of the picture, clear of the planet's disc
        rowFrac = rng.uni() < 0.5 ? rng.range(0.10, 0.17) : rng.range(0.83, 0.90)
        bow = (rng.uni() < 0.5 ? -1 : 1) * rng.range(1, 2.5)
        depthOff = rng.range(7, 10)
        brightness = rng.range(0.78, 0.88)
        poseB = false
        nextPose = time + rng.range(6, 10)
        nextStart = time + rng.range(240, 540)
        appearances += 1
    }

    func draw(_ buf: CellBuffer, _ f: Frame) {
        guard active else { return }
        let t = f.time - start
        let fade = smooth(0, 4, t) * smooth(0, 4, duration - t)
        if fade < 0.01 { return }
        let s = clamp01(t / duration)

        // screen position of the centre, in cells; just off the edge at both ends
        let cols = Float(f.cols)
        let margin: Float = 20
        let from: Float = dir > 0 ? -margin : cols + margin
        let to: Float = dir > 0 ? cols + margin : -margin
        let x = lerp(from, to, s)
        // Keep the helmet and boots in view throughout the vertical drift.
        let rows = Float(f.rows)
        let inset = min(rows / 2, Float(Astronaut.h) / 2 + abs(bow) + 0.5)
        let pathY = clampf(rows * rowFrac, inset, rows - inset)
        let y = pathY + bow * sin(.pi * s) + 0.5 * sin(TAU * t / 6.3)

        // the centre in 3D: far behind the planet, so the planet and rings hide it
        let depth = fixedDepth ?? (f.cam.depth(geometry.center) + depthOff)
        let centre = f.cam.pos + f.cam.ray(x, y) * depth
        let sh = geometry.shadow(centre, sun: f.sun)
        let k = brightness * fade

        let w = Astronaut.w, h = Astronaut.h
        let x0 = Int((x - Float(w) / 2).rounded()), y0 = Int((y - Float(h) / 2).rounded())
        let pose = poseB ? glyphB : glyphA
        for r in 0..<h {
            for c in 0..<w {
                let i = r * w + c
                let g = pose[i]
                if g <= 32 {
                    // the inside fills in cell by cell as the suit fades in
                    if inside[i], Astronaut.cellHash(i) < fade {
                        Astronaut.put(buf, f, x0 + c, y0 + r, 32, .zero, depth)
                    }
                    continue
                }
                // the sun is on the left: the left side is a little brighter
                let lit = 1 + 0.12 * (0.5 - Float(c) / Float(w - 1))
                let letter = Int(tone[i]) - 97
                let tint = letter >= 0 && letter < tints.count ? tints[letter] : Palette.amber
                let v = Astronaut.shade(tint * (k * lit), sh)
                Astronaut.put(buf, f, x0 + c, y0 + r, g, v, depth)
            }
        }

        // sparkles twinkle slowly around it
        for sp in Astronaut.sparks {
            let tw = 0.5 + 0.5 * sin(TAU * f.time / sp.period + sp.phase)
            let glint = 0.15 + 0.85 * tw * tw * tw
            let cx = Int((x + sp.dx).rounded()), cy = Int((y + sp.dy).rounded())
            let v = Astronaut.shade(Palette.gold * (k * glint), sh)
            let arm = Astronaut.shade(Palette.gold * (k * glint * 0.55), sh)
            Astronaut.put(buf, f, cx, cy, UInt8(ascii: "+"), v, depth)
            Astronaut.put(buf, f, cx - 1, cy, UInt8(ascii: "-"), arm, depth)
            Astronaut.put(buf, f, cx + 1, cy, UInt8(ascii: "-"), arm, depth)
            Astronaut.put(buf, f, cx, cy - 1, UInt8(ascii: "|"), arm, depth)
            Astronaut.put(buf, f, cx, cy + 1, UInt8(ascii: "|"), arm, depth)
        }
    }

    @inline(__always) private static func put(_ buf: CellBuffer, _ f: Frame, _ c: Int, _ r: Int,
                                              _ g: UInt8, _ v: V3, _ z: Float) {
        guard c >= 0, r >= 0, c < f.cols, r < f.rows else { return }
        buf.put(r * f.cols + c, z, g, v)
    }

    /// A fixed value in 0..<1 per sprite cell.
    @inline(__always) private static func cellHash(_ i: Int) -> Float {
        var x = UInt32(truncatingIfNeeded: i) &* 0x9E37_79B9
        x ^= x >> 15
        x = x &* 0x85EB_CA6B
        x ^= x >> 13
        return Float(x & 0xFFFF) / 65536
    }

    /// In the planet's shadow: about a third as bright, and bluer.
    @inline(__always) private static func shade(_ v: V3, _ sh: Float) -> V3 {
        if sh <= 0 { return v }
        let lum = simd_dot(v, V3(0.3, 0.59, 0.11)) * 0.35
        return mix(v, V3(lum * 0.6, lum * 0.9, lum * 1.5 + 0.04), sh)
    }
}
