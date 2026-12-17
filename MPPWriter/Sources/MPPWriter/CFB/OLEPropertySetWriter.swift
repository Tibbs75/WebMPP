#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Serializes `[MS-OLEPS]` OLE PropertySet streams (`\u{0005}SummaryInformation` and `\u{0005}DocumentSummaryInformation`).
internal enum OLEPropertySetWriter {
    /// `{F29F85E0-4FF9-1068-AB91-08002B27B3D9}`
    static let summaryInformationFMTID = Data([
        0xE0, 0x85, 0x9F, 0xF2, 0xF9, 0x4F, 0x68, 0x10,
        0xAB, 0x91, 0x08, 0x00, 0x2B, 0x27, 0xB3, 0xD9
    ])

    /// `{D5CDD502-2E9C-101B-9397-08002B2CF9AE}`
    static let docSummaryInformationFMTID = Data([
        0x02, 0xD5, 0xCD, 0xD5, 0x9C, 0x2E, 0x1B, 0x10,
        0x93, 0x97, 0x08, 0x00, 0x2B, 0x2C, 0xF9, 0xAE
    ])

    static func build(fmtid: Data, stringProperties: [(pid: UInt32, value: String)]) -> Data {
        // Use Codepage 1252 (Windows-1252 / Latin-1) VT_LPSTR when all strings fit Latin-1,
        // or Codepage 1200 (UTF-16LE) when non-Latin-1 Unicode characters are present.
        let needsUnicode = stringProperties.contains { item in
            item.value.unicodeScalars.contains { $0.value > 0xFF }
        }
        let codepage: Int16 = needsUnicode ? 1200 : 1252

        var encodedProps: [(pid: UInt32, payload: Data)] = []

        // Property 1: PID_CODEPAGE (VT_I2 = 0x0002)
        var cp = BinaryWriter(capacity: 8)
        cp.appendUInt32LE(0x0002)
        cp.appendInt16LE(codepage)
        cp.appendUInt16LE(0)
        encodedProps.append((pid: 1, payload: cp.data))

        for (pid, value) in stringProperties {
            if needsUnicode {
                let utf16Bytes = BinaryWriter.encodeUTF16LEZ(value)
                let charCountWithNull = UInt32(utf16Bytes.count / 2)
                let padLen = (4 - (utf16Bytes.count % 4)) % 4
                var pw = BinaryWriter(capacity: 8 + utf16Bytes.count + padLen)
                pw.appendUInt32LE(0x001F) // VT_LPWSTR
                pw.appendUInt32LE(charCountWithNull)
                pw.appendBytes(utf16Bytes)
                pw.appendZeros(padLen)
                encodedProps.append((pid: pid, payload: pw.data))
            } else {
                var rawBytes: [UInt8] = value.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }
                rawBytes.append(0)
                let padLen = (4 - (rawBytes.count % 4)) % 4
                var pw = BinaryWriter(capacity: 8 + rawBytes.count + padLen)
                pw.appendUInt32LE(0x001E) // VT_LPSTR
                pw.appendUInt32LE(UInt32(rawBytes.count))
                pw.appendBytes(rawBytes)
                pw.appendZeros(padLen)
                encodedProps.append((pid: pid, payload: pw.data))
            }
        }

        let sectionHeaderSize = 8 + (encodedProps.count * 8)
        var currentOffset = sectionHeaderSize
        var section = BinaryWriter(capacity: sectionHeaderSize + 256)
        section.appendUInt32LE(0) // placeholder for total section byte length
        section.appendUInt32LE(UInt32(encodedProps.count))

        for item in encodedProps {
            section.appendUInt32LE(item.pid)
            section.appendUInt32LE(UInt32(currentOffset))
            currentOffset += item.payload.count
        }
        for item in encodedProps {
            section.appendBytes(item.payload)
        }
        section.writeUInt32LE(UInt32(currentOffset), at: 0)

        var header = BinaryWriter(capacity: 48 + section.count)
        header.appendUInt16LE(0xFFFE)       // ByteOrder
        header.appendUInt16LE(0x0000)       // Version
        header.appendUInt32LE(0x00020006)   // SystemIdentifier (Windows)
        header.appendZeros(16)              // CLSID = 0
        header.appendUInt32LE(1)            // NumPropertySets = 1
        header.appendBytes(fmtid)           // FMTID0 (16 bytes)
        header.appendUInt32LE(48)           // Offset0 = 48
        header.appendBytes(section.data)
        return header.data
    }
}
