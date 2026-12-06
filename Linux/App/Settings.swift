import Foundation

/// Which scene the saver shows: one of them every time, or either at random.
enum SceneChoice: String, Codable, CaseIterable {
    case reef, aquarium, forest, random
}

/// What one scene has of its own; the reef and the aquarium each keep theirs.
struct SceneOptions: Equatable {
    var fish: Bool
    var crab: Bool
    /// The lowest level the fish swims at, as a share of the highest:
    /// 0 lets it go all the way down, 1 keeps it at the top.
    var lowest: Float = 0
    /// The crab's legs drawn with an outline and a filling, not as strokes.
    var outline = false
    var fishCount = 1
    var crabCount = 1
    /// next to the size the scene gives them: -0.95...2
    var fishSize: Float = 0
    var crabSize: Float = 0
    /// How far those of a kind are from one another in something, either way: 0...0.5.
    /// Of a size and of what is given next to the usual that is a share of it; of the lowest level, of the way up.
    var fishSpread: Float = 0
    var lowestSpread: Float = 0
    var crabSpread: Float = 0
    var tentaclesSpread: Float = 0
    var armsSpread: Float = 0
    var weightSpread: Float = 0
    var jelly = false
    var jellyCount = 1
    var jellySize: Float = 0
    var jellySpread: Float = 0
    /// how long the jellyfish's tentacles are next to the usual: -0.9...3
    var tentacles: Float = 0
    /// how large the arms round its mouth are next to the usual: -0.9...2
    var arms: Float = 0
    /// how much heavier than the water it is next to the usual: -0.8...1
    var weight: Float = 0
    /// what stands or grows there that is left out
    var hidden: Set<Scenery> = []

    func apply(to scene: ReefScene) {
        scene.lowest = lowest
        scene.showFish = fish
        scene.showCrab = crab
        for c in scene.crabs { c.outlinedLegs = outline }
        scene.fishCount = fishCount
        scene.crabCount = crabCount
        scene.lowestSpread = lowestSpread
        scene.showJelly = jelly
        scene.jellyCount = jellyCount
        // these rebuild what they size
        if scene.fishScale != 1 + fishSize { scene.fishScale = 1 + fishSize }
        if scene.fishSpread != fishSpread { scene.fishSpread = fishSpread }
        if scene.crabScale != 1 + crabSize { scene.crabScale = 1 + crabSize }
        if scene.crabSpread != crabSpread { scene.crabSpread = crabSpread }
        if scene.jellyScale != 1 + jellySize { scene.jellyScale = 1 + jellySize }
        if scene.jellySpread != jellySpread { scene.jellySpread = jellySpread }
        if scene.tentacles != 1 + tentacles { scene.tentacles = 1 + tentacles }
        if scene.tentaclesSpread != tentaclesSpread { scene.tentaclesSpread = tentaclesSpread }
        if scene.mouthArms != 1 + arms { scene.mouthArms = 1 + arms }
        if scene.mouthArmsSpread != armsSpread { scene.mouthArmsSpread = armsSpread }
        if scene.jellyWeight != 1 + weight { scene.jellyWeight = 1 + weight }
        if scene.jellyWeightSpread != weightSpread { scene.jellyWeightSpread = weightSpread }
    }
}

/// The settings read from `${XDG_CONFIG_HOME:-$HOME/.config}/ascii-reef/settings.json`.
/// Edited by hand; nothing writes it.
struct AppSettings {
    var music = true
    var volume: Float = 0.6
    var hud = true
    var scene = SceneChoice.random
    /// What `random` draws from.
    var randomScenes: [SceneKind] = [.reef, .aquarium, .forest]
    /// The size of the characters, as a share of the default: smaller
    /// characters make a finer grid, with more columns and rows.
    var charSize: Float = 1
    var fps = 30
    var reef = SceneOptions(fish: true, crab: true, jelly: true)
    var aquarium = SceneOptions(fish: false, crab: true)
    var forest = SceneOptions(fish: false, crab: false, jelly: true, jellyCount: 3, jellySpread: 0.25)

