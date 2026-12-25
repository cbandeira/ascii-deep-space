import Foundation

/// Locks the GNOME session over D-Bus. Returns once the lock screen covers the desktop, so
/// that the caller can close its window without showing it.
///
/// The shell extension of this project puts the password prompt up at once. Without it,
/// GNOME's own lock does the job, but turns the monitor off for a moment.
func lockScreen() {
    if gdbus("org.gnome.Shell", "/io/github/cbandeira/AsciiDeepSpace",
             "io.github.cbandeira.AsciiDeepSpace.Lock")?.contains("true") == true { return }
    if gdbus("org.gnome.ScreenSaver", "/org/gnome/ScreenSaver", "org.gnome.ScreenSaver.Lock") == nil {
        FileHandle.standardError.write(Data("ascii-deep-space: could not lock the screen\n".utf8))
    }
}

/// The output of a D-Bus method call, nil when it fails.
private func gdbus(_ dest: String, _ path: String, _ method: String) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/gdbus")
    p.arguments = ["call", "--session", "--timeout", "2", "--dest", dest, "--object-path", path, "--method", method]
    let out = Pipe()
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
}
