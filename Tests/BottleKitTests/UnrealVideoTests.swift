import XCTest
@testable import BottleKit

final class UnrealVideoTests: XCTestCase {
    private func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("uv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testMergeIntoNothingCreatesSection() {
        let text = UnrealVideo.merged(nil)
        XCTAssertEqual(text, "[SystemSettings]\nElectra.Win.H264UseOldOutputPath=1\nElectra.Win.H265UseOldOutputPath=1\n")
    }

    func testMergeKeepsOtherSettingsAndIsRepeatable() {
        let existing = "[Other]\na=b\n\n[SystemSettings]\nr.Foo=2\nElectra.Win.H264UseOldOutputPath=0\n"
        let once = UnrealVideo.merged(existing)
        XCTAssertTrue(once.contains("[Other]\na=b"))
        XCTAssertTrue(once.contains("r.Foo=2"))
        XCTAssertEqual(once.components(separatedBy: "H264UseOldOutputPath").count, 2)
        XCTAssertTrue(once.contains("H264UseOldOutputPath=1"))
        XCTAssertEqual(UnrealVideo.merged(once), once)
    }

    func testRemoveLeavesOthersAndDropsEmptyFile() {
        XCTAssertNil(UnrealVideo.removed(from: UnrealVideo.merged(nil)))
        let kept = UnrealVideo.removed(from: UnrealVideo.merged("[Other]\na=b\n"))
        XCTAssertEqual(kept, "[Other]\na=b\n")
    }

    func testApplyWritesReadOnlyFilesInGameAndUserFolders() throws {
        let root = try temp(); defer { try? FileManager.default.removeItem(at: root) }
        let game = root.appendingPathComponent("game")
        let win64 = game.appendingPathComponent("PROJ/Binaries/Win64")
        try FileManager.default.createDirectory(at: win64, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: win64.appendingPathComponent("PROJ-Win64-Shipping.exe").path, contents: Data())
        let prefix = root.appendingPathComponent("prefix")
        try FileManager.default.createDirectory(at: prefix.appendingPathComponent("drive_c/users/me"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: prefix.appendingPathComponent("drive_c/users/Public"), withIntermediateDirectories: true)

        XCTAssertEqual(UnrealVideo.projectNames(inGameFolder: game), ["PROJ"])
        let files = try UnrealVideo.apply(gameFolder: game, prefix: prefix)
        XCTAssertEqual(files.count, 2)
        for file in files {
            XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("H265UseOldOutputPath=1"))
            let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
            XCTAssertEqual(mode, 0o444)
        }
        // Applying again over read-only files works, and reverting removes them.
        XCTAssertEqual(try UnrealVideo.apply(gameFolder: game, prefix: prefix).count, 2)
        UnrealVideo.revert(gameFolder: game, prefix: prefix)
        for file in files { XCTAssertFalse(FileManager.default.fileExists(atPath: file.path)) }
    }

    func testNoProjectThrows() throws {
        let root = try temp(); defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try UnrealVideo.apply(gameFolder: root, prefix: root))
    }

    func testDrunkenGoddessPresetExists() {
        let preset = GameFixes.preset(forGameNamed: "DRUNKEN GODDESS REFLUX")
        XCTAssertEqual(preset?.unrealVideo, true)
        XCTAssertEqual(preset?.recipe.graphics, .dxmt)
    }
}

final class GameNameTests: XCTestCase {
    func testDrunkenGoddessNames() {
        XCTAssertTrue(GameFixes.isDrunkenGoddessReflux("Drunken Goddess Reflux"))
        XCTAssertTrue(GameFixes.isDrunkenGoddessReflux("PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe"))
        XCTAssertNotNil(GameFixes.preset(forGameNamed: "PUKEY_GODDESS_SHOT_TRICK"))
        XCTAssertFalse(GameFixes.isDrunkenGoddessReflux("Deadpool"))
    }
}
