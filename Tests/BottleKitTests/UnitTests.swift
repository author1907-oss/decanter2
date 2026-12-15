import XCTest
@testable import BottleKit

final class UnitTests: XCTestCase {
    var root: URL!
    var paths: AppPaths!
    var store: BottleStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("unit-\(UUID().uuidString)/Application Support")
        paths = AppPaths(root: root.appendingPathComponent("Decanter"), shortcuts: root.appendingPathComponent("Apps"))
        try paths.prepare()
        store = BottleStore(paths: paths)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    func testCreateRenameDelete() throws {
        let a = try store.create(name: "  Games ", windows: .win11, graphics: .wined3d)
        XCTAssertEqual(a.name, "Games")
        XCTAssertThrowsError(try store.create(name: "games", windows: .win10, graphics: .wined3d))
        XCTAssertThrowsError(try store.create(name: "a/b", windows: .win10, graphics: .wined3d))
        XCTAssertThrowsError(try store.create(name: "   ", windows: .win10, graphics: .wined3d))
        let renamed = try store.rename(a, to: "GAMES")          // changing only the case is allowed
        XCTAssertEqual(store.all().map(\.name), ["GAMES"])
        try store.delete(renamed)
        XCTAssertTrue(store.all().isEmpty)
    }

    func testDuplicateExportRestore() async throws {
        var a = try store.create(name: "Work", windows: .win10, graphics: .wined3d)
        let inside = paths.driveC(for: a).appendingPathComponent("tool.exe")
        try FileManager.default.createDirectory(at: inside.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: inside)
        a.pinned = [inside.path]
        try store.save(a)

        let copy = try store.duplicate(a, as: "Work copy")
        XCTAssertNotEqual(copy.id, a.id)
        XCTAssertTrue(copy.pinned[0].contains(copy.id.uuidString), "absolute paths follow the copy")

        let archive = root.appendingPathComponent("work.tar.gz")
        try await store.export(a, to: archive)
        let restored = try await store.restore(from: archive)
        XCTAssertEqual(restored.name, "Work 2")
        XCTAssertEqual(restored.windowsVersion, .win10)
        XCTAssertEqual(store.all().count, 3)

        let junk = root.appendingPathComponent("junk.tar.gz")
        try Data("not an archive".utf8).write(to: junk)
        do { _ = try await store.restore(from: junk); XCTFail("junk accepted") } catch {}
    }

