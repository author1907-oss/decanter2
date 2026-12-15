import XCTest
@testable import BottleKit

/// End to end against a real Wine. Set WINE_ENGINE to a folder containing bin/wine and bin/wineserver.
final class WineTests: XCTestCase {
    func testInstallScanLaunchAndShortcut() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let engineFolder = env["WINE_ENGINE"], let fixtures = env["FIXTURES"] else { throw XCTSkip("needs Wine") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wine-\(UUID().uuidString)/Application Support")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let paths = AppPaths(root: root.appendingPathComponent("Decanter"), shortcuts: root.appendingPathComponent("Apps"))
        try paths.prepare()

        let bottle = try BottleStore(paths: paths).create(name: "Test Bottle", windows: .win11, graphics: .wined3d)
        let engine = Engine(id: "test", kind: .wine,
                            wine: try XCTUnwrap(EngineLocator.findWine(in: URL(fileURLWithPath: engineFolder))))
        let runner = WineRunner(engine: engine, bottle: bottle, paths: paths)
        try await runner.initialize()

        try await runner.run(["cmd", "/c", "ver > C:\\ver.txt"])
        try await runner.waitForAll()
        let ver = try String(contentsOf: paths.driveC(for: bottle).appendingPathComponent("ver.txt"), encoding: .utf8)
        XCTAssertTrue(ver.contains("10.0.22"), "Windows 11 reports build 22000+, got \(ver)")

        let users = paths.driveC(for: bottle).appendingPathComponent("users")
        let links = (FileManager.default.enumerator(atPath: users.path)?.compactMap { $0 as? String } ?? [])
            .filter { (try? FileManager.default.destinationOfSymbolicLink(atPath: users.appendingPathComponent($0).path)) != nil }
        XCTAssertEqual(links, [], "no links from the bottle's user folders into the host")

        let installer = URL(fileURLWithPath: fixtures).appendingPathComponent("SampleSetup.exe")
        try await runner.run(WineRunner.arguments(toOpen: installer), directory: installer.deletingLastPathComponent())
        try await runner.waitForAll()

        let scanner = ProgramScanner(prefix: runner.prefix)
        let programs = scanner.scan()
        XCTAssertEqual(programs.map(\.name), ["Sample Game"], "no uninstaller, helper or Wine built-ins")
        let game = try XCTUnwrap(programs.first)
        XCTAssertEqual(game.target?.lastPathComponent, "SampleGame.exe")
        XCTAssertFalse(ProgramScanner.icons(for: game).isEmpty, "icon comes from the .exe behind the shortcut")
        XCTAssertTrue(scanner.scan(hidden: [game.id]).isEmpty)

        let marker = try XCTUnwrap(game.target).deletingLastPathComponent().appendingPathComponent("ran.txt")
        try runner.launch(game)
        try await waitFor(marker)
        try await runner.waitForAll()
        XCTAssertTrue(try String(contentsOf: marker, encoding: .utf8).contains("--from-shortcut"), "shortcut arguments are passed")

        // The Mac shortcut: run its script the way Finder would, without the app.
        try FileManager.default.removeItem(at: marker)
        let builder = ShortcutBuilder(paths: paths)
        let app = try builder.create(for: game, runner: runner)
        XCTAssertEqual(app.lastPathComponent, "Sample Game.app")
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/Resources/AppIcon.icns").path))
        XCTAssertEqual(builder.shortcut(for: game, in: bottle)?.lastPathComponent, "Sample Game.app")
        let status = try await Shell.run(app.appendingPathComponent("Contents/MacOS/launch"), [],
                                         environment: ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()])
        XCTAssertEqual(status, 0)
        try await waitFor(marker)
        try await runner.waitForAll()

