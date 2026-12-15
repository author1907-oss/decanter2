import XCTest
@testable import BottleKit

final class GameFixTests: XCTestCase {
    private var root: URL!
    private var paths: AppPaths!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("gamefix-\(UUID().uuidString)", isDirectory: true)
        paths = AppPaths(root: root.appendingPathComponent("support"), shortcuts: root.appendingPathComponent("shortcuts"))
        try paths.prepare()
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: root) }

    private func plainWineEngine() throws -> Engine {
        let wine = paths.engines.appendingPathComponent("wine-stable-1/bin/wine")
        try fm.createDirectory(at: wine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: wine)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)
        return Engine(id: "wine-stable-1", kind: .wine, wine: wine)
    }

    func testSettingsSavedByOlderVersionsStillLoad() throws {
        let old = #"{"arguments":"-windowed","environment":"A=1"}"#
        let options = try JSONDecoder().decode(LaunchOptions.self, from: Data(old.utf8))
        XCTAssertEqual(options.arguments, "-windowed")
        XCTAssertEqual(options.environment, "A=1")
        XCTAssertNil(options.graphics)
        XCTAssertEqual(options.dllOverrides, "")

        var changed = options
        changed.graphics = .dxvk
        changed.dllOverrides = "msvcp140=n,b"
        let again = try JSONDecoder().decode(LaunchOptions.self, from: JSONEncoder().encode(changed))
        XCTAssertEqual(again, changed)
        XCTAssertFalse(changed.isEmpty)
        XCTAssertTrue(LaunchOptions().isEmpty)
        XCTAssertFalse(LaunchOptions(graphics: .dxmt).isEmpty)
    }

    func testDLLOverridesAreChecked() {
        let good = LaunchOptions.cleanDLLOverrides("msvcp140=n,b; xaudio2_7=n ;d3d9=b")
        XCTAssertEqual(good.value, "msvcp140=n,b;xaudio2_7=n;d3d9=b")
        XCTAssertEqual(good.rejected, [])

        let bad = LaunchOptions.cleanDLLOverrides("ok=n,b;evil=n;rm -rf=n;x=$(id);=n;y=zz")
        XCTAssertEqual(bad.value, "ok=n,b;evil=n")
        XCTAssertEqual(bad.rejected.count, 4)
    }

    func testRecipesAddSettingsWithoutRepeatingThem() {
        let windowed = GameFixes.recipes.first { $0.id == "windowed" }!
        var options = LaunchOptions(arguments: "-skipintro")
        options = windowed.applied(to: options)
        options = windowed.applied(to: options)
        XCTAssertEqual(options.arguments, "-skipintro -windowed")

        let vc = GameFixes.recipes.first { $0.id == "vcruntime" }!
        options = LaunchOptions(dllOverrides: "msvcp140=b;other=n")
        options = vc.applied(to: options)
        let entries = options.dllOverrides.split(separator: ";").map(String.init)
        XCTAssertEqual(entries.filter { $0.hasPrefix("msvcp140=") }, ["msvcp140=n,b"], "the new entry replaces the old one")
        XCTAssertTrue(entries.contains("other=n"))

        let sync = GameFixes.recipes.first { $0.id == "no-msync" }!
        XCTAssertEqual(LaunchOptions.parse(environment: sync.applied(to: LaunchOptions(environment: "A=1")).environment).values,
                       ["A": "1", "WINEMSYNC": "0"])
    }

    func testGameOwnGraphicsAndDLLOverridesReachTheRunner() throws {
        let engine = try plainWineEngine()
        var bottle = Bottle(name: "Games", windowsVersion: .win10, graphics: .wined3d)
        bottle.launchOptions["steam-app-1"] = LaunchOptions(environment: "FOO=bar", graphics: .dxvk,
                                                           dllOverrides: "msvcp140=n,b")
        let program = Program(id: "steam-app-1", name: "Game", file: root, target: nil, iconFile: nil,
                              iconIndex: 0, isPinned: false)
        let other = Program(id: "other.exe", name: "Other", file: root, target: nil, iconFile: nil,
                            iconIndex: 0, isPinned: false)

        let plain = WineRunner(engine: engine, bottle: bottle, paths: paths)
        XCTAssertEqual(plain.bottle.graphics, .wined3d, "the bottle itself is unchanged")

        let own = WineRunner(engine: engine, bottle: bottle.applyingFix(for: program.id), paths: paths)
        XCTAssertEqual(own.bottle.graphics, .dxvk)
        let env = own.environment(for: program)
        XCTAssertEqual(env["FOO"], "bar")
        XCTAssertEqual(env["DXVK_ASYNC"], "1")
        let overrides = try XCTUnwrap(env["WINEDLLOVERRIDES"])
        XCTAssertTrue(overrides.contains("d3d9,d3d10core,d3d11=n,b"), "DXVK also draws DirectX 9 games")
        XCTAssertTrue(overrides.hasSuffix("msvcp140=n,b"), "the game's own entries come last")

        // Another program in the same bottle keeps the bottle's settings.
        XCTAssertEqual(bottle.applyingFix(for: other.id).graphics, .wined3d)
        XCTAssertNil(own.environment(for: other)["FOO"])
        XCTAssertFalse(own.environment(for: other)["WINEDLLOVERRIDES"]?.contains("msvcp140") ?? false)
    }

    func testDXVKAlsoInstallsDirectX9() throws {
        let release = paths.dxvk.appendingPathComponent("v2")
        let prefix = root.appendingPathComponent("prefix")
        func write(_ url: URL, _ text: String) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        for name in ["d3d9", "d3d10core", "d3d11"] {
            try write(release.appendingPathComponent("x64/\(name).dll"), "dxvk-\(name)")
            try write(prefix.appendingPathComponent("drive_c/windows/system32/\(name).dll"), "wine-\(name)")
        }
        try DXVK.install(from: release, into: prefix)
        let system32 = prefix.appendingPathComponent("drive_c/windows/system32")
        XCTAssertEqual(try String(contentsOf: system32.appendingPathComponent("d3d9.dll"), encoding: .utf8), "dxvk-d3d9")
        try DXVK.remove(from: prefix)
        XCTAssertEqual(try String(contentsOf: system32.appendingPathComponent("d3d9.dll"), encoding: .utf8), "wine-d3d9")
    }

    func testDeadpoolPresetAndGraphicsOrder() throws {
        let preset = try XCTUnwrap(GameFixes.preset(forGameNamed: "Deadpool"))
        XCTAssertEqual(preset.recipe.applied(to: LaunchOptions()).graphics, .dxvk)
        XCTAssertNotNil(GameFixes.preset(forGameNamed: " deadpool (2013) "))
        XCTAssertNil(GameFixes.preset(forGameNamed: "Deadpool Pinball"), "only the exact game name matches")
        XCTAssertNotNil(GameFixes.note(forGameNamed: "Drunken Goddess Reflux"))

        XCTAssertEqual(GameFixes.graphicsCandidates(d3dmetal: true, dxmt: true, dxvk: true),
                       [.d3dmetal, .dxmt, .dxvk, .wined3d])
        XCTAssertEqual(GameFixes.graphicsCandidates(d3dmetal: false, dxmt: false, dxvk: false), [.wined3d])
    }

    func testSteamGameFolderComesFromTheManifest() throws {
        let prefix = root.appendingPathComponent("prefix")
        let steamapps = prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam/steamapps")
        try fm.createDirectory(at: steamapps.appendingPathComponent("common/Deadpool"), withIntermediateDirectories: true)
        let manifest = """
        "AppState" { "appid" "224600" "name" "Deadpool" "installdir" "Deadpool" "StateFlags" "4" }
        """
        try Data(manifest.utf8).write(to: steamapps.appendingPathComponent("appmanifest_224600.acf"))
        let folder = try XCTUnwrap(GameFixes.steamGameFolder(appID: "224600", prefix: prefix))
        XCTAssertEqual(folder.lastPathComponent, "Deadpool")
        XCTAssertTrue(fm.fileExists(atPath: folder.path))
        XCTAssertNil(GameFixes.steamGameFolder(appID: "1", prefix: prefix))
    }
}
