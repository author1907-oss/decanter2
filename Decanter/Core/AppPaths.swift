import Foundation

/// Every location the app writes to. Tests point `root` at a temporary folder.
public struct AppPaths: Sendable {
    public let root: URL
    public let shortcuts: URL

    public let desktop: URL

    public init(root: URL, shortcuts: URL, desktop: URL? = nil) {
        self.root = root
        self.shortcuts = shortcuts
        self.desktop = desktop ?? root.deletingLastPathComponent().appendingPathComponent("Desktop", isDirectory: true)
    }

    public static var standard: AppPaths {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return AppPaths(
            root: home.appendingPathComponent("Library/Application Support/Decanter", isDirectory: true),
            shortcuts: home.appendingPathComponent("Applications/Decanter", isDirectory: true),
            desktop: home.appendingPathComponent("Desktop", isDirectory: true))
    }

    public var bottles: URL { root.appendingPathComponent("Bottles", isDirectory: true) }
    public var engines: URL { root.appendingPathComponent("Engines", isDirectory: true) }
    public var dxvk: URL { root.appendingPathComponent("DXVK", isDirectory: true) }
    public var covers: URL { root.appendingPathComponent("Covers", isDirectory: true) }
    public var dxmt: URL { root.appendingPathComponent("DXMT", isDirectory: true) }
    public var tools: URL { root.appendingPathComponent("Tools", isDirectory: true) }
    public var downloads: URL { root.appendingPathComponent("Downloads", isDirectory: true) }
    public var logs: URL { root.appendingPathComponent("Logs", isDirectory: true) }

    public func directory(for bottle: Bottle) -> URL { bottles.appendingPathComponent(bottle.id.uuidString, isDirectory: true) }
    public func prefix(for bottle: Bottle) -> URL { directory(for: bottle).appendingPathComponent("prefix", isDirectory: true) }
    public func driveC(for bottle: Bottle) -> URL { prefix(for: bottle).appendingPathComponent("drive_c", isDirectory: true) }
    public func log(for bottle: Bottle) -> URL { logs.appendingPathComponent("\(bottle.id.uuidString).log") }

    public func prepare() throws {
        for dir in [bottles, engines, dxvk, dxmt, tools, downloads, logs, covers] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}
