#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

internal extension MPP14Serializer {
    // MARK: - FontBase Registry (214/Props 0x03400000, 8,710 bytes)

    struct FontBaseRegistry {
        private var writer: BinaryWriter
        private let normalizeMacFonts: Bool
        private var slotByKey: [String: UInt8] = [:]
        private var usedSlots: Set<Int> = []

        var data: Data { writer.data }

        init(existing: Data?, normalizeMacFonts: Bool) {
            self.normalizeMacFonts = normalizeMacFonts
            let totalLen = 2 + 128 * 68 + 4 // 8,710 bytes
            var w = BinaryWriter(count: totalLen)
            if let existing, existing.count >= 2 + 68 {
                let copyLen = min(existing.count, totalLen)
                w.writeBytes(existing.prefix(copyLen), at: 0)
            } else {
                w.writeUInt16LE(64, at: 0)
                Self.writeSlot(&w, index: 0, name: "Calibri", size: 11)
                Self.writeSlot(&w, index: 1, name: "Arial", size: 10)
            }
            self.writer = w

            let reader = BinaryReader(self.writer.data)
            for i in 0..<128 {
                let off = 2 + i * 68
                let flags = reader.readUInt16LE(at: off)
                let sz = reader.readUInt16LE(at: off + 2)
                let name = reader.readUTF16LEZ(at: off + 4, maxBytes: 64)
                if flags != 0 && !name.isEmpty {
                    usedSlots.insert(i)
                    let key = "\(name.lowercased())|\(sz)"
                    if slotByKey[key] == nil {
                        slotByKey[key] = UInt8(i)
                    }
                }
            }
        }

        private static func writeSlot(_ w: inout BinaryWriter, index: Int, name: String, size: UInt16) {
            let off = 2 + index * 68
            w.writeBytes(Data(repeating: 0, count: 68), at: off)
            w.writeUInt16LE(2, at: off)
            w.writeUInt16LE(size, at: off + 2)
            let clipped = String(name.prefix(31))
            let encoded = BinaryWriter.encodeUTF16LEZ(clipped)
            w.writeBytes(encoded.prefix(64), at: off + 4)
        }

        mutating func register(name rawName: String?, size rawSize: Int?) -> UInt8 {
            let resolvedName = MPPFontNormalizer.normalize(rawName ?? "Calibri", enabled: normalizeMacFonts)
            let clampedSize = UInt16(clamping: min(409, max(1, rawSize ?? 11)))
            let key = "\(resolvedName.lowercased())|\(clampedSize)"
            if let existing = slotByKey[key] {
                return existing
            }
            for i in 0..<128 where !usedSlots.contains(i) {
                Self.writeSlot(&writer, index: i, name: resolvedName, size: clampedSize)
                usedSlots.insert(i)
                let idx = UInt8(i)
                slotByKey[key] = idx
                return idx
            }
            return 0
        }
    }

    // MARK: - Default STYLE_DATA (41,363 bytes) & Global Gantt Bar Styles

    struct BarStyleTemplate {
        var id: UInt16
        var name: String
        var middleShape: UInt8
        var middlePattern: UInt8
        var middleColor: MPPColor?
        var startShape: UInt8
        var startType: UInt8
        var startColor: MPPColor?
        var endShape: UInt8
        var endType: UInt8
        var endColor: MPPColor?
        var fromField: UInt32
        var toField: UInt32
        var show1: UInt64
        var show2: UInt64
        var row: UInt16
        var leftText: UInt32
        var rightText: UInt32
        var topText: UInt32
        var bottomText: UInt32
        var insideText: UInt32
    }

    static func defaultGanttBarStyles() -> [BarStyleTemplate] {
        [
            BarStyleTemplate(
                id: 1, name: "Task",
                middleShape: 1, middlePattern: 1, middleColor: .projectBlue,
                startShape: 0, startType: 0, startColor: .black,
                endShape: 0, endType: 0, endColor: .black,
                fromField: 0x0B40_0503, toField: 0x0B40_0504,
                show1: 0x0000_0800_0000_0001, show2: 0x0000_1000_0000_0000,
                row: 0, leftText: 0xFFFF_FFFF, rightText: 0x0B40_0031,
                topText: 0xFFFF_FFFF, bottomText: 0xFFFF_FFFF, insideText: 0xFFFF_FFFF
            ),
            BarStyleTemplate(
                id: 2, name: "Split",
                middleShape: 7, middlePattern: 8, middleColor: .projectBlue,
                startShape: 0, startType: 0, startColor: .black,
                endShape: 0, endType: 0, endColor: .black,
                fromField: 0x0B40_0503, toField: 0x0B40_0504,
                show1: 0x0000_0800_1000_0001, show2: 0x0000_1000_0000_0000,
                row: 0, leftText: 0xFFFF_FFFF, rightText: 0xFFFF_FFFF,
                topText: 0xFFFF_FFFF, bottomText: 0xFFFF_FFFF, insideText: 0xFFFF_FFFF
            ),
            BarStyleTemplate(
                id: 3, name: "Progress",
                middleShape: 3, middlePattern: 1, middleColor: .progressBlue,
                startShape: 0, startType: 0, startColor: .black,
                endShape: 0, endType: 0, endColor: .black,
                fromField: 0x0B40_0029, toField: 0x0B40_0077,
                show1: 0x0000_0000_0000_0001, show2: 0,
                row: 0, leftText: 0xFFFF_FFFF, rightText: 0xFFFF_FFFF,
                topText: 0xFFFF_FFFF, bottomText: 0xFFFF_FFFF, insideText: 0xFFFF_FFFF
            ),
            BarStyleTemplate(
                id: 4, name: "Milestone",
                middleShape: 0, middlePattern: 1, middleColor: .black,
                startShape: 3, startType: 0, startColor: .summaryDarkGray,
                endShape: 0, endType: 0, endColor: .black,
                fromField: 0x0B40_0503, toField: 0x0B40_0503,
                show1: 0x0000_0800_0000_0002, show2: 0x0000_1100_0000_0000,
                row: 0, leftText: 0xFFFF_FFFF, rightText: 0x0B40_0505,
                topText: 0xFFFF_FFFF, bottomText: 0xFFFF_FFFF, insideText: 0xFFFF_FFFF
            ),
            BarStyleTemplate(
                id: 5, name: "Summary",
                middleShape: 2, middlePattern: 1, middleColor: .summaryDarkGray,
                startShape: 2, startType: 0, startColor: .summaryDarkGray,
                endShape: 2, endType: 0, endColor: .summaryDarkGray,
                fromField: 0x0B40_0503, toField: 0x0B40_0504,
                show1: 0x0000_0800_0000_0004, show2: 0x0000_1000_0000_0000,
                row: 0, leftText: 0xFFFF_FFFF, rightText: 0xFFFF_FFFF,
                topText: 0xFFFF_FFFF, bottomText: 0xFFFF_FFFF, insideText: 0xFFFF_FFFF
            ),
            BarStyleTemplate(
                id: 6, name: "Project Summary",
                middleShape: 2, middlePattern: 1, middleColor: MPPColor(red: 0x80, green: 0x80, blue: 0x80),
                startShape: 2, startType: 0, startColor: MPPColor(red: 0x80, green: 0x80, blue: 0x80),
                endShape: 2, endType: 0, endColor: MPPColor(red: 0x80, green: 0x80, blue: 0x80),
                fromField: 0x0B40_0503, toField: 0x0B40_0504,
                show1: 0x0000_0000_0800_0000, show2: 0,
                row: 0, leftText: 0xFFFF_FFFF, rightText: 0xFFFF_FFFF,
                topText: 0xFFFF_FFFF, bottomText: 0xFFFF_FFFF, insideText: 0xFFFF_FFFF
            ),
            BarStyleTemplate(
                id: 15, name: "Critical",
                middleShape: 1, middlePattern: 1, middleColor: .criticalRed,
                startShape: 0, startType: 0, startColor: .black,
                endShape: 0, endType: 0, endColor: .black,
                fromField: 0x0B40_0503, toField: 0x0B40_0504,
                show1: 0x0000_0800_0000_0009, show2: 0x0000_1000_0000_0000,
                row: 0, leftText: 0xFFFF_FFFF, rightText: 0x0B40_0031,
                topText: 0xFFFF_FFFF, bottomText: 0xFFFF_FFFF, insideText: 0xFFFF_FFFF
            ),
            BarStyleTemplate(
                id: 16, name: "Manual Task",
                middleShape: 1, middlePattern: 1, middleColor: MPPColor(red: 0x13, green: 0x9A, blue: 0xA1),
                startShape: 21, startType: 0, startColor: .black,
                endShape: 22, endType: 0, endColor: .black,
                fromField: 0x0B40_0503, toField: 0x0B40_0504,
                show1: 0x0000_1800_0000_0001, show2: 0x0002_2000_0000_0000,
                row: 0, leftText: 0xFFFF_FFFF, rightText: 0x0B40_0031,
                topText: 0xFFFF_FFFF, bottomText: 0xFFFF_FFFF, insideText: 0xFFFF_FFFF
            ),
            BarStyleTemplate(
                id: 14, name: "Deadline",
                middleShape: 0, middlePattern: 1, middleColor: .black,
                startShape: 14, startType: 1, startColor: MPPColor(red: 0x00, green: 0x80, blue: 0x00),
                endShape: 0, endType: 0, endColor: .black,
                fromField: 0x0B40_01B5, toField: 0x0B40_01B5,
                show1: 0, show2: 0,
                row: 0, leftText: 0xFFFF_FFFF, rightText: 0xFFFF_FFFF,
                topText: 0xFFFF_FFFF, bottomText: 0xFFFF_FFFF, insideText: 0xFFFF_FFFF
            )
        ]
    }

