#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Represents a Storage or Stream node in a Microsoft `[MS-CFB]` Compound File Binary tree.
public struct CFBNode: Sendable {
    public enum NodeType: UInt8, Sendable {
        case storage = 1
        case stream = 2
        case root = 5
    }

    public var name: String
    public var type: NodeType
    public var clsid: Data
    public var data: Data
    public var children: [CFBNode]

    public static let mpp14RootCLSID = Data([
        0x3A, 0x8F, 0xB7, 0x74, 0xC8, 0xC8, 0xD1, 0x11,
        0xBE, 0x11, 0x00, 0xC0, 0x4F, 0xB6, 0xFA, 0xF1
    ])

    public static func root(clsid: Data = mpp14RootCLSID, children: [CFBNode]) -> CFBNode {
        CFBNode(name: "Root Entry", type: .root, clsid: clsid, data: Data(), children: children)
    }

    public static func storage(_ name: String, children: [CFBNode]) -> CFBNode {
        CFBNode(name: name, type: .storage, clsid: Data(repeating: 0, count: 16), data: Data(), children: children)
    }

    public static func stream(_ name: String, data: Data) -> CFBNode {
        CFBNode(name: name, type: .stream, clsid: Data(repeating: 0, count: 16), data: data, children: [])
    }

    /// `[MS-CFB]` Section 2.6.4 sibling name ordering: UTF-16 code unit length first, then uppercase UTF-16 code units.
    public static func compareNames(_ lhs: String, _ rhs: String) -> Int {
        let lUnits = Array(lhs.utf16)
        let rUnits = Array(rhs.utf16)
        if lUnits.count != rUnits.count {
            return lUnits.count - rUnits.count
        }
        let lUpper = Array(lhs.uppercased().utf16)
        let rUpper = Array(rhs.uppercased().utf16)
        let count = min(lUpper.count, rUpper.count)
        for i in 0..<count where lUpper[i] != rUpper[i] {
            return Int(lUpper[i]) - Int(rUpper[i])
        }
        return lUpper.count - rUpper.count
    }
}

