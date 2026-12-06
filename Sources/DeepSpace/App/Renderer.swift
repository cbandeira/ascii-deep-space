import CSDL2
import Foundation

/// Draws the character grid of a scene with SDL2: the water, the light behind
/// the characters, and one textured quad per character over a glyph atlas.
/// The port of `ReefRenderer`, which does the same with one Metal pass.
final class SDLRenderer {
    private let renderer: OpaquePointer
    /// advance of a glyph per point of font size, for sizing the font to a cell
    private let advanceRatio: Float
    private static let fontPaths = [
        "/usr/share/fonts/truetype/jetbrains-mono-zorin-os/JetBrainsMono-Medium.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
    ]
    /// glyphs 0...95 in an atlas: 0 is nothing, otherwise ASCII code - 32
    private static let glyphCount = 96
    /// the water is computed at one texel per this many pixels
    private static let waterBlock = 8
    /// the status line is at most this many characters
    private static let hudRoom = 128

    private var atlas: OpaquePointer?
    private var hudAtlas: OpaquePointer?
    private var backTex: OpaquePointer?
    private var glowTex: OpaquePointer?
    private var waterTex: OpaquePointer?
    private var waterBytes: [UInt8] = []
    private var waterW = 0, waterH = 0
    private var waterTop = V3(repeating: -1), waterDeep = V3(repeating: -1)
    private var gridCols = 0, gridRows = 0

    private var verts: [SDL_Vertex] = []
    private var indices: [Int32] = []

    private(set) var cols = 0
    private(set) var rows = 0
    /// the width of a cell at the default character size, pixels
    private var baseW = 0
    private var cellW = 0, cellH = 0
    private var pixelW = 0, pixelH = 0
    private var originX = 0, originY = 0
    private var hudX = 0, hudY = 0
    /// How many cells there are along a line for every one there would be at
    /// the default character size: 1 at the default, 2 with characters half as wide.
    private(set) var density: Float = 1

    /// cell height over cell width
    var cellAspect: Float { cellW > 0 ? Float(cellH) / Float(cellW) : 2 }

    init?(renderer: OpaquePointer) {
        if TTF_WasInit() == 0 && TTF_Init() != 0 {
            Self.fail("TTF_Init: \(String(cString: SDL_GetError()))")
            return nil
        }
        guard let probe = Self.openFont(points: 100) else {
            Self.fail("no font found, tried \(Self.fontPaths.joined(separator: ", "))")
            return nil
        }
        // the advance of '0' tells how wide a glyph is per point of size
        var minx: Int32 = 0, maxx: Int32 = 0, miny: Int32 = 0, maxy: Int32 = 0, adv: Int32 = 0
        let ratio: Float
        if TTF_GlyphMetrics32(probe, 48, &minx, &maxx, &miny, &maxy, &adv) == 0, adv > 1 {
            ratio = Float(adv) / 100
        } else {
            ratio = 0.6
        }
        TTF_CloseFont(probe)
        self.renderer = renderer
        advanceRatio = ratio
    }

    deinit {
        destroy(&atlas)
        destroy(&hudAtlas)
        destroy(&backTex)
        destroy(&glowTex)
        destroy(&waterTex)
    }

