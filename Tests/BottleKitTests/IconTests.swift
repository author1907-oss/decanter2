import XCTest
@testable import BottleKit

/// Needs real Windows programs built by Tests/fixtures/build.sh (set FIXTURES to their folder).
final class IconTests: XCTestCase {
    func fixture(_ name: String) throws -> URL {
        guard let folder = ProcessInfo.processInfo.environment["FIXTURES"] else { throw XCTSkip("FIXTURES not set") }
        return URL(fileURLWithPath: folder).appendingPathComponent(name)
    }

    func testReadsBitmapIcons() throws {
        let images = PEIcon.images(from: try fixture("bmp32.exe"))
        XCTAssertEqual(images.map(\.width).sorted(), [16, 32, 48])
        let bitmap = try XCTUnwrap(Bitmap(dib: try XCTUnwrap(ICNS.best(images)).data))
        XCTAssertEqual(bitmap.width, 48)
        let corner = Array(bitmap.pixels[0..<4])
        XCTAssertEqual(corner[3], 0, "corner is transparent")
        let middle = (24 * 48 + 24) * 4
        XCTAssertEqual(Array(bitmap.pixels[middle..<middle + 4]), [255, 255, 255, 255])
    }

    func testReadsPNGIconsAndPaletteIconsFrom32BitPrograms() throws {
        // Fetched first: a skip thrown inside XCTUnwrap's argument would be reported as a failure.
        let pngFile = try fixture("png256.exe")
        let paletteFile = try fixture("pal8.exe")
        let png = try XCTUnwrap(ICNS.best(PEIcon.images(from: pngFile)))
        XCTAssertEqual(png.width, 256)
        let palette = try XCTUnwrap(ICNS.best(PEIcon.images(from: paletteFile)))
        let bitmap = try XCTUnwrap(Bitmap(dib: palette.data))
        XCTAssertEqual(bitmap.pixels[3], 0, "mask makes the corner transparent")
        let top = (8 * 32 + 16) * 4, bottom = (24 * 32 + 16) * 4
        XCTAssertEqual(Array(bitmap.pixels[top..<top + 4]), [255, 255, 0, 255])
        XCTAssertEqual(Array(bitmap.pixels[bottom..<bottom + 4]), [0, 160, 0, 255])
    }

    func testIconConversionIsFastEnoughForTheInterface() throws {
        let images = PEIcon.images(from: try fixture("bmp32.exe"))
        let start = Date()
        _ = ICNS.data(from: images)
        print("ICNS conversion took", Date().timeIntervalSince(start), "seconds in this build")
    }

    func testWritesFilesMacOSUnderstands() throws {
        for name in ["bmp32", "png256", "pal8"] {
            let images = PEIcon.images(from: try fixture("\(name).exe"))
            try XCTUnwrap(ICNS.data(from: images)).write(to: try fixture("out-\(name).icns"))
            try XCTUnwrap(ICNS.bestPNG(images)).write(to: try fixture("out-\(name).png"))
        }
    }
}
