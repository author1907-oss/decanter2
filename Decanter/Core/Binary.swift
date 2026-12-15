import Foundation

/// Bounds-checked little-endian reading. Every value comes from an untrusted file.
struct BinaryReader {
    let data: Data
    init(_ data: Data) { self.data = Data(data) }   // rebases slices to start at 0

    var count: Int { data.count }

    func has(_ offset: Int, _ length: Int) -> Bool {
        offset >= 0 && length >= 0 && offset <= data.count && length <= data.count - offset
    }
    func u8(_ offset: Int) -> Int? { has(offset, 1) ? Int(data[offset]) : nil }
    func u16(_ offset: Int) -> Int? {
        guard has(offset, 2) else { return nil }
        return Int(data[offset]) | Int(data[offset + 1]) << 8
    }
    func u32(_ offset: Int) -> Int? {
        guard let low = u16(offset), let high = u16(offset + 2) else { return nil }
        return low | high << 16
    }
    func bytes(_ offset: Int, _ length: Int) -> Data? {
        guard has(offset, length) else { return nil }
        return Data(data[offset..<offset + length])
    }
}
