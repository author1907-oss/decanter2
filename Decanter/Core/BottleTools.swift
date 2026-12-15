import Foundation

extension Bottle {
    /// The bottle as it should be set up for one program: that program's own graphics choice, if any.
    public func applyingFix(for programID: String) -> Bottle {
        guard let graphics = launchOptions[programID]?.graphics else { return self }
        var copy = self
        copy.graphics = graphics
        return copy
    }
}

/// Picks the Wine that suits a bottle.
public enum RunnerFactory {
    public static func make(for bottle: Bottle, paths: AppPaths, preferred: String? = nil,
                            engines: [Engine]? = nil) throws -> WineRunner {
        let engines = engines ?? EngineLocator.installed(paths: paths)
        let release = DXMT.installedRelease(paths: paths)
        let dxmtBase = engines.first { $0.kind == .crossover } ?? engines.first(where: DXMT.canUse)

        // CrossOver's pairing: its own Wine with Apple's D3DMetal. "Automatic" picks it unless the
        // user has chosen a different Wine.
        if let crossover = engines.first(where: { $0.kind == .crossover }),
           bottle.graphics == .d3dmetal
            || (bottle.graphics == .auto && (preferred == nil || preferred == crossover.id)),
           let gptk = engines.first(where: { $0.kind == .gptk }),
           let renderer = try D3DMetal.renderer(gptk: gptk, paths: paths) {
            return WineRunner(engine: crossover, bottle: bottle, paths: paths, d3dmetal: renderer)
        }

        if bottle.graphics == .dxmt || (bottle.graphics == .auto && release != nil && dxmtBase != nil) {
            guard let release else { throw AppError("Download DXMT in Setup first.") }
            guard let dxmtBase else {
                throw AppError("DXMT needs the newest Wine. In Setup, click “Newest” next to Wine.")
            }
            // Normally instant; the first use copies Wine, which APFS does without duplicating data.
            let engine = try DXMT.engine(base: dxmtBase, release: release, paths: paths)
            return WineRunner(engine: engine, bottle: bottle, paths: paths)
        }
        let wanted = bottle.graphics == .auto ? .wined3d : bottle.graphics
        guard let engine = EngineLocator.engine(for: wanted, from: engines, preferred: preferred) else {
            throw AppError(bottle.graphics == .d3dmetal
                ? "D3DMetal needs the Game Porting Toolkit. Download it in Setup."
                : "Wine isn't installed yet. Download it in Setup.")
        }
        return WineRunner(engine: engine, bottle: bottle, paths: paths)
    }
}

/// A program as Windows' own "Add or remove programs" knows it.
public struct InstalledApp: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String

    /// Reads the output of Wine's `uninstaller --list`: one "key|||name" per line.
    public static func parse(_ output: String) -> [InstalledApp] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            guard let split = line.range(of: "|||") else { return nil }
            let id = String(line[..<split.lowerBound]).trimmingCharacters(in: .whitespaces)
            let name = String(line[split.upperBound...]).trimmingCharacters(in: .whitespaces)
            return id.isEmpty || name.isEmpty ? nil : InstalledApp(id: id, name: name)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

extension WineRunner {
    public func installedApps() async throws -> [InstalledApp] {
        let file = paths.downloads.appendingPathComponent("apps-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        try await Shell.run(engine.wine, ["uninstaller", "--list"], environment: environment(),
                            directory: prefix, log: file)
        return InstalledApp.parse(String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self))
    }

    public func uninstall(_ app: InstalledApp) async throws {
        try await run(["uninstaller", "--remove", app.id])
    }

    /// What a real restart would do: runs the "after reboot" steps installers leave behind.
    public func reboot() async throws {
        try await killAll()
        try await run(["wineboot", "-r"])
        try await waitForAll()
    }

    /// Reinstalls Wine's own files into a damaged bottle. Programs and saves stay.
    public func repair() async throws {
        try await killAll()
        let status = try await run(["wineboot", "-u"])
        try await waitForAll()
        try isolateUserFolders()
        try await applyWindowsVersion()
        if status != 0 { throw AppError("Wine couldn't repair the bottle (code \(status)). Check the bottle's log.") }
    }

    public func applyControllerSetting() async throws {
        try await run(["reg", "add", #"HKLM\System\CurrentControlSet\Services\winebus"#, "/v", "DisableHidraw",
                       "/t", "REG_DWORD", "/d", bottle.disableHidraw ? "1" : "0", "/f"])
    }

    /// Wine logging channels look like "+seh,-all,warn+module". Anything else is rejected.
    public static func isValidDebugChannels(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "_+-,".unicodeScalars.contains($0) }
    }

    /// "Run with options": like Run Command, with chosen logging written to its own file.
    public func start(_ command: [String], debugChannels: String, logFile: URL,
                      onExit: (@Sendable (Int32) -> Void)? = nil) throws {
        guard Self.isValidDebugChannels(debugChannels) else { throw AppError("Those logging channels aren't valid.") }
        var values = environment()
        if !debugChannels.isEmpty { values["WINEDEBUG"] = debugChannels }
        try? FileManager.default.removeItem(at: logFile)
        try Shell.start(engine.wine, command, environment: values, directory: prefix, log: logFile, onExit: onExit)
    }

    /// A Terminal session already pointed at this bottle.
    public func shellScript() -> String {
        var lines = ["#!/bin/sh"]
        for (key, value) in overrides().sorted(by: { $0.key < $1.key }) {
            lines.append("export \(key)=\(Shell.quote(value))")
        }
        lines.append("export PATH=\(Shell.quote(engine.wine.deletingLastPathComponent().path)):\"$PATH\"")
        lines.append("cd \(Shell.quote(paths.driveC(for: bottle).path))")
        lines.append("echo 'This shell is set up for one bottle. Try: wine winecfg'")
        lines.append("exec \"${SHELL:-/bin/zsh}\"")
        return lines.joined(separator: "\n") + "\n"
    }

    /// The entry that starts one Steam game through the Windows Steam in this bottle.
    public func steamGame(appID: String, name: String) -> Program? {
        guard !appID.isEmpty, appID.allSatisfy(\.isNumber),
              let steam = WindowsPath.resolve(#"C:\Program Files (x86)\Steam\steam.exe"#, prefix: prefix) else { return nil }
        return Program(id: "steam-app-\(appID)", name: name, file: steam, target: steam,
                       iconFile: steam, iconIndex: 0, isPinned: false, launchArguments: ["-applaunch", appID])
    }
}
