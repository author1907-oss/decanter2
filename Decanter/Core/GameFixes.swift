import Foundation

/// One ready-made change for a game that starts but doesn't look or behave right.
public struct FixRecipe: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public var graphics: GraphicsBackend?
    public var arguments: [String] = []
    public var environment: [String: String] = [:]
    public var dllOverrides: [String] = []

    /// Adds this recipe's settings to a game's existing ones without repeating anything.
    public func applied(to options: LaunchOptions) -> LaunchOptions {
        var result = options
        if let graphics { result.graphics = graphics }

        var arguments = Shell.tokenize(result.arguments)
        for argument in self.arguments where !arguments.contains(argument) { arguments.append(argument) }
        result.arguments = arguments.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")

        var environment = LaunchOptions.parse(environment: result.environment).values
        for (key, value) in self.environment { environment[key] = value }
        result.environment = environment.sorted { $0.key < $1.key }
            .map { $0.value.contains(" ") ? "\($0.key)=\"\($0.value)\"" : "\($0.key)=\($0.value)" }
            .joined(separator: " ")

        // Later entries for the same DLL replace earlier ones.
        var dlls: [String] = LaunchOptions.cleanDLLOverrides(result.dllOverrides).value
            .split(separator: ";").map(String.init)
        for entry in dllOverrides {
            let name = entry.split(separator: "=").first.map(String.init) ?? entry
            dlls.removeAll { $0.split(separator: "=").first.map(String.init) == name }
            dlls.append(entry)
        }
        result.dllOverrides = dlls.joined(separator: ";")
        return result
    }
}

public enum GameFixes {
    /// Settings that commonly help a game that opens but draws wrongly, crashes after a launcher
    /// or complains about missing Visual C++ files. None is specific to one game.
    public static let recipes: [FixRecipe] = [
        FixRecipe(id: "windowed", title: "Run in a window",
                  detail: "Full-screen mode can draw only part of the picture on some Macs.",
                  arguments: ["-windowed"]),
        FixRecipe(id: "dx11-unreal", title: "Force DirectX 11 (Unreal Engine games)",
                  detail: "Skips the DirectX 12 path, which is the one most likely to draw wrongly.",
                  arguments: ["-dx11"]),
        FixRecipe(id: "dx11-unity", title: "Force DirectX 11 (Unity games)",
                  detail: "For games built with Unity.",
                  arguments: ["-force-d3d11"]),
        FixRecipe(id: "vcruntime", title: "Use the bottle's Visual C++ files",
                  detail: "For a game that closes after Windows asks for the Visual C++ 2015–2022 runtime. Install it first from Components.",
                  dllOverrides: ["msvcp140=n,b", "msvcp140_1=n,b", "msvcp140_2=n,b",
                                 "vcruntime140=n,b", "vcruntime140_1=n,b"]),
        FixRecipe(id: "no-msync", title: "Turn off faster syncing for this game",
                  detail: "If the game freezes or stutters badly, this is slower but steadier.",
                  environment: ["WINEMSYNC": "0"]),
    ]

    /// The order the Fix Game window tries graphics layers in, skipping any that aren't set up.
    public static func graphicsCandidates(d3dmetal: Bool, dxmt: Bool, dxvk: Bool) -> [GraphicsBackend] {
        var list: [GraphicsBackend] = []
        if d3dmetal { list.append(.d3dmetal) }
        if dxmt { list.append(.dxmt) }
        if dxvk { list.append(.dxvk) }
        list.append(.wined3d)
        return list
    }

    /// The game goes by its Steam name, its Japanese release name and its file names.
    public static func isDrunkenGoddessReflux(_ name: String) -> Bool {
        let lower = name.lowercased().replacingOccurrences(of: "_", with: " ")
        return lower.contains("drunken goddess reflux") || lower.contains("pukey goddess")
            || lower.contains("goddess shot trick")
    }