    static let ganttTableProps37 = Data([
        0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00,
        0x17, 0x00, 0x40, 0x0B, 0x01, 0x00, 0xFF, 0xFF,
        0xFF, 0xFF, 0x01, 0x00, 0xFF, 0xFF, 0xFF, 0xFF,
        0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x0B, 0x00,
        0x00, 0x00, 0x00, 0x59, 0x02
    ])

    static func buildDefaultGanttStyleData41363(baseCalendarName: String) -> Data {
        var sd = BinaryWriter(count: 41363)
        // Exact 26-byte sort/outline header (sort by Task.ID asc, keep outline structure)
        sd.writeBytes(Data([
            0x00, 0x00, 0x17, 0x00, 0x40, 0x0B, 0x01, 0x00,
            0xFF, 0xFF, 0xFF, 0xFF, 0x01, 0x00, 0xFF, 0xFF,
            0xFF, 0xFF, 0x01, 0x00, 0x01, 0x00, 0x0B, 0x01,
            0x00, 0x00
        ]), at: 0)

        // 15 default category text style slots (32 bytes each at 26..474)
        let boldSlots: Set<Int> = [154, 282, 314, 346, 378, 410, 474]
        for off in stride(from: 26, through: 474, by: 32) {
            if off == 474 {
                sd.writeUInt8(1, at: off) // Project Summary font slot 1
            }
            if boldSlots.contains(off) {
                sd.writeUInt8(0x01, at: off + 3)
            }
            writeRGB(&sd, at: off + 4, color: nil)
            if off <= 282 {
                writeRGB(&sd, at: off + 16, color: nil)
                sd.writeUInt16LE(1, at: off + 28)
            }
            sd.writeUInt16LE(0x0011, at: off + 30)
        }

        // Timescale & grid defaults (2 tiers: Weeks / Days, 100%)
        sd.writeUInt8(0x1F, at: 1086)
        sd.writeUInt16LE(3, at: 1152)   // middle tier = Weeks
        sd.writeUInt16LE(2, at: 1154)   // bottom tier = Days
        sd.writeUInt16LE(1, at: 1156)
        sd.writeUInt16LE(1, at: 1158)
        sd.writeUInt16LE(100, at: 1180) // 100% scale

        // Base calendar name at offset 1422 (max 64 bytes)
        let calName = baseCalendarName.isEmpty ? "Standard" : String(baseCalendarName.prefix(31))
        sd.writeBytes(BinaryWriter.encodeUTF16LEZ(calName).prefix(64), at: 1422)

        // Non-working shading & standard link arrows
        sd.writeUInt8(0, at: 2222)
        writeRGB(&sd, at: 2223, color: .nonWorkingGray)
        sd.writeUInt8(1, at: 2235)
        sd.writeUInt8(1, at: 2236)
        sd.writeUInt8(1, at: 2237)
        sd.writeUInt8(1, at: 2239)
        sd.writeUInt8(1, at: 2241)

        // Default 9 Gantt bar styles
        let bars = defaultGanttBarStyles()
        sd.writeUInt8(UInt8(bars.count), at: 2243)
        sd.writeUInt8(3, at: 2244)
        sd.writeUInt16LE(UInt16(max(35, bars.count + 1)), at: 2245)
        sd.writeUInt16LE(12, at: 2247) // bar height = 12pt
        sd.writeUInt8(1, at: 2249)     // round bars
        for (idx, bar) in bars.enumerated() {
            writeBarStyle195(&sd, at: 2255 + idx * 195, style: bar)
        }

        // Trailing timescale tier config (offset 41255..41362)
        sd.writeUInt8(2, at: 41255)
        sd.writeUInt8(3, at: 41257)
        sd.writeUInt8(1, at: 41261)
        sd.writeUInt8(2, at: 41267)
        sd.writeUInt8(1, at: 41269)
        sd.writeUInt8(0x14, at: 41271)
        sd.writeUInt8(3, at: 41273)
        sd.writeUInt8(1, at: 41275)
        sd.writeUInt8(0x0D, at: 41277)
        sd.writeUInt16LE(0x0011, at: 41309)
        sd.writeUInt8(0xFF, at: 41311)
        sd.writeUInt8(0x01, at: 41313)
        sd.writeUInt8(0x23, at: 41315)
        sd.writeUInt16LE(0x0820, at: 41317)
        sd.writeUInt8(0xFF, at: 41323)
        sd.writeUInt8(0xFF, at: 41339)
        sd.writeUInt8(1, at: 41349)
        sd.writeUInt8(1, at: 41351)
        sd.writeUInt8(2, at: 41353)
        sd.writeUInt8(5, at: 41355)
        sd.writeUInt8(1, at: 41357)
        sd.writeUInt8(7, at: 41359)
        sd.writeUInt8(1, at: 41361)
        sd.writeUInt8(0x3E, at: 41362)
        return sd.data
    }

    private static func writeRGB(_ w: inout BinaryWriter, at offset: Int, color: MPPColor?) {
        if let c = color {
            w.writeUInt8(c.red, at: offset)
            w.writeUInt8(c.green, at: offset + 1)
            w.writeUInt8(c.blue, at: offset + 2)
            w.writeUInt8(0x00, at: offset + 3)
        } else {
            w.writeUInt8(0x00, at: offset)
            w.writeUInt8(0x00, at: offset + 1)
            w.writeUInt8(0x00, at: offset + 2)
            w.writeUInt8(0xFF, at: offset + 3)
        }
    }

    private static func writeBarStyle195(_ w: inout BinaryWriter, at off: Int, style bs: BarStyleTemplate) {
        w.writeBytes(Data(repeating: 0, count: 195), at: off)
        w.writeUInt8(bs.middleShape, at: off)
        w.writeUInt8(bs.middlePattern, at: off + 1)
        writeRGB(&w, at: off + 2, color: bs.middleColor)
        w.writeUInt8(bs.startShape &+ (25 &* bs.startType), at: off + 15)
        writeRGB(&w, at: off + 16, color: bs.startColor)
        w.writeUInt8(bs.endShape &+ (25 &* bs.endType), at: off + 28)
        writeRGB(&w, at: off + 29, color: bs.endColor)
        w.writeUInt32LE(bs.fromField, at: off + 41)
        w.writeUInt32LE(bs.toField, at: off + 45)
        w.writeUInt64LE(bs.show1, at: off + 49)
        w.writeUInt64LE(bs.show2, at: off + 57)
        w.writeUInt16LE(bs.row, at: off + 65)
        w.writeUInt32LE(bs.leftText, at: off + 67)
        w.writeUInt32LE(bs.rightText, at: off + 71)
        w.writeUInt32LE(bs.topText, at: off + 75)
        w.writeUInt32LE(bs.bottomText, at: off + 79)
        w.writeUInt32LE(bs.insideText, at: off + 83)
        w.writeUInt16LE(bs.id, at: off + 89)
        let nameBuf = BinaryWriter.encodeUTF16LEZ(String(bs.name.prefix(50)))
        w.writeBytes(nameBuf.prefix(104), at: off + 91)
    }

