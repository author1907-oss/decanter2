import Foundation

/// Something the user can launch from a bottle's grid.
public struct Program: Identifiable, Hashable, Sendable {
    /// Path relative to the prefix (or absolute when outside it). Stable across launches.
    public let id: String
    public let name: String
    /// What gets opened: a .lnk, .exe, .msi or .bat.
    public let file: URL
    /// The executable behind a shortcut, if known.
    public let target: URL?
    public let iconFile: URL?
    public let iconIndex: Int
    public let isPinned: Bool
    /// Arguments that are part of what this entry is, such as which Steam game to start.
    public var launchArguments: [String] = []
}

public enum WindowsPath {
    /// Turns `C:\Program Files\App\app.exe` into a path inside the prefix, matching case-insensitively.
    public static func resolve(_ path: String, prefix: URL) -> URL? {
        var text = path.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        guard text.count >= 2 else { return nil }
        let letter = text.prefix(1).lowercased()
        guard text.dropFirst().first == ":", letter >= "a", letter <= "z" else { return nil }
        text = String(text.dropFirst(2))

        var url: URL
        if letter == "c" {
            url = prefix.appendingPathComponent("drive_c")
        } else {
            let link = prefix.appendingPathComponent("dosdevices/\(letter):")
            guard FileManager.default.fileExists(atPath: link.path) else { return nil }
            url = link.resolvingSymlinksInPath()
        }
        for part in text.split(whereSeparator: { $0 == "\\" || $0 == "/" }).map(String.init) {
            if part == "." { continue }
            if part == ".." { url.deleteLastPathComponent(); continue }
            let exact = url.appendingPathComponent(part)
            if FileManager.default.fileExists(atPath: exact.path) {
                url = exact
            } else if let match = (try? FileManager.default.contentsOfDirectory(atPath: url.path))?
                        .first(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
                url = url.appendingPathComponent(match)
            } else {
                return nil
            }
        }
        return url
    }
}

public struct ProgramScanner: Sendable {
    public let prefix: URL
    public init(prefix: URL) { self.prefix = prefix }

    private var driveC: URL { prefix.appendingPathComponent("drive_c") }

    /// Parts of Windows that Wine provides; listing them would bury the user's own programs.
    private static let builtInFolders: Set<String> = [
        "common files", "internet explorer", "windows media player", "windows nt", "windows", "wine",
        "microsoft.net", "windowspowershell",
    ]
    private static let helperPattern = [
        "unins", "uninstall", "uninst", "setup", "vc_redist", "vcredist", "dxsetup", "crashpad", "crashreport",
        "crashhandler", "updater", "dotnetfx", "helper", "redist",
    ]

    static func isHelper(_ name: String) -> Bool {
        let lower = name.lowercased()
        return helperPattern.contains { lower.contains($0) }
    }

    private func key(_ url: URL) -> String {
        let base = prefix.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
    }

    public func url(forKey key: String) -> URL {
        key.hasPrefix("/") ? URL(fileURLWithPath: key) : prefix.appendingPathComponent(key)
    }

    private func files(in folder: URL, depth: Int, matching extensions: Set<String>) -> [URL] {
        let fm = FileManager.default
        let children = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
        var found: [URL] = []
        for child in children.sorted(by: { $0.path < $1.path }) {
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isDirectory == true {
                // Wine links some user folders to the Mac's own; never wander into those.
                if values?.isSymbolicLink != true && depth > 0 {
                    found += files(in: child, depth: depth - 1, matching: extensions)
                }
            } else if extensions.contains(child.pathExtension.lowercased()) {
                found.append(child)
            }
        }
        return found
    }