    /// A suggested set of changes for one named game, with the reasoning, so the user can judge it.
    public struct Preset: Hashable, Sendable {
        public let title: String
        public let why: String
        public let recipe: FixRecipe
        /// Also write the Unreal Engine video settings into the game's `Engine.ini`.
        public var unrealVideo: Bool = false
        /// Things Decanter can't change for the user, in plain words.
        public let steps: [String]
    }

    /// Presets are matched by the game's exact Steam name. Each one says what it is based on.
    public static func preset(forGameNamed name: String) -> Preset? {
        let lower = name.trimmingCharacters(in: .whitespaces).lowercased()
        if lower == "deadpool" || lower == "deadpool (2013)" {
            return Preset(
                title: "Lag and choppy sound in Deadpool (2013)",
                why: "No one has published a Mac fix for this game; CodeWeavers' page has no tips and an outdated rating. What is known: the game needs DirectX 9.0c, and the Metal-based graphics modes (D3DMetal, DXMT) only draw DirectX 10 and newer. A DirectX 9 game then falls back to Wine's slower built-in drawing, which fits both the lag and sound that cuts out when the game can't keep up. DXVK draws DirectX 9 too, so this preset switches the game to it.",
                recipe: FixRecipe(id: "deadpool-2013", title: "DXVK for Deadpool", detail: "", graphics: .dxvk),
                steps: [
                    "Download DXVK in Setup if you haven't.",
                    "In Components, install “DirectX 9 extras” and “XACT audio”. The game's listed sound requirement is DirectX 9.0c.",
                    "If the sound still crackles, set your Mac's speakers to 44,100 Hz in Audio MIDI Setup (button below).",
                    "In the game's video settings, turn VSync off or cap the frame rate.",
                ])
        }
        if isDrunkenGoddessReflux(lower) {
            return Preset(
                title: "Missing character, black or pink picture in Drunken Goddess Reflux",
                why: "Reports from players on Steam and GitHub trace this to the game's videos, not its 3D drawing. The game is Unreal Engine 5 and plays its menu background, cutscenes and the character (Femme's animations are videos) as H.264. On a Mac those frames come back empty, so parts of the picture are missing. The fix players use is to switch the engine's video player to its older output path, which this preset writes into the game's Engine.ini. It also picks DXMT, the mode players report with that setting, and DirectX 11, the only mode the game is reported to support. This has not been confirmed on Decanter's engine; the steps say what to try if it still draws wrong.",
                recipe: FixRecipe(id: "drunken-goddess-reflux", title: "Video fix for Drunken Goddess Reflux", detail: "",
                                  graphics: .dxmt, arguments: ["-dx11"]),
                unrealVideo: true,
                steps: [
                    "Download DXMT in Setup if you haven't, and use a Windows 10 bottle (CrossOver's own bottle for this game is Windows 10 too).",
                    "Press “Apply This Preset”, then Save.",
                    "Start the game from Steam so it launches PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe, not the small launcher.",
                    "If the picture is still wrong, run the guided test below and try D3DMetal as well. The old D3DMetal 3.0 reportedly can't draw this game's video frames at all.",
                    "For sharp text, run in a window at your Mac's native resolution.",
                ])
        }
        return nil
    }

    /// Notes from published compatibility reports, matched by game name. Only things a source states.
    public static func note(forGameNamed name: String) -> String? {
        let lower = name.lowercased()
        if isDrunkenGoddessReflux(lower) {
            return "CodeWeavers rates this game “Limited Functionality” on CrossOver 26.3 (tested on macOS 27), and lists no tips. Players trace the missing picture to the game's H.264 videos, which the preset above addresses."
        }
        return nil
    }

    /// Where Steam games keep their files inside a bottle, so the Fix Game window can open it.
    public static func steamGameFolder(appID: String, prefix: URL) -> URL? {
        guard let root = WindowsPath.resolve(#"C:\Program Files (x86)\Steam"#, prefix: prefix) else { return nil }
        let games = Steam.games(root: root) { WindowsPath.resolve($0, prefix: prefix) }
        guard let game = games.first(where: { $0.appID == appID }) else { return nil }
        return game.folder
    }
}