    /// Where the settings file is.
    static var path: String {
        let env = ProcessInfo.processInfo.environment
        let config = env["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? (NSHomeDirectory() + "/.config")
        return config + "/ascii-reef/settings.json"
    }

    /// Defaults for a missing file. A file that cannot be read or is invalid
    /// gets one line on stderr and the defaults; keys left out keep theirs.
    static func load() -> AppSettings {
        let file = path
        guard FileManager.default.fileExists(atPath: file) else { return AppSettings() }
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: file))
            let patch = try JSONDecoder().decode(Patch.self, from: data)
            var settings = AppSettings()
            settings.apply(patch)
            return settings
        } catch {
            settingsLog("settings.json: \(settingsReason(error)), using defaults")
            return AppSettings()
        }
    }

    /// The options of one scene; the sketch scenes use the reef's.
    func options(for kind: SceneKind) -> SceneOptions {
        switch kind {
        case .aquarium: return aquarium
        case .forest: return forest
        default: return reef
        }
    }

    private mutating func apply(_ p: Patch) {
        if let v = p.music { music = v }
        if let v = p.volume { volume = settingsClamp(v, 0...1) }
        if let v = p.hud { hud = v }
        if let v = p.scene, let choice = SceneChoice(rawValue: v) { scene = choice }
        if let v = p.randomScenes {
            let kinds = v.compactMap(SceneKind.init).filter { [.reef, .aquarium, .forest].contains($0) }
            if !kinds.isEmpty { randomScenes = kinds }
        }
        if let v = p.charSize { charSize = settingsClamp(v, 0.25...2) }
        if let v = p.fps { fps = v >= 45 ? 60 : 30 }
        if let v = p.reef { reef.overlay(v) }
        if let v = p.aquarium { aquarium.overlay(v) }
        if let v = p.forest { forest.overlay(v) }
    }
}

/// The top level of the file. Every key is optional.
private struct Patch: Decodable {
    var music: Bool?
    var volume: Float?
    var hud: Bool?
    var scene: String?
    var randomScenes: [String]?
    var charSize: Float?
    var fps: Int?
    var reef: ScenePatch?
    var aquarium: ScenePatch?
    var forest: ScenePatch?
}

/// One scene's object in the file. Every key is optional.
private struct ScenePatch: Decodable {
    var fish: Bool?
    var crab: Bool?
    var outline: Bool?
    var lowest: Float?
    var fishCount: Int?
    var crabCount: Int?
    var fishSize: Float?
    var crabSize: Float?
    var fishSpread: Float?
    var lowestSpread: Float?
    var crabSpread: Float?
    var jelly: Bool?
    var jellyCount: Int?
    var jellySize: Float?
    var jellySpread: Float?
    var tentacles: Float?
    var tentaclesSpread: Float?
    var arms: Float?
    var armsSpread: Float?
    var weight: Float?
    var weightSpread: Float?
    var hidden: [String]?
}

/// Clamps `value` into `range`, as the file's values are kept in range.
private func settingsClamp<T: Comparable>(_ value: T, _ range: ClosedRange<T>) -> T {
    min(max(value, range.lowerBound), range.upperBound)
}

private func settingsLog(_ message: String) {
    FileHandle.standardError.write(Data("ascii-reef: \(message)\n".utf8))
}

/// The coding path and the description of what was wrong, for the message.
private func settingsReason(_ error: Error) -> String {
    guard let decoding = error as? DecodingError else { return error.localizedDescription }
    let context: DecodingError.Context
    switch decoding {
    case .typeMismatch(_, let c), .valueNotFound(_, let c), .keyNotFound(_, let c), .dataCorrupted(let c):
        context = c
    @unknown default:
        return "\(decoding)"
    }
    let path = context.codingPath.map(\.stringValue).joined(separator: ".")
    return path.isEmpty ? context.debugDescription : "\(path): \(context.debugDescription)"
}

fileprivate extension SceneOptions {
    /// Whatever the file has a value for replaces what is here, within its range.
    mutating func overlay(_ p: ScenePatch) {
        if let v = p.fish { fish = v }
        if let v = p.crab { crab = v }
        if let v = p.outline { outline = v }
        if let v = p.lowest { lowest = settingsClamp(v, 0...1) }
        if let v = p.fishCount { fishCount = settingsClamp(v, 1...5) }
        if let v = p.crabCount { crabCount = settingsClamp(v, 1...5) }
        if let v = p.fishSize { fishSize = settingsClamp(v, -0.95...2) }
        if let v = p.crabSize { crabSize = settingsClamp(v, -0.95...2) }
        if let v = p.fishSpread { fishSpread = settingsClamp(v, 0...0.5) }
        if let v = p.lowestSpread { lowestSpread = settingsClamp(v, 0...0.5) }
        if let v = p.crabSpread { crabSpread = settingsClamp(v, 0...0.5) }
        if let v = p.tentaclesSpread { tentaclesSpread = settingsClamp(v, 0...0.5) }
        if let v = p.armsSpread { armsSpread = settingsClamp(v, 0...0.5) }
        if let v = p.weightSpread { weightSpread = settingsClamp(v, 0...0.5) }
        if let v = p.jelly { jelly = v }
        if let v = p.jellyCount { jellyCount = settingsClamp(v, 1...5) }
        if let v = p.jellySize { jellySize = settingsClamp(v, -0.95...2) }
        if let v = p.jellySpread { jellySpread = settingsClamp(v, 0...0.5) }
        if let v = p.tentacles { tentacles = settingsClamp(v, -0.9...3) }
        if let v = p.arms { arms = settingsClamp(v, -0.9...2) }
        if let v = p.weight { weight = settingsClamp(v, -0.8...1) }
        if let v = p.hidden { hidden = Set(v.compactMap(Scenery.init)) }
    }
}
