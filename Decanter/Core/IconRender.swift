import Foundation

/// 8-bit RGBA picture, rows top to bottom.
public struct Bitmap: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Decodes the bitmap form used inside Windows icons (1, 4, 8, 24 or 32 bits).
    public init?(dib data: Data) {
        let r = BinaryReader(data)
        guard let headerSize = r.u32(0), headerSize >= 40,
              let width = r.u32(4), let doubled = r.u32(8),
              let bits = r.u16(14), let compression = r.u32(16),
              compression == 0 || (compression == 3 && bits == 32),
              width > 0, width <= 512, doubled > 0, doubled <= 1024 else { return nil }
        // Icon bitmaps count the colour image and the 1-bit mask together.
        let height = doubled / 2
        guard height > 0, [1, 4, 8, 24, 32].contains(bits) else { return nil }

        var offset = headerSize
        if compression == 3 && headerSize == 40 { offset += 12 }
        var palette: [(UInt8, UInt8, UInt8)] = []
        if bits <= 8 {
            var colors = r.u32(32) ?? 0
            if colors == 0 || colors > 1 << bits { colors = 1 << bits }
            guard r.has(offset, colors * 4) else { return nil }
            for i in 0..<colors {
                let c = offset + i * 4
                palette.append((r.data[c + 2], r.data[c + 1], r.data[c]))
            }
            offset += colors * 4
        }

        let stride = (width * bits + 31) / 32 * 4
        let maskStride = (width + 31) / 32 * 4
        guard r.has(offset, stride * height) else { return nil }
        let maskOffset = offset + stride * height
        let hasMask = r.has(maskOffset, maskStride * height)

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var anyAlpha = false
        for y in 0..<height {
            let row = offset + (height - 1 - y) * stride   // stored bottom-up
            for x in 0..<width {
                let out = (y * width + x) * 4
                var color: (UInt8, UInt8, UInt8) = (0, 0, 0)
                var alpha: UInt8 = 255
                switch bits {
                case 32:
                    let p = row + x * 4
                    color = (r.data[p + 2], r.data[p + 1], r.data[p])
                    alpha = r.data[p + 3]
                    if alpha != 0 { anyAlpha = true }
                case 24:
                    let p = row + x * 3
                    color = (r.data[p + 2], r.data[p + 1], r.data[p])
                default:
                    let byte = Int(r.data[row + x * bits / 8])
                    let shift = 8 - bits - (x * bits % 8)
                    let index = (byte >> shift) & ((1 << bits) - 1)
                    if index < palette.count { color = palette[index] }
                }
                pixels[out] = color.0
                pixels[out + 1] = color.1
                pixels[out + 2] = color.2
                pixels[out + 3] = alpha
            }
        }

        // Without a real alpha channel, the mask decides what is transparent.
        if bits != 32 || !anyAlpha {
            for y in 0..<height {
                let row = maskOffset + (height - 1 - y) * maskStride
                for x in 0..<width {
                    let transparent = hasMask && (r.data[row + x / 8] >> (7 - UInt8(x % 8))) & 1 == 1
                    pixels[(y * width + x) * 4 + 3] = transparent ? 0 : 255
                }
            }
        }
        self.init(width: width, height: height, pixels: pixels)
    }

    /// Bilinear resize, weighting colour by alpha so transparent edges don't darken.
    public func resized(to side: Int) -> Bitmap {
        if width == side && height == side { return self }
        var out = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side {
            let sy = max(0, min(Double(height - 1), (Double(y) + 0.5) * Double(height) / Double(side) - 0.5))
            let y0 = Int(sy), y1 = min(height - 1, y0 + 1)
            let fy = sy - Double(y0)
            for x in 0..<side {
                let sx = max(0, min(Double(width - 1), (Double(x) + 0.5) * Double(width) / Double(side) - 0.5))
                let x0 = Int(sx), x1 = min(width - 1, x0 + 1)
                let fx = sx - Double(x0)
                var rgb = [0.0, 0.0, 0.0]
                var alpha = 0.0
                for (px, py, weight) in [(x0, y0, (1 - fx) * (1 - fy)), (x1, y0, fx * (1 - fy)),
                                         (x0, y1, (1 - fx) * fy), (x1, y1, fx * fy)] {
                    let i = (py * width + px) * 4
                    let a = Double(pixels[i + 3]) * weight
                    alpha += a
                    for c in 0..<3 { rgb[c] += Double(pixels[i + c]) * a }
                }
                let i = (y * side + x) * 4
                if alpha > 0 {
                    for c in 0..<3 { out[i + c] = UInt8(min(255, (rgb[c] / alpha).rounded())) }
                }
                out[i + 3] = UInt8(min(255, alpha.rounded()))
            }
        }
        return Bitmap(width: side, height: side, pixels: out)
    }

    /// A valid PNG using uncompressed deflate blocks; icons are small enough that size doesn't matter.
    public func png() -> Data {
        var raw = Data(capacity: height * (width * 4 + 1))
        for y in 0..<height {
            raw.append(0)   // no filter
            raw.append(contentsOf: pixels[(y * width * 4)..<((y + 1) * width * 4)])
        }
        var zlib = Data([0x78, 0x01])
        var position = 0
        repeat {
            let length = min(65_535, raw.count - position)
            let last = position + length == raw.count
            zlib.append(last ? 1 : 0)
            zlib.append(UInt8(length & 0xFF)); zlib.append(UInt8(length >> 8))
            zlib.append(UInt8(~length & 0xFF)); zlib.append(UInt8((~length >> 8) & 0xFF))
            zlib.append(raw.subdata(in: position..<position + length))
            position += length
        } while position < raw.count
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in raw {
            a = (a + UInt32(byte)) % 65_521
            b = (b + a) % 65_521
        }
        zlib.append(bigEndian: b << 16 | a)

        var header = Data()
        header.append(bigEndian: UInt32(width))
        header.append(bigEndian: UInt32(height))
        header.append(contentsOf: [8, 6, 0, 0, 0])   // 8-bit RGBA

        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        for (type, body) in [("IHDR", header), ("IDAT", zlib), ("IEND", Data())] {
            png.append(bigEndian: UInt32(body.count))
            var chunk = Data(type.utf8)
            chunk.append(body)
            png.append(chunk)
            png.append(bigEndian: Self.crc32(chunk))
        }
        return png
    }

    private static let crcTable: [UInt32] = (0..<256).map { n in
        (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}

extension Data {
    mutating func append(bigEndian value: UInt32) {
        append(contentsOf: [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)])
    }
}

