import Foundation

/// Which scene the saver shows: one of them every time, or one drawn at random.
enum SceneChoice: String, CaseIterable {
    case ringed, solar, nebula, blackhole, deepspace, binary, random
}

/// What the user can change, from ~/.config/ascii-deep-space/settings.json.
/// Every key in the file is optional; keys left out keep these defaults.
struct AppSettings {
    var music = true
    /// lock the session when the fullscreen saver ends
    var lockOnExit = false
    var volume: Float = 0.6
    var hud = false
    var scene = SceneChoice.random
    /// What `random` draws from.
    var randomScenes: [SpaceKind] = SpaceKind.allCases
    /// The size of the characters, as a share of the default: smaller
    /// characters make a finer grid, with more columns and rows.
    var charSize: Float = 1
    var fps = 30
    var ringed = RingedOptions()
    var solar = SolarOptions()
    var nebula = NebulaOptions()
    var blackhole = BlackHoleOptions()
    var deepspace = DeepSpaceOptions()
    var binary = BinaryOptions()

    static var path: String {
        let env = ProcessInfo.processInfo.environment
        let config = env["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? (NSHomeDirectory() + "/.config")
        return config + "/ascii-deep-space/settings.json"
    }

    /// Defaults for a missing file. A file that cannot be read gets one line on stderr and the defaults.
    static func load() -> AppSettings {
        var settings = AppSettings()
        guard FileManager.default.fileExists(atPath: path) else { return settings }
        do {
            let patch = try JSONDecoder().decode(Patch.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            settings.apply(patch)
        } catch {
            FileHandle.standardError.write(Data("ascii-deep-space: settings.json: \(error.localizedDescription), using defaults\n".utf8))
        }
        return settings
    }

    private mutating func apply(_ p: Patch) {
        if let v = p.music { music = v }
        if let v = p.lockOnExit { lockOnExit = v }
        if let v = p.volume { volume = clampf(v, 0, 1) }
        if let v = p.hud { hud = v }
        if let v = p.scene, let c = SceneChoice(rawValue: v) { scene = c }
        if let v = p.randomScenes {
            let kinds = v.compactMap(SpaceKind.init)
            if !kinds.isEmpty { randomScenes = kinds }
        }
        if let v = p.charSize { charSize = clampf(v, 0.25, 2) }
        if let v = p.fps { fps = v >= 45 ? 60 : 30 }
        if let r = p.ringed {
            if let v = r.moons { ringed.moons = min(max(v, 0), 3) }
            if let v = r.meteors { ringed.meteors = v }
            if let v = r.astronaut { ringed.astronaut = v }
            if let v = r.dust { ringed.dust = v }
            if let v = r.nebula { ringed.nebula = clampf(v, 0, 2) }
        }
        if let s = p.solar {
            if let v = s.belt { solar.belt = v }
            if let v = s.comet { solar.comet = v }
            if let v = s.meteors { solar.meteors = v }
            if let v = s.astronaut { solar.astronaut = v }
            if let v = s.dust { solar.dust = v }
            if let v = s.nebula { solar.nebula = clampf(v, 0, 2) }
        }
        if let n = p.nebula {
            if let v = n.meteors { nebula.meteors = v }
            if let v = n.astronaut { nebula.astronaut = v }
            if let v = n.dust { nebula.dust = v }
        }
        if let b = p.blackhole {
            if let v = b.meteors { blackhole.meteors = v }
            if let v = b.astronaut { blackhole.astronaut = v }
            if let v = b.dust { blackhole.dust = v }
        }
        if let d = p.deepspace {
            if let v = d.galaxies { deepspace.galaxies = v }
            if let v = d.gas { deepspace.gas = v }
            if let v = d.encounters { deepspace.encounters = v }
            if let v = d.astronaut { deepspace.astronaut = v }
        }
        if let b = p.binary {
            if let v = b.ring { binary.ring = v }
            if let v = b.planet { binary.planet = v }
            if let v = b.meteors { binary.meteors = v }
            if let v = b.astronaut { binary.astronaut = v }
            if let v = b.nebula { binary.nebula = clampf(v, 0, 2) }
        }
    }

    private struct Patch: Decodable {
        var music: Bool?
        var lockOnExit: Bool?
        var volume: Float?
        var hud: Bool?
        var scene: String?
        var randomScenes: [String]?
        var charSize: Float?
        var fps: Int?
        var ringed: RingedPatch?
        var solar: SolarPatch?
        var nebula: ExtrasPatch?
        var blackhole: ExtrasPatch?
        var deepspace: DeepPatch?
        var binary: BinaryPatch?
    }

    private struct RingedPatch: Decodable {
        var moons: Int?
        var meteors: Bool?
        var astronaut: Bool?
        var dust: Bool?
        var nebula: Float?
    }

    private struct SolarPatch: Decodable {
        var belt: Bool?
        var comet: Bool?
        var meteors: Bool?
        var astronaut: Bool?
        var dust: Bool?
        var nebula: Float?
    }

    /// meteors, astronaut and dust: the nebula and the black hole have only these
    private struct ExtrasPatch: Decodable {
        var meteors: Bool?
        var astronaut: Bool?
        var dust: Bool?
    }

    private struct DeepPatch: Decodable {
        var galaxies: Bool?
        var gas: Bool?
        var encounters: Bool?
        var astronaut: Bool?
    }

    private struct BinaryPatch: Decodable {
        var ring: Bool?
        var planet: Bool?
        var meteors: Bool?
        var astronaut: Bool?
        var nebula: Float?
    }
}
