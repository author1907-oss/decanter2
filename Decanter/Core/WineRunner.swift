import Foundation

/// Runs things inside one bottle with one engine.
public struct WineRunner: Sendable {
    public let engine: Engine
    public let bottle: Bottle
    public let paths: AppPaths
    /// Set when the CrossOver engine should draw with D3DMetal.
    public let d3dmetal: D3DMetal.Renderer?

    public init(engine: Engine, bottle: Bottle, paths: AppPaths, d3dmetal: D3DMetal.Renderer? = nil) {
        self.engine = engine
        self.d3dmetal = d3dmetal
        var resolved = bottle
        if resolved.graphics == .auto {
            // "Automatic" means whatever the chosen Wine was set up for.
            resolved.graphics = engine.kind == .gptk || d3dmetal != nil ? .d3dmetal : engine.kind == .dxmt ? .dxmt : .wined3d
        }
        self.bottle = resolved
        self.paths = paths
    }

    public var prefix: URL { paths.prefix(for: bottle) }
    private var log: URL { paths.log(for: bottle) }

    /// Variables that differ from the user's normal environment. Shortcut apps export exactly these.
    public func overrides() -> [String: String] {
        var env: [String: String] = [
            "WINEPREFIX": prefix.path,
            "WINEDEBUG": "fixme-all",
        ]
        // Stop Wine writing its own menu entries and file associations on the host.
        var dlls = ["winemenubuilder.exe=d"]
        if bottle.graphics == .dxvk {
            dlls.append("d3d9,d3d10core,d3d11=n,b")
            env["DXVK_ASYNC"] = "1"
            if bottle.showHUD { env["DXVK_HUD"] = "fps,devinfo" }
        }
        if bottle.graphics == .dxmt {
            // DXMT replaces Wine's own DLLs, so Wine must load its "built-in" copies.
            dlls.append("d3d10core,d3d11,dxgi,winemetal=b")
        }
        env["WINEDLLOVERRIDES"] = dlls.joined(separator: ";")
        if engine.isCrossOver {
            // CodeWeavers' fixes that have to be asked for: launchers built on a web view need the
            // first, big 32-bit games the second.
            env["WINE_SIMULATE_WRITECOPY"] = "1"
            env["WINE_LARGE_ADDRESS_AWARE"] = "1"
            if bottle.msync { env["WINEMSYNC"] = "1" }
            if bottle.graphics == .d3dmetal, let d3dmetal {
                env["WINEDLLPATH_D3DMETAL"] = d3dmetal.folder.path
                env["CX_APPLEGPTK_LIBD3DSHARED_PATH"] = d3dmetal.library.path
            }
        }
        if engine.kind == .gptk {
            env["WINEESYNC"] = "1"
            if bottle.msync { env["WINEMSYNC"] = "1" }
        }
        if bottle.showHUD && bottle.graphics != .dxvk { env["MTL_HUD_ENABLED"] = "1" }
        if bottle.advertiseAVX { env["ROSETTA_ADVERTISE_AVX"] = "1" }
        return env
    }