/// Turns Windows icon pictures into the formats macOS shows.
public enum ICNS {
    static func isPNG(_ data: Data) -> Bool { data.starts(with: [0x89, 0x50, 0x4E, 0x47]) }

    /// The largest, deepest picture in the set.
    public static func best(_ images: [IconImage]) -> IconImage? {
        images.filter { isPNG($0.data) || Bitmap(dib: $0.data) != nil }
            .max { ($0.width, $0.bitsPerPixel) < ($1.width, $1.bitsPerPixel) }
    }

    public static func bestPNG(_ images: [IconImage]) -> Data? {
        guard let image = best(images) else { return nil }
        if isPNG(image.data) { return image.data }
        return Bitmap(dib: image.data)?.png()
    }

    /// Builds an .icns file for a Mac app bundle, or nil if no picture can be read.
    public static func data(from images: [IconImage]) -> Data? {
        guard let largest = best(images) else { return nil }
        // Windows icons stop at 256 pixels, so there is nothing to gain from larger slots.
        let slots: [(type: String, side: Int)] = [("ic07", 128), ("ic08", 256), ("ic11", 32), ("ic12", 64)]
        var body = Data()

        func add(_ type: String, _ png: Data) {
            body.append(Data(type.utf8))
            body.append(bigEndian: UInt32(png.count + 8))
            body.append(png)
        }

        if isPNG(largest.data) {
            // macOS scales a single large PNG well; we can't resize PNGs without decoding them.
            let type: String
            switch largest.width {
            case 512...: type = "ic09"
            case 256...: type = "ic08"
            case 128...: type = "ic07"
            case 64...: type = "ic12"
            default: type = "ic11"
            }
            add(type, largest.data)
        } else {
            guard let source = Bitmap(dib: largest.data) else { return nil }
            for slot in slots { add(slot.type, source.resized(to: slot.side).png()) }
        }

        var icns = Data("icns".utf8)
        icns.append(bigEndian: UInt32(body.count + 8))
        icns.append(body)
        return icns
    }
}
