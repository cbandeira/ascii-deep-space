// ASCII Deep Space: a scene of space drawn in text characters, in an SDL2 window.
// Fullscreen by default, and gone at the first key, click or move of the mouse.
import CSDL2
import Foundation

// MARK: arguments

let usage = """
    usage: ascii-deep-space [--scene ringed|solar|nebula|blackhole|deepspace|binary|random] [--window] [--no-music]
                            [--text] [--frame FILE.bmp] [--size WxH]

      --scene     the scene to show (default: from settings.json, else random)
      --window    a window that stays until it is closed (Esc or q), not fullscreen
      --no-music  no ambient loop
      --text      print one frame as plain text and exit
      --frame     render one frame offscreen to a BMP and exit (--size, default 1920x1080)
      --seed      a fixed seed, for the same scene every run
      --at        how many seconds into the scene --text and --frame look (default 2)

    Settings: ~/.config/ascii-deep-space/settings.json
    """

var askedScene: SceneChoice?
var windowed = false
var noMusic = false
var textOnly = false
var framePath: String?
var frameSize = (w: 1920, h: 1080)
/// how far into the scene --text and --frame look
var seconds: Float = 2
/// the same universe every run, to compare frames
var fixedSeed: UInt64?
/// frames to time offscreen with --frame
var benchFrames = 0

/// The command line. With the Swift runtime linked statically (as Linux/build-deb.sh builds it)
/// and libSDL2 being sdl2-compat (Ubuntu 26.04 and later), CommandLine.arguments comes back empty,
/// so fall back to what the kernel kept: /proc/self/cmdline, NUL-separated.
let arguments: [String] = {
    if !CommandLine.arguments.isEmpty { return CommandLine.arguments }
    guard var bytes = FileManager.default.contents(atPath: "/proc/self/cmdline").map(Array.init),
          !bytes.isEmpty
    else { return [] }
    if bytes.last == 0 { bytes.removeLast() }
    return bytes.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
}()

var argv = arguments.dropFirst().makeIterator()
while let a = argv.next() {
    switch a {
    case "--scene":
        guard let v = argv.next(), let c = SceneChoice(rawValue: v) else { fail("--scene takes \(SceneChoice.allCases.map(\.rawValue).joined(separator: ", "))") }
        askedScene = c
    case "--window": windowed = true
    case "--no-music": noMusic = true
    case "--text": textOnly = true
    case "--frame":
        guard let v = argv.next() else { fail("--frame takes a file name") }
        framePath = v
    case "--size":
        let p = argv.next()?.split(separator: "x").compactMap { Int($0) } ?? []
        guard p.count == 2, p[0] >= 64, p[1] >= 64 else { fail("--size takes WIDTHxHEIGHT") }
        frameSize = (p[0], p[1])
    case "--bench":
        guard let v = argv.next().flatMap(Int.init), v > 0 else { fail("--bench takes a number of frames") }
        benchFrames = v
    case "--seed":
        guard let v = argv.next().flatMap(UInt64.init) else { fail("--seed takes a number") }
        fixedSeed = v
    case "--at":
        guard let v = argv.next().flatMap(Float.init), v >= 0 else { fail("--at takes seconds") }
        seconds = v
    case "-h", "--help":
        print(usage)
        exit(0)
    default: fail("unknown argument \(a)\n\n\(usage)")
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("ascii-deep-space: \(message)\n".utf8))
    exit(1)
}

func sdlFail(_ what: String) -> Never { fail("\(what): \(String(cString: SDL_GetError()))") }

let settings = AppSettings.load()
let kind: SpaceKind = {
    switch askedScene ?? settings.scene {
    case .ringed: return .ringed
    case .solar: return .solar
    case .nebula: return .nebula
    case .blackhole: return .blackhole
    case .deepspace: return .deepspace
    case .binary: return .binary
    case .random: return settings.randomScenes.randomElement() ?? .ringed
    }
}()

