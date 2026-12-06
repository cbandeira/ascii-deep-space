import Foundation

/// The ambient loop, played by the mpv command line player.
///
/// Call `start` from the main thread: with setpriv's --pdeathsig, mpv is
/// sent TERM when the thread that spawned it exits, not when the process does.
final class Music {
    private var process: Process?

    /// Starts looping the file at `volume` (0…1). Does nothing (prints one line to stderr) if mpv or the file is missing.
    func start(path: String, volume: Float) {
        stop()
        guard let mpv = executable("mpv") else {
            musicLog("mpv not found on PATH, no music")
            return
        }
        guard FileManager.default.fileExists(atPath: path) else {
            musicLog("music file not found: \(path)")
            return
        }
        let level = Int(max(0, min(1, volume)) * 100)
        var args = ["--no-video", "--no-terminal", "--really-quiet", "--loop-file=inf",
                    "--volume=\(level)", "--audio-display=no", path]
        let p = Process()
        // setpriv execs what follows "--", so the PID is still mpv's
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/setpriv") {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/setpriv")
            args = ["--pdeathsig", "TERM", "--", mpv] + args
        } else {
            p.executableURL = URL(fileURLWithPath: mpv)
        }
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            process = p
        } catch {
            musicLog("cannot start mpv: \(error.localizedDescription)")
        }
    }

    /// Stops it. Safe to call twice; also called from deinit.
    func stop() {
        guard let p = process else { return }
        process = nil
        guard p.isRunning else { return }
        p.terminate()
        let deadline = Date().addingTimeInterval(0.5)
        while p.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    deinit { stop() }

    /// The first executable called `name` on PATH.
    private func executable(_ name: String) -> String? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in path.split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }
}

private func musicLog(_ message: String) {
    FileHandle.standardError.write(Data("ascii-reef: \(message)\n".utf8))
}