    /// Choose a cell size for a target of the given size in pixels and build
    /// the atlases for it. `charSize` scales the characters: 1 is the default,
    /// 0.5 makes them half as wide and tall, for twice the columns and rows.
    /// Returns false if nothing changed.
    @discardableResult
    func layout(pixelWidth: Int, pixelHeight: Int, scale: Float, charSize: Float) -> Bool {
        guard pixelWidth >= 16, pixelHeight >= 16 else { return false }
        let s = Double(max(scale, 1))
        let w = Double(pixelWidth), h = Double(pixelHeight)
        let wPt = w / s, hPt = h / s
        // at least ~110 columns and ~60 rows, whichever asks for smaller cells
        let base = max(Int((min(wPt / 110, hPt / 60 / 2) * s).rounded()), 4)
        // below 2 by 4 pixels there is no character left to draw
        let cw = max(Int((Double(base) * Double(charSize)).rounded()), 2)
        if pixelWidth == pixelW && pixelHeight == pixelH && cw == cellW && atlas != nil { return false }
        pixelW = pixelWidth
        pixelH = pixelHeight
        if base != baseW || hudAtlas == nil {
            destroy(&hudAtlas)
            hudAtlas = makeAtlas(cw: base, ch: base * 2)
        }
        baseW = base
        // where the scene puts the status line on a grid of the default size
        let across = Int((w / Double(base)).rounded(.up))
        let down = Int((h / Double(base * 2)).rounded(.up))
        hudX = Int(((w - Double(across * base)) / 2).rounded()) + SpaceScene.hudAt.col * base
        hudY = Int(((h - Double(down * base * 2)) / 2).rounded()) + SpaceScene.hudAt.row * base * 2

        let ch = cw * 2
        // exactly 1 at the default size, so the default picture is as before
        density = Float(base) / Float(cw)
        let changed = cw != cellW || atlas == nil
        cellW = cw
        cellH = ch
        cols = Int((w / Double(cw)).rounded(.up))
        rows = Int((h / Double(ch)).rounded(.up))
        originX = Int(((w - Double(cols * cw)) / 2).rounded())
        originY = Int(((h - Double(rows * ch)) / 2).rounded())
        if changed {
            destroy(&atlas)
            atlas = makeAtlas(cw: cw, ch: ch)
        }
        if cols != gridCols || rows != gridRows {
            destroy(&backTex)
            destroy(&glowTex)
            gridCols = cols
            gridRows = rows
            backTex = makeGridTexture(blend: SDL_BLENDMODE_ADD, mod: 255)
            // the shader dims the glow to 0.34 of its value
            glowTex = makeGridTexture(blend: SDL_BLENDMODE_ADD, mod: 87)
        }
        return true
    }

    /// Draw one frame of `scene`, which must have been built for this grid.
    /// Does not present.
    func draw(scene: SpaceScene) {
        guard scene.cols == cols, scene.rows == rows, let back = backTex, let glow = glowTex else { return }
        drawWater(scene.water)

        let pitch = Int32(cols * 4)
        upload(back, scene.backdrop, pitch: pitch)
        upload(glow, scene.glow, pitch: pitch)
        var grid = SDL_Rect(x: Int32(originX), y: Int32(originY), w: Int32(cols * cellW), h: Int32(rows * cellH))
        SDL_RenderCopy(renderer, back, nil, &grid)
        SDL_RenderCopy(renderer, glow, nil, &grid)

        verts.removeAll(keepingCapacity: true)
        indices.removeAll(keepingCapacity: true)
        let cells = scene.cells
        for r in 0..<rows {
            for c in 0..<cols {
                let i = (r * cols + c) * 4
                let gi = Int(cells[i + 3])
                guard gi > 0, gi < Self.glyphCount else { continue }
                let color = SDL_Color(r: cells[i], g: cells[i + 1], b: cells[i + 2], a: 255)
                appendQuad(x: originX + c * cellW, y: originY + r * cellH, w: cellW, h: cellH, glyph: gi, color: color)
            }
        }
        flush(atlas)

        // the status line, when the grid is not of the default size
        if let line = scene.hudLine, baseW > 0 {
            verts.removeAll(keepingCapacity: true)
            indices.removeAll(keepingCapacity: true)
            let tint = SpaceScene.hudTint
            let color = SDL_Color(r: Self.byte(tint.x), g: Self.byte(tint.y), b: Self.byte(tint.z), a: 255)
            // room for it among the characters
            let room = min(Self.hudRoom, (pixelW - hudX) / baseW - 1)
            var k = 0
            for b in line.utf8 where k < room {
                let gi = b > 32 && b < 127 ? Int(b) - 32 : 0
                if gi > 0 {
                    appendQuad(x: hudX + k * baseW, y: hudY, w: baseW, h: baseW * 2, glyph: gi, color: color)
                }
                k += 1
            }
            flush(hudAtlas)
        }
    }

    // MARK: - Water