func newScene(cols: Int, rows: Int, cellAspect: Float, density: Float) -> SpaceScene {
    let scene = SpaceScene(cols: cols, rows: rows, cellAspect: cellAspect,
                           seed: fixedSeed ?? UInt64.random(in: 1...UInt64.max >> 1), kind: kind, density: density,
                           options: settings.ringed, solar: settings.solar, nebula: settings.nebula,
                           blackhole: settings.blackhole, deepspace: settings.deepspace,
                           binary: settings.binary)
    scene.showHUD = settings.hud
    return scene
}

// MARK: one frame, without a screen

if textOnly {
    let scene = newScene(cols: 160, rows: 50, cellAspect: 2, density: 1)
    scene.showHUD = false
    var left = seconds
    while left > 0 { scene.advance(min(left, 0.1)); left -= 0.1 }
    scene.render()
    print(scene.text(), terminator: "")
    exit(0)
}

if let path = framePath {
    guard let surface = SDL_CreateRGBSurfaceWithFormat(0, Int32(frameSize.w), Int32(frameSize.h), 32,
                                                       SDL_PIXELFORMAT_RGBA32.rawValue),
          let soft = SDL_CreateSoftwareRenderer(surface)
    else { sdlFail("offscreen surface") }
    guard let renderer = SDLRenderer(renderer: soft) else { fail("could not set up the renderer") }
    renderer.layout(pixelWidth: frameSize.w, pixelHeight: frameSize.h, scale: 1, charSize: settings.charSize)
    let scene = newScene(cols: renderer.cols, rows: renderer.rows, cellAspect: renderer.cellAspect, density: renderer.density)
    var left = seconds
    while left > 0 { scene.advance(min(left, 0.1)); left -= 0.1 }
    scene.render()
    renderer.draw(scene: scene)
    SDL_RenderPresent(soft)
    if benchFrames > 0 {
        var sim = 0.0, draw = 0.0
        for _ in 0..<benchFrames {
            let t0 = Date()
            scene.advance(1 / 30)
            scene.render()
            let t1 = Date()
            renderer.draw(scene: scene)
            sim += t1.timeIntervalSince(t0)
            draw += Date().timeIntervalSince(t1)
        }
        let n = Double(benchFrames)
        print(String(format: "scene %.2f ms/frame, software draw %.2f ms/frame", sim / n * 1000, draw / n * 1000))
    }
    guard SDL_SaveBMP_RW(surface, SDL_RWFromFile(path, "wb"), 1) == 0 else { sdlFail("writing \(path)") }
    print("\(kind.rawValue): \(renderer.cols)x\(renderer.rows) cells -> \(path)")
    exit(0)
}

// MARK: the window

SDL_SetHint(SDL_HINT_VIDEODRIVER, "wayland,x11")
// let GNOME blank and lock the screen as it would without us
SDL_SetHint(SDL_HINT_VIDEO_ALLOW_SCREENSAVER, "1")
SDL_SetHint(SDL_HINT_APP_NAME, "ASCII Deep Space")
guard SDL_Init(SDL_INIT_VIDEO) == 0 else { sdlFail("SDL_Init") }

let windowFlags = (windowed ? SDL_WINDOW_RESIZABLE.rawValue : SDL_WINDOW_FULLSCREEN_DESKTOP.rawValue)
    | SDL_WINDOW_ALLOW_HIGHDPI.rawValue
let anywhere = Int32(bitPattern: 0x1FFF_0000)  // SDL_WINDOWPOS_UNDEFINED
guard let window = SDL_CreateWindow("ASCII Deep Space", anywhere, anywhere, 1280, 720, windowFlags) else { sdlFail("SDL_CreateWindow") }
guard let sdl = SDL_CreateRenderer(window, -1, SDL_RENDERER_ACCELERATED.rawValue | SDL_RENDERER_PRESENTVSYNC.rawValue)
    ?? SDL_CreateRenderer(window, -1, 0)
else { sdlFail("SDL_CreateRenderer") }
guard let renderer = SDLRenderer(renderer: sdl) else { fail("could not set up the renderer") }
if !windowed { SDL_ShowCursor(SDL_DISABLE) }

