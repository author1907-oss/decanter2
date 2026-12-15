import Foundation

public struct MacApp: Hashable, Sendable {
    public let url: URL
    public let name: String
    public let isGame: Bool
}

/// Native Mac apps, so the launcher can hold them next to Windows programs.
public enum MacApps {
    /// Nil if the folder isn't an app, or is one of Decanter's own Windows shortcuts.
    public static func describe(_ url: URL) -> MacApp? {
        guard url.pathExtension.lowercased() == "app",
              !FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Resources/\(ShortcutBuilder.marker).json").path),
              let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let info = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
        else { return nil }
        let category = (info["LSApplicationCategoryType"] as? String ?? "").lowercased()
        // The file name is what Finder shows, so it's what people recognise.
        return MacApp(url: url.standardizedFileURL, name: url.deletingPathExtension().lastPathComponent,
                      isGame: category.hasPrefix("public.app-category.") && category.hasSuffix("games"))
    }

    public static var defaultFolders: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    /// Apps that call themselves games, looking one folder deep.
    public static func games(in folders: [URL]) -> [MacApp] {
        let fm = FileManager.default
        var found: [MacApp] = []
        func scan(_ folder: URL, depth: Int) {
            for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                if item.pathExtension.lowercased() == "app" {
                    if let app = describe(item), app.isGame { found.append(app) }
                } else if depth > 0 && item.hasDirectoryPath {
                    scan(item, depth: depth - 1)
                }
            }
        }
        for folder in folders { scan(folder, depth: 1) }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