/// Pure-Swift `[MS-CFB]` Version 3 (512-byte sector) Compound File Binary serializer and reader.
public enum CFBContainer {
    private static let sectorSize = 512
    private static let miniSectorSize = 64
    private static let miniCutoff = 4096
    private static let endOfChain: UInt32 = 0xFFFFFFFE
    private static let freeSect: UInt32 = 0xFFFFFFFF
    private static let fatSect: UInt32 = 0xFFFFFFFD
    private static let difSect: UInt32 = 0xFFFFFFFC
    private static let magic: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]

    private struct FlatDirEntry {
        var name: String
        var type: UInt8
        var color: UInt8 = 1 // 1 = BLACK, 0 = RED
        var leftID: Int32 = -1
        var rightID: Int32 = -1
        var childID: Int32 = -1
        var clsid: Data
        var data: Data
        var startSector: UInt32 = 0xFFFFFFFE
        var size: UInt32 = 0
    }

    // MARK: - Serializer

    public static func serialize(_ root: CFBNode) -> Data {
        var dirEntries: [FlatDirEntry] = []

        func flatten(_ node: CFBNode) -> Int32 {
            let myIndex = Int32(dirEntries.count)
            dirEntries.append(FlatDirEntry(
                name: node.name,
                type: node.type.rawValue,
                clsid: node.clsid.count == 16 ? node.clsid : Data(repeating: 0, count: 16),
                data: node.data,
                startSector: node.type == .stream ? endOfChain : 0,
                size: node.type == .stream ? UInt32(node.data.count) : 0
            ))

            if !node.children.isEmpty {
                let sortedChildren = node.children.sorted { CFBNode.compareNames($0.name, $1.name) < 0 }
                let childIDs = sortedChildren.map { flatten($0) }
                let maxDepth = Int.bitWidth - 1 - childIDs.count.leadingZeroBitCount

                func buildBalancedBST(lo: Int, hi: Int, depth: Int) -> Int32 {
                    if lo > hi { return -1 }
                    let mid = (lo + hi) >> 1
                    let cid = Int(childIDs[mid])
                    dirEntries[cid].color = (depth == maxDepth && maxDepth > 0) ? 0 : 1
                    dirEntries[cid].leftID = buildBalancedBST(lo: lo, hi: mid - 1, depth: depth + 1)
                    dirEntries[cid].rightID = buildBalancedBST(lo: mid + 1, hi: hi, depth: depth + 1)
                    return Int32(cid)
                }

                let rootChild = buildBalancedBST(lo: 0, hi: childIDs.count - 1, depth: 0)
                dirEntries[Int(rootChild)].color = 1 // Tree root is always BLACK
                dirEntries[Int(myIndex)].childID = rootChild
            }

            return myIndex
        }

        _ = flatten(root)

        // 1. Pack streams < 4096 bytes into MiniStream & build MiniFAT
        var miniFAT: [UInt32] = []
        var miniStream = Data()

        for i in 1..<dirEntries.count {
            guard dirEntries[i].type == CFBNode.NodeType.stream.rawValue else {
                dirEntries[i].startSector = 0
                dirEntries[i].size = 0
                continue
            }
            let byteCount = dirEntries[i].data.count
            if byteCount == 0 {
                dirEntries[i].startSector = endOfChain
                continue
            }
            if byteCount < miniCutoff {
                let numMini = (byteCount + miniSectorSize - 1) / miniSectorSize
                let firstMini = UInt32(miniFAT.count)
                dirEntries[i].startSector = firstMini
                for m in 0..<numMini {
                    miniFAT.append(m + 1 < numMini ? firstMini + UInt32(m + 1) : endOfChain)
                }
                miniStream.append(dirEntries[i].data)
                let pad = (numMini * miniSectorSize) - byteCount
                if pad > 0 { miniStream.append(Data(repeating: 0, count: pad)) }
            }
        }
        dirEntries[0].size = UInt32(miniStream.count)

        // 2. Allocate 512-byte sectors
        var sectors: [Data] = []
        var fat: [UInt32] = []

        func allocateChain(_ payload: Data) -> (start: UInt32, count: UInt32) {
            guard !payload.isEmpty else { return (endOfChain, 0) }
            let numSectors = (payload.count + sectorSize - 1) / sectorSize
            let firstSec = UInt32(sectors.count)
            for s in 0..<numSectors {
                let startByte = s * sectorSize
                let endByte = min(startByte + sectorSize, payload.count)
                var sec = Data(payload[startByte..<endByte])
                if sec.count < sectorSize {
                    sec.append(Data(repeating: 0, count: sectorSize - sec.count))
                }
                sectors.append(sec)
                fat.append(s + 1 < numSectors ? firstSec + UInt32(s + 1) : endOfChain)
            }
            return (firstSec, UInt32(numSectors))
        }

        // MiniFAT sectors
        var firstMiniFATSec = endOfChain
        var numMiniFATSecs: UInt32 = 0
        if !miniFAT.isEmpty {
            let entriesPerSec = sectorSize / 4
            let totalSlots = ((miniFAT.count + entriesPerSec - 1) / entriesPerSec) * entriesPerSec
            var mfWriter = BinaryWriter(capacity: totalSlots * 4)
            for i in 0..<totalSlots {
                mfWriter.appendUInt32LE(i < miniFAT.count ? miniFAT[i] : freeSect)
            }
            let res = allocateChain(mfWriter.data)
            firstMiniFATSec = res.start
            numMiniFATSecs = res.count
        }

        // Root MiniStream chain
        if !miniStream.isEmpty {
            dirEntries[0].startSector = allocateChain(miniStream).start
        } else {
            dirEntries[0].startSector = endOfChain
        }

        // Regular streams (>= 4096 bytes)
        for i in 1..<dirEntries.count {
            if dirEntries[i].type == CFBNode.NodeType.stream.rawValue && dirEntries[i].data.count >= miniCutoff {
                dirEntries[i].startSector = allocateChain(dirEntries[i].data).start
            }
        }

        // Directory sectors (4 entries per 512-byte sector)
        let dirSlotsPerSec = sectorSize / 128
        let totalDirSlots = ((dirEntries.count + dirSlotsPerSec - 1) / dirSlotsPerSec) * dirSlotsPerSec
        var dirWriter = BinaryWriter(count: totalDirSlots * 128, repeating: 0)
        for i in 0..<totalDirSlots {
            let off = i * 128
            if i >= dirEntries.count {
                dirWriter.writeInt32LE(-1, at: off + 68)
                dirWriter.writeInt32LE(-1, at: off + 72)
                dirWriter.writeInt32LE(-1, at: off + 76)
                continue
            }
            let e = dirEntries[i]
            let nameUTF16 = BinaryWriter.encodeUTF16LEZ(String(e.name.prefix(31)))
            dirWriter.writeBytes(nameUTF16, at: off)
            dirWriter.writeUInt16LE(UInt16(nameUTF16.count), at: off + 64)
            dirWriter.writeUInt8(e.type, at: off + 66)
            dirWriter.writeUInt8(e.color, at: off + 67)
            dirWriter.writeInt32LE(e.leftID, at: off + 68)
            dirWriter.writeInt32LE(e.rightID, at: off + 72)
            dirWriter.writeInt32LE(e.childID, at: off + 76)
            dirWriter.writeBytes(e.clsid, at: off + 80)
            dirWriter.writeUInt32LE(e.startSector, at: off + 116)
            dirWriter.writeUInt32LE(e.size, at: off + 120)
            dirWriter.writeUInt32LE(0, at: off + 124)
        }
        let firstDirSec = allocateChain(dirWriter.data).start

        // 3. Converge FAT and DIFAT sector counts
        let fatEntriesPerSec = sectorSize / 4 // 128
        let difatEntriesPerSec = (sectorSize / 4) - 1 // 127
        var numFATSecs = 1
        var numDIFATSecs = 0
        while true {
            let totalSecs = sectors.count + numFATSecs + numDIFATSecs
            let neededFAT = (totalSecs + fatEntriesPerSec - 1) / fatEntriesPerSec
            let neededDIFAT = neededFAT > 109 ? ((neededFAT - 109 + difatEntriesPerSec - 1) / difatEntriesPerSec) : 0
            if neededFAT == numFATSecs && neededDIFAT == numDIFATSecs { break }
            numFATSecs = neededFAT
            numDIFATSecs = neededDIFAT
        }

        var fatSecIndices: [UInt32] = []
        for _ in 0..<numFATSecs {
            fatSecIndices.append(UInt32(sectors.count))
            sectors.append(Data(repeating: 0xFF, count: sectorSize))
            fat.append(fatSect)
        }

        var difatSecIndices: [UInt32] = []
        for _ in 0..<numDIFATSecs {
            difatSecIndices.append(UInt32(sectors.count))
            sectors.append(Data(repeating: 0xFF, count: sectorSize))
            fat.append(difSect)
        }

        for i in 0..<numFATSecs {
            var fw = BinaryWriter(capacity: sectorSize)
            for j in 0..<fatEntriesPerSec {
                let secIdx = i * fatEntriesPerSec + j
                fw.appendUInt32LE(secIdx < fat.count ? fat[secIdx] : freeSect)
            }
            sectors[Int(fatSecIndices[i])] = fw.data
        }

        for d in 0..<numDIFATSecs {
            var dw = BinaryWriter(capacity: sectorSize)
            for j in 0..<difatEntriesPerSec {
                let fatListIdx = 109 + d * difatEntriesPerSec + j
                dw.appendUInt32LE(fatListIdx < fatSecIndices.count ? fatSecIndices[fatListIdx] : freeSect)
            }
            let nextDIFAT = d + 1 < numDIFATSecs ? difatSecIndices[d + 1] : endOfChain
            dw.appendUInt32LE(nextDIFAT)
            sectors[Int(difatSecIndices[d])] = dw.data
        }

        // 4. Write 512-byte CFB Header
        var header = BinaryWriter(count: sectorSize, repeating: 0xFF)
        header.writeBytes(Data(magic), at: 0)
        header.writeBytes(Data(repeating: 0, count: 16), at: 8)
        header.writeUInt16LE(0x003E, at: 0x18) // Minor version 62
        header.writeUInt16LE(0x0003, at: 0x1A) // Major version 3
        header.writeUInt16LE(0xFFFE, at: 0x1C) // Little-endian
        header.writeUInt16LE(9, at: 0x1E)      // 512-byte sectors
        header.writeUInt16LE(6, at: 0x20)      // 64-byte mini-sectors
        header.writeBytes(Data(repeating: 0, count: 6), at: 0x22)
        header.writeUInt32LE(0, at: 0x28)      // csectDir = 0 for v3
        header.writeUInt32LE(UInt32(numFATSecs), at: 0x2C)
        header.writeUInt32LE(firstDirSec, at: 0x30)
        header.writeUInt32LE(0, at: 0x34)
        header.writeUInt32LE(UInt32(miniCutoff), at: 0x38)
        header.writeUInt32LE(firstMiniFATSec, at: 0x3C)
        header.writeUInt32LE(numMiniFATSecs, at: 0x40)
        header.writeUInt32LE(numDIFATSecs > 0 ? difatSecIndices[0] : endOfChain, at: 0x44)
        header.writeUInt32LE(UInt32(numDIFATSecs), at: 0x48)

        for i in 0..<109 {
            header.writeUInt32LE(i < fatSecIndices.count ? fatSecIndices[i] : freeSect, at: 0x4C + i * 4)
        }

        var output = Data()
        output.reserveCapacity((1 + sectors.count) * sectorSize)
        output.append(header.data)
        for s in sectors {
            output.append(s)
        }
        return output
    }

    // MARK: - Reader (used for template MPP view preservation & round-trip verification)

    public static func deserialize(_ fileData: Data) throws -> CFBNode {
        guard fileData.count >= 512 else {
            throw MPPWriterError.invalidTemplateMPP("File shorter than 512-byte CFB header")
        }
        let r = BinaryReader(fileData)
        for (idx, b) in magic.enumerated() where r.readUInt8(at: idx) != b {
            throw MPPWriterError.invalidTemplateMPP("Invalid MS-CFB header signature")
        }

        let secShift = Int(r.readUInt16LE(at: 0x1E))
        let miniShift = Int(r.readUInt16LE(at: 0x20))
        let secSize = 1 << secShift
        let miniSize = 1 << miniShift
        let firstDirSec = r.readUInt32LE(at: 0x30)
        let cutoff = r.readSafeUInt32AsInt(at: 0x38) ?? 4096
        let firstMiniFAT = r.readUInt32LE(at: 0x3C)
        let numMiniFAT = r.readSafeUInt32AsInt(at: 0x40) ?? 0
        let firstDIFAT = r.readUInt32LE(at: 0x44)
        let numDIFAT = r.readSafeUInt32AsInt(at: 0x48) ?? 0

        func secOffset(_ s: UInt32) -> Int {
            let off64 = (Int64(s) + 1) * Int64(secSize)
            return off64 <= Int64(Int.max) ? Int(off64) : fileData.count
        }

        var fatSectors: [UInt32] = []
        for i in 0..<109 {
            let s = r.readUInt32LE(at: 0x4C + i * 4)
            if s < difSect { fatSectors.append(s) }
        }
        var difSec = firstDIFAT
        for _ in 0..<numDIFAT where difSec < difSect {
            let off = secOffset(difSec)
            let cnt = (secSize / 4) - 1
            for i in 0..<cnt {
                let s = r.readUInt32LE(at: off + i * 4)
                if s < difSect { fatSectors.append(s) }
            }
            difSec = r.readUInt32LE(at: off + cnt * 4)
        }

        var fat: [UInt32] = []
        fat.reserveCapacity(fatSectors.count * (secSize / 4))
        for fs in fatSectors {
            let off = secOffset(fs)
            guard off + secSize <= fileData.count else { break }
            for i in 0..<(secSize / 4) {
                fat.append(r.readUInt32LE(at: off + i * 4))
            }
        }

        func readChain(_ start: UInt32, maxLength: Int? = nil) throws -> Data {
            if start >= difSect || maxLength == 0 { return Data() }
            var out = Data()
            var cur = start
            var visited = Set<UInt32>()
            while cur < difSect {
                guard visited.insert(cur).inserted else {
                    throw MPPWriterError.invalidTemplateMPP("Cycle detected in CFB FAT")
                }
                let off = secOffset(cur)
                guard off + secSize <= fileData.count else {
                    throw MPPWriterError.invalidTemplateMPP("CFB sector out of bounds")
                }
                out.append(r.slice(at: off, length: secSize))
                guard Int(cur) < fat.count else { break }
                cur = fat[Int(cur)]
            }
            if let maxLen = maxLength, out.count > maxLen {
                return Data(out.prefix(maxLen))
            }
            return out
        }

        let dirStream = try readChain(firstDirSec)
        let dirReader = BinaryReader(dirStream)
        let numEntries = dirStream.count / 128

        struct RawEntry {
            var name: String
            var type: UInt8
            var left: Int32
            var right: Int32
            var child: Int32
            var clsid: Data
            var start: UInt32
            var size: Int
        }

        var entries: [RawEntry] = []
        entries.reserveCapacity(numEntries)
        for i in 0..<numEntries {
            let off = i * 128
            let nameBytes = Int(dirReader.readUInt16LE(at: off + 64))
            let name = nameBytes >= 2 ? dirReader.readUTF16LEZ(at: off, maxBytes: nameBytes - 2) : ""
            entries.append(RawEntry(
                name: name,
                type: dirReader.readUInt8(at: off + 66),
                left: dirReader.readInt32LE(at: off + 68),
                right: dirReader.readInt32LE(at: off + 72),
                child: dirReader.readInt32LE(at: off + 76),
                clsid: dirReader.slice(at: off + 80, length: 16),
                start: dirReader.readUInt32LE(at: off + 116),
                size: dirReader.readSafeUInt32AsInt(at: off + 120) ?? 0
            ))
        }

        guard !entries.isEmpty else {
            throw MPPWriterError.invalidTemplateMPP("Empty CFB directory")
        }

        let miniStream = entries[0].size > 0 ? try readChain(entries[0].start, maxLength: entries[0].size) : Data()
        var miniFAT: [UInt32] = []
        if firstMiniFAT < difSect && numMiniFAT > 0 {
            let mfData = try readChain(firstMiniFAT)
            let mfr = BinaryReader(mfData)
            for i in 0..<(mfData.count / 4) {
                miniFAT.append(mfr.readUInt32LE(at: i * 4))
            }
        }

        func readStreamPayload(_ e: RawEntry) throws -> Data {
            if e.size == 0 { return Data() }
            if e.size < cutoff && e.type != 5 {
                var out = Data()
                out.reserveCapacity(e.size)
                var sec = e.start
                var visited = Set<UInt32>()
                while sec < difSect {
                    guard visited.insert(sec).inserted else {
                        throw MPPWriterError.invalidTemplateMPP("Cycle in CFB MiniFAT")
                    }
                    let off = Int(sec) * miniSize
                    guard off + miniSize <= miniStream.count else { break }
                    out.append(miniStream[(miniStream.startIndex + off)..<(miniStream.startIndex + off + miniSize)])
                    guard Int(sec) < miniFAT.count else { break }
                    sec = miniFAT[Int(sec)]
                }
                return Data(out.prefix(e.size))
            }
            return try readChain(e.start, maxLength: e.size)
        }

        func collectSiblings(_ nodeID: Int32) throws -> [CFBNode] {
            if nodeID < 0 || Int(nodeID) >= entries.count { return [] }
            let e = entries[Int(nodeID)]
            var list = try collectSiblings(e.left)
            if let nt = CFBNode.NodeType(rawValue: e.type) {
                let kids = e.child >= 0 ? try collectSiblings(e.child) : []
                let payload = nt == .stream ? try readStreamPayload(e) : Data()
                list.append(CFBNode(name: e.name, type: nt, clsid: e.clsid, data: payload, children: kids))
            }
            list.append(contentsOf: try collectSiblings(e.right))
            return list
        }

        let rootChildren = entries[0].child >= 0 ? try collectSiblings(entries[0].child) : []
        return CFBNode(name: entries[0].name, type: .root, clsid: entries[0].clsid, data: Data(), children: rootChildren)
    }
}
