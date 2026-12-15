import Foundation

/// The one-click list in the install window.
public struct CatalogEntry: Identifiable, Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        /// The maker's own installer, downloaded directly.
        case download(URL, fileName: String)
        /// No stable direct address, so the maker's page opens and the user picks the downloaded file.
        case page(URL)
    }

    public let id: String
    public let name: String
    public let note: String
    public let source: Source

    private static func direct(_ id: String, _ name: String, _ address: String, _ file: String, _ note: String) -> CatalogEntry {
        CatalogEntry(id: id, name: name, note: note, source: .download(URL(string: address)!, fileName: file))
    }

    private static func web(_ id: String, _ name: String, _ address: String, _ note: String) -> CatalogEntry {
        CatalogEntry(id: id, name: name, note: note, source: .page(URL(string: address)!))
    }

    public static let all: [CatalogEntry] = [
        direct("steam", "Steam", "https://cdn.cloudflare.steamstatic.com/client/installer/SteamSetup.exe",
               "SteamSetup.exe", "Use the “Newest” Wine. A black window can be fixed in the bottle's settings."),
        direct("epic", "Epic Games Launcher",
               "https://launcher-public-service-prod06.ol.epicgames.com/launcher/api/installer/download/EpicGamesLauncherInstaller.msi",
               "EpicGamesLauncherInstaller.msi", "Some games need launch arguments or extra components."),
        direct("gog", "GOG Galaxy", "https://webinstallers.gog-statics.com/download/GOG_Galaxy_2.0.exe",
               "GOG_Galaxy_2.0.exe", "GOG's games can also be installed without it."),
        direct("ubisoft", "Ubisoft Connect",
               "https://ubistatic3-a.akamaihd.net/orbit/launcher_installer/UbisoftConnectInstaller.exe",
               "UbisoftConnectInstaller.exe", "Turning off its in-game overlay often helps."),
        direct("battlenet", "Battle.net",
               "https://www.battle.net/download/getInstallerForGame?os=win&version=LIVE&gameProgram=BATTLENET_APP",
               "Battle.net-Setup.exe", "Updates to Battle.net break it from time to time."),
        web("ea", "EA app", "https://www.ea.com/ea-app", "Download the Windows installer, then choose it here."),
        web("rockstar", "Rockstar Games Launcher", "https://socialclub.rockstargames.com/rockstar-games-launcher",
            "Its window can stay blank on Wine."),
        web("itch", "itch", "https://itch.io/app", "Download the Windows installer, then choose it here."),
        web("7zip", "7-Zip", "https://www.7-zip.org/download.html", "Take the 64-bit Windows installer."),
        web("notepadpp", "Notepad++", "https://notepad-plus-plus.org/downloads/", "Take the 64-bit installer."),
    ]

    public static func search(_ text: String) -> [CatalogEntry] {
        let query = text.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }
}
