import Foundation

/// Unreal Engine 5 games play their menu backgrounds, cutscenes and sometimes whole characters as
/// H.264 video. On a Mac the picture can come back empty (pink, black or invisible). Players report
/// that telling the engine's video player (Electra) to use its older output path gets the frames
/// through. The setting lives in the game's own `Engine.ini`.
public enum UnrealVideo {
    /// The two settings reported to fix empty video frames.
    public static let settings: [(key: String, value: String)] = [
        ("Electra.Win.H264UseOldOutputPath", "1"),
        ("Electra.Win.H265UseOldOutputPath", "1"),
    ]

    static let section = "[SystemSettings]"

    /// Adds (or corrects) the settings in an existing `Engine.ini`, keeping everything else.
    public static func merged(_ existing: String?) -> String {
        var lines = (existing ?? "").components(separatedBy: "\n")
        while lines.last == "" || lines.last == "\r" { lines.removeLast() }
        let keys = settings.map(\.key)

        func isKey(_ line: String) -> String? {
            let name = line.split(separator: "=", maxSplits: 1).first
                .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return keys.first { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
        // Drop old copies of our keys wherever they are, then put them under [SystemSettings].
        lines.removeAll { isKey($0) != nil }

        let wanted = settings.map { "\($0.key)=\($0.value)" }
        if let index = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(section) == .orderedSame
        }) {
            lines.insert(contentsOf: wanted, at: index + 1)
        } else {
            if !lines.isEmpty { lines.append("") }
            lines.append(section)
            lines.append(contentsOf: wanted)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The same text with the settings taken out; nil when nothing else is left.
    public static func removed(from existing: String) -> String? {
        let keys = settings.map { $0.key.lowercased() }
        var lines = existing.components(separatedBy: "\n").filter { line in
            let name = line.split(separator: "=", maxSplits: 1).first
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
            return !keys.contains(name)
        }
        // A section header with nothing under it goes too.
        var index = 0
        while index < lines.count {
            if lines[index].trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(section) == .orderedSame {
                let next = lines[(index + 1)...].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                if next == nil || next!.trimmingCharacters(in: .whitespaces).hasPrefix("[") {
                    lines.remove(at: index)
                    continue
                }
            }
            index += 1
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text + "\n"
    }

    /// Names of Unreal projects inside a game folder: a folder holding `Binaries/Win64/*-Shipping.exe`.
    public static func projectNames(inGameFolder folder: URL?) -> [String] {
        guard let folder else { return [] }
        let fm = FileManager.default
        let children = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return children.compactMap { child -> String? in
            let win64 = child.appendingPathComponent("Binaries/Win64", isDirectory: true)
            let files = (try? fm.contentsOfDirectory(atPath: win64.path)) ?? []
            return files.contains { $0.lowercased().hasSuffix("-shipping.exe") } ? child.lastPathComponent : nil
        }.sorted()
    }

    /// Every place the game may read its `Engine.ini` from: next to the game and in the Windows
    /// user's local app data inside the bottle.
    public static func configFolders(gameFolder: URL?, projects: [String], prefix: URL) -> [URL] {
        let fm = FileManager.default
        var folders: [URL] = []
        for name in projects {
            if let gameFolder {
                folders.append(gameFolder.appendingPathComponent("\(name)/Saved/Config/Windows", isDirectory: true))
            }
            let users = prefix.appendingPathComponent("drive_c/users", isDirectory: true)
            let names = ((try? fm.contentsOfDirectory(atPath: users.path)) ?? [])
                .filter { $0 != "Public" && !$0.hasPrefix(".") }
            for user in names.sorted() {
                folders.append(users.appendingPathComponent("\(user)/AppData/Local/\(name)/Saved/Config/Windows", isDirectory: true))
            }
        }
        return folders
    }

    public enum Failure: Error, Equatable { case noProject }

    /// Writes the settings into every `Engine.ini` location and makes each file read-only, because
    /// Unreal deletes an `Engine.ini` it didn't create. Returns the files written.
    @discardableResult
    public static func apply(gameFolder: URL?, projects: [String]? = nil, prefix: URL) throws -> [URL] {
        let names = projects ?? projectNames(inGameFolder: gameFolder)
        guard !names.isEmpty else { throw Failure.noProject }
        let fm = FileManager.default
        var written: [URL] = []
        for folder in configFolders(gameFolder: gameFolder, projects: names, prefix: prefix) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("Engine.ini")
            let current = try? String(contentsOf: file, encoding: .utf8)
            if fm.fileExists(atPath: file.path) {
                try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            }
            try merged(current).write(to: file, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
            written.append(file)
        }
        return written
    }

    /// Takes the settings back out of the files `apply` wrote.
    @discardableResult
    public static func revert(gameFolder: URL?, projects: [String]? = nil, prefix: URL) -> [URL] {
        let names = projects ?? projectNames(inGameFolder: gameFolder)
        let fm = FileManager.default
        var changed: [URL] = []
        for folder in configFolders(gameFolder: gameFolder, projects: names, prefix: prefix) {
            let file = folder.appendingPathComponent("Engine.ini")
            guard let current = try? String(contentsOf: file, encoding: .utf8) else { continue }
            try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            if let rest = removed(from: current) {
                try? rest.write(to: file, atomically: true, encoding: .utf8)
            } else {
                try? fm.removeItem(at: file)
            }
            changed.append(file)
        }
        return changed
    }
}
