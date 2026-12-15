import Foundation

/// One picture out of a Windows icon.
public struct IconImage: Sendable {
    public let width: Int
    public let height: Int
    public let bitsPerPixel: Int
    /// Either a whole PNG file or a Windows DIB (bitmap without the file header).
    public let data: Data
}

/// Reads icons out of .exe / .dll resources and .ico files without running them.
public enum PEIcon {
    private static let typeIcon = 3
    private static let typeGroupIcon = 14

    public static func images(from file: URL, index: Int = 0) -> [IconImage] {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return [] }
        if file.pathExtension.lowercased() == "ico" { return imagesFromICO(data) }
        return imagesFromExecutable(data, index: index)
    }

    public static func imagesFromICO(_ data: Data) -> [IconImage] {
        let reader = BinaryReader(data)
        guard reader.u16(0) == 0, reader.u16(2) == 1, let count = reader.u16(4), count <= 256 else { return [] }
        return (0..<count).compactMap { i in
            let entry = 6 + i * 16
            guard let width = reader.u8(entry), let height = reader.u8(entry + 1),
                  let bits = reader.u16(entry + 6), let size = reader.u32(entry + 8),
                  let offset = reader.u32(entry + 12), size <= 4_000_000,
                  let bytes = reader.bytes(offset, size) else { return nil }
            return image(width: width, height: height, bits: bits, data: bytes)
        }
    }

    private static func image(width: Int, height: Int, bits: Int, data: Data) -> IconImage {
        // A stored size of 0 means 256.
        var w = width == 0 ? 256 : width
        var h = height == 0 ? 256 : height
        var depth = bits
        let reader = BinaryReader(data)
        if ICNS.isPNG(data) {
            // Trust the PNG header over the directory.
            func bigEndian(_ o: Int) -> Int {
                (0..<4).reduce(0) { $0 << 8 | (reader.u8(o + $1) ?? 0) }
            }
            w = bigEndian(16)
            h = bigEndian(20)
            depth = 32
        } else if let headerBits = reader.u16(14), headerBits > 0 {
            depth = headerBits
        }
        return IconImage(width: w, height: h, bitsPerPixel: depth, data: data)
    }

    private struct Section {
        let virtualAddress: Int
        let virtualSize: Int
        let rawPointer: Int
        let rawSize: Int
    }

    private struct Entry {
        let id: Int?            // nil for named entries
        let offset: Int         // relative to the start of the resource section
        let isDirectory: Bool
    }

    public static func imagesFromExecutable(_ data: Data, index: Int = 0) -> [IconImage] {
        let file = BinaryReader(data)
        guard file.u16(0) == 0x5A4D,                                   // "MZ"
              let pe = file.u32(0x3C), file.u32(pe) == 0x4550,         // "PE\0\0"
              let sectionCount = file.u16(pe + 6), sectionCount <= 96,
              let optionalSize = file.u16(pe + 20),
              let magic = file.u16(pe + 24)
        else { return [] }

        let directoryStart: Int
        switch magic {
        case 0x10B: directoryStart = pe + 24 + 96     // 32-bit
        case 0x20B: directoryStart = pe + 24 + 112    // 64-bit
        default: return []
        }
        // Data directory 2 is the resource table.
        guard let resourceRVA = file.u32(directoryStart + 16), resourceRVA > 0 else { return [] }

        let tableStart = pe + 24 + optionalSize
        let sections: [Section] = (0..<sectionCount).compactMap { i in
            let s = tableStart + i * 40
            guard let vsize = file.u32(s + 8), let vaddr = file.u32(s + 12),
                  let rsize = file.u32(s + 16), let rptr = file.u32(s + 20) else { return nil }
            return Section(virtualAddress: vaddr, virtualSize: vsize, rawPointer: rptr, rawSize: rsize)
        }

        func fileOffset(_ rva: Int) -> Int? {
            for s in sections where rva >= s.virtualAddress && rva < s.virtualAddress + max(s.virtualSize, s.rawSize) {
                return s.rawPointer + (rva - s.virtualAddress)
            }
            return nil
        }

        guard let root = fileOffset(resourceRVA) else { return [] }

        func entries(_ directory: Int) -> [Entry] {
            let base = root + directory
            guard let named = file.u16(base + 12), let numbered = file.u16(base + 14) else { return [] }
            let total = min(named + numbered, 4096)
            return (0..<total).compactMap { i in
                let e = base + 16 + i * 8
                guard let name = file.u32(e), let target = file.u32(e + 4) else { return nil }
                return Entry(id: name & 0x8000_0000 == 0 ? name : nil,
                             offset: target & 0x7FFF_FFFF,
                             isDirectory: target & 0x8000_0000 != 0)
            }
        }

        /// Follows the language level down to the bytes of one resource.
        func leaf(_ entry: Entry) -> Data? {
            var current = entry
            var depth = 0
            while current.isDirectory {
                guard depth < 3, let first = entries(current.offset).first else { return nil }
                current = first
                depth += 1
            }
            guard let rva = file.u32(root + current.offset),
                  let size = file.u32(root + current.offset + 4), size <= 4_000_000,
                  let offset = fileOffset(rva) else { return nil }
            return file.bytes(offset, size)
        }

        let types = entries(0)
        guard let groupType = types.first(where: { $0.id == typeGroupIcon && $0.isDirectory }),
              let iconType = types.first(where: { $0.id == typeIcon && $0.isDirectory })
        else { return [] }

        let groups = entries(groupType.offset)
        guard !groups.isEmpty else { return [] }
        // A negative index from Windows means "the group with this resource id".
        let chosen: Entry
        if index < 0, let match = groups.first(where: { $0.id == -index }) {
            chosen = match
        } else {
            chosen = groups[(index >= 0 && index < groups.count) ? index : 0]
        }
        guard let directory = leaf(chosen) else { return [] }

        var iconsByID: [Int: Entry] = [:]
        for entry in entries(iconType.offset) {
            if let id = entry.id { iconsByID[id] = entry }
        }

        let group = BinaryReader(directory)
        guard let count = group.u16(4), count <= 256 else { return [] }
        return (0..<count).compactMap { i in
            let e = 6 + i * 14
            guard let width = group.u8(e), let height = group.u8(e + 1), let bits = group.u16(e + 6),
                  let id = group.u16(e + 12), let entry = iconsByID[id], let bytes = leaf(entry)
            else { return nil }
            return image(width: width, height: height, bits: bits, data: bytes)
        }
    }
}
