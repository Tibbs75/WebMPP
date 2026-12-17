#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Minimal, zero-dependency RFC-1951 raw DEFLATE decompressor used to unpack embedded MPP14 `FieldMap14` protocol schemas.
internal enum RawInflate {
    private struct HuffmanTable {
        let maxBits: Int
        /// Key: `(codeLength << 16) | canonicalCode` -> decoded symbol
        let symbols: [Int: Int]
    }

    private static let lengthBase: [Int] = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
        35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
    ]
    private static let lengthExtra: [Int] = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
        3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
    ]
    private static let distBase: [Int] = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
        257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577
    ]
    private static let distExtra: [Int] = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
        7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
    ]
    private static let codeLengthOrder: [Int] = [
        16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15
    ]

    private static let fixedLiteralTable: HuffmanTable = {
        var lengths = [Int](repeating: 0, count: 288)
        for i in 0...143 { lengths[i] = 8 }
        for i in 144...255 { lengths[i] = 9 }
        for i in 256...279 { lengths[i] = 7 }
        for i in 280...287 { lengths[i] = 8 }
        return buildHuffman(lengths)
    }()

    private static let fixedDistanceTable: HuffmanTable = {
        buildHuffman([Int](repeating: 5, count: 32))
    }()

    private static func buildHuffman(_ lengths: [Int]) -> HuffmanTable {
        let maxBits = max(1, lengths.max() ?? 1)
        var blCount = [Int](repeating: 0, count: maxBits + 1)
        for len in lengths where len > 0 {
            blCount[len] += 1
        }
        var nextCode = [Int](repeating: 0, count: maxBits + 1)
        var code = 0
        if maxBits >= 1 {
            for bits in 1...maxBits {
                code = (code + blCount[bits - 1]) << 1
                nextCode[bits] = code
            }
        }
        var table: [Int: Int] = [:]
        table.reserveCapacity(lengths.count)
        for (sym, len) in lengths.enumerated() where len > 0 {
            let c = nextCode[len]
            nextCode[len] += 1
            table[(len << 16) | c] = sym
        }
        return HuffmanTable(maxBits: maxBits, symbols: table)
    }

    static func decompress(_ src: Data) -> Data {
        let bytes = Array(src)
        var bytePos = 0
        var bitBuf: UInt32 = 0
        var bitCnt = 0

        func readBits(_ count: Int) -> Int {
            if count == 0 { return 0 }
            while bitCnt < count {
                let b = bytePos < bytes.count ? UInt32(bytes[bytePos]) : 0
                bytePos += 1
                bitBuf |= (b << bitCnt)
                bitCnt += 8
            }
            let mask: UInt32 = (1 << count) - 1
            let val = Int(bitBuf & mask)
            bitBuf >>= count
            bitCnt -= count
            return val
        }

        func decodeSymbol(_ huff: HuffmanTable) -> Int {
            var code = 0
            for len in 1...huff.maxBits {
                code = (code << 1) | readBits(1)
                if let sym = huff.symbols[(len << 16) | code] {
                    return sym
                }
            }
            return 256
        }

        var out: [UInt8] = []
        out.reserveCapacity(src.count * 4)

        var isFinal = 0
        while isFinal == 0 && bytePos <= bytes.count {
            isFinal = readBits(1)
            let blockType = readBits(2)
            if blockType == 0 {
                // Uncompressed stored block
                bitBuf = 0
                bitCnt = 0
                guard bytePos + 4 <= bytes.count else { break }
                let blockLen = Int(bytes[bytePos]) | (Int(bytes[bytePos + 1]) << 8)
                bytePos += 4
                let end = min(bytes.count, bytePos + blockLen)
                if bytePos < end {
                    out.append(contentsOf: bytes[bytePos..<end])
                }
                bytePos = end
            } else {
                var litTable = fixedLiteralTable
                var distTable = fixedDistanceTable
                if blockType == 2 {
                    let hlit = readBits(5) + 257
                    let hdist = readBits(5) + 1
                    let hclen = readBits(4) + 4
                    var clLengths = [Int](repeating: 0, count: 19)
                    for i in 0..<hclen {
                        clLengths[codeLengthOrder[i]] = readBits(3)
                    }
                    let clHuff = buildHuffman(clLengths)
                    var allLengths: [Int] = []
                    allLengths.reserveCapacity(hlit + hdist)
                    while allLengths.count < hlit + hdist {
                        let sym = decodeSymbol(clHuff)
                        if sym < 16 {
                            allLengths.append(sym)
                        } else if sym == 16 {
                            let rep = readBits(2) + 3
                            let prev = allLengths.last ?? 0
                            for _ in 0..<rep { allLengths.append(prev) }
                        } else if sym == 17 {
                            let rep = readBits(3) + 3
                            for _ in 0..<rep { allLengths.append(0) }
                        } else {
                            let rep = readBits(7) + 11
                            for _ in 0..<rep { allLengths.append(0) }
                        }
                    }
                    let litSlice = Array(allLengths.prefix(hlit))
                    let distSlice = allLengths.count > hlit ? Array(allLengths.dropFirst(hlit)) : [0]
                    litTable = buildHuffman(litSlice)
                    distTable = buildHuffman(distSlice)
                }

                while true {
                    let sym = decodeSymbol(litTable)
                    if sym == 256 { break }
                    if sym < 256 {
                        out.append(UInt8(truncatingIfNeeded: sym))
                    } else {
                        let lIdx = sym - 257
                        guard lIdx >= 0 && lIdx < lengthBase.count else { break }
                        let length = lengthBase[lIdx] + readBits(lengthExtra[lIdx])
                        let dSym = decodeSymbol(distTable)
                        guard dSym >= 0 && dSym < distBase.count else { break }
                        let dist = distBase[dSym] + readBits(distExtra[dSym])
                        guard dist > 0 && dist <= out.count else { break }
                        for _ in 0..<length {
                            out.append(out[out.count - dist])
                        }
                    }
                }
            }
        }
        return Data(out)
    }
}
