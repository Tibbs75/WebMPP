#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Little-endian binary buffer writer for MS-CFB, MS-OLEPS, and MPP14 binary structures.
internal struct BinaryWriter: Sendable {
    private(set) var data: Data

    init(capacity: Int = 256) {
        var d = Data()
        d.reserveCapacity(capacity)
        self.data = d
    }

    init(count: Int, repeating byte: UInt8 = 0) {
        self.data = Data(repeating: byte, count: count)
    }

    var count: Int { data.count }

    // MARK: - Appending

    mutating func appendUInt8(_ value: UInt8) {
        data.append(value)
    }

    mutating func appendUInt16LE(_ value: UInt16) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    mutating func appendInt16LE(_ value: Int16) {
        appendUInt16LE(UInt16(bitPattern: value))
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    mutating func appendInt32LE(_ value: Int32) {
        appendUInt32LE(UInt32(bitPattern: value))
    }

    mutating func appendUInt64LE(_ value: UInt64) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    mutating func appendDoubleLE(_ value: Double) {
        appendUInt64LE(value.bitPattern)
    }

    mutating func appendBytes(_ bytes: Data) {
        data.append(bytes)
    }

    mutating func appendBytes(_ bytes: [UInt8]) {
        data.append(contentsOf: bytes)
    }

    mutating func appendZeros(_ length: Int) {
        guard length > 0 else { return }
        data.append(Data(repeating: 0, count: length))
    }

    // MARK: - Random-Access Overwriting

    mutating func writeUInt8(_ value: UInt8, at offset: Int) {
        data[offset] = value
    }

    mutating func orUInt8(_ mask: UInt8, at offset: Int) {
        guard offset >= 0 && offset < data.count else { return }
        data[offset] |= mask
    }

    mutating func writeUInt16LE(_ value: UInt16, at offset: Int) {
        let le = value.littleEndian
        data[offset] = UInt8(truncatingIfNeeded: le)
        data[offset + 1] = UInt8(truncatingIfNeeded: le >> 8)
    }

    mutating func writeInt16LE(_ value: Int16, at offset: Int) {
        writeUInt16LE(UInt16(bitPattern: value), at: offset)
    }

    mutating func writeUInt32LE(_ value: UInt32, at offset: Int) {
        let le = value.littleEndian
        data[offset] = UInt8(truncatingIfNeeded: le)
        data[offset + 1] = UInt8(truncatingIfNeeded: le >> 8)
        data[offset + 2] = UInt8(truncatingIfNeeded: le >> 16)
        data[offset + 3] = UInt8(truncatingIfNeeded: le >> 24)
    }

    mutating func writeInt32LE(_ value: Int32, at offset: Int) {
        writeUInt32LE(UInt32(bitPattern: value), at: offset)
    }

    mutating func writeUInt64LE(_ value: UInt64, at offset: Int) {
        let le = value.littleEndian
        for i in 0..<8 {
            data[offset + i] = UInt8(truncatingIfNeeded: le >> (i * 8))
        }
    }

    mutating func writeDoubleLE(_ value: Double, at offset: Int) {
        writeUInt64LE(value.bitPattern, at: offset)
    }

    mutating func writeBytes(_ bytes: Data, at offset: Int) {
        guard !bytes.isEmpty else { return }
        data.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
    }

    // MARK: - Encoded Strings & GUIDs

    static func encodeUTF16LEZ(_ string: String) -> Data {
        var writer = BinaryWriter(capacity: (string.utf16.count + 1) * 2)
        for unit in string.utf16 {
            writer.appendUInt16LE(unit)
        }
        writer.appendUInt16LE(0)
        return writer.data
    }

    /// Double UTF-16LE NUL-terminated string (`00 00 00 00` trailer), required for Project property strings in `   114/Props`.
    static func encodeUTF16LEZZ(_ string: String) -> Data {
        var writer = BinaryWriter(capacity: (string.utf16.count + 2) * 2)
        for unit in string.utf16 {
            writer.appendUInt16LE(unit)
        }
        writer.appendUInt16LE(0)
        writer.appendUInt16LE(0)
        return writer.data
    }

    /// Converts a Swift `UUID` to Microsoft mixed-endian 16-byte GUID representation (`Data1` LE32, `Data2` LE16, `Data3` LE16, `Data4` 8 bytes).
    static func encodeGUID(_ uuid: UUID) -> Data {
        let u = uuid.uuid
        return Data([
            u.3, u.2, u.1, u.0,
            u.5, u.4,
            u.7, u.6,
            u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15
        ])
    }
}

/// Safe unaligned little-endian binary reader for CFB and MPP14 inspection.
public struct BinaryReader: Sendable {
    public let data: Data

    public init(_ data: Data) {
        self.data = data
    }

    public var count: Int { data.count }

    public func readUInt8(at offset: Int) -> UInt8 {
        data[data.startIndex + offset]
    }

