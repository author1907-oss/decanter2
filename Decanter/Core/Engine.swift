import Foundation

/// A copy of Wine (or Apple's Game Porting Toolkit) that can run Windows programs.
public struct Engine: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case wine, gptk, dxmt, crossover }
    public let id: String
    public let kind: Kind
    public let wine: URL
    public var bin: URL { wine.deletingLastPathComponent() }
    public var wineserver: URL { bin.appendingPathComponent("wineserver") }
    /// Built from CodeWeavers' sources, including a DXMT copy made from that build.
    public var isCrossOver: Bool { id.contains("crossover") }

    public init(id: String, kind: Kind, wine: URL) {
        self.id = id
        self.kind = kind
        self.wine = wine
    }
}

public enum EngineLocator {
    /// Looks for `bin/wine` (or `bin/wine64`) inside a folder such as an unpacked "Wine Stable.app".
    public static func findWine(in folder: URL, depth: Int = 6) -> URL? {
        let fm = FileManager.default
        for name in ["wine64", "wine"] {
            let candidate = folder.appendingPathComponent("bin/\(name)")
            if fm.isExecutableFile(atPath: candidate.path) {
                // Newer builds ship only "wine"; older ones ship both and "wine64" runs 64-bit programs.
                return candidate
            }
        }
        guard depth > 0,
              let children = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        else { return nil }
        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isDirectory == true, values?.isSymbolicLink != true,
               let found = findWine(in: child, depth: depth - 1) {
                return found
            }
        }
        return nil
    }

    /// Engines the app downloaded, newest first, followed by any the user installed themselves.
    public static func installed(paths: AppPaths, includeSystem: Bool = true) -> [Engine] {
        let fm = FileManager.default
        var engines: [Engine] = []
        let folders = (try? fm.contentsOfDirectory(at: paths.engines, includingPropertiesForKeys: nil)) ?? []
        for folder in folders.sorted(by: { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }) {
            let name = folder.lastPathComponent
            if name.hasPrefix(".") { continue }
            if let wine = findWine(in: folder) {
                let kind: Engine.Kind = name.hasPrefix("gptk") ? .gptk : name.hasPrefix("dxmt") ? .dxmt
                    : name.hasPrefix("crossover") ? .crossover : .wine
                engines.append(Engine(id: name, kind: kind, wine: wine))
            }
        }
        guard includeSystem else { return engines }
        let system: [(String, Engine.Kind, String)] = [
            ("Wine Stable.app", .wine, "/Applications/Wine Stable.app"),
            ("Wine Staging.app", .wine, "/Applications/Wine Staging.app"),
            ("Wine Devel.app", .wine, "/Applications/Wine Devel.app"),
            ("Game Porting Toolkit.app", .gptk, "/Applications/Game Porting Toolkit.app"),
        ]
        for (name, kind, path) in system {
            if let wine = findWine(in: URL(fileURLWithPath: path)) {
                engines.append(Engine(id: name, kind: kind, wine: wine))
            }
        }
        return engines
    }

    /// D3DMetal only exists inside the Game Porting Toolkit; everything else uses regular Wine.
    public static func engine(for graphics: GraphicsBackend, from engines: [Engine], preferred: String? = nil) -> Engine? {
        let wanted: [Engine.Kind] = graphics == .d3dmetal ? [.gptk] : [.crossover, .wine]
        let matching = engines.filter { wanted.contains($0.kind) }
        return matching.first { $0.id == preferred } ?? matching.first { $0.kind == wanted[0] } ?? matching.first
    }
}
