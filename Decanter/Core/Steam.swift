import Foundation

/// Reads just enough of Steam's text files to list the installed games.
public enum Steam {
    public struct Game: Hashable, Sendable {
        public let appID: String
        public let name: String
        /// The steamapps folder that holds it.
        public let library: URL
        /// The folder name inside steamapps/common, when the manifest gives one.
        public var installDir: String = ""

        /// Where the game's own files are.
        public var folder: URL? {
            guard !installDir.isEmpty, !installDir.contains("/") else { return nil }
            return library.appendingPathComponent("common").appendingPathComponent(installDir)
        }
    }

    public indirect enum Value: Equatable, Sendable {
        case text(String)
        case table([String: Value])

        public var text: String? { if case .text(let t) = self { return t } else { return nil } }
        public var table: [String: Value]? { if case .table(let t) = self { return t } else { return nil } }
    }

    /// Valve's "KeyValues" format: "key" "value" or "key" { ... }. Keys are lowercased.
    public static func parse(_ source: String) -> [String: Value] {
        var tokens: [(text: String, isString: Bool)] = []
        var iterator = source.unicodeScalars.makeIterator()
        while let c = iterator.next() {
            if c == "{" || c == "}" {
                tokens.append((String(c), false))
            } else if c == "\"" {
                var word = String.UnicodeScalarView()
                while let next = iterator.next(), next != "\"" {
                    if next == "\\", let escaped = iterator.next() {
                        word.append(escaped == "n" ? "\n" : escaped == "t" ? "\t" : escaped)
                    } else {
                        word.append(next)
                    }
                }
                tokens.append((String(word), true))
            } else if c == "/" {
                while let next = iterator.next(), next != "\n" {}
            }
        }

        var index = 0
        func table(depth: Int) -> [String: Value] {
            var result: [String: Value] = [:]
            while index < tokens.count {
                let key = tokens[index]
                index += 1
                if !key.isString {
                    if key.text == "}" { return result }
                    continue
                }
                guard index < tokens.count else { break }
                let next = tokens[index]
                index += 1
                if next.isString {
                    result[key.text.lowercased()] = .text(next.text)
                } else if next.text == "{" && depth < 16 {
                    result[key.text.lowercased()] = .table(table(depth: depth + 1))
                } else {
                    return result
                }
            }
            return result
        }
        return table(depth: 0)
    }

    private static func isTool(appID: String, name: String) -> Bool {
        appID == "228980" || ["Proton", "Steam Linux Runtime", "Steamworks"].contains { name.hasPrefix($0) }
    }

    /// Every steamapps folder: the main one and any extra libraries the user added.
    static func libraries(of root: URL, resolve: (String) -> URL?) -> [URL] {
        let main = root.appendingPathComponent("steamapps", isDirectory: true)
        var result = [main]
        if let text = try? String(contentsOf: main.appendingPathComponent("libraryfolders.vdf"), encoding: .utf8),
           let folders = parse(text)["libraryfolders"]?.table {
            for key in folders.keys.sorted() {
                guard let path = folders[key]?.table?["path"]?.text, let url = resolve(path) else { continue }
                let extra = url.appendingPathComponent("steamapps", isDirectory: true)
                if !result.contains(where: { $0.standardizedFileURL.path.lowercased() == extra.standardizedFileURL.path.lowercased() }) {
                    result.append(extra)
                }
            }
        }
        return result
    }

    /// Games that have finished installing under one copy of Steam.
    public static func games(root: URL, resolve: (String) -> URL?) -> [Game] {
        var games: [String: Game] = [:]
        for library in libraries(of: root, resolve: resolve) {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? []
            for file in files where file.hasPrefix("appmanifest_") && file.hasSuffix(".acf") {
                guard let text = try? String(contentsOf: library.appendingPathComponent(file), encoding: .utf8),
                      let app = parse(text)["appstate"]?.table,
                      let id = app["appid"]?.text, !id.isEmpty, id.allSatisfy(\.isNumber),
                      let name = app["name"]?.text, !name.isEmpty,
                      !isTool(appID: id, name: name) else { continue }
                // Bit 4 means fully installed.
                if let flags = app["stateflags"]?.text.flatMap(Int.init), flags & 4 == 0 { continue }
                games[id] = Game(appID: id, name: name, library: library, installDir: app["installdir"]?.text ?? "")
            }
        }
        return games.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static var macRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Steam")
    }

    /// The tall "box art" Steam shows in its library. Older and newer games use different addresses,
    /// so a missing picture is normal.
    public static func coverAddress(appID: String) -> URL? {
        guard !appID.isEmpty, appID.allSatisfy(\.isNumber) else { return nil }
        return URL(string: "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appID)/library_600x900.jpg")
    }

    /// Art that Steam itself already saved.
    public static func cachedCover(appID: String, root: URL) -> URL? {
        let cache = root.appendingPathComponent("appcache/librarycache")
        return [cache.appendingPathComponent("\(appID)/library_600x900.jpg"),
                cache.appendingPathComponent("\(appID)_library_600x900.jpg")]
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