let music = Music()
if settings.music && !noMusic {
    let data = ProcessInfo.processInfo.environment["ASCII_DEEP_SPACE_DATA"]
        ?? "\(NSHomeDirectory())/.local/share/ascii-deep-space"
    let here = URL(fileURLWithPath: arguments.first ?? "/proc/self/exe").resolvingSymlinksInPath()
        .deletingLastPathComponent().appendingPathComponent("../../Resources").path
    // the per-user install, the Debian package, then the source tree
    let places = ["\(data)/ambient.m4a", "/usr/share/ascii-deep-space/ambient.m4a", "\(here)/ambient.m4a"]
    if let path = places.first(where: FileManager.default.fileExists) {
        music.start(path: path, volume: settings.volume)
    }
}

var scene: SpaceScene?
/// Lays the grid out for the window as it is now; a new scene when the grid changed.
func fit() {
    var pw: Int32 = 0, ph: Int32 = 0, ww: Int32 = 0, wh: Int32 = 0
    SDL_GetRendererOutputSize(sdl, &pw, &ph)
    SDL_GetWindowSize(window, &ww, &wh)
    let scale = ww > 0 ? Float(pw) / Float(ww) : 1
    let changed = renderer.layout(pixelWidth: Int(pw), pixelHeight: Int(ph), scale: scale, charSize: settings.charSize)
    if changed || scene == nil || scene?.cols != renderer.cols || scene?.rows != renderer.rows {
        scene = newScene(cols: renderer.cols, rows: renderer.rows, cellAspect: renderer.cellAspect, density: renderer.density)
    }
}
fit()

let started = SDL_GetTicks64()
let freq = Double(SDL_GetPerformanceFrequency())
var last = SDL_GetPerformanceCounter()
let budget = 1 / Double(settings.fps)
var fps: Double = 0
var moved: Int32 = 0
var running = true
var event = SDL_Event()

while running {
    let began = SDL_GetPerformanceCounter()
    while SDL_PollEvent(&event) != 0 {
        // the first moments after the window comes up bring events of its own
        let settled = SDL_GetTicks64() - started > 1000
        switch SDL_EventType(event.type) {
        case SDL_QUIT:
            running = false
        case SDL_KEYDOWN:
            let key = event.key.keysym.sym
            if !windowed || key == SDLK_ESCAPE.rawValue || key == SDLK_q.rawValue { running = false }
        case SDL_MOUSEBUTTONDOWN, SDL_FINGERDOWN:
            if !windowed && settled { running = false }
        case SDL_MOUSEMOTION:
            guard !windowed && settled else { break }
            moved += abs(event.motion.xrel) + abs(event.motion.yrel)
            if moved > 12 { running = false }
        case SDL_WINDOWEVENT:
            let e = SDL_WindowEventID(UInt32(event.window.event))
            if e == SDL_WINDOWEVENT_SIZE_CHANGED { fit() }
        default:
            break
        }
    }
    guard running else { break }

    let now = SDL_GetPerformanceCounter()
    let dt = Double(now - last) / freq
    last = now
    if dt > 0 { fps = fps == 0 ? 1 / dt : fps + (1 / dt - fps) * 0.05 }
    // now and then a new scene on a very long run, before its clock loses precision
    if let s = scene, s.time > 6 * 3600 { scene = nil; fit() }
    guard let scene = scene else { continue }
    scene.fps = Float(fps)
    scene.advance(Float(dt))
    scene.render()
    SDL_RenderClear(sdl)
    renderer.draw(scene: scene)
    SDL_RenderPresent(sdl)

    // at 30 fps every other refresh of a 60 Hz screen is left out
    let took = Double(SDL_GetPerformanceCounter() - began) / freq
    if took < budget - 0.004 { SDL_Delay(UInt32((budget - took - 0.002) * 1000)) }
}

music.stop()
// before the window goes, so that the desktop is never on view
if settings.lockOnExit && !windowed { lockScreen() }
SDL_DestroyRenderer(sdl)
SDL_DestroyWindow(window)
SDL_Quit()
