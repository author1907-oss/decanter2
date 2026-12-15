import Foundation
import XCTest
@testable import BottleKit

final class LibraryTests: XCTestCase {
    private var root: URL!
    private var paths: AppPaths!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
        paths = AppPaths(root: root.appendingPathComponent("Decanter"), shortcuts: root.appendingPathComponent("Apps"))
        try paths.prepare()
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: root) }

    private func write(_ url: URL, _ text: String) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func makeApp(_ name: String, category: String, in folder: URL) throws -> URL {
        let app = folder.appendingPathComponent("\(name).app", isDirectory: true)
        try write(app.appendingPathComponent("Contents/Info.plist"), """
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict><key>LSApplicationCategoryType</key><string>\(category)</string></dict></plist>
            """)
        return app
    }

    private func manifest(_ id: String, _ name: String, flags: Int = 4) -> String {
        "\"AppState\"\n{\n\t\"appid\"\t\t\"\(id)\"\n\t\"name\"\t\t\"\(name)\"\n\t\"StateFlags\"\t\t\"\(flags)\"\n\t\"UserConfig\" { \"name\" \"not this one\" }\n}\n"
    }

    func testMacGamesAreFoundAndOtherAppsAreNot() throws {
        let folder = root.appendingPathComponent("Applications")
        _ = try makeApp("Racer", category: "public.app-category.racing-games", in: folder)
        _ = try makeApp("Chess", category: "public.app-category.games", in: folder.appendingPathComponent("Board"))
        let editor = try makeApp("Editor", category: "public.app-category.productivity", in: folder)
        let shortcut = try makeApp("Windows Game", category: "public.app-category.games", in: folder)
        try write(shortcut.appendingPathComponent("Contents/Resources/DecanterShortcut.json"), "{}")
        XCTAssertEqual(MacApps.games(in: [folder]).map(\.name), ["Chess", "Racer"])
        XCTAssertEqual(MacApps.describe(editor)?.isGame, false, "any app can still be added by hand")
        XCTAssertNil(MacApps.describe(shortcut))
    }

    func testSteamGamesComeFromEveryLibraryAndSkipTools() throws {
        let steam = root.appendingPathComponent("Steam")
        let other = root.appendingPathComponent("Other Drive")
        try write(steam.appendingPathComponent("steamapps/libraryfolders.vdf"),
                  "\"libraryfolders\" { \"0\" { \"path\" \"\(steam.path)\" } \"1\" { \"path\" \"D:\\\\Games\" } }")
        try write(steam.appendingPathComponent("steamapps/appmanifest_70.acf"), manifest("70", "Half \\\"Quoted\\\""))
        try write(steam.appendingPathComponent("steamapps/appmanifest_228980.acf"), manifest("228980", "Steamworks Common Redistributables"))
        try write(steam.appendingPathComponent("steamapps/appmanifest_9.acf"), manifest("9", "Still Downloading", flags: 1026))
        try write(other.appendingPathComponent("steamapps/appmanifest_400.acf"), manifest("400", "Portal"))
        try write(steam.appendingPathComponent("steamapps/appmanifest_bad.acf"), "\"AppState\" { \"appid\" ")
        let games = Steam.games(root: steam) { $0 == #"D:\Games"# ? other : URL(fileURLWithPath: $0) }
        XCTAssertEqual(games.map(\.name), ["Half \"Quoted\"", "Portal"])
        XCTAssertEqual(games.map(\.appID), ["70", "400"])
        XCTAssertNil(Steam.coverAddress(appID: "../x"))
    }

    func testArrangingTheLibrary() throws {
        var library = LibraryData()
        func items(_ names: [String]) -> [LibraryEntry] {
            names.map { LibraryEntry(id: $0, name: $0, source: .macApp(URL(fileURLWithPath: "/\($0).app"))) }
        }
        let everything = items(["d", "b", "a", "c"])
        func shown() -> [String] { library.sorted(everything).map(\.id) }
        XCTAssertEqual(shown(), ["a", "b", "c", "d"])
        library.move("d", to: "a", all: shown())
        XCTAssertEqual(shown(), ["d", "a", "b", "c"])
        library.move("d", to: "c", all: shown())
        XCTAssertEqual(shown(), ["a", "b", "c", "d"])
        // Only a and c on screen (say, favorites): moving right jumps past the hidden b.
        library.shift("a", by: 1, visible: ["a", "c"], all: shown())
        XCTAssertEqual(shown(), ["b", "c", "a", "d"])
        library.shift("b", by: -1, visible: ["b", "c"], all: shown())
        XCTAssertEqual(shown(), ["b", "c", "a", "d"], "nothing to the left")
        XCTAssertEqual(library.sorted(items(["new", "a"])).map(\.id), ["a", "new"])
    }

    func testDesktopLinksNeverReplaceTheUsersFiles() throws {
        let builder = ShortcutBuilder(paths: paths)
        let app = try makeApp("Game", category: "public.app-category.games", in: root.appendingPathComponent("Apps"))
        try write(paths.desktop.appendingPathComponent("Game.app"), "something of the user's")
        let link = try builder.addToDesktop(app)
        XCTAssertEqual(link.lastPathComponent, "Game 2.app")
        XCTAssertEqual(try builder.addToDesktop(app), link, "adding twice makes one link")
        builder.removeDesktopLinks(to: app)
        XCTAssertNil(try? fm.attributesOfItem(atPath: link.path))
        XCTAssertTrue(fm.fileExists(atPath: paths.desktop.appendingPathComponent("Game.app").path))
        XCTAssertTrue(fm.fileExists(atPath: app.path))
    }

    func testBigScreenNavigation() {
        var state = LauncherState()
        let ids = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(state.handle(.left, ids: ids, columns: 3), .none)
        XCTAssertEqual(state.handle(.right, ids: ids, columns: 3), .none)
        XCTAssertEqual(state.handle(.select, ids: ids, columns: 3), .launch("b"))
        XCTAssertEqual(state.handle(.down, ids: ids, columns: 3), .none, "a row only exists in the grid")
        _ = state.handle(.layout, ids: ids, columns: 3)
        _ = state.handle(.down, ids: ids, columns: 3)
        XCTAssertEqual(state.index, 4)
        _ = state.handle(.up, ids: ids, columns: 3)
        XCTAssertEqual(state.index, 1)
        _ = state.handle(.move, ids: ids, columns: 3)
        XCTAssertEqual(state.handle(.right, ids: ids, columns: 3), .shift("b", by: 1))
        XCTAssertEqual(state.handle(.back, ids: ids, columns: 3), .none, "back first puts the tile down")
        XCTAssertEqual(state.handle(.back, ids: ids, columns: 3), .exit)
        XCTAssertEqual(state.handle(.favorite, ids: ids, columns: 3), .toggleFavorite("c"))
        _ = state.handle(.previousTab, ids: ids, columns: 3)
        XCTAssertEqual(state.tab, .favorites)
        XCTAssertEqual(state.index, 0)
        XCTAssertEqual(state.handle(.select, ids: [], columns: 3), .none)
        state.tab = .recent
        _ = state.handle(.move, ids: ids, columns: 3)
        XCTAssertFalse(state.isMoving)
        state.index = 9
        state.clamp(count: 2)
        XCTAssertEqual(state.index, 1)
    }

    func testTabsFilterTheLibrary() {
        func item(_ id: String, mac: Bool, favorite: Bool = false, hidden: Bool = false, played: TimeInterval? = nil) -> LibraryEntry {
            var item = LibraryEntry(id: id, name: id, source: mac ? .macApp(URL(fileURLWithPath: "/a.app")) : .steam(appID: "1", bottle: UUID()))
            item.isFavorite = favorite
            item.isHidden = hidden
            item.lastPlayed = played.map { Date(timeIntervalSince1970: $0) }
            return item
        }
        let items = [item("w", mac: false, played: 1), item("m", mac: true, favorite: true, played: 2), item("x", mac: true, hidden: true)]
        XCTAssertEqual(LauncherTab.all.filter(items).map(\.id), ["w", "m"])
        XCTAssertEqual(LauncherTab.recent.filter(items).map(\.id), ["m", "w"])
        XCTAssertEqual(LauncherTab.favorites.filter(items).map(\.id), ["m"])
        XCTAssertEqual(LauncherTab.windows.filter(items).map(\.id), ["w"])
        XCTAssertEqual(LauncherTab.mac.filter(items).map(\.id), ["m"])
    }

    func testAutomaticGraphicsAndRunnerChoice() throws {
        let bottle = try BottleStore(paths: paths).create(name: "Auto", windows: .win11, graphics: .auto)
        let stable = Engine(id: "wine-stable-11.0", kind: .wine, wine: URL(fileURLWithPath: "/x/wine"))
        let runner = try RunnerFactory.make(for: bottle, paths: paths, engines: [stable])
        XCTAssertEqual(runner.bottle.graphics, .wined3d, "without DXMT, Automatic is Wine's own graphics")
        let toolkit = Engine(id: "gptk-3", kind: .gptk, wine: URL(fileURLWithPath: "/y/wine64"))
        var metal = bottle
        metal.graphics = .d3dmetal
        metal.msync = false
        let second = try RunnerFactory.make(for: metal, paths: paths, engines: [stable, toolkit])
        XCTAssertEqual(second.engine.id, "gptk-3")
        XCTAssertNil(second.overrides()["WINEMSYNC"])
        XCTAssertThrowsError(try RunnerFactory.make(for: bottle, paths: paths, engines: []))
    }

    func testSmallParsersAndCatalog() {
        XCTAssertEqual(InstalledApp.parse("err: noise\n{B}|||Zed\r\nkey|||Alpha App\n|||nameless\n"),
                       [InstalledApp(id: "key", name: "Alpha App"), InstalledApp(id: "{B}", name: "Zed")])
        XCTAssertTrue(WineRunner.isValidDebugChannels("+seh,-all,warn+module"))
        XCTAssertFalse(WineRunner.isValidDebugChannels("$(x)"))
        XCTAssertEqual(CatalogEntry.search("steam").map(\.id), ["steam"])
        XCTAssertEqual(Set(CatalogEntry.all.map(\.id)).count, CatalogEntry.all.count)
    }

    func testLibraryGathersEverySourceAndRemembersChoices() throws {
        let store = BottleStore(paths: paths)
        let bottle = try store.create(name: "Games", windows: .win11, graphics: .wined3d)
        let drive = paths.driveC(for: bottle)
        try write(drive.appendingPathComponent("Games/Blocks/blocks.exe"), "MZ")
        let steam = drive.appendingPathComponent("Program Files (x86)/Steam")
        try write(steam.appendingPathComponent("steamapps/appmanifest_400.acf"), manifest("400", "Portal"))
        let app = try makeApp("Racer", category: "public.app-category.racing-games", in: root.appendingPathComponent("Mac"))
        let macSteam = root.appendingPathComponent("MacSteam")
        try write(macSteam.appendingPathComponent("steamapps/appmanifest_620.acf"), manifest("620", "Portal 2"))

        let libraryStore = LibraryStore(paths: paths)
        var data = LibraryData()
        data.add(macApp: app)
        data.add(macApp: app)
        XCTAssertEqual(data.macApps.count, 1)
        let scanner = LibraryScanner(paths: paths, macSteam: macSteam)
        var items = scanner.items(bottles: store.all(), library: data)
        XCTAssertEqual(items.map(\.name), ["blocks", "Portal", "Portal 2", "Racer"])
        XCTAssertEqual(items.map(\.isWindows), [true, true, false, false])

        let picture = root.appendingPathComponent("art.PNG")
        try write(picture, "png")
        let racer = try XCTUnwrap(items.last)
        try libraryStore.setCover(picture, for: racer.id, in: &data)
        data.toggleFavorite(racer.id)
        data.move(racer.id, to: items[0].id, all: items.map(\.id))
        data.lastPlayed[racer.id] = Date()
        data.names[racer.id] = "Racer Deluxe"
        try libraryStore.save(data)
        XCTAssertEqual(libraryStore.load(), data)
        items = scanner.items(bottles: store.all(), library: libraryStore.load())
        XCTAssertEqual(items.first?.name, "Racer Deluxe")
        XCTAssertEqual(items.first?.isFavorite, true)
        let cover = try XCTUnwrap(items.first?.cover)
        XCTAssertTrue(fm.fileExists(atPath: cover.path))
        libraryStore.clearCover(for: racer.id, in: &data)
        XCTAssertFalse(fm.fileExists(atPath: cover.path))
        data.remove(macApp: app)
        XCTAssertEqual(scanner.items(bottles: store.all(), library: data).count, 3)
        XCTAssertTrue(fm.fileExists(atPath: app.path), "removing from the launcher never touches the app")

        try write(paths.root.appendingPathComponent("library.json"), "{ not json")
        XCTAssertEqual(libraryStore.load(), LibraryData())
        XCTAssertTrue(fm.fileExists(atPath: paths.root.appendingPathComponent("library.json.broken").path))
    }
}