    private static func buildColumnPropertyRecord44(
        taskUID: Int32,
        fieldID: UInt32,
        style st: MPPTextStyle,
        fontReg: inout FontBaseRegistry
    ) -> Data {
        var b = BinaryWriter(count: 44)
        b.writeInt32LE(taskUID, at: 0)
        b.writeUInt32LE(fieldID, at: 4)
        var styleMask: UInt8 = 0
        var chg: UInt16 = 0

        if st.fontName != nil || st.fontSize != nil {
            b.writeUInt8(fontReg.register(name: st.fontName, size: st.fontSize), at: 8)
            chg |= 0x0010
        }
        if let bold = st.isBold {
            if bold { styleMask |= 0x01 }
            chg |= 0x0001
        }
        if let italic = st.isItalic {
            if italic { styleMask |= 0x02 }
            chg |= 0x0004
        }
        if let underline = st.isUnderline {
            if underline { styleMask |= 0x04 }
            chg |= 0x0002
        }
        if let strike = st.isStrikethrough {
            if strike { styleMask |= 0x08 }
            chg |= 0x0100
        }
        b.writeUInt8(styleMask, at: 11)

        if let fg = st.textColor {
            writeRGB(&b, at: 12, color: fg)
            chg |= 0x0008
        } else {
            writeRGB(&b, at: 12, color: nil)
        }

        if let bg = st.backgroundColor {
            writeRGB(&b, at: 24, color: bg)
            let pat = st.backgroundPattern ?? .solid
            b.writeUInt16LE(pat.rawValue, at: 36)
            // Set both 0x0040 (bg color) and 0x0080 (bg pattern) so MS Project switches from Transparent to Solid
            chg |= 0x00C0
        } else {
            writeRGB(&b, at: 24, color: nil)
            b.writeUInt16LE((st.backgroundPattern ?? .transparent).rawValue, at: 36)
            if st.backgroundPattern != nil {
                chg |= 0x0080
            }
        }
        b.writeUInt16LE(0x0000, at: 38)
        b.writeUInt16LE(chg, at: 40)
        return b.data
    }

    private static func buildBarExceptionRecord71(
        _ ex: MPPTaskBarStyle,
        resolvedBarStyleID: UInt16,
        isMilestone: Bool
    ) -> Data {
        var b = BinaryWriter(count: 71)
        b.writeInt32LE(ex.taskUID, at: 0)
        b.writeUInt16LE(resolvedBarStyleID, at: 4)
        let defaultMidShape: UInt8 = isMilestone ? 0 : 1
        b.writeUInt8(ex.middleShape?.rawValue ?? defaultMidShape, at: 6)
        b.writeUInt8(ex.middlePattern?.rawValue ?? 1, at: 7)
        writeRGB(&b, at: 8, color: ex.middleColor)
        let stSh = ex.startShape?.rawValue ?? 0
        let stTy = ex.startType?.rawValue ?? 0
        b.writeUInt8(stSh &+ (25 &* stTy), at: 20)
        writeRGB(&b, at: 21, color: ex.startColor)
        let enSh = ex.endShape?.rawValue ?? 0
        let enTy = ex.endType?.rawValue ?? 0
        b.writeUInt8(enSh &+ (25 &* enTy), at: 33)
        writeRGB(&b, at: 34, color: ex.endColor)
        b.writeUInt32LE(ex.leftTextFieldID ?? 0xFFFF_FFFF, at: 49)
        b.writeUInt32LE(ex.rightTextFieldID ?? 0x0B40_0031, at: 53)
        b.writeUInt32LE(ex.topTextFieldID ?? 0xFFFF_FFFF, at: 57)
        b.writeUInt32LE(ex.bottomTextFieldID ?? 0xFFFF_FFFF, at: 61)
        b.writeUInt32LE(ex.insideTextFieldID ?? 0xFFFF_FFFF, at: 65)
        b.writeUInt16LE(2, at: 69)
        return b.data
    }

    // MARK: - Native Timeline XML (<TLViewData>)

    private static func xmlEscape(_ raw: String) -> String {
        raw
            .mppReplacing("&", with: "&amp;")
            .mppReplacing("<", with: "&lt;")
            .mppReplacing(">", with: "&gt;")
            .mppReplacing("\"", with: "&quot;")
    }

    private static func hexPadded(_ value: UInt64, width: Int) -> String {
        let s = String(value, radix: 16, uppercase: true)
        if s.count >= width { return s }
        return String(repeating: "0", count: width - s.count) + s
    }

    private static func formatGuidBraces(_ guidData: Data) -> String {
        guard guidData.count >= 16 else {
            return "{00000000-0000-0000-0000-000000000000}"
        }
        let r = BinaryReader(guidData)
        let d1 = hexPadded(UInt64(r.readUInt32LE(at: 0)), width: 8)
        let d2 = hexPadded(UInt64(r.readUInt16LE(at: 4)), width: 4)
        let d3 = hexPadded(UInt64(r.readUInt16LE(at: 6)), width: 4)
        var d4 = ""
        for i in 8..<10 { d4 += hexPadded(UInt64(r.readUInt8(at: i)), width: 2) }
        var d5 = ""
        for i in 10..<16 { d5 += hexPadded(UInt64(r.readUInt8(at: i)), width: 2) }
        return "{\(d1)-\(d2)-\(d3)-\(d4)-\(d5)}"
    }

    private struct TaskFormatMeta {
        let isMilestone: Bool
        let isSummary: Bool
        let guid: Data
    }