    /// The water as a small texture, stretched over the whole output.
    private func drawWater(_ water: (top: V3, deep: V3)) {
        let block = Self.waterBlock
        let tw = max((pixelW + block - 1) / block, 1)
        let th = max((pixelH + block - 1) / block, 1)
        if waterTex == nil || tw != waterW || th != waterH {
            destroy(&waterTex)
            waterTex = makeTexture(width: tw, height: th, access: SDL_TEXTUREACCESS_STREAMING, scale: SDL_ScaleModeLinear)
            SDL_SetTextureBlendMode(waterTex, SDL_BLENDMODE_NONE)
            waterW = tw
            waterH = th
            waterBytes = [UInt8](repeating: 0, count: tw * th * 4)
            waterTop = V3(repeating: -1)
        }
        if water.top != waterTop || water.deep != waterDeep {
            waterTop = water.top
            waterDeep = water.deep
            fillWater(top: water.top, deep: water.deep)
            waterBytes.withUnsafeBytes { _ = SDL_UpdateTexture(waterTex, nil, $0.baseAddress, Int32(tw * 4)) }
        }
        var full = SDL_Rect(x: 0, y: 0, w: Int32(pixelW), h: Int32(pixelH))
        SDL_RenderCopy(renderer, waterTex, nil, &full)
    }

    /// The shader's gradient from top to deep water, darkened toward the corners.
    private func fillWater(top: V3, deep: V3) {
        let block = Float(Self.waterBlock)
        let pw = Float(pixelW), ph = Float(pixelH)
        var i = 0
        for y in 0..<waterH {
            let uy = (Float(y) + 0.5) * block / ph
            let t = min(max(uy / 0.9, 0), 1)
            let k = t * t * (3 - 2 * t)
            let lit = top + (deep - top) * k
            let vy = uy - 0.42
            for x in 0..<waterW {
                let vx = (Float(x) + 0.5) * block / pw - 0.5
                let c = lit * (1 - 0.55 * (vx * vx + vy * vy))
                waterBytes[i] = Self.byte(c.x)
                waterBytes[i + 1] = Self.byte(c.y)
                waterBytes[i + 2] = Self.byte(c.z)
                waterBytes[i + 3] = 255
                i += 4
            }
        }
    }

    // MARK: - Textures

    /// A grid-sized texture for the backdrop or the glow, one pixel per cell.
    private func makeGridTexture(blend: SDL_BlendMode, mod: UInt8) -> OpaquePointer? {
        guard let t = makeTexture(width: cols, height: rows, access: SDL_TEXTUREACCESS_STREAMING, scale: SDL_ScaleModeLinear) else {
            return nil
        }
        SDL_SetTextureBlendMode(t, blend)
        SDL_SetTextureColorMod(t, mod, mod, mod)
        return t
    }

    private func makeTexture(width: Int, height: Int, access: SDL_TextureAccess, scale: SDL_ScaleMode) -> OpaquePointer? {
        guard let t = SDL_CreateTexture(renderer, SDL_PIXELFORMAT_RGBA32.rawValue, Int32(access.rawValue),
                                        Int32(width), Int32(height))
        else { return nil }
        SDL_SetTextureScaleMode(t, scale)
        return t
    }

    private func upload(_ tex: OpaquePointer, _ bytes: [UInt8], pitch: Int32) {
        bytes.withUnsafeBytes { _ = SDL_UpdateTexture(tex, nil, $0.baseAddress, pitch) }
    }

