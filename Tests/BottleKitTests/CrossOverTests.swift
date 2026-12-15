import XCTest
@testable import BottleKit

final class CrossOverTests: XCTestCase {
    private var root: URL!
    private var paths: AppPaths!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("crossover-\(UUID().uuidString)", isDirectory: true)
        paths = AppPaths(root: root.appendingPathComponent("support"), shortcuts: root.appendingPathComponent("shortcuts"))
        try paths.prepare()
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: root) }

    private func file(_ url: URL, _ text: String = "x", executable: Bool = false) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        if executable { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
    }

    /// The same layouts as the real downloads.
    private func installEngines() throws {
        let cx = paths.engines.appendingPathComponent("crossover-WS12WineCX26.3_2/wswine.bundle")
        try file(cx.appendingPathComponent("lib/wine/x86_64-unix/wine"), executable: true)
        try fm.createDirectory(at: cx.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: cx.appendingPathComponent("bin/wine").path,
                                  withDestinationPath: "../lib/wine/x86_64-unix/wine")

        let lib = paths.engines.appendingPathComponent("gptk-3.0-3/Game Porting Toolkit.app/Contents/Resources/wine")
        try file(lib.appendingPathComponent("bin/wine64"), executable: true)
        try file(lib.appendingPathComponent("lib/external/libd3dshared.dylib"))
        for name in ["d3d11", "d3d12", "dxgi"] {
            try file(lib.appendingPathComponent("lib/wine/x86_64-windows/\(name).dll"), name)
            try fm.createDirectory(at: lib.appendingPathComponent("lib/wine/x86_64-unix"), withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: lib.appendingPathComponent("lib/wine/x86_64-unix/\(name).so").path,
                                      withDestinationPath: "../../external/libd3dshared.dylib")
        }
        // The toolkit's own Wine must not be picked up with D3DMetal.
        try file(lib.appendingPathComponent("lib/wine/x86_64-windows/ntdll.dll"))
        try file(lib.appendingPathComponent("lib/wine/x86_64-unix/ntdll.so"))
    }

    func testAutomaticPairsTheCrossOverEngineWithD3DMetal() throws {
        try installEngines()
        let engines = EngineLocator.installed(paths: paths, includeSystem: false)
        XCTAssertEqual(Set(engines.map(\.kind)), [.crossover, .gptk])

        let bottle = Bottle(name: "Games", windowsVersion: .win11, graphics: .auto)
        let runner = try RunnerFactory.make(for: bottle, paths: paths, engines: engines)
        XCTAssertEqual(runner.engine.kind, .crossover)
        XCTAssertEqual(runner.bottle.graphics, .d3dmetal)

        let env = runner.overrides()
        XCTAssertEqual(env["WINE_SIMULATE_WRITECOPY"], "1")
        XCTAssertEqual(env["WINEMSYNC"], "1")
        XCTAssertTrue(env["CX_APPLEGPTK_LIBD3DSHARED_PATH"]?.hasSuffix("lib/external/libd3dshared.dylib") == true)
        let folder = URL(fileURLWithPath: try XCTUnwrap(env["WINEDLLPATH_D3DMETAL"]))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.appendingPathComponent("x86_64-windows").path).sorted(),
                       ["d3d11.dll", "d3d12.dll", "dxgi.dll"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.appendingPathComponent("x86_64-unix").path).sorted(),
                       ["d3d11.so", "d3d12.so", "dxgi.so"])
        // Running it again must not trip over what's already there.
        _ = try RunnerFactory.make(for: bottle, paths: paths, engines: engines)
    }

    func testWineGraphicsStillUseTheCrossOverEngine() throws {
        try installEngines()
        let engines = EngineLocator.installed(paths: paths, includeSystem: false)
        let bottle = Bottle(name: "Apps", windowsVersion: .win10, graphics: .wined3d)
        let runner = try RunnerFactory.make(for: bottle, paths: paths, engines: engines)
        XCTAssertEqual(runner.engine.kind, .crossover)
        XCTAssertNil(runner.overrides()["WINEDLLPATH_D3DMETAL"])
    }

    func testOnlyTheCheckedEngineBuildIsDownloaded() {
        let pinned = Component.crossover.pinned
        XCTAssertEqual(pinned?.asset.digest?.count, "sha256:".count + 64)
        XCTAssertEqual(Component.crossover.folderName(tag: pinned?.tag ?? ""), "crossover-WS12WineCX26.3_2")
        XCTAssertFalse(Component.crossover.matches("WS12WineCX26.3_9.tar.xz"))
    }
}