    private static func buildTimelineXML(
        _ tl: MPPTimelineFormatting,
        taskMetaByUID: [Int32: TaskFormatMeta],
        normalizeMacFonts: Bool
    ) -> String {
        let barThm = tl.defaultBarFillColor != nil ? "0000" : "0001"
        let calloutThm = tl.defaultCalloutColor != nil ? "0000" : "0001"
        let msThm = tl.defaultMilestoneColor != nil ? "0000" : "0001"

        var fmtEntries: [String] = [
            "<fmt id=\"0\" type=\"0\" thm=\"\(barThm)\" clr=\"\(tl.defaultBarFillColor?.argbHexString ?? "FFDFEBF7")\" Lclr=\"FF151515\" Dclr=\"FF000000\" t1=\"0\" t2=\"1\"/>",
            "<fmt id=\"1\" type=\"1\" thm=\"\(calloutThm)\" clr=\"\(tl.defaultCalloutColor?.argbHexString ?? "FF444444")\" Lclr=\"FF151515\" Dclr=\"FF000000\" t1=\"2\" t2=\"3\"/>",
            "<fmt id=\"2\" type=\"2\" thm=\"\(msThm)\" clr=\"\(tl.defaultMilestoneColor?.argbHexString ?? "FF444444")\" Lclr=\"FF151515\" Dclr=\"FF000000\" t1=\"4\" t2=\"5\"/>",
            "<fmt id=\"3\" type=\"3\" thm=\"0001\" clr=\"FFFFFFFF\" Lclr=\"FF151515\" Dclr=\"FF000000\" t1=\"6\" t2=\"7\"/>"
        ]
        var txtEntries: [String] = [
            "<style id=\"0\" shared=\"0\" type=\"0\" thm=\"0001\" clr=\"FF444444\" sz=\"8\" font=\"Segoe UI\" bold=\"1\" ital=\"0\" und=\"0\" strk=\"0\"/>",
            "<style id=\"1\" shared=\"0\" type=\"1\" thm=\"0001\" clr=\"FF444444\" sz=\"8\" font=\"Segoe UI\" bold=\"0\" ital=\"0\" und=\"0\" strk=\"0\"/>",
            "<style id=\"2\" shared=\"0\" type=\"2\" thm=\"0001\" clr=\"FF444444\" sz=\"8\" font=\"Segoe UI\" bold=\"1\" ital=\"0\" und=\"0\" strk=\"0\"/>",
            "<style id=\"3\" shared=\"0\" type=\"3\" thm=\"0001\" clr=\"FF444444\" sz=\"8\" font=\"Segoe UI\" bold=\"0\" ital=\"0\" und=\"0\" strk=\"0\"/>",
            "<style id=\"4\" shared=\"0\" type=\"4\" thm=\"0001\" clr=\"FF444444\" sz=\"10\" font=\"Segoe UI\" bold=\"0\" ital=\"0\" und=\"0\" strk=\"0\"/>",
            "<style id=\"5\" shared=\"0\" type=\"5\" thm=\"0001\" clr=\"FF444444\" sz=\"8\" font=\"Segoe UI\" bold=\"0\" ital=\"0\" und=\"0\" strk=\"0\"/>",
            "<style id=\"6\" shared=\"0\" type=\"6\" thm=\"0001\" clr=\"FF444444\" sz=\"8\" font=\"Segoe UI\" bold=\"0\" ital=\"0\" und=\"0\" strk=\"0\"/>",
            "<style id=\"7\" shared=\"0\" type=\"7\" thm=\"0001\" clr=\"FF444444\" sz=\"8\" font=\"Segoe UI\" bold=\"0\" ital=\"0\" und=\"0\" strk=\"0\"/>",
            "<style id=\"8\" shared=\"0\" type=\"8\" thm=\"0001\" clr=\"FF444444\" sz=\"8\" font=\"Segoe UI\" bold=\"0\" ital=\"0\" und=\"0\" strk=\"0\"/>",
            "<style id=\"9\" shared=\"0\" type=\"9\" thm=\"0001\" clr=\"FF444444\" sz=\"8\" font=\"Segoe UI\" bold=\"0\" ital=\"0\" und=\"0\" strk=\"0\"/>",
            "<style id=\"10\" shared=\"0\" type=\"10\" thm=\"0001\" clr=\"FF31752F\" sz=\"8\" font=\"Segoe UI\" bold=\"0\" ital=\"0\" und=\"0\" strk=\"0\"/>",
            "<style id=\"11\" shared=\"0\" type=\"11\" thm=\"0001\" clr=\"FF444444\" sz=\"11\" font=\"Segoe UI\" bold=\"0\" ital=\"0\" und=\"0\" strk=\"0\"/>",
            "<style id=\"12\" shared=\"0\" type=\"10\" thm=\"0001\" clr=\"FF31752F\" bold=\"1\"/>"
        ]
        var nextFmtID = 4
        var nextTxtID = 13

        var fltRows: [String] = [
            "<ft id=\"{00000000-0000-0000-0000-000000000000}\" uid=\"4294967295\" uidSrc=\"0\" onTL=\"0\" fmt=\"1\" x=\"0\" y=\"4294967291\" h=\"20\" top=\"1\" barid=\"4294967295\"/>"
        ]
        var mlRows: [String] = [
            "<m id=\"{00000000-0000-0000-0000-000000000000}\" uid=\"4294967295\" uidSrc=\"0\" onTL=\"0\" fmt=\"2\" x=\"0\" y=\"20\" top=\"0\" barid=\"4294967295\"/>"
        ]
        var tskRows: [String] = [
            "<t id=\"{00000000-0000-0000-0000-000000000000}\" uid=\"4294967295\" uidSrc=\"0\" onTL=\"0\" fmt=\"0\" ch=\"4294967295\" barid=\"4294967295\"/>"
        ]

        var maxBarID = max(1, tl.barLabels.count)
        for item in tl.items {
            guard let meta = taskMetaByUID[item.taskUID] else { continue }
            let barID = max(1, item.barIndex)
            if barID > maxBarID { maxBarID = barID }

            var fmtAttr = ""
            let hasCustomStyle = item.fillColor != nil || item.borderColor != nil || item.textColor != nil
                || item.fontName != nil || item.fontSize != nil || item.isBold != nil
            if hasCustomStyle {
                let fID = nextFmtID; nextFmtID += 1
                let t1 = nextTxtID; nextTxtID += 1
                let t2 = nextTxtID; nextTxtID += 1
                let fClr = item.fillColor?.argbHexString ?? "FFDFEBF7"
                let lClr = item.borderColor?.argbHexString ?? "FF151515"
                let tClr = item.textColor?.argbHexString ?? "FF444444"
                let font = xmlEscape(MPPFontNormalizer.normalize(item.fontName ?? "Segoe UI", enabled: normalizeMacFonts))
                let sz = min(409, max(1, item.fontSize ?? 8))
                let bld = (item.isBold == false) ? 0 : 1
                let fType = item.displayAsCallout ? 1 : (meta.isMilestone ? 2 : 0)

                // thm="0000" disables Theme override so Microsoft Project honors exact explicit RGB colours
                txtEntries.append("<style id=\"\(t1)\" shared=\"0\" type=\"\(fType * 2)\" thm=\"0000\" clr=\"\(tClr)\" sz=\"\(sz)\" font=\"\(font)\" bold=\"\(bld)\" ital=\"0\" und=\"0\" strk=\"0\"/>")
                txtEntries.append("<style id=\"\(t2)\" shared=\"0\" type=\"\(fType * 2 + 1)\" thm=\"0000\" clr=\"\(tClr)\" sz=\"\(sz)\" font=\"\(font)\" bold=\"0\" ital=\"0\" und=\"0\" strk=\"0\"/>")
                fmtEntries.append("<fmt id=\"\(fID)\" type=\"\(fType)\" thm=\"0000\" clr=\"\(fClr)\" Lclr=\"\(lClr)\" Dclr=\"FF000000\" t1=\"\(t1)\" t2=\"\(t2)\"/>")
                fmtAttr = " fmt=\"\(fID)\""
            }

            let guidStr = formatGuidBraces(meta.guid)
            let chAttr = (item.lane != nil && item.lane! >= 0) ? " ch=\"\(item.lane!)\"" : ""
            if item.displayAsCallout {
                fltRows.append("<ft id=\"\(guidStr)\" uid=\"\(item.taskUID)\" onTL=\"1\"\(fmtAttr) barid=\"\(barID)\"/>")
            } else if meta.isMilestone {
                mlRows.append("<m id=\"\(guidStr)\" uid=\"\(item.taskUID)\" onTL=\"1\"\(fmtAttr) barid=\"\(barID)\"/>")
                tskRows.append("<t id=\"\(guidStr)\" uid=\"\(item.taskUID)\" onTL=\"1\"\(fmtAttr)\(chAttr) barid=\"\(barID)\"/>")
            } else {
                tskRows.append("<t id=\"\(guidStr)\" uid=\"\(item.taskUID)\" onTL=\"1\"\(fmtAttr)\(chAttr) barid=\"\(barID)\"/>")
                mlRows.append("<m id=\"\(guidStr)\" uid=\"\(item.taskUID)\" onTL=\"1\" barid=\"\(barID)\"/>")
            }
        }

        var barRows: [String] = ["<tl id=\"0\" useCustomDates=\"0\" startDate=\"\" finishDate=\"\" label=\"\"/>"]
        for b in 1...maxBarID {
            let idx = b - 1
            let lbl = idx < tl.barLabels.count ? tl.barLabels[idx] : ""
            let sd = idx < tl.barStartDates.count ? tl.barStartDates[idx].mppReplacing("-", with: "/") : ""
            let fd = idx < tl.barFinishDates.count ? tl.barFinishDates[idx].mppReplacing("-", with: "/") : ""
            var attrs = "id=\"\(b)\""
            if !sd.isEmpty && !fd.isEmpty {
                attrs += " useCustomDates=\"1\" startDate=\"\(xmlEscape(sd))\" finishDate=\"\(xmlEscape(fd))\""
            }
            if !lbl.isEmpty {
                attrs += " label=\"\(xmlEscape(lbl))\""
            }
            barRows.append("<tl \(attrs)/>")
        }

        let showDates = tl.showDates ? 1 : 0
        let showOverlaps = tl.showOverlaps ? 1 : 0
        let showToday = tl.showToday ? 1 : 0
        let showProg = tl.showTaskProgress ? 1 : 0

        return "<TLViewData dfltTLView=\"1\">"
            + "<fltSet>\(fltRows.joined())</fltSet>"
            + "<fmtSet>\(fmtEntries.joined())</fmtSet>"
            + "<mlSet>\(mlRows.joined())</mlSet>"
            + "<options dateFormat=\"255\" minMode=\"0\" numTextLines=\"1\" panZoomT=\"9\" ProjSummFmt=\"3\" round=\"0\" showDates=\"\(showDates)\" showOverlaps=\"\(showOverlaps)\" showPanZoom=\"1\" showProjSummDates=\"1\" showToday=\"\(showToday)\" showTS=\"1\" timelineWidth=\"-1\" timescaleT=\"8\" todayT=\"12\" zoom2Screen=\"1\" labelTextStyle=\"11\" showTaskProgress=\"\(showProg)\"/>"
            + "<tlbarSet>\(barRows.joined())</tlbarSet>"
            + "<tskSet>\(tskRows.joined())</tskSet>"
            + "<txtSet>\(txtEntries.joined())</txtSet>"
            + "</TLViewData>"
    }

    // MARK: - Formatting Overlay Engine (Standalone & Template Merge)

    private struct ViewRowRecord {
        var uid: Int32
        var isSplit: Bool
        var viewType: UInt16
        var fmItem: Data
        var fdItem: Data
    }

