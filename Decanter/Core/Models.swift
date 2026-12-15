import Foundation

public enum WindowsVersion: String, Codable, CaseIterable, Identifiable, Sendable {
    case win10, win11
    public var id: String { rawValue }
    public var title: String { self == .win10 ? "Windows 10" : "Windows 11" }
}

public enum GraphicsBackend: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto, wined3d, dxvk, dxmt, d3dmetal
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .auto: return "Automatic"
        case .wined3d: return "Built-in (Wine)"
        case .dxvk: return "DXVK (DirectX 10/11)"
        case .dxmt: return "DXMT (DirectX 10/11, experimental)"
        case .d3dmetal: return "D3DMetal (DirectX 11/12)"
        }
    }
}

/// Extra settings for one program, such as "-windowed" or "-dx11".
public struct LaunchOptions: Codable, Hashable, Sendable {
    public var arguments: String
    /// Space-separated NAME=value pairs. Quote a pair to keep spaces in its value.
    public var environment: String
    /// Draws this one program with a different graphics layer than its bottle's. Nil keeps the bottle's.
    public var graphics: GraphicsBackend?
    /// Wine DLL overrides for this program only, such as "msvcp140=n,b;vcruntime140=n,b".
    public var dllOverrides: String

    public init(arguments: String = "", environment: String = "",
                graphics: GraphicsBackend? = nil, dllOverrides: String = "") {
        self.arguments = arguments
        self.environment = environment
        self.graphics = graphics
        self.dllOverrides = dllOverrides
    }

    /// Settings saved by earlier versions have no graphics or DLL fields.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        arguments = try c.decodeIfPresent(String.self, forKey: .arguments) ?? ""
        environment = try c.decodeIfPresent(String.self, forKey: .environment) ?? ""
        graphics = try? c.decodeIfPresent(GraphicsBackend.self, forKey: .graphics)
        dllOverrides = try c.decodeIfPresent(String.self, forKey: .dllOverrides) ?? ""
    }

    public var isEmpty: Bool {
        arguments.trimmingCharacters(in: .whitespaces).isEmpty
            && environment.trimmingCharacters(in: .whitespaces).isEmpty
            && graphics == nil
            && dllOverrides.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Wine's override list: `name=n,b` entries separated by semicolons. Anything else is dropped,
    /// because the text ends up in an environment variable and in shortcut scripts.
    public static func cleanDLLOverrides(_ text: String) -> (value: String, rejected: [String]) {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
        var kept: [String] = []
        var rejected: [String] = []
        for entry in text.split(whereSeparator: { $0 == ";" || $0 == "\n" }) {
            let trimmed = entry.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let halves = trimmed.split(separator: "=", omittingEmptySubsequences: false)
            guard halves.count == 2,
                  !halves[0].isEmpty,
                  halves[0].split(separator: ",").allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }),
                  ["n", "b", "n,b", "b,n", "d", ""].contains(String(halves[1])) else {
                rejected.append(trimmed)
                continue
            }
            kept.append(trimmed)
        }
        return (kept.joined(separator: ";"), rejected)
    }

    /// Only well-formed variable names are accepted, because they end up in shortcut scripts.
    public static func parse(environment text: String) -> (values: [String: String], rejected: [String]) {
        var values: [String: String] = [:]
        var rejected: [String] = []
        let first = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_")
        let rest = first.union(CharacterSet(charactersIn: "0123456789"))
        for token in Shell.tokenize(text) {
            let parts = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(parts[0])
            if parts.count == 2, let head = name.unicodeScalars.first, first.contains(head),
               name.unicodeScalars.allSatisfy(rest.contains) {
                values[name] = String(parts[1])
            } else {
                rejected.append(token)
            }
        }
        return (values, rejected)
    }
}

public struct Bottle: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var windowsVersion: WindowsVersion
    public var graphics: GraphicsBackend
    public var showHUD: Bool
    public var retina: Bool
    public var advertiseAVX: Bool
    /// Programs the user added by hand (paths relative to the Wine prefix, or absolute).
    public var pinned: [String]
    /// Program ids the user removed from the grid.
    public var hidden: [String]
    public var createdAt: Date
    /// Keyed by program id.
    public var launchOptions: [String: LaunchOptions]
    /// Works around Steam's black window; see SteamFix.
    public var steamFix: Bool
    public var notes: String
    /// Faster thread syncing; only the Game Porting Toolkit's Wine supports it here.
    public var msync: Bool
    /// Some game controllers work better when Wine doesn't talk to them directly.
    public var disableHidraw: Bool

    public init(name: String, windowsVersion: WindowsVersion = .win11, graphics: GraphicsBackend = .wined3d) {
        self.id = UUID()
        self.name = name
        self.windowsVersion = windowsVersion
        self.graphics = graphics
        self.showHUD = false
        self.retina = false
        self.advertiseAVX = false
        self.pinned = []
        self.hidden = []
        self.createdAt = Date()
        self.launchOptions = [:]
        self.steamFix = false
        self.notes = ""
        self.msync = true
        self.disableHidraw = false
    }

    /// Settings added in later versions get defaults, so an older bottle never disappears.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        windowsVersion = (try? c.decode(WindowsVersion.self, forKey: .windowsVersion)) ?? .win11
        graphics = (try? c.decode(GraphicsBackend.self, forKey: .graphics)) ?? .wined3d
        showHUD = try c.decodeIfPresent(Bool.self, forKey: .showHUD) ?? false
        retina = try c.decodeIfPresent(Bool.self, forKey: .retina) ?? false
        advertiseAVX = try c.decodeIfPresent(Bool.self, forKey: .advertiseAVX) ?? false
        pinned = try c.decodeIfPresent([String].self, forKey: .pinned) ?? []
        hidden = try c.decodeIfPresent([String].self, forKey: .hidden) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        launchOptions = try c.decodeIfPresent([String: LaunchOptions].self, forKey: .launchOptions) ?? [:]
        steamFix = try c.decodeIfPresent(Bool.self, forKey: .steamFix) ?? false
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        msync = try c.decodeIfPresent(Bool.self, forKey: .msync) ?? true
        disableHidraw = try c.decodeIfPresent(Bool.self, forKey: .disableHidraw) ?? false
    }
}

public struct AppError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
