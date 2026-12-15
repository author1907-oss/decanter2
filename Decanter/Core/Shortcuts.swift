import Foundation

/// Builds real Mac apps that start one Windows program, so it shows up in Spotlight and the Dock.
public struct ShortcutBuilder: Sendable {
    public let paths: AppPaths
    public init(paths: AppPaths) { self.paths = paths }

    static let marker = "DecanterShortcut"

    /// A file name that is safe whatever an installer chose to call its program.
    public static func fileName(_ name: String) -> String {
        var cleaned = String(name.map { "/:\\".contains($0) || $0.isNewline ? "-" : $0 })
            .trimmingCharacters(in: .whitespaces)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        if cleaned.count > 80 { cleaned = String(cleaned.prefix(80)) }
        return cleaned.isEmpty ? "Windows Program" : cleaned
    }

    private struct Info: Codable {
        var bottle: String
        var program: String
    }

    private func info(of app: URL) -> Info? {
        let url = app.appendingPathComponent("Contents/Resources/\(Self.marker).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Info.self, from: data)
    }

    public func existing() -> [(app: URL, bottle: String, program: String)] {
        let apps = (try? FileManager.default.contentsOfDirectory(at: paths.shortcuts, includingPropertiesForKeys: nil)) ?? []
        return apps.compactMap { app in info(of: app).map { (app, $0.bottle, $0.program) } }
    }

    public func shortcut(for program: Program, in bottle: Bottle) -> URL? {
        existing().first { $0.bottle == bottle.id.uuidString && $0.program == program.id }?.app
    }

    private var steamWrapper: URL { paths.tools.appendingPathComponent("steamwebhelper-wrapper.exe") }

    /// The script inside the app. It launches Wine directly, so Decanter doesn't need to be open.
    public func script(for program: Program, runner: WineRunner) -> String {
        var lines = ["#!/bin/sh"]
        lines.append("WINE=\(Shell.quote(runner.engine.wine.path))")
        lines.append("FILE=\(Shell.quote(program.file.path))")
        lines.append(#"if [ ! -x "$WINE" ] || [ ! -e "$FILE" ]; then"#)
        lines.append(#"  /usr/bin/osascript -e 'display alert "This shortcut needs repair" message "Open Decanter and add the shortcut again."'"#)
        lines.append("  exit 1")
        lines.append("fi")
        let variables = runner.overrides().merging(runner.programEnvironment(program)) { _, new in new }
        for (key, value) in variables.sorted(by: { $0.key < $1.key }) {
            lines.append("export \(key)=\(Shell.quote(value))")
        }
        if runner.bottle.steamFix {
            lines += SteamFix.shellLines(prefix: runner.prefix, wrapper: steamWrapper)
        }
        lines.append("cd \(Shell.quote(program.file.deletingLastPathComponent().path)) || exit 1")
        let arguments = runner.arguments(for: program).map(Shell.quote).joined(separator: " ")
        let log = Shell.quote(paths.log(for: runner.bottle).path)
        lines.append("exec \"$WINE\" \(arguments) >>\(log) 2>&1")
        return lines.joined(separator: "\n") + "\n"
    }

    private func plist(name: String, identifier: String, hasIcon: Bool) throws -> Data {
        var values: [String: Any] = [
            "CFBundleName": name,
            "CFBundleDisplayName": name,
            "CFBundleIdentifier": identifier,
            "CFBundleExecutable": "launch",
            "CFBundlePackageType": "APPL",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            // Without this, macOS can treat a script-only app as an Intel app.
            "LSArchitecturePriority": ["arm64", "x86_64"],
        ]
        if hasIcon { values["CFBundleIconFile"] = "AppIcon" }
        return try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    }

    @discardableResult
    public func create(for program: Program, runner: WineRunner) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.shortcuts, withIntermediateDirectories: true)

        let bottle = runner.bottle
        if bottle.steamFix {
            try fm.createDirectory(at: paths.tools, withIntermediateDirectories: true)
            try SteamWrapperData.exe.write(to: steamWrapper, options: .atomic)
        }
        let base = Self.fileName(program.name)
        var name = base
        var destination = shortcut(for: program, in: bottle)
        if let destination {
            name = destination.deletingPathExtension().lastPathComponent
        } else {
            var candidate = paths.shortcuts.appendingPathComponent("\(name).app")
            if fm.fileExists(atPath: candidate.path) {
                name = "\(base) (\(Self.fileName(bottle.name)))"
                candidate = paths.shortcuts.appendingPathComponent("\(name).app")
            }
            var counter = 2
            while fm.fileExists(atPath: candidate.path) {
                name = "\(base) (\(Self.fileName(bottle.name)) \(counter))"
                candidate = paths.shortcuts.appendingPathComponent("\(name).app")
                counter += 1
            }
            destination = candidate
        }
        let app = destination!

        // Build aside, then swap in, so a failure never leaves a broken app behind.
        let staging = paths.shortcuts.appendingPathComponent(".building-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        let macOS = staging.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let resources = staging.appendingPathComponent("Contents/Resources", isDirectory: true)
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)

        let launcher = macOS.appendingPathComponent("launch")
        try Data(script(for: program, runner: runner).utf8).write(to: launcher)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher.path)

        let icns = ICNS.data(from: ProgramScanner.icons(for: program))
        if let icns { try icns.write(to: resources.appendingPathComponent("AppIcon.icns")) }

        let identifier = "local.decanter.shortcut.\(bottle.id.uuidString).\(Bitmap.crc32(Data(program.id.utf8)))"
        try plist(name: name, identifier: identifier, hasIcon: icns != nil)
            .write(to: staging.appendingPathComponent("Contents/Info.plist"))
        try JSONEncoder().encode(Info(bottle: bottle.id.uuidString, program: program.id))
            .write(to: resources.appendingPathComponent("\(Self.marker).json"))

        if fm.fileExists(atPath: app.path) { try fm.removeItem(at: app) }
        try fm.moveItem(at: staging, to: app)
        return app
    }

