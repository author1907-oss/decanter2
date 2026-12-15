import Foundation

public struct BottleStore: Sendable {
    public let paths: AppPaths
    public init(paths: AppPaths) { self.paths = paths }

    private static let metadataName = "bottle.json"

    public func all() -> [Bottle] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: paths.bottles, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { load($0) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func load(_ folder: URL) -> Bottle? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(Self.metadataName)),
              let bottle = try? JSONDecoder().decode(Bottle.self, from: data),
              // The folder name is the bottle's identity; ignore anything that disagrees.
              bottle.id.uuidString == folder.lastPathComponent
        else { return nil }
        return bottle
    }

    public func save(_ bottle: Bottle) throws {
        let folder = paths.directory(for: bottle)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(bottle).write(to: folder.appendingPathComponent(Self.metadataName), options: .atomic)
    }

    public func validate(name: String, excluding id: UUID? = nil) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { throw AppError("Give the bottle a name.") }
        if trimmed.count > 60 { throw AppError("Bottle names can be up to 60 characters.") }
        if trimmed.contains("/") || trimmed.contains(":") || trimmed.hasPrefix(".") {
            throw AppError("Bottle names can't contain “/” or “:” or start with a period.")
        }
        if all().contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            throw AppError("A bottle named “\(trimmed)” already exists.")
        }
        return trimmed
    }

    public func create(name: String, windows: WindowsVersion, graphics: GraphicsBackend) throws -> Bottle {
        let bottle = Bottle(name: try validate(name: name), windowsVersion: windows, graphics: graphics)
        try save(bottle)
        try FileManager.default.createDirectory(at: paths.prefix(for: bottle), withIntermediateDirectories: true)
        return bottle
    }

    public func rename(_ bottle: Bottle, to name: String) throws -> Bottle {
        var renamed = bottle
        renamed.name = try validate(name: name, excluding: bottle.id)
        try save(renamed)
        return renamed
    }

    public func delete(_ bottle: Bottle) throws {
        try FileManager.default.removeItem(at: paths.directory(for: bottle))
        try? FileManager.default.removeItem(at: paths.log(for: bottle))
    }

    public func duplicate(_ bottle: Bottle, as name: String) throws -> Bottle {
        var copy = bottle
        copy.id = UUID()
        copy.name = try validate(name: name)
        copy.createdAt = Date()
        // Absolute program paths that point inside the old bottle must follow the copy.
        let oldPrefix = paths.prefix(for: bottle).path
        let newPrefix = paths.prefix(for: copy).path
        copy.pinned = copy.pinned.map { $0.replacingOccurrences(of: oldPrefix, with: newPrefix) }
        try FileManager.default.copyItem(at: paths.directory(for: bottle), to: paths.directory(for: copy))
        try save(copy)
        return copy
    }

    public func export(_ bottle: Bottle, to archive: URL) async throws {
        let status = try await Shell.run(URL(fileURLWithPath: "/usr/bin/tar"),
                                         ["-czf", archive.path, "-C", paths.bottles.path, bottle.id.uuidString])
        if status != 0 { throw AppError("Couldn't archive the bottle (tar exited with \(status)).") }
    }

    public func restore(from archive: URL) async throws -> Bottle {
        let fm = FileManager.default
        let staging = paths.root.appendingPathComponent("restore-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let status = try await Shell.run(URL(fileURLWithPath: "/usr/bin/tar"), ["-xzf", archive.path, "-C", staging.path])
        if status != 0 { throw AppError("That file isn't a readable bottle archive.") }

        let folders = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
        guard folders.count == 1, var bottle = load(folders[0]) else {
            throw AppError("That archive doesn't contain a Decanter bottle.")
        }
        bottle.id = UUID()
        var name = bottle.name
        var counter = 2
        while (try? validate(name: name)) == nil && counter < 100 {
            name = "\(bottle.name) \(counter)"
            counter += 1
        }
        bottle.name = try validate(name: name)
        try fm.createDirectory(at: paths.bottles, withIntermediateDirectories: true)
        try fm.moveItem(at: folders[0], to: paths.directory(for: bottle))
        try save(bottle)
        return bottle
    }
}