    private static func decodeVarStream(varMeta: Data, var2Data: Data) -> [VarEntry] {
        guard varMeta.count >= 24 else { return [] }
        let vmR = BinaryReader(varMeta)
        let v2R = BinaryReader(var2Data)
        let count = min(vmR.readSafeUInt32AsInt(at: 8) ?? 0, max(0, (varMeta.count - 24) / 12))
        var out: [VarEntry] = []
        out.reserveCapacity(count)
        for i in 0..<count {
            let p = 24 + i * 12
            guard p + 12 <= varMeta.count else { break }
            let uid = vmR.readInt32LE(at: p)
            guard let off = vmR.readSafeUInt32AsInt(at: p + 4) else { continue }
            let fid = vmR.readUInt16LE(at: p + 8)
            guard off + 4 <= var2Data.count, let len = v2R.readSafeUInt32AsInt(at: off) else { continue }
            guard len >= 0 && off + 4 + len <= var2Data.count else { continue }
            out.append(VarEntry(uid: uid, fieldID: fid, data: v2R.slice(at: off + 4, length: len)))
        }
        return out
    }

    static func applyFormatting(
        _ fmt: MPPFormatting,
        to storage214: inout CFBNode,
        tasks: [NormalizedTask],
        baseCalendarName: String,
        isTemplate: Bool,
        guids: inout GUIDGenerator
    ) {
        guard let propsIdx = storage214.children.firstIndex(where: { $0.type == .stream && $0.name == "Props" }) else {
            return
        }
        var p214Entries = parseProps14Stream(storage214.children[propsIdx].data)

        // Task metadata lookup (GUID, milestone & summary flags)
        var taskMetaByUID: [Int32: TaskFormatMeta] = [:]
        taskMetaByUID.reserveCapacity(tasks.count)
        for nt in tasks {
            taskMetaByUID[nt.uid] = TaskFormatMeta(
                isMilestone: nt.task.isMilestone,
                isSummary: nt.task.isSummary,
                guid: nt.guid
            )
        }

        // 1. FontBase Registry (214/Props 0x03400000)
        let fbKey = Int32(truncatingIfNeeded: 0x0340_0000)
        let existingFBIdx = p214Entries.firstIndex(where: { $0.fullKey == fbKey })
        var fontReg = FontBaseRegistry(
            existing: existingFBIdx.map { p214Entries[$0].data },
            normalizeMacFonts: fmt.normalizeMacFonts
        )

        // 2. Patch CV_iew (ALL Gantt Chart views + optional Timeline view)
        var updatedCVViewCount: Int?
        var updatedCVVar2Len: Int?

        if let cvIdx = storage214.children.firstIndex(where: { $0.type == .storage && $0.name == "CV_iew" }),
           let fmIdx = storage214.children[cvIdx].children.firstIndex(where: { $0.name == "FixedMeta" }),
           let fdIdx = storage214.children[cvIdx].children.firstIndex(where: { $0.name == "FixedData" }),
           let vmIdx = storage214.children[cvIdx].children.firstIndex(where: { $0.name == "VarMeta" }),
           let v2Idx = storage214.children[cvIdx].children.firstIndex(where: { $0.name == "Var2Data" }) {

            let cvFmData = storage214.children[cvIdx].children[fmIdx].data
            let cvFdData = storage214.children[cvIdx].children[fdIdx].data
            let cvVmData = storage214.children[cvIdx].children[vmIdx].data
            let cvV2Data = storage214.children[cvIdx].children[v2Idx].data

            if cvFmData.count >= 16 {
                let fmR = BinaryReader(cvFmData)
                let fdR = BinaryReader(cvFdData)
                let rowCount = min(fmR.readSafeUInt32AsInt(at: 8) ?? 0, max(0, (cvFmData.count - 16) / 8))
                let fmStride = rowCount > 0 ? max(10, (cvFmData.count - 16) / rowCount) : 10

                var viewRows: [ViewRowRecord] = []
                viewRows.reserveCapacity(rowCount + 1)
                for i in 0..<rowCount {
                    let fmOff = 16 + i * fmStride
                    guard fmOff + fmStride <= cvFmData.count else { break }
                    let fmItem = fmR.slice(at: fmOff, length: fmStride)
                    guard let fdOff = BinaryReader(fmItem).readSafeUInt32AsInt(at: 4), fdOff + 138 <= cvFdData.count else { continue }
                    let fdItem = fdR.slice(at: fdOff, length: 138)
                    let itemR = BinaryReader(fdItem)
                    viewRows.append(ViewRowRecord(
                        uid: itemR.readInt32LE(at: 0),
                        isSplit: itemR.readUInt16LE(at: 110) != 0,
                        viewType: itemR.readUInt16LE(at: 112),
                        fmItem: fmItem,
                        fdItem: fdItem
                    ))
                }

                var varItems = decodeVarStream(varMeta: cvVmData, var2Data: cvV2Data)

                // Target ALL non-split Gantt Chart views (ViewType == 1 && split == 0).
                // Split/combination views (e.g. "Gantt with Timeline", split == 1) delegate rendering to their
                // constituent single views ("&Gantt Chart" + "Time&line"), so patching non-split Gantt views
                // and the Timeline view updates both standalone and split views without mutating wrapper views.
                var targetGanttUIDs = viewRows.filter { $0.viewType == 1 && !$0.isSplit }.map(\.uid)
                if targetGanttUIDs.isEmpty {
                    targetGanttUIDs = viewRows.filter { $0.viewType == 1 }.map(\.uid)
                }
                if targetGanttUIDs.isEmpty, let first = viewRows.first {
                    targetGanttUIDs = [first.uid]
                }

                for ganttUID in targetGanttUIDs {
                    guard let gVarIdx = varItems.firstIndex(where: { $0.uid == ganttUID && $0.fieldID == 6 }) else {
                        continue
                    }
                    var gProps = parseProps14Stream(varItems[gVarIdx].data)

                    // Locate or create STYLE_DATA (key 574619656)
                    let sdKey: Int32 = 574619656
                    let sdPropIdx: Int
                    if let idx = gProps.firstIndex(where: { $0.fullKey == sdKey }) {
                        sdPropIdx = idx
                    } else {
                        gProps.append(PropsEntry(
                            key: Int(sdKey),
                            flag: 25,
                            data: buildDefaultGanttStyleData41363(baseCalendarName: baseCalendarName)
                        ))
                        sdPropIdx = gProps.count - 1
                    }

                    let rawSD = gProps[sdPropIdx].data
                    var sd = BinaryWriter(count: max(41363, rawSD.count))
                    if rawSD.count >= 41363 {
                        sd.writeBytes(rawSD, at: 0)
                    } else {
                        sd.writeBytes(buildDefaultGanttStyleData41363(baseCalendarName: baseCalendarName), at: 0)
                    }

                    // 2A. Global Gantt Bar Styles (match by case-insensitive name FIRST, then ID)
                    if !fmt.barStyles.isEmpty {
                        if !isTemplate {
                            var mergedBars = defaultGanttBarStyles()
                            for custom in fmt.barStyles {
                                let matchIdx: Int?
                                if let cname = custom.name, !cname.isEmpty {
                                    let low = cname.lowercased()
                                    matchIdx = mergedBars.firstIndex(where: { $0.name.lowercased() == low })
                                } else if let cid = custom.id {
                                    matchIdx = mergedBars.firstIndex(where: { $0.id == cid })
                                } else {
                                    matchIdx = nil
                                }

                                if let idx = matchIdx {
                                    if let v = custom.middleShape { mergedBars[idx].middleShape = v.rawValue }
                                    if let v = custom.middlePattern { mergedBars[idx].middlePattern = v.rawValue }
                                    if let v = custom.middleColor { mergedBars[idx].middleColor = v }
                                    if let v = custom.startShape { mergedBars[idx].startShape = v.rawValue }
                                    if let v = custom.startType { mergedBars[idx].startType = v.rawValue }
                                    if let v = custom.startColor { mergedBars[idx].startColor = v }
                                    if let v = custom.endShape { mergedBars[idx].endShape = v.rawValue }
                                    if let v = custom.endType { mergedBars[idx].endType = v.rawValue }
                                    if let v = custom.endColor { mergedBars[idx].endColor = v }
                                    if let v = custom.leftTextFieldID { mergedBars[idx].leftText = v }
                                    if let v = custom.rightTextFieldID { mergedBars[idx].rightText = v }
                                    if let v = custom.topTextFieldID { mergedBars[idx].topText = v }
                                    if let v = custom.bottomTextFieldID { mergedBars[idx].bottomText = v }
                                    if let v = custom.insideTextFieldID { mergedBars[idx].insideText = v }
                                    if let v = custom.row { mergedBars[idx].row = v }
                                } else if mergedBars.count < 199 {
                                    mergedBars.append(BarStyleTemplate(
                                        id: custom.id ?? UInt16(20 + mergedBars.count),
                                        name: custom.name ?? "Custom Bar \(mergedBars.count + 1)",
                                        middleShape: custom.middleShape?.rawValue ?? 1,
                                        middlePattern: custom.middlePattern?.rawValue ?? 1,
                                        middleColor: custom.middleColor ?? .projectBlue,
                                        startShape: custom.startShape?.rawValue ?? 0,
                                        startType: custom.startType?.rawValue ?? 0,
                                        startColor: custom.startColor ?? .black,
                                        endShape: custom.endShape?.rawValue ?? 0,
                                        endType: custom.endType?.rawValue ?? 0,
                                        endColor: custom.endColor ?? .black,
                                        fromField: 0x0B40_0503,
                                        toField: 0x0B40_0504,
                                        show1: 0x0000_0800_0000_0001,
                                        show2: 0x0000_1000_0000_0000,
                                        row: custom.row ?? 0,
                                        leftText: custom.leftTextFieldID ?? 0xFFFF_FFFF,
                                        rightText: custom.rightTextFieldID ?? 0xFFFF_FFFF,
                                        topText: custom.topTextFieldID ?? 0xFFFF_FFFF,
                                        bottomText: custom.bottomTextFieldID ?? 0xFFFF_FFFF,
                                        insideText: custom.insideTextFieldID ?? 0xFFFF_FFFF
                                    ))
                                }
                            }
                            sd.writeUInt8(UInt8(clamping: mergedBars.count), at: 2243)
                            sd.writeUInt8(3, at: 2244)
                            sd.writeUInt16LE(UInt16(max(35, mergedBars.count + 1)), at: 2245)
                            sd.writeUInt16LE(12, at: 2247)
                            sd.writeUInt8(1, at: 2249)
                            for (bIdx, bar) in mergedBars.enumerated() {
                                writeBarStyle195(&sd, at: 2255 + bIdx * 195, style: bar)
                            }
                        } else {
                            let sdReader = BinaryReader(sd.data)
                            let barCount = Int(sdReader.readUInt8(at: 2243))
                            for custom in fmt.barStyles {
                                let targetNameLower = custom.name?.isEmpty == false ? custom.name!.lowercased() : nil
                                for bIdx in 0..<barCount {
                                    let off = 2255 + bIdx * 195
                                    guard off + 195 <= sd.count else { break }
                                    let existingID = sdReader.readUInt16LE(at: off + 89)
                                    let existingName = sdReader.readUTF16LEZ(at: off + 91, maxBytes: 104)
                                    let matched: Bool
                                    if let low = targetNameLower {
                                        matched = (existingName.lowercased() == low)
                                    } else if let cid = custom.id {
                                        matched = (existingID == cid)
                                    } else {
                                        matched = false
                                    }
                                    if matched {
                                        if let v = custom.middleShape { sd.writeUInt8(v.rawValue, at: off) }
                                        if let v = custom.middlePattern { sd.writeUInt8(v.rawValue, at: off + 1) }
                                        if let v = custom.middleColor { writeRGB(&sd, at: off + 2, color: v) }
                                        if custom.startShape != nil || custom.startType != nil {
                                            let cur = BinaryReader(sd.data).readUInt8(at: off + 15)
                                            let sh = custom.startShape?.rawValue ?? (cur % 25)
                                            let ty = custom.startType?.rawValue ?? (cur / 25)
                                            sd.writeUInt8(sh &+ (25 &* ty), at: off + 15)
                                        }
                                        if let v = custom.startColor { writeRGB(&sd, at: off + 16, color: v) }
                                        if custom.endShape != nil || custom.endType != nil {
                                            let cur = BinaryReader(sd.data).readUInt8(at: off + 28)
                                            let sh = custom.endShape?.rawValue ?? (cur % 25)
                                            let ty = custom.endType?.rawValue ?? (cur / 25)
                                            sd.writeUInt8(sh &+ (25 &* ty), at: off + 28)
                                        }
                                        if let v = custom.endColor { writeRGB(&sd, at: off + 29, color: v) }
                                        if let v = custom.row { sd.writeUInt16LE(v, at: off + 65) }
                                        if let v = custom.leftTextFieldID { sd.writeUInt32LE(v, at: off + 67) }
                                        if let v = custom.rightTextFieldID { sd.writeUInt32LE(v, at: off + 71) }
                                        if let v = custom.topTextFieldID { sd.writeUInt32LE(v, at: off + 75) }
                                        if let v = custom.bottomTextFieldID { sd.writeUInt32LE(v, at: off + 79) }
                                        if let v = custom.insideTextFieldID { sd.writeUInt32LE(v, at: off + 83) }
                                    }
                                }
                            }
                        }
                    }

                    // Build bar-style name -> ID map from this view's STYLE_DATA for auto-resolving per-task overrides
                    var barStyleIDByName: [String: UInt16] = [:]
                    do {
                        let r = BinaryReader(sd.data)
                        let bc = Int(r.readUInt8(at: 2243))
                        for i in 0..<bc {
                            let off = 2255 + i * 195
                            guard off + 195 <= sd.count else { break }
                            let bid = r.readUInt16LE(at: off + 89)
                            let bname = r.readUTF16LEZ(at: off + 91, maxBytes: 104).lowercased()
                            if !bname.isEmpty && barStyleIDByName[bname] == nil {
                                barStyleIDByName[bname] = bid
                            }
                        }
                    }

                    // 2B. Non-working time shading color
                    if let nwColor = fmt.nonWorkingTimeColor {
                        writeRGB(&sd, at: 2223, color: nwColor)
                    }

                    // 2C. Category text styles (STYLE_DATA@26..474)
                    for (cat, st) in fmt.textStyles {
                        let off = cat.styleDataOffset
                        if st.fontName != nil || st.fontSize != nil {
                            sd.writeUInt8(fontReg.register(name: st.fontName, size: st.fontSize), at: off)
                        }
                        var mask = BinaryReader(sd.data).readUInt8(at: off + 3)
                        if let v = st.isBold { mask = v ? (mask | 0x01) : (mask & ~0x01) }
                        if let v = st.isItalic { mask = v ? (mask | 0x02) : (mask & ~0x02) }
                        if let v = st.isUnderline { mask = v ? (mask | 0x04) : (mask & ~0x04) }
                        if let v = st.isStrikethrough { mask = v ? (mask | 0x08) : (mask & ~0x08) }
                        sd.writeUInt8(mask, at: off + 3)

                        if let fg = st.textColor {
                            writeRGB(&sd, at: off + 4, color: fg)
                        }
                        if let bg = st.backgroundColor {
                            writeRGB(&sd, at: off + 16, color: bg)
                            sd.writeUInt16LE((st.backgroundPattern ?? .solid).rawValue, at: off + 28)
                        } else if let pat = st.backgroundPattern {
                            sd.writeUInt16LE(pat.rawValue, at: off + 28)
                        }
                    }

                    gProps[sdPropIdx].data = sd.data
                    gProps[sdPropIdx].flag = 25

                    // 2D. Per-row & per-cell formatting (COLUMN_PROPERTIES, key 574619660)
                    let clearedSet = Set(fmt.clearedTaskUIDs)
                    if !fmt.cellStyles.isEmpty || !clearedSet.isEmpty {
                        let cpKey: Int32 = 574619660
                        let existingCPIdx = gProps.firstIndex(where: { $0.fullKey == cpKey })

                        // Collect new (taskUID, fieldID) keys to avoid duplicate records when overlaying a template
                        var newRecords: [(uid: Int32, fid: UInt32, data: Data)] = []
                        var overriddenKeys: Set<UInt64> = []
                        for cs in fmt.cellStyles {
                            if cs.fieldID == nil || cs.fieldID == 0xFFFF_FFFF {
                                // Whole row: emit ID cell (0x0B400017) + row sentinel (0xFFFFFFFF), matching MS Project Desktop
                                let r1 = buildColumnPropertyRecord44(taskUID: cs.taskUID, fieldID: 0x0B40_0017, style: cs.style, fontReg: &fontReg)
                                let r2 = buildColumnPropertyRecord44(taskUID: cs.taskUID, fieldID: 0xFFFF_FFFF, style: cs.style, fontReg: &fontReg)
                                newRecords.append((cs.taskUID, 0x0B40_0017, r1))
                                newRecords.append((cs.taskUID, 0xFFFF_FFFF, r2))
                                overriddenKeys.insert((UInt64(UInt32(bitPattern: cs.taskUID)) << 32) | UInt64(0x0B40_0017))
                                overriddenKeys.insert((UInt64(UInt32(bitPattern: cs.taskUID)) << 32) | UInt64(0xFFFF_FFFF))
                            } else if let fid = cs.fieldID {
                                let rec = buildColumnPropertyRecord44(taskUID: cs.taskUID, fieldID: fid, style: cs.style, fontReg: &fontReg)
                                newRecords.append((cs.taskUID, fid, rec))
                                overriddenKeys.insert((UInt64(UInt32(bitPattern: cs.taskUID)) << 32) | UInt64(fid))
                            }
                        }

                        var allCP: [(uid: Int32, fid: UInt32, data: Data)] = []
                        if isTemplate, let idx = existingCPIdx {
                            let oldData = gProps[idx].data
                            let oldR = BinaryReader(oldData)
                            var pos = 0
                            while pos + 44 <= oldData.count {
                                let oUid = oldR.readInt32LE(at: pos)
                                let oFid = oldR.readUInt32LE(at: pos + 4)
                                let k = (UInt64(UInt32(bitPattern: oUid)) << 32) | UInt64(oFid)
                                if !clearedSet.contains(oUid) && !overriddenKeys.contains(k) {
                                    allCP.append((oUid, oFid, oldR.slice(at: pos, length: 44)))
                                }
                                pos += 44
                            }
                        }
                        allCP.append(contentsOf: newRecords)
                        // MS Project Desktop binary-searches COLUMN_PROPERTIES by (taskUID, fieldID)
                        allCP.sort { a, b in
                            if a.uid != b.uid { return a.uid < b.uid }
                            return a.fid < b.fid
                        }
                        var mergedCP = BinaryWriter(capacity: allCP.count * 44)
                        for rec in allCP {
                            mergedCP.appendBytes(rec.data)
                        }
                        if let idx = existingCPIdx {
                            gProps[idx].data = mergedCP.data
                            gProps[idx].flag = 1
                        } else if !allCP.isEmpty {
                            gProps.append(PropsEntry(key: Int(cpKey), flag: 1, data: mergedCP.data))
                        }
                    }

                    // 2E. Per-task Gantt Bar Overrides (BAR_EXCEPTION_STYLES, key 574619661)
                    if !fmt.taskBarStyles.isEmpty || !clearedSet.isEmpty {
                        let beKey: Int32 = 574619661
                        let existingBEIdx = gProps.firstIndex(where: { $0.fullKey == beKey })

                        var newBars: [(uid: Int32, bid: UInt16, data: Data)] = []
                        var overriddenBarKeys: Set<UInt64> = []
                        for ex in fmt.taskBarStyles {
                            let meta = taskMetaByUID[ex.taskUID]
                            let isMs = meta?.isMilestone ?? false
                            let isSum = meta?.isSummary ?? false
                            let resolvedID: UInt16
                            if let explicit = ex.barStyleID {
                                resolvedID = explicit
                            } else if isMs {
                                resolvedID = barStyleIDByName["milestone"] ?? 4
                            } else if isSum {
                                resolvedID = barStyleIDByName["summary"] ?? 5
                            } else {
                                resolvedID = barStyleIDByName["task"] ?? 1
                            }
                            let rec = buildBarExceptionRecord71(ex, resolvedBarStyleID: resolvedID, isMilestone: isMs)
                            newBars.append((ex.taskUID, resolvedID, rec))
                            overriddenBarKeys.insert((UInt64(UInt32(bitPattern: ex.taskUID)) << 16) | UInt64(resolvedID))
                        }

                        var allBE: [(uid: Int32, bid: UInt16, data: Data)] = []
                        if isTemplate, let idx = existingBEIdx {
                            let oldData = gProps[idx].data
                            let oldR = BinaryReader(oldData)
                            var pos = 0
                            while pos + 71 <= oldData.count {
                                let oUid = oldR.readInt32LE(at: pos)
                                let oBid = oldR.readUInt16LE(at: pos + 4)
                                let k = (UInt64(UInt32(bitPattern: oUid)) << 16) | UInt64(oBid)
                                if !clearedSet.contains(oUid) && !overriddenBarKeys.contains(k) {
                                    allBE.append((oUid, oBid, oldR.slice(at: pos, length: 71)))
                                }
                                pos += 71
                            }
                        }
                        allBE.append(contentsOf: newBars)
                        allBE.sort { a, b in
                            if a.uid != b.uid { return a.uid < b.uid }
                            return a.bid < b.bid
                        }
                        var mergedBE = BinaryWriter(capacity: allBE.count * 71)
                        for nb in allBE {
                            mergedBE.appendBytes(nb.data)
                        }
                        if let idx = existingBEIdx {
                            gProps[idx].data = mergedBE.data
                            gProps[idx].flag = 1
                        } else if !allBE.isEmpty {
                            gProps.append(PropsEntry(key: Int(beKey), flag: 1, data: mergedBE.data))
                        }
                    }

                    varItems[gVarIdx].data = buildProps14Stream(gProps)
                }

                // 2F. Native Timeline View (Time&line, ViewType = 16, key 574619695 + direct <TLViewData> Var2Data entries)
                if let tl = fmt.timeline, !tl.items.isEmpty {
                    let tlXML = buildTimelineXML(tl, taskMetaByUID: taskMetaByUID, normalizeMacFonts: fmt.normalizeMacFonts)
                    let tlXMLData = BinaryWriter.encodeUTF16LEZ(tlXML)
                    let tlKey: Int32 = 574619695
                    let tlMagic = Data("<TLViewData".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })

                    // Replace any direct <TLViewData> Var2Data blobs in CV_iew (used by MS Project 2016+/365)
                    var patchedAnyTL = false
                    for idx in varItems.indices {
                        if varItems[idx].data.count >= tlMagic.count && varItems[idx].data.prefix(tlMagic.count) == tlMagic {
                            varItems[idx].data = tlXMLData
                            patchedAnyTL = true
                        }
                    }

                    // Also patch key 574619695 inside Props (fieldID == 6) for all ViewType == 16 Timeline views
                    let tlViews = viewRows.filter { $0.viewType == 16 }
                    for tlView in tlViews {
                        if let tlVarIdx = varItems.firstIndex(where: { $0.uid == tlView.uid && $0.fieldID == 6 }) {
                            var tProps = parseProps14Stream(varItems[tlVarIdx].data)
                            if let kIdx = tProps.firstIndex(where: { $0.fullKey == tlKey }) {
                                tProps[kIdx].data = tlXMLData
                                tProps[kIdx].flag = 1
                            } else {
                                tProps.append(PropsEntry(key: Int(tlKey), flag: 1, data: tlXMLData))
                            }
                            varItems[tlVarIdx].data = buildProps14Stream(tProps)
                            patchedAnyTL = true
                        }
                    }

                    if !patchedAnyTL {
                        let newUID = (viewRows.map(\.uid).max() ?? 1) + 1
                        var fd = BinaryWriter(count: 138)
                        fd.writeInt32LE(newUID, at: 0)
                        fd.writeBytes(BinaryWriter.encodeUTF16LEZ("Time&line"), at: 4)
                        fd.writeUInt16LE(2, at: 108)
                        fd.writeUInt16LE(0, at: 110)
                        fd.writeUInt16LE(16, at: 112) // ViewType.TIMELINE
                        fd.writeUInt16LE(0x0080, at: 114)
                        fd.writeBytes(guids.next(), at: 122)

                        var fm = BinaryWriter(count: fmStride)
                        fm.writeUInt32LE(0x0001_0000, at: 0)
                        fm.writeUInt32LE(UInt32(viewRows.count * 138), at: 4)
                        fm.writeUInt8(0xFF, at: 8)
                        fm.writeUInt8(0x0E, at: 9)
                        viewRows.append(ViewRowRecord(uid: newUID, isSplit: false, viewType: 16, fmItem: fm.data, fdItem: fd.data))

                        var tlStyle1530 = BinaryWriter(count: 1530)
                        tlStyle1530.writeBytes(Data([
                            0x00, 0x00, 0x17, 0x00, 0x40, 0x0B, 0x01, 0x00,
                            0xFF, 0xFF, 0xFF, 0xFF, 0x01, 0x00, 0xFF, 0xFF,
                            0xFF, 0xFF, 0x01, 0x00, 0x01, 0x00, 0x0B, 0x01
                        ]), at: 0)
                        let tlTblProps37 = Data([
                            0x00, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                            0x17, 0x00, 0x40, 0x0B, 0x01, 0x00, 0xFF, 0xFF,
                            0xFF, 0xFF, 0x01, 0x00, 0xFF, 0xFF, 0xFF, 0xFF,
                            0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x0B, 0x00,
                            0x00, 0x00, 0x00, 0x59, 0x02
                        ])
                        let tlProps = buildProps14Stream([
                            PropsEntry(key: 574619655, flag: 23, data: tlTblProps37),
                            PropsEntry(key: 574619690, flag: 1, data: BinaryWriter.encodeUTF16LEZ("Timeline")),
                            PropsEntry(key: 574619656, flag: 1, data: tlStyle1530.data),
                            PropsEntry(key: 574619695, flag: 1, data: tlXMLData),
                            PropsEntry(key: 574619679, flag: 1, data: Data(repeating: 0, count: 2)),
                            PropsEntry(key: 574619672, flag: 1, data: BinaryWriter.encodeUTF16LEZ("&No Group"))
                        ])
                        varItems.append(VarEntry(uid: newUID, fieldID: 6, data: tlProps))
                    }
                }

                // Rebuild CV_iew streams
                var newFD = BinaryWriter(capacity: viewRows.count * 138)
                var newFMItems: [Data] = []
                newFMItems.reserveCapacity(viewRows.count)
                for row in viewRows {
                    var fmW = BinaryWriter(count: row.fmItem.count)
                    fmW.writeBytes(row.fmItem, at: 0)
                    fmW.writeUInt32LE(UInt32(newFD.count), at: 4)
                    newFMItems.append(fmW.data)
                    newFD.appendBytes(row.fdItem)
                }
                let newFM = buildFixedMeta(items: newFMItems, totalFixedDataLen: newFD.count, unk4: 4)
                let (newVM, newV2D) = buildVarDataStreams(varItems, categoryHi16: 0x2040)

                storage214.children[cvIdx].children[fmIdx].data = newFM
                storage214.children[cvIdx].children[fdIdx].data = newFD.data
                storage214.children[cvIdx].children[vmIdx].data = newVM
                storage214.children[cvIdx].children[v2Idx].data = newV2D

                updatedCVViewCount = viewRows.count
                updatedCVVar2Len = newV2D.count
            }
        }