    public func readUInt16LE(at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    public func readInt16LE(at offset: Int) -> Int16 {
        Int16(bitPattern: readUInt16LE(at: offset))
    }

    public func readUInt32LE(at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        let b0 = UInt32(data[base])
        let b1 = UInt32(data[base + 1]) << 8
        let b2 = UInt32(data[base + 2]) << 16
        let b3 = UInt32(data[base + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    /// Reads a little-endian UInt32 as a non-negative `Int`, returning `nil` for sentinel/out-of-range values (>= 2^31)
    /// so 32-bit platforms such as `wasm32` never trap on `0xFFFF_FFFF` deleted offsets or garbage counts.
    public func readSafeUInt32AsInt(at offset: Int) -> Int? {
        let v = readUInt32LE(at: offset)
        guard v <= UInt32(Int32.max) else { return nil }
        return Int(v)
    }

    /// Safely rounds and clamps a `Double` into `Int32` without trapping on `NaN`, `Infinity`, or 32-bit `Int` overflow.
    internal static func clampDoubleToInt32(_ value: Double) -> Int32 {
        guard value.isFinite else { return 0 }
        let r = value.rounded()
        if r >= Double(Int32.max) { return Int32.max }
        if r <= Double(Int32.min) { return Int32.min }
        return Int32(r)
    }

    public func readInt32LE(at offset: Int) -> Int32 {
        Int32(bitPattern: readUInt32LE(at: offset))
    }

    public func readUInt64LE(at offset: Int) -> UInt64 {
        let lo = UInt64(readUInt32LE(at: offset))
        let hi = UInt64(readUInt32LE(at: offset + 4)) << 32
        return lo | hi
    }

    public func readInt64LE(at offset: Int) -> Int64 {
        Int64(bitPattern: readUInt64LE(at: offset))
    }

    public func readDoubleLE(at offset: Int) -> Double {
        Double(bitPattern: readUInt64LE(at: offset))
    }

    public func slice(at offset: Int, length: Int) -> Data {
        let start = data.startIndex + offset
        return Data(data[start..<(start + length)])
    }

    public func readUTF16LEZ(at offset: Int = 0, maxBytes: Int? = nil) -> String {
        guard offset < data.count else { return "" }
        let limit = maxBytes.map { min(data.count, offset + $0) } ?? data.count
        var units: [UInt16] = []
        var pos = offset
        while pos + 1 < limit {
            let u = readUInt16LE(at: pos)
            if u == 0 { break }
            units.append(u)
            pos += 2
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// Decodes a raw UTF-16LE byte slice (without relying on Darwin/ICU `String.Encoding`).
    internal static func decodeUTF16LE(_ data: Data) -> String {
        let count = data.count / 2
        guard count > 0 else { return "" }
        var units: [UInt16] = []
        units.reserveCapacity(count)
        let base = data.startIndex
        for i in 0..<count {
            let off = base + i * 2
            units.append(UInt16(data[off]) | (UInt16(data[off + 1]) << 8))
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// Strictly validates and decodes UTF-8 bytes, returning `nil` if any byte sequence is invalid UTF-8.
    internal static func decodeUTF8Strict(_ data: Data) -> String? {
        var decoder = UTF8()
        var iter = data.makeIterator()
        var scalars: [UnicodeScalar] = []
        scalars.reserveCapacity(data.count)
        while true {
            switch decoder.decode(&iter) {
            case .scalarValue(let scalar):
                scalars.append(scalar)
            case .emptyInput:
                var result = String()
                result.unicodeScalars.reserveCapacity(scalars.count)
                result.unicodeScalars.append(contentsOf: scalars)
                return result
            case .error:
                return nil
            }
        }
    }
}

internal extension String {
    /// Trims leading and trailing whitespace and newline characters without requiring `CharacterSet`.
    var mppTrimmed: String {
        guard !isEmpty else { return self }
        var start = startIndex
        while start < endIndex && (self[start].isWhitespace || self[start].isNewline) {
            start = index(after: start)
        }
        guard start < endIndex else { return "" }
        var end = index(before: endIndex)
        while end > start && (self[end].isWhitespace || self[end].isNewline) {
            end = index(before: end)
        }
        return String(self[start...end])
    }

    /// Replaces all literal occurrences of `target` with `replacement` without requiring `NSString`.
    func mppReplacing(_ target: String, with replacement: String) -> String {
        guard !target.isEmpty, !isEmpty else { return self }
        let sBytes = Array(self.utf8)
        let tBytes = Array(target.utf8)
        guard tBytes.count <= sBytes.count else { return self }
        let rBytes = Array(replacement.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(sBytes.count)
        var i = 0
        let lastStart = sBytes.count - tBytes.count
        var changed = false
        while i <= lastStart {
            var matched = true
            for j in 0..<tBytes.count {
                if sBytes[i + j] != tBytes[j] {
                    matched = false
                    break
                }
            }
            if matched {
                out.append(contentsOf: rBytes)
                i += tBytes.count
                changed = true
            } else {
                out.append(sBytes[i])
                i += 1
            }
        }
        guard changed else { return self }
        while i < sBytes.count {
            out.append(sBytes[i])
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }
}