    /// A glyph atlas of `ch` pixels tall with 96 cells of `cw` pixels: white
    /// glyphs whose alpha is their coverage, so the color comes from the vertices.
    private func makeAtlas(cw: Int, ch: Int) -> OpaquePointer? {
        // size the font so that one advance is one cell
        let points = Int32(max((Float(cw) / advanceRatio).rounded(), 1))
        guard let font = Self.openFont(points: points) else { return nil }
        defer { TTF_CloseFont(font) }
        TTF_SetFontHinting(font, TTF_HINTING_LIGHT)

        // the box of the glyphs is centered in the cell, as the Metal renderer does
        let ascent = Int(TTF_FontAscent(font))
        let descent = -Int(TTF_FontDescent(font))
        let baseline = ch - Int((Float(ch - (ascent + descent)) / 2 + Float(descent)).rounded())

        let w = cw * Self.glyphCount
        guard let surf = SDL_CreateRGBSurfaceWithFormat(0, Int32(w), Int32(ch), 32, SDL_PIXELFORMAT_RGBA32.rawValue)
        else { return nil }
        defer { SDL_FreeSurface(surf) }
        SDL_FillRect(surf, nil, 0)

        let white = SDL_Color(r: 255, g: 255, b: 255, a: 255)
        for i in 1..<95 {
            guard let glyph = TTF_RenderGlyph32_Blended(font, UInt32(32 + i), white) else { continue }
            // the glyph surface is as wide as its advance, with the pen at its left edge
            SDL_SetSurfaceBlendMode(glyph, SDL_BLENDMODE_NONE)
            var clip = SDL_Rect(x: Int32(i * cw), y: 0, w: Int32(cw), h: Int32(ch))
            var at = SDL_Rect(x: Int32(i * cw), y: Int32(baseline - ascent), w: 0, h: 0)
            SDL_SetClipRect(surf, &clip)
            SDL_UpperBlit(glyph, nil, surf, &at)
            SDL_SetClipRect(surf, nil)
            SDL_FreeSurface(glyph)
        }

        // RGBA32 bytes are R, G, B, A: make every pixel white, keeping the coverage
        SDL_LockSurface(surf)
        if let pixels = surf.pointee.pixels {
            let pitch = Int(surf.pointee.pitch)
            for y in 0..<ch {
                let row = pixels.advanced(by: y * pitch).assumingMemoryBound(to: UInt8.self)
                for x in 0..<w {
                    row[x * 4] = 255
                    row[x * 4 + 1] = 255
                    row[x * 4 + 2] = 255
                }
            }
        }
        SDL_UnlockSurface(surf)

        guard let tex = SDL_CreateTextureFromSurface(renderer, surf) else { return nil }
        SDL_SetTextureBlendMode(tex, SDL_BLENDMODE_BLEND)
        SDL_SetTextureScaleMode(tex, SDL_ScaleModeNearest)
        return tex
    }

    // MARK: - Geometry

    /// One quad showing glyph `glyph` of an atlas at (x, y), tinted by `color`.
    private func appendQuad(x: Int, y: Int, w: Int, h: Int, glyph: Int, color: SDL_Color) {
        let first = Int32(verts.count)
        let u0 = Float(glyph) / Float(Self.glyphCount), u1 = Float(glyph + 1) / Float(Self.glyphCount)
        let x0 = Float(x), x1 = Float(x + w), y0 = Float(y), y1 = Float(y + h)
        verts.append(SDL_Vertex(position: SDL_FPoint(x: x0, y: y0), color: color, tex_coord: SDL_FPoint(x: u0, y: 0)))
        verts.append(SDL_Vertex(position: SDL_FPoint(x: x1, y: y0), color: color, tex_coord: SDL_FPoint(x: u1, y: 0)))
        verts.append(SDL_Vertex(position: SDL_FPoint(x: x1, y: y1), color: color, tex_coord: SDL_FPoint(x: u1, y: 1)))
        verts.append(SDL_Vertex(position: SDL_FPoint(x: x0, y: y1), color: color, tex_coord: SDL_FPoint(x: u0, y: 1)))
        indices.append(contentsOf: [first, first + 1, first + 2, first, first + 2, first + 3])
    }

    private func flush(_ tex: OpaquePointer?) {
        guard let tex, !verts.isEmpty else { return }
        SDL_RenderGeometry(renderer, tex, verts, Int32(verts.count), indices, Int32(indices.count))
    }

    // MARK: - Helpers

    private func destroy(_ tex: inout OpaquePointer?) {
        if let t = tex { SDL_DestroyTexture(t) }
        tex = nil
    }

    private static func openFont(points: Int32) -> OpaquePointer? {
        for path in fontPaths {
            if let font = TTF_OpenFont(path, points) { return font }
        }
        return nil
    }

    @inline(__always) private static func byte(_ x: Float) -> UInt8 {
        UInt8(min(max(x, 0), 1) * 255 + 0.5)
    }

    private static func fail(_ message: String) {
        fputs("ascii-reef: \(message)\n", stderr)
    }
}