    private func shortcutFolders() -> [URL] {
        var folders = [driveC.appendingPathComponent("ProgramData/Microsoft/Windows/Start Menu/Programs")]
        let users = driveC.appendingPathComponent("users")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: users.path)) ?? []
        for name in names.sorted() {
            let home = users.appendingPathComponent(name)
            folders.append(home.appendingPathComponent("AppData/Roaming/Microsoft/Windows/Start Menu/Programs"))
            folders.append(home.appendingPathComponent("Desktop"))
        }
        return folders
    }

    public func scan(pinned: [String] = [], hidden: [String] = []) -> [Program] {
        var programs: [Program] = []
        var seenTargets = Set<String>()
        var seenIDs = Set<String>()
        var coveredFolders = Set<String>()
        let hiddenSet = Set(hidden)

        func add(_ program: Program) {
            guard !seenIDs.contains(program.id) else { return }
            seenIDs.insert(program.id)
            if !hiddenSet.contains(program.id) { programs.append(program) }
        }

        for key in pinned {
            let file = url(forKey: key)
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            let program = describe(file, pinned: true)
            seenTargets.insert((program.target ?? file).standardizedFileURL.path.lowercased())
            add(program)
        }

        for folder in shortcutFolders() {
            for link in files(in: folder, depth: 4, matching: ["lnk"]) {
                let program = describe(link, pinned: false)
                if Self.isHelper(program.name) { continue }
                if let target = program.target {
                    if target.pathExtension.lowercased() != "exe" || Self.isHelper(target.lastPathComponent) { continue }
                    let path = target.standardizedFileURL.path.lowercased()
                    if seenTargets.contains(path) { continue }
                    seenTargets.insert(path)
                    coveredFolders.insert(topFolder(of: target))
                }
                add(program)
            }
        }

        // Programs that never made a shortcut: look where installers usually put things.
        for root in ["Program Files", "Program Files (x86)", "Games"] {
            let base = driveC.appendingPathComponent(root)
            let children = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
            for folder in children.sorted(by: { $0.path < $1.path }) {
                if Self.builtInFolders.contains(folder.lastPathComponent.lowercased()) { continue }
                if coveredFolders.contains(folder.standardizedFileURL.path.lowercased()) { continue }
                let found = folder.pathExtension.lowercased() == "exe" ? [folder] : files(in: folder, depth: 2, matching: ["exe"])
                for exe in found where !Self.isHelper(exe.deletingPathExtension().lastPathComponent) {
                    let path = exe.standardizedFileURL.path.lowercased()
                    if seenTargets.contains(path) { continue }
                    seenTargets.insert(path)
                    add(describe(exe, pinned: false))
                }
            }
        }

        return programs.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The folder directly under Program Files (or Games) that holds a file.
    private func topFolder(of file: URL) -> String {
        let parts = file.standardizedFileURL.pathComponents
        if let i = parts.firstIndex(where: { ["program files", "program files (x86)", "games"].contains($0.lowercased()) }),
           i + 1 < parts.count {
            return NSString.path(withComponents: Array(parts[0...(i + 1)])).lowercased()
        }
        return ""
    }

    public func describe(_ file: URL, pinned: Bool) -> Program {
        let name = file.deletingPathExtension().lastPathComponent
        var target: URL?
        var iconFile: URL? = file
        var iconIndex = 0
        if file.pathExtension.lowercased() == "lnk" {
            iconFile = nil
            if let data = try? Data(contentsOf: file), let link = ShellLink(data: data) {
                target = link.target.flatMap { WindowsPath.resolve($0, prefix: prefix) }
                if let location = link.iconLocation, let resolved = WindowsPath.resolve(location, prefix: prefix) {
                    iconFile = resolved
                    iconIndex = link.iconIndex
                } else {
                    iconFile = target
                }
            }
        }
        return Program(id: key(file), name: name, file: file, target: target,
                       iconFile: iconFile, iconIndex: iconIndex, isPinned: pinned)
    }

    public static func icons(for program: Program) -> [IconImage] {
        if let file = program.iconFile {
            let images = PEIcon.images(from: file, index: program.iconIndex)
            if !images.isEmpty { return images }
        }
        if let target = program.target { return PEIcon.images(from: target) }
        return []
    }
}
