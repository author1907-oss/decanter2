import Foundation

/// The parts of a Windows .lnk shortcut we need.
public struct ShellLink: Equatable, Sendable {
    public var target: String?
    public var arguments: String?
    public var workingDirectory: String?
    public var iconLocation: String?
    public var iconIndex: Int = 0

    public init?(data: Data) {
        let r = BinaryReader(data)
        guard r.u32(0) == 0x4C, r.u32(4) == 0x0002_1401, let flags = r.u32(0x14) else { return nil }
        if let raw = r.u32(0x38) { iconIndex = Int(Int32(bitPattern: UInt32(raw))) }

        var offset = 0x4C
        if flags & 0x01 != 0 {                       // item ID list, skipped
            guard let size = r.u16(offset) else { return nil }
            offset += 2 + size
        }
        if flags & 0x02 != 0 {                       // LinkInfo
            guard let size = r.u32(offset), let headerSize = r.u32(offset + 4),
                  let infoFlags = r.u32(offset + 8), size >= 0x1C, r.has(offset, size) else { return nil }
            if infoFlags & 0x01 != 0 {
                var path: String?
                if headerSize >= 0x24, let base = r.u32(offset + 28), let suffix = r.u32(offset + 32) {
                    path = Self.wideString(r, offset + base) .map { $0 + (Self.wideString(r, offset + suffix) ?? "") }
                }
                if path == nil, let base = r.u32(offset + 16), let suffix = r.u32(offset + 24) {
                    path = Self.narrowString(r, offset + base).map { $0 + (Self.narrowString(r, offset + suffix) ?? "") }
                }
                target = path
            }
            offset += size
        }

        let unicode = flags & 0x80 != 0
        func next() -> String? {
            guard let length = r.u16(offset) else { return nil }
            offset += 2
            let byteCount = unicode ? length * 2 : length
            guard let bytes = r.bytes(offset, byteCount) else { return nil }
            offset += byteCount
            let text = unicode ? String(data: bytes, encoding: .utf16LittleEndian) : Self.decodeNarrow(bytes)
            // Some writers (Wine among them) count a trailing NUL as part of the string.
            return text?.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        }
        if flags & 0x04 != 0 { _ = next() }                          // description
        if flags & 0x08 != 0 { _ = next() }                          // relative path
        if flags & 0x10 != 0 { workingDirectory = next() }
        if flags & 0x20 != 0 { arguments = next() }
        if flags & 0x40 != 0 { iconLocation = next() }
    }

    private static func decodeNarrow(_ data: Data) -> String? {
        String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func narrowString(_ r: BinaryReader, _ start: Int) -> String? {
        var end = start
        while let byte = r.u8(end), byte != 0 { end += 1 }
        return r.bytes(start, end - start).flatMap(decodeNarrow)
    }

    private static func wideString(_ r: BinaryReader, _ start: Int) -> String? {
        var end = start
        while let unit = r.u16(end), unit != 0 { end += 2 }
        return r.bytes(start, end - start).flatMap { String(data: $0, encoding: .utf16LittleEndian) }
    }
}
