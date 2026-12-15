import Foundation

/// One thing in the launcher, wherever it comes from.
public struct LibraryEntry: Identifiable, Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case windows(bottle: UUID, program: Program)
        case macApp(URL)
        /// A nil bottle means the Mac version of Steam.
        case steam(appID: String, bottle: UUID?)
    }

    public let id: String
    public var name: String
    public let source: Source
    public var isFavorite = false
    public var isHidden = false
    public var lastPlayed: Date?
    /// A picture the user chose, or one Steam already had.
    public var cover: URL?

    public var isWindows: Bool {
        switch source {
        case .windows: return true
        case .macApp: return false
        case .steam(_, let bottle): return bottle != nil
        }
    }

    public var bottleID: UUID? {
        switch source {
        case .windows(let bottle, _): return bottle
        case .macApp: return nil
        case .steam(_, let bottle): return bottle
        }
    }
}

/// What the user arranged: added apps, order, favorites and so on.
public struct LibraryData: Codable, Equatable, Sendable {
    public var macApps: [String] = []
    public var order: [String] = []
    public var favorites: Set<String> = []
    public var hidden: Set<String> = []
    public var lastPlayed: [String: Date] = [:]
    public var names: [String: String] = [:]
    /// File names inside the Covers folder.
    public var covers: [String: String] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        macApps = try c.decodeIfPresent([String].self, forKey: .macApps) ?? []
        order = try c.decodeIfPresent([String].self, forKey: .order) ?? []
        favorites = try c.decodeIfPresent(Set<String>.self, forKey: .favorites) ?? []
        hidden = try c.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? []
        lastPlayed = try c.decodeIfPresent([String: Date].self, forKey: .lastPlayed) ?? [:]
        names = try c.decodeIfPresent([String: String].self, forKey: .names) ?? [:]
        covers = try c.decodeIfPresent([String: String].self, forKey: .covers) ?? [:]
    }

    public static func id(forMacApp url: URL) -> String { "mac:\(url.standardizedFileURL.path)" }

    public mutating func add(macApp url: URL) {
        let path = url.standardizedFileURL.path
        if !macApps.contains(path) { macApps.append(path) }
        hidden.remove(Self.id(forMacApp: url))
    }

    public mutating func remove(macApp url: URL) {
        let path = url.standardizedFileURL.path
        macApps.removeAll { $0 == path }
        let id = Self.id(forMacApp: url)
        order.removeAll { $0 == id }
        favorites.remove(id)
        hidden.remove(id)
        lastPlayed[id] = nil
        names[id] = nil
    }

    public mutating func toggleFavorite(_ id: String) {
        if favorites.remove(id) == nil { favorites.insert(id) }
    }

    /// Items the user has arranged come first, in their order; new ones follow by name.
    public func sorted(_ items: [LibraryEntry]) -> [LibraryEntry] {
        var position: [String: Int] = [:]
        for (index, id) in order.enumerated() where position[id] == nil { position[id] = index }
        return items.sorted { a, b in
            switch (position[a.id], position[b.id]) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil):
                let byName = a.name.localizedCaseInsensitiveCompare(b.name)
                return byName == .orderedSame ? a.id < b.id : byName == .orderedAscending
            }
        }
    }

    /// Drops `id` onto `target`: it takes that spot and the rest shift along.
    /// `all` is every item's id in the order currently shown.
    public mutating func move(_ id: String, to target: String, all: [String]) {
        guard id != target, let from = all.firstIndex(of: id), let to = all.firstIndex(of: target) else { return }
        var next = all
        next.remove(at: from)
        next.insert(id, at: to)
        order = next
    }

    /// Moves one place left or right within what's on screen, which may be a filtered list.
    public mutating func shift(_ id: String, by offset: Int, visible: [String], all: [String]) {
        guard let index = visible.firstIndex(of: id), visible.indices.contains(index + offset) else { return }
        move(id, to: visible[index + offset], all: all)
    }
}

public struct LibraryStore: Sendable {
    public let paths: AppPaths
    public init(paths: AppPaths) { self.paths = paths }

    private var file: URL { paths.root.appendingPathComponent("library.json") }