        // A program whose name is shell code must stay just a name.
        let evilName = "It's $(touch pwned) `touch pwned2`"
        let evil = paths.driveC(for: bottle).appendingPathComponent("Games/\(evilName)/\(evilName).exe")
        try FileManager.default.createDirectory(at: evil.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: fixtures).appendingPathComponent("bmp32.exe"), to: evil)
        let found = try XCTUnwrap(scanner.scan().first { $0.name == evilName })
        let evilApp = try builder.create(for: found, runner: runner)
        try await Shell.run(evilApp.appendingPathComponent("Contents/MacOS/launch"), [])
        try await waitFor(evil.deletingLastPathComponent().appendingPathComponent("ran.txt"))
        try await runner.waitForAll()
        let leftovers = FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String }
            .filter { $0.hasSuffix("pwned") || $0.hasSuffix("pwned2") } ?? []
        XCTAssertEqual(leftovers, [])

        // Launch options reach the program, from the app and from its Mac shortcut.
        var tuned = bottle
        tuned.launchOptions[game.id] = LaunchOptions(arguments: #"-windowed "two words""#, environment: "DECANTER_TEST=$(id)")
        let tunedRunner = WineRunner(engine: engine, bottle: tuned, paths: paths)
        XCTAssertEqual(tunedRunner.environment(for: game)["DECANTER_TEST"], "$(id)")
        try FileManager.default.removeItem(at: marker)
        try tunedRunner.launch(game)
        try await waitFor(marker)
        try await runner.waitForAll()
        for expected in ["--from-shortcut", "-windowed", "two words"] {
            XCTAssertTrue(try String(contentsOf: marker, encoding: .utf8).contains(expected), "app launch passes \(expected)")
        }
        try FileManager.default.removeItem(at: marker)
        let tunedApp = try builder.create(for: game, runner: tunedRunner)
        XCTAssertEqual(tunedApp.lastPathComponent, "Sample Game.app", "updating reuses the same shortcut")
        try await Shell.run(tunedApp.appendingPathComponent("Contents/MacOS/launch"), [])
        try await waitFor(marker)
        try await runner.waitForAll()
        XCTAssertTrue(try String(contentsOf: marker, encoding: .utf8).contains("two words"))

        // The Steam wrapper, with a stand-in for Valve's program that records what it was given.
        let cef = paths.driveC(for: bottle).appendingPathComponent("Program Files (x86)/Steam/bin/cef/cef.win64")
        try FileManager.default.createDirectory(at: cef, withIntermediateDirectories: true)
        let helper = cef.appendingPathComponent("steamwebhelper.exe")
        try FileManager.default.copyItem(at: XCTUnwrap(game.target), to: helper)
        try SteamFix.apply(in: runner.prefix)
        let record = cef.appendingPathComponent("ran.txt")
        for (arguments, wantsSwitches) in [([String](["-lang", "two words"]), true), (["--type=renderer"], false)] {
            try? FileManager.default.removeItem(at: record)
            let status = try await runner.run([helper.path] + arguments, directory: cef)
            try await runner.waitForAll()
            XCTAssertEqual(status, 0, "the real program's exit code comes back")
            let said = try String(contentsOf: record, encoding: .utf8).split(whereSeparator: \.isNewline).map(String.init)
            let expected = arguments + (wantsSwitches ? ["--disable-gpu", "--single-process"] : [])
            XCTAssertEqual(Array(said.dropFirst(2)), expected)
        }

        // A Steam game's entry carries "-applaunch", from the app and from its Mac shortcut.
        let steamFolder = paths.driveC(for: bottle).appendingPathComponent("Program Files (x86)/Steam")
        try FileManager.default.copyItem(at: XCTUnwrap(game.target), to: steamFolder.appendingPathComponent("steam.exe"))
        let steamGame = try XCTUnwrap(runner.steamGame(appID: "400", name: "Portal"))
        XCTAssertNil(runner.steamGame(appID: "4;0", name: "x"))
        let steamRecord = steamFolder.appendingPathComponent("ran.txt")
        try runner.launch(steamGame)
        try await waitFor(steamRecord)
        try await runner.waitForAll()
        XCTAssertTrue(try String(contentsOf: steamRecord, encoding: .utf8).contains("-applaunch\n400") ||
                      String(contentsOf: steamRecord, encoding: .utf8).contains("-applaunch\r\n400"))
        try FileManager.default.removeItem(at: steamRecord)
        let steamApp = try builder.create(for: steamGame, runner: runner)
        try await Shell.run(steamApp.appendingPathComponent("Contents/MacOS/launch"), [])
        try await waitFor(steamRecord)
        try await runner.waitForAll()

        // Bottle tools that CrossOver has.
        let installed = try await runner.installedApps()
        XCTAssertFalse(installed.isEmpty, "the sample installer registers itself")
        try await runner.applyControllerSetting()
        try await runner.reboot()
        try await runner.repair()
        let toolLog = paths.logs.appendingPathComponent("options.log")
        try runner.start(["cmd", "/c", "echo hello-from-options"], debugChannels: "-all", logFile: toolLog)
        // Waiting for the wineserver can return before a just-started command has connected to it.
        var said = ""
        for _ in 0..<150 where !said.contains("hello-from-options") {
            try await Task.sleep(nanoseconds: 200_000_000)
            said = String(decoding: (try? Data(contentsOf: toolLog)) ?? Data(), as: UTF8.self)
        }
        try await runner.waitForAll()
        XCTAssertTrue(said.contains("hello-from-options"), "log was: \(said.debugDescription.prefix(600))")
        if let first = installed.first {
            try await runner.uninstall(first)
            try await runner.waitForAll()
        }

        builder.removeAll(in: bottle)
        XCTAssertTrue(builder.existing().isEmpty)
        try await runner.killAll()
    }

    private func waitFor(_ file: URL, seconds: Double = 60) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !FileManager.default.fileExists(atPath: file.path) {
            if Date() > end { return XCTFail("\(file.lastPathComponent) never appeared") }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
    }
}