    public func environment(for program: Program? = nil) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env.merge(overrides()) { _, new in new }
        env.merge(programEnvironment(program)) { _, new in new }
        return env
    }

    public func programEnvironment(_ program: Program?) -> [String: String] {
        guard let program, let options = bottle.launchOptions[program.id] else { return [:] }
        var values = LaunchOptions.parse(environment: options.environment).values
        let extra = LaunchOptions.cleanDLLOverrides(options.dllOverrides).value
        if !extra.isEmpty {
            // Added after the bottle's own list, so this program's entries win for the same DLL.
            let base = overrides()["WINEDLLOVERRIDES"] ?? ""
            values["WINEDLLOVERRIDES"] = base.isEmpty ? extra : base + ";" + extra
        }
        return values
    }

    public func arguments(for program: Program) -> [String] {
        var extra = Shell.tokenize(bottle.launchOptions[program.id]?.arguments ?? "")
        if bottle.steamFix && (program.target ?? program.file).lastPathComponent.lowercased() == "steam.exe" {
            // Without these, Steam checks its files, puts its own web view back and draws it with the GPU.
            extra += ["-noverifyfiles", "-cef-disable-gpu-compositing"].filter { !extra.contains($0) }
        }
        return Self.arguments(toOpen: program.file, extra: program.launchArguments + extra)
    }

    public func launch(_ program: Program, onExit: (@Sendable (Int32) -> Void)? = nil) throws {
        LogFile.trim(log)
        try Shell.start(engine.wine, arguments(for: program), environment: environment(for: program),
                        directory: program.file.deletingLastPathComponent(), log: log, onExit: onExit)
    }

    /// Arguments that make Wine open a file of any supported type.
    public static func arguments(toOpen file: URL, extra: [String] = []) -> [String] {
        switch file.pathExtension.lowercased() {
        case "msi": return ["msiexec", "/i", file.path] + extra
        case "lnk": return ["start", "/unix", file.path] + extra
        case "bat", "cmd": return ["cmd", "/c", file.lastPathComponent] + extra
        default: return [file.path] + extra
        }
    }

    @discardableResult
    public func run(_ arguments: [String], directory: URL? = nil) async throws -> Int32 {
        try await Shell.run(engine.wine, arguments, environment: environment(), directory: directory ?? prefix, log: log)
    }

    /// Starts something and returns immediately; used for programs the user keeps open.
    public func start(_ arguments: [String], directory: URL? = nil, onExit: (@Sendable (Int32) -> Void)? = nil) throws {
        try Shell.start(engine.wine, arguments, environment: environment(),
                        directory: directory ?? prefix, log: log, onExit: onExit)
    }

    /// Puts the bottle's graphics layer and fixes in place. Cheap to call before every launch,
    /// which also repairs them after Wine or Steam updates replace files.
    public func prepareBottle() throws {
        if bottle.steamFix {
            try SteamFix.apply(in: prefix)
        } else {
            try SteamFix.remove(from: prefix)
        }
        if bottle.graphics == .dxvk {
            guard let release = DXVK.installedRelease(paths: paths) else {
                throw AppError("DXVK isn't downloaded yet. Get it from Setup.")
            }
            try DXVK.install(from: release, into: prefix)
        } else {
            try DXVK.remove(from: prefix)
        }
        if bottle.graphics == .dxmt {
            guard let release = DXMT.installedRelease(paths: paths) else {
                throw AppError("DXMT isn't downloaded yet. Get it from Setup.")
            }
            try DXMT.prepare(prefix: prefix, release: release)
        }
    }

    /// Returns once every Windows process in the bottle has exited.
    public func waitForAll() async throws {
        try await Shell.run(engine.wineserver, ["-w"], environment: environment(), log: log)
    }

    public func killAll() async throws {
        try await Shell.run(engine.wineserver, ["-k"], environment: environment(), log: log)
    }

    /// Creates the Windows file system for a new bottle and applies its settings.
    public func initialize() async throws {
        try FileManager.default.createDirectory(at: prefix, withIntermediateDirectories: true)
        let status = try await run(["wineboot", "--init"])
        if status != 0 { throw AppError("Wine couldn't set up the bottle (code \(status)). Check the bottle's log.") }
        try await waitForAll()
        try isolateUserFolders()
        try await applyWindowsVersion()
        if bottle.retina { try await applyRetina() }
        try await waitForAll()
        if !FileManager.default.fileExists(atPath: paths.driveC(for: bottle).path) {
            throw AppError("Wine finished but didn't create a C: drive. Check the bottle's log.")
        }
    }

    /// Wine links the Windows Desktop, Documents and so on to the Mac's real folders.
    /// Swap those links for ordinary folders so each bottle keeps to itself.
    public func isolateUserFolders() throws {
        let fm = FileManager.default
        let users = paths.driveC(for: bottle).appendingPathComponent("users")
        for user in (try? fm.contentsOfDirectory(atPath: users.path)) ?? [] {
            let home = users.appendingPathComponent(user)
            for item in (try? fm.contentsOfDirectory(atPath: home.path)) ?? [] {
                let folder = home.appendingPathComponent(item)
                guard (try? fm.destinationOfSymbolicLink(atPath: folder.path)) != nil else { continue }
                try fm.removeItem(at: folder)          // removes the link, never what it points to
                try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            }
        }
    }

    public func applyWindowsVersion() async throws {
        let status = try await run(["winecfg", "/v", bottle.windowsVersion.rawValue])
        if status != 0 { throw AppError("Couldn't switch to \(bottle.windowsVersion.title).") }
    }

    public func applyRetina() async throws {
        try await run(["reg", "add", #"HKCU\Software\Wine\Mac Driver"#, "/v", "RetinaMode",
                       "/t", "REG_SZ", "/d", bottle.retina ? "y" : "n", "/f"])
        try await run(["reg", "add", #"HKCU\Control Panel\Desktop"#, "/v", "LogPixels",
                       "/t", "REG_DWORD", "/d", bottle.retina ? "192" : "96", "/f"])
    }
}
