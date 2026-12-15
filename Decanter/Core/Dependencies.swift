import Foundation

/// A Windows runtime the user can add to a bottle.
public struct Dependency: Identifiable, Hashable, Sendable {
    public enum Method: Hashable, Sendable {
        /// Official installers straight from Microsoft. Needs no extra tools.
        case installers([URL], arguments: [String])
        case winetricks(String)
    }
    public let id: String
    public let category: String
    public let title: String
    public let detail: String
    public let method: Method

    public var needsWinetricks: Bool {
        if case .winetricks = method { return true }
        return false
    }

    private static func trick(_ verb: String, _ category: String, _ title: String, _ detail: String) -> Dependency {
        Dependency(id: verb, category: category, title: title, detail: detail, method: .winetricks(verb))
    }

    public static let catalog: [Dependency] = [
        Dependency(id: "vcredist-microsoft", category: "Visual C++", title: "Visual C++ 2015–2022",
                   detail: "32- and 64-bit, downloaded from Microsoft. Most modern games need this.",
                   method: .installers([URL(string: "https://aka.ms/vs/17/release/vc_redist.x86.exe")!,
                                        URL(string: "https://aka.ms/vs/17/release/vc_redist.x64.exe")!],
                                       arguments: ["/install", "/quiet", "/norestart"])),
        trick("vcrun2013", "Visual C++", "Visual C++ 2013", "For games from the early 2010s."),
        trick("vcrun2010", "Visual C++", "Visual C++ 2010", "For older games and tools."),
        trick("dotnet48", ".NET", ".NET Framework 4.8", "Classic Windows apps. Takes a while."),
        trick("dotnetdesktop8", ".NET", ".NET 8 Desktop Runtime", "Newer Windows apps."),
        trick("d3dx9", "DirectX", "DirectX 9 extras", "d3dx9 libraries that many older games expect."),
        trick("d3dx11_43", "DirectX", "DirectX 11 extras", "d3dx11_43 helper library."),
        trick("d3dcompiler_47", "DirectX", "Shader compiler", "d3dcompiler_47."),
        trick("xact", "DirectX", "XACT audio", "Sound in many XNA and DirectX 9 games."),
        trick("xna40", "Games", "XNA Framework 4.0", "Many indie games."),
        trick("physx", "Games", "PhysX", "NVIDIA physics library."),
        trick("faudio", "Games", "FAudio", "Fixes missing sound in some games."),
        trick("corefonts", "Fonts", "Microsoft core fonts", "Arial, Times New Roman and friends."),
        trick("cjkfonts", "Fonts", "Chinese, Japanese and Korean fonts", "Fixes boxes in place of text."),
    ]
}

public enum Winetricks {
    public static let downloadURL = URL(string: "https://raw.githubusercontent.com/Winetricks/winetricks/master/src/winetricks")!
    static let searchPath = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]

    public static func tool(_ name: String, paths: AppPaths) -> URL? {
        for folder in [paths.tools.path] + searchPath {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }

    public static func fetch(paths: AppPaths) async throws -> URL {
        if let existing = tool("winetricks", paths: paths) { return existing }
        let destination = paths.tools.appendingPathComponent("winetricks")
        try await Downloader(paths: paths).download(downloadURL, to: destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        return destination
    }

    public static func environment(for runner: WineRunner) -> [String: String] {
        var env = runner.environment()
        env["WINE"] = runner.engine.wine.path
        env["WINESERVER"] = runner.engine.wineserver.path
        env["PATH"] = ([runner.engine.bin.path, runner.paths.tools.path] + searchPath).joined(separator: ":")
        // Winetricks installs native DLLs and writes its own overrides.
        env.removeValue(forKey: "WINEDLLOVERRIDES")
        return env
    }

    public static func run(verb: String, script: URL, runner: WineRunner) async throws {
        let status = try await Shell.run(URL(fileURLWithPath: "/bin/sh"), [script.path, "--unattended", verb],
                                         environment: environment(for: runner),
                                         log: runner.paths.log(for: runner.bottle))
        if status != 0 {
            throw AppError("Installing “\(verb)” failed. Open the bottle's log to see why.")
        }
    }
}