    public func remove(for program: Program, in bottle: Bottle) throws {
        if let app = shortcut(for: program, in: bottle) {
            removeDesktopLinks(to: app)
            try FileManager.default.removeItem(at: app)
        }
    }

    public func removeAll(in bottle: Bottle) {
        for item in existing() where item.bottle == bottle.id.uuidString {
            removeDesktopLinks(to: item.app)
            try? FileManager.default.removeItem(at: item.app)
        }
    }

    /// Puts a link to an app on the Desktop. Finder treats it like the app itself.
    @discardableResult
    public func addToDesktop(_ app: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.desktop, withIntermediateDirectories: true)
        let base = app.deletingPathExtension().lastPathComponent
        var link = paths.desktop.appendingPathComponent("\(base).app", isDirectory: true)
        var counter = 2
        // Never replace something of the user's that happens to have the same name.
        while (try? fm.attributesOfItem(atPath: link.path)) != nil {
            if (try? fm.destinationOfSymbolicLink(atPath: link.path)) == app.path { return link }
            link = paths.desktop.appendingPathComponent("\(base) \(counter).app", isDirectory: true)
            counter += 1
        }
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: app.path)
        return link
    }

    public func removeDesktopLinks(to app: URL) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: paths.desktop.path)) ?? [] {
            let link = paths.desktop.appendingPathComponent(name)
            guard let destination = try? fm.destinationOfSymbolicLink(atPath: link.path) else { continue }
            if URL(fileURLWithPath: destination).standardizedFileURL.path == app.standardizedFileURL.path {
                try? fm.removeItem(at: link)
            }
        }
    }

    /// Rewrites a bottle's shortcuts after its settings or engine change.
    public func refresh(runner: WineRunner, programs: [Program]) {
        for item in existing() where item.bottle == runner.bottle.id.uuidString {
            if let program = programs.first(where: { $0.id == item.program }) {
                _ = try? create(for: program, runner: runner)
            }
        }
    }
}