        // 3. Custom Entry Table Columns (CTable) — preserves all other tables in template mode!
        var updatedCTableVar2Len: Int?
        if let cols = fmt.columns, !cols.isEmpty,
           let ctIdx = storage214.children.firstIndex(where: { $0.type == .storage && $0.name == "CTable" }),
           let ctVmIdx = storage214.children[ctIdx].children.firstIndex(where: { $0.name == "VarMeta" }),
           let ctV2Idx = storage214.children[ctIdx].children.firstIndex(where: { $0.name == "Var2Data" }) {

            // Locate the "&Entry" table UID (default 1)
            var entryUID: Int32 = 1
            if let ctFmIdx = storage214.children[ctIdx].children.firstIndex(where: { $0.name == "FixedMeta" }),
               let ctFdIdx = storage214.children[ctIdx].children.firstIndex(where: { $0.name == "FixedData" }) {
                let fmData = storage214.children[ctIdx].children[ctFmIdx].data
                let fdData = storage214.children[ctIdx].children[ctFdIdx].data
                if fmData.count >= 16 {
                    let fmR = BinaryReader(fmData)
                    let fdR = BinaryReader(fdData)
                    let cnt = min(fmR.readSafeUInt32AsInt(at: 8) ?? 0, max(0, (fmData.count - 16) / 8))
                    let stride = cnt > 0 ? max(10, (fmData.count - 16) / cnt) : 10
                    for i in 0..<cnt {
                        let fmOff = 16 + i * stride
                        guard fmOff + 8 <= fmData.count else { break }
                        guard let fdOff = fmR.readSafeUInt32AsInt(at: fmOff + 4), fdOff + 110 <= fdData.count else { continue }
                        let nm = fdR.readUTF16LEZ(at: fdOff + 4, maxBytes: 100)
                            .mppReplacing("&", with: "")
                            .lowercased()
                        if nm == "entry" {
                            entryUID = fdR.readInt32LE(at: fdOff)
                            break
                        }
                    }
                }
            }

            var colWriter = BinaryWriter(capacity: 12 + cols.count * 115)
            colWriter.appendUInt32LE(UInt32(bitPattern: entryUID))
            colWriter.appendUInt16LE(UInt16(clamping: max(0, cols.count - 1)))
            colWriter.appendUInt16LE(0xFF01)
            colWriter.appendUInt32LE(6)
            for col in cols {
                var cb = BinaryWriter(count: 115)
                cb.writeInt32LE(Int32(bitPattern: col.fieldID), at: 0)
                cb.writeUInt8(col.width, at: 4)
                cb.writeUInt8(col.titleAlignment.rawValue, at: 5)
                cb.writeUInt8(col.dataAlignment.rawValue, at: 7)
                if !col.title.isEmpty {
                    let titleData = BinaryWriter.encodeUTF16LEZ(String(col.title.prefix(50)))
                    cb.writeBytes(titleData.prefix(102), at: 13)
                }
                colWriter.appendBytes(cb.data)
            }

            var ctEntries = decodeVarStream(
                varMeta: storage214.children[ctIdx].children[ctVmIdx].data,
                var2Data: storage214.children[ctIdx].children[ctV2Idx].data
            )
            if let existingIdx = ctEntries.firstIndex(where: { $0.uid == entryUID && $0.fieldID == 6 }) {
                ctEntries[existingIdx].data = colWriter.data
            } else {
                ctEntries.append(VarEntry(uid: entryUID, fieldID: 6, data: colWriter.data))
            }
            let (newCTVM, newCTV2D) = buildVarDataStreams(ctEntries, categoryHi16: 0x2040)
            storage214.children[ctIdx].children[ctVmIdx].data = newCTVM
            storage214.children[ctIdx].children[ctV2Idx].data = newCTV2D
            updatedCTableVar2Len = newCTV2D.count
        } else if fmt.stripBaselineColumns,
                  let ctIdx = storage214.children.firstIndex(where: { $0.type == .storage && $0.name == "CTable" }),
                  let ctVmIdx = storage214.children[ctIdx].children.firstIndex(where: { $0.name == "VarMeta" }),
                  let ctV2Idx = storage214.children[ctIdx].children.firstIndex(where: { $0.name == "Var2Data" }) {
            var ctEntries = decodeVarStream(
                varMeta: storage214.children[ctIdx].children[ctVmIdx].data,
                var2Data: storage214.children[ctIdx].children[ctV2Idx].data
            )
            var modified = false
            for i in ctEntries.indices where ctEntries[i].fieldID == 6 {
                let raw = ctEntries[i].data
                guard raw.count >= 12 + 115, (raw.count - 12) % 115 == 0 else { continue }
                let r = BinaryReader(raw)
                let colCount = (raw.count - 12) / 115
                var kept: [Data] = []
                kept.reserveCapacity(colCount)
                for cIdx in 0..<colCount {
                    let off = 12 + cIdx * 115
                    let fid = r.readUInt32LE(at: off)
                    // Baseline 0..10 Start / Finish / Duration (0x0B400513..0x0B400533)
                    if fid >= 0x0B40_0513 && fid <= 0x0B40_0533 { continue }
                    kept.append(r.slice(at: off, length: 115))
                }
                if kept.count < colCount && !kept.isEmpty {
                    var w = BinaryWriter(capacity: 12 + kept.count * 115)
                    w.appendBytes(r.slice(at: 0, length: 12))
                    w.writeUInt16LE(UInt16(clamping: max(0, kept.count - 1)), at: 4)
                    for k in kept { w.appendBytes(k) }
                    ctEntries[i].data = w.data
                    modified = true
                }
            }
            if modified {
                let (newCTVM, newCTV2D) = buildVarDataStreams(ctEntries, categoryHi16: 0x2040)
                storage214.children[ctIdx].children[ctVmIdx].data = newCTVM
                storage214.children[ctIdx].children[ctV2Idx].data = newCTV2D
                updatedCTableVar2Len = newCTV2D.count
            }
        }

        // 4. Write updated FontBase & table counters back into 214/Props
        if let idx = existingFBIdx {
            p214Entries[idx].data = fontReg.data
        } else {
            p214Entries.append(PropsEntry(key: Int(fbKey), flag: 0, data: fontReg.data))
        }

        let cvCntKey = Int32(truncatingIfNeeded: (0x0100 << 16) | 1)
        let cvV2Key = Int32(truncatingIfNeeded: (0x0001 << 16) | 1)
        let ctV2Key = Int32(truncatingIfNeeded: (0x0001 << 16) | 3)

        for i in p214Entries.indices {
            if let c = updatedCVViewCount, p214Entries[i].fullKey == cvCntKey {
                p214Entries[i].data = i32Data(Int32(c))
            } else if let l = updatedCVVar2Len, p214Entries[i].fullKey == cvV2Key {
                p214Entries[i].data = i32Data(Int32(l))
            } else if let cl = updatedCTableVar2Len, p214Entries[i].fullKey == ctV2Key {
                p214Entries[i].data = i32Data(Int32(cl))
            }
        }
        storage214.children[propsIdx].data = buildProps14Stream(p214Entries)
    }
}