    public func load() -> LibraryData {
        guard let data = try? Data(contentsOf: file) else { return LibraryData() }
        if let library = try? JSONDecoder().decode(LibraryData.self, from: data) { return library }
        // Keep an unreadable file instead of overwriting the user's arrangement with nothing.
        try? FileManager.default.removeItem(at: file.appendingPathExtension("broken"))
        try? FileManager.default.copyItem(at: file, to: file.appendingPathExtension("broken"))
        return LibraryData()
    }

    public func save(_ library: LibraryData) throws {
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        try JSONEncoder().encode(library).write(to: file, options: .atomic)
    }

    public func coverURL(_ name: String) -> URL { paths.covers.appendingPathComponent(name) }

    /// Copies a picture in, so it survives the original being moved.
    public func setCover(_ picture: URL, for id: String, in library: inout LibraryData) throws {
        try FileManager.default.createDirectory(at: paths.covers, withIntermediateDirectories: true)
        let name = UUID().uuidString + "." + (picture.pathExtension.isEmpty ? "img" : picture.pathExtension.lowercased())
        try FileManager.default.copyItem(at: picture, to: coverURL(name))
        clearCover(for: id, in: &library)
        library.covers[id] = name
    }

    public func clearCover(for id: String, in library: inout LibraryData) {
        if let old = library.covers.removeValue(forKey: id) { try? FileManager.default.removeItem(at: coverURL(old)) }
    }
}

/// Gathers everything launchable into one list.
public struct LibraryScanner: Sendable {
    public let paths: AppPaths
    public let macSteam: URL?

    public init(paths: AppPaths, macSteam: URL? = Steam.macRoot) {
        self.paths = paths
        self.macSteam = macSteam
    }

    public func steamCoverFile(_ appID: String) -> URL { paths.covers.appendingPathComponent("steam-\(appID).jpg") }

    private func downloadedCover(_ appID: String) -> URL? {
        let file = steamCoverFile(appID)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    public func items(bottles: [Bottle], library: LibraryData) -> [LibraryEntry] {
        var items: [LibraryEntry] = []

        for bottle in bottles {
            let prefix = paths.prefix(for: bottle)
            for program in ProgramScanner(prefix: prefix).scan(pinned: bottle.pinned, hidden: bottle.hidden) {
                items.append(LibraryEntry(id: "win:\(bottle.id.uuidString):\(program.id)", name: program.name,
                                         source: .windows(bottle: bottle.id, program: program)))
            }
            if let root = WindowsPath.resolve(#"C:\Program Files (x86)\Steam"#, prefix: prefix) {
                for game in Steam.games(root: root, resolve: { WindowsPath.resolve($0, prefix: prefix) }) {
                    var item = LibraryEntry(id: "steam:\(bottle.id.uuidString):\(game.appID)", name: game.name,
                                           source: .steam(appID: game.appID, bottle: bottle.id))
                    item.cover = Steam.cachedCover(appID: game.appID, root: root) ?? downloadedCover(game.appID)
                    items.append(item)
                }
            }
        }

        for path in library.macApps {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard let app = MacApps.describe(url) else { continue }
            items.append(LibraryEntry(id: LibraryData.id(forMacApp: url), name: app.name, source: .macApp(app.url)))
        }

        if let macSteam {
            for game in Steam.games(root: macSteam, resolve: { URL(fileURLWithPath: $0) }) {
                var item = LibraryEntry(id: "macsteam:\(game.appID)", name: game.name,
                                       source: .steam(appID: game.appID, bottle: nil))
                item.cover = Steam.cachedCover(appID: game.appID, root: macSteam) ?? downloadedCover(game.appID)
                items.append(item)
            }
        }

        for index in items.indices {
            let id = items[index].id
            if let name = library.names[id] { items[index].name = name }
            items[index].isFavorite = library.favorites.contains(id)
            items[index].isHidden = library.hidden.contains(id)
            items[index].lastPlayed = library.lastPlayed[id]
            if let cover = library.covers[id] { items[index].cover = LibraryStore(paths: paths).coverURL(cover) }
        }
        return library.sorted(items)
    }
}
