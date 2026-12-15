import Foundation

/// Steam's window draws black on Wine for Mac. This puts a small wrapper (SteamWrapper/steamwebhelper.c)
/// in front of Steam's web-view program so it draws without a separate GPU process. Opt-in and reversible.
public enum SteamFix {
    public enum State: Equatable, Sendable { case noSteam, notApplied, applied }

    static let marker = "DECANTER-STEAM-WRAPPER"
    private static let helper = "steamwebhelper.exe"
    private static let original = "steamwebhelper_real.exe"

    static func cefFolder(in prefix: URL) -> URL? {
        WindowsPath.resolve(#"C:\Program Files (x86)\Steam\bin\cef"#, prefix: prefix)
    }

    private static func helperFolders(in prefix: URL) -> [URL] {
        guard let cef = cefFolder(in: prefix) else { return [] }
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: cef.path)) ?? []).sorted()
            .map { cef.appendingPathComponent($0, isDirectory: true) }
            .filter { fm.fileExists(atPath: $0.appendingPathComponent(helper).path)
                || fm.fileExists(atPath: $0.appendingPathComponent(original).path) }
    }

    static func isWrapper(_ file: URL) -> Bool {
        // Valve's file is several megabytes; don't read it just to rule it out.
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int ?? 0
        guard size > 0, size < 1_000_000, let data = try? Data(contentsOf: file) else { return false }
        return data.range(of: Data(marker.utf8)) != nil
    }

    public static func state(in prefix: URL) -> State {
        let folders = helperFolders(in: prefix)
        if folders.isEmpty { return .noSteam }
        return folders.allSatisfy { isWrapper($0.appendingPathComponent(helper)) } ? .applied : .notApplied
    }

    /// Safe to repeat. Steam updates put its own file back, so this runs again before each launch.
    public static func apply(in prefix: URL) throws {
        let fm = FileManager.default
        for folder in helperFolders(in: prefix) {
            let exe = folder.appendingPathComponent(helper)
            let real = folder.appendingPathComponent(original)
            if isWrapper(exe) {
                if try Data(contentsOf: exe) != SteamWrapperData.exe { try SteamWrapperData.exe.write(to: exe, options: .atomic) }
                continue
            }
            if fm.fileExists(atPath: exe.path) {
                // A new file from Steam replaces whatever was set aside before.
                if fm.fileExists(atPath: real.path) { try fm.removeItem(at: real) }
                try fm.moveItem(at: exe, to: real)
            }
            do {
                try SteamWrapperData.exe.write(to: exe, options: .atomic)
            } catch {
                try? fm.moveItem(at: real, to: exe)
                throw error
            }
        }
    }

    public static func remove(from prefix: URL) throws {
        let fm = FileManager.default
        for folder in helperFolders(in: prefix) {
            let exe = folder.appendingPathComponent(helper)
            let real = folder.appendingPathComponent(original)
            guard fm.fileExists(atPath: real.path) else { continue }
            if isWrapper(exe) {
                try fm.removeItem(at: exe)
                try fm.moveItem(at: real, to: exe)
            } else if fm.fileExists(atPath: exe.path) {
                try fm.removeItem(at: real)        // Steam already restored its file; this is a leftover.
            } else {
                try fm.moveItem(at: real, to: exe)
            }
        }
    }

    /// The same repair for a Mac shortcut, which runs without the app.
    static func shellLines(prefix: URL, wrapper: URL) -> [String] {
        let cef = (cefFolder(in: prefix) ?? prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam/bin/cef")).path
        return [
            "for d in \(Shell.quote(cef))/*/; do",
            "  f=\"${d}\(helper)\"",
            "  if [ -f \"$f\" ] && ! grep -q \(marker) \"$f\"; then",
            "    mv -f \"$f\" \"${d}\(original)\" && cp \(Shell.quote(wrapper.path)) \"$f\"",
            "  fi",
            "done",
        ]
    }
}