    func testTokenize() {
        XCTAssertEqual(Shell.tokenize(#"regedit /s "C:\My Files\a.reg""#), ["regedit", "/s", #"C:\My Files\a.reg"#])
        XCTAssertEqual(Shell.tokenize(#"  a   "" b "#), ["a", "", "b"])
        XCTAssertEqual(Shell.tokenize(""), [])
    }

    func testQuoteSurvivesTheShell() async throws {
        for nasty in ["It's $(id) `id` ; rm -rf / \"x\"", "line\nbreak", "'", "\\"] {
            let result = try await Shell.output(URL(fileURLWithPath: "/bin/sh"), ["-c", "printf %s \(Shell.quote(nasty))"])
            XCTAssertEqual(result.text, nasty)
        }
    }

    func testAssetMatchingSurvivesRename() {
        XCTAssertTrue(Component.wineStable.matches("wine-stable-11.0_1-osx64.tar.xz"))
        XCTAssertTrue(Component.wineStable.matches("wine-stable-11.0_1-macos-x64.tar.xz"))
        XCTAssertFalse(Component.wineStable.matches("wine-devel-11.23-macos-x64.tar.xz"))
        XCTAssertFalse(Component.dxvk.matches("dxvk-macOS-async-v1.10.3-20230507-repack-builtin.tar.gz"))
        XCTAssertTrue(Component.dxvk.matches("dxvk-macOS-async-v1.10.3-20230507-repack.tar.gz"))
        XCTAssertTrue(Component.gptk.matches("game-porting-toolkit-3.0-3.tar.xz"))
    }

    func testPickSkipsReleasesWithoutTheAsset() throws {
        let json = """
        [{"tag_name":"11.23","draft":false,"assets":[{"name":"wine-devel-11.23-macos-x64.tar.xz","browser_download_url":"https://example.invalid/d","digest":null}]},
         {"tag_name":"11.0_1","draft":false,"assets":[{"name":"wine-stable-11.0_1-macos-x64.tar.xz","browser_download_url":"https://example.invalid/s"}]}]
        """
        let releases = try JSONDecoder().decode([GitHubRelease].self, from: Data(json.utf8))
        XCTAssertEqual(Component.wineStable.pick(from: releases)?.tag, "11.0_1")
        XCTAssertNil(Component.wineStaging.pick(from: releases))
    }

    func testChecksumAndUnpack() async throws {
        let file = root.appendingPathComponent("abc")
        try Data("abc".utf8).write(to: file)
        let sum = try await Checksum.sha256(of: file)
        XCTAssertEqual(sum, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

        let bin = root.appendingPathComponent("pkg/Wine Stable.app/Contents/Resources/wine/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: bin.appendingPathComponent("wine"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("wine").path)
        let archive = root.appendingPathComponent("wine.tar.gz")
        try await Shell.run(URL(fileURLWithPath: "/usr/bin/tar"), ["-czf", archive.path, "-C", root.appendingPathComponent("pkg").path, "."])
        try await Downloader.unpack(archive, to: paths.engines.appendingPathComponent("wine-stable-1"))
        let engines = EngineLocator.installed(paths: paths, includeSystem: false)
        XCTAssertEqual(engines.map(\.id), ["wine-stable-1"])
        XCTAssertEqual(engines.first?.kind, .wine)
        XCTAssertNil(EngineLocator.engine(for: .d3dmetal, from: engines))
        XCTAssertNotNil(EngineLocator.engine(for: .dxvk, from: engines))
    }

    func testDXVKInstallAndRemoveRestoresOriginals() throws {
        let release = paths.dxvk.appendingPathComponent("v1")
        let prefix = root.appendingPathComponent("prefix")
        for (folder, content) in [(release.appendingPathComponent("dxvk-x/x64"), "new64"),
                                  (release.appendingPathComponent("dxvk-x/x32"), "new32"),
                                  (prefix.appendingPathComponent("drive_c/windows/system32"), "old64"),
                                  (prefix.appendingPathComponent("drive_c/windows/syswow64"), "old32")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(content.utf8).write(to: folder.appendingPathComponent("d3d11.dll"))
        }
        func read(_ sub: String) throws -> String {
            String(decoding: try Data(contentsOf: prefix.appendingPathComponent("drive_c/windows/\(sub)/d3d11.dll")), as: UTF8.self)
        }
        XCTAssertEqual(DXVK.installedRelease(paths: paths)?.lastPathComponent, "v1")
        try DXVK.install(from: release, into: prefix)
        try DXVK.install(from: release, into: prefix)            // repeating must not lose the backup
        XCTAssertEqual(try read("system32"), "new64")
        XCTAssertEqual(try read("syswow64"), "new32")
        try DXVK.remove(from: prefix)
        XCTAssertEqual(try read("system32"), "old64")
        XCTAssertEqual(try read("syswow64"), "old32")
    }

    func testDamagedFilesAreIgnored() {
        var generator = SystemRandomNumberGenerator()
        for size in [0, 1, 64, 512, 4096] {
            for _ in 0..<200 {
                var bytes = (0..<size).map { _ in UInt8.random(in: 0...255, using: &generator) }
                if size > 64 { bytes[0] = 0x4D; bytes[1] = 0x5A; bytes[0x3C] = 0x40; bytes[0x3D] = 0; bytes[0x3E] = 0; bytes[0x3F] = 0 }
                _ = PEIcon.imagesFromExecutable(Data(bytes))
                _ = PEIcon.imagesFromICO(Data(bytes))
                _ = ShellLink(data: Data(bytes))
                _ = Bitmap(dib: Data(bytes))
            }
        }
    }

    func testBottleNeverDamagesFilesOutsideItself() async throws {
        let fm = FileManager.default
        let mine = root.appendingPathComponent("MacDocuments")
        try fm.createDirectory(at: mine, withIntermediateDirectories: true)
        let precious = mine.appendingPathComponent("precious.txt")
        try Data("keep".utf8).write(to: precious)

        let bottle = try store.create(name: "Linked", windows: .win11, graphics: .wined3d)
        let home = paths.driveC(for: bottle).appendingPathComponent("users/me")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appendingPathComponent("Documents"), withDestinationURL: mine)

        // Duplicating copies the link, not the files behind it; deleting leaves them alone.
        let copy = try store.duplicate(bottle, as: "Linked 2")
        try store.delete(copy)
        XCTAssertTrue(fm.fileExists(atPath: precious.path))

        let runner = WineRunner(engine: Engine(id: "x", kind: .wine, wine: root.appendingPathComponent("wine")),
                                bottle: bottle, paths: paths)
        try runner.isolateUserFolders()
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: home.appendingPathComponent("Documents").path))
        XCTAssertFalse(fm.fileExists(atPath: home.appendingPathComponent("Documents/precious.txt").path))
        XCTAssertTrue(fm.fileExists(atPath: precious.path))
        try store.delete(bottle)
        XCTAssertTrue(fm.fileExists(atPath: precious.path))
    }

    func testOlderBottleFilesStillLoad() throws {
        let id = UUID()
        let folder = paths.bottles.appendingPathComponent(id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"id":"\#(id.uuidString)","name":"Old","graphics":"something-new"}"#.utf8)
            .write(to: folder.appendingPathComponent("bottle.json"))
        XCTAssertEqual(store.all().map(\.name), ["Old"])
        XCTAssertEqual(store.all().first?.graphics, .wined3d)
    }

    func testLaunchOptionsRejectAnythingThatIsNotAVariable() {
        let parsed = LaunchOptions.parse(environment: #"A=1 "B=two words" C= 1D=x $(id)=y E;rm=1 plain"#)
        XCTAssertEqual(parsed.values, ["A": "1", "B": "two words", "C": ""])
        XCTAssertEqual(parsed.rejected, ["1D=x", "$(id)=y", "E;rm=1", "plain"])
    }

    func testDXMTGetsItsOwnCopyOfWine() throws {
        let fm = FileManager.default
        func write(_ url: URL, _ text: String) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let base = paths.engines.appendingPathComponent("wine-staging-11.23/Wine Staging.app/Contents/Resources/wine")
        try write(base.appendingPathComponent("bin/wine"), "#!/bin/sh\n")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.appendingPathComponent("bin/wine").path)
        for folder in ["x86_64-windows", "i386-windows", "x86_64-unix"] {
            try write(base.appendingPathComponent("lib/wine/\(folder)/d3d11.dll"), "wine")
        }
        let release = paths.dxmt.appendingPathComponent("v0.81")
        try write(release.appendingPathComponent("v0.81/x86_64-unix/winemetal.so"), "so")
        for folder in ["x86_64-windows", "i386-windows"] {
            try write(release.appendingPathComponent("v0.81/\(folder)/d3d11.dll"), "dxmt")
            try write(release.appendingPathComponent("v0.81/\(folder)/winemetal.dll"), "bridge")
        }

        let found = EngineLocator.installed(paths: paths, includeSystem: false)
        let staging = try XCTUnwrap(found.first(where: DXMT.canUse))
        XCTAssertEqual(DXMT.installedRelease(paths: paths)?.lastPathComponent, "v0.81")
        let first = try DXMT.engine(base: staging, release: release, paths: paths)
        let again = try DXMT.engine(base: staging, release: release, paths: paths)
        XCTAssertEqual(first, again)
        XCTAssertEqual(first.kind, .dxmt)

        func read(_ url: URL) throws -> String { String(decoding: try Data(contentsOf: url), as: UTF8.self) }
        let library = first.bin.deletingLastPathComponent().appendingPathComponent("lib/wine")
        XCTAssertEqual(try read(library.appendingPathComponent("x86_64-windows/d3d11.dll")), "dxmt")
        XCTAssertEqual(try read(library.appendingPathComponent("i386-windows/winemetal.dll")), "bridge")
        XCTAssertEqual(try read(library.appendingPathComponent("x86_64-unix/winemetal.so")), "so")
        XCTAssertEqual(try read(base.appendingPathComponent("lib/wine/x86_64-windows/d3d11.dll")), "wine", "the normal Wine is untouched")

        // The private copy never takes the place of the normal Wine.
        let engines = EngineLocator.installed(paths: paths, includeSystem: false)
        XCTAssertEqual(EngineLocator.engine(for: .wined3d, from: engines)?.id, "wine-staging-11.23")
    }

    func testSteamFixAppliesReappliesAndUndoes() throws {
        let fm = FileManager.default
        let prefix = paths.root.appendingPathComponent("steam prefix")
        XCTAssertEqual(SteamFix.state(in: prefix), .noSteam)
        let folder = prefix.appendingPathComponent("drive_c/Program Files (x86)/Steam/bin/cef/cef.win64")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let helper = folder.appendingPathComponent("steamwebhelper.exe")
        let real = folder.appendingPathComponent("steamwebhelper_real.exe")
        func read(_ url: URL) -> String { String(decoding: (try? Data(contentsOf: url)) ?? Data(), as: UTF8.self) }
        try Data("valve 1".utf8).write(to: helper)
        XCTAssertEqual(SteamFix.state(in: prefix), .notApplied)

        try SteamFix.apply(in: prefix)
        try SteamFix.apply(in: prefix)
        XCTAssertEqual(SteamFix.state(in: prefix), .applied)
        XCTAssertEqual(try Data(contentsOf: helper), SteamWrapperData.exe)
        XCTAssertEqual(read(real), "valve 1", "applying twice never loses Valve's file")

        try Data("valve 2".utf8).write(to: helper)          // a Steam update
        try SteamFix.apply(in: prefix)
        XCTAssertEqual(read(real), "valve 2")

        try SteamFix.remove(from: prefix)
        XCTAssertEqual(read(helper), "valve 2")
        XCTAssertFalse(fm.fileExists(atPath: real.path))
        try SteamFix.remove(from: prefix)
        XCTAssertEqual(read(helper), "valve 2")

        // The same repair from a Mac shortcut's shell script.
        let wrapper = paths.root.appendingPathComponent("wrapper it's.exe")
        try SteamWrapperData.exe.write(to: wrapper)
        let script = SteamFix.shellLines(prefix: prefix, wrapper: wrapper).joined(separator: "\n")
        for _ in 0..<2 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
        XCTAssertEqual(SteamFix.state(in: prefix), .applied)
        XCTAssertEqual(read(real), "valve 2")
    }

    func testOnlyIntelWineIsPicked() {
        XCTAssertTrue(Component.wineStaging.matches("wine-staging-11.23-macos-x64.tar.xz"))
        XCTAssertFalse(Component.wineStaging.matches("wine-staging-11.23-macos-arm64.tar.xz"))
    }

    func testDXMTAssetNames() {
        XCTAssertTrue(Component.dxmt.matches("dxmt-v0.80-builtin.tar.gz"))
        XCTAssertTrue(Component.dxmt.matches("dxmt-v0.81.tar.gz"))
        XCTAssertFalse(Component.dxmt.matches("dxmt-v0.81-debug-symbols.tar.gz"))
    }

    func testFileNamesCannotEscape() {
        XCTAssertEqual(ShortcutBuilder.fileName("../../etc/passwd"), "-..-etc-passwd")
        XCTAssertEqual(ShortcutBuilder.fileName("..."), "Windows Program")
    }
}
