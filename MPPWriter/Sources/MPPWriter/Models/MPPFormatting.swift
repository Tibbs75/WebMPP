import Foundation

/// An opaque 24-bit sRGB colour used for native Microsoft Project fonts, cell fills, Gantt bars, and Timeline items.
///
/// Microsoft Project `.mpp` binary structures store opaque RGB colours (no alpha channel).
/// Use `init(red:green:blue:alpha:blendedOver:)` or 8-digit RGBA hex (`#RRGGBBAA`) to automatically
/// pre-blend translucent SwiftUI/AppKit colours over white (or a custom background) into exact opaque RGB.
public struct MPPColor: Sendable, Hashable, Codable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Creates an opaque `MPPColor` from normalized `0.0...1.0` RGBA components, pre-blending `alpha` over `background`.
    public init(
        red: Double,
        green: Double,
        blue: Double,
        alpha: Double = 1.0,
        blendedOver background: MPPColor = .white
    ) {
        let a = min(1.0, max(0.0, alpha))
        let r = min(1.0, max(0.0, red)) * 255.0
        let g = min(1.0, max(0.0, green)) * 255.0
        let b = min(1.0, max(0.0, blue)) * 255.0
        self.red = UInt8(clamping: Int((r * a + Double(background.red) * (1.0 - a)).rounded()))
        self.green = UInt8(clamping: Int((g * a + Double(background.green) * (1.0 - a)).rounded()))
        self.blue = UInt8(clamping: Int((b * a + Double(background.blue) * (1.0 - a)).rounded()))
    }

    /// Parses `#RGB`, `#RRGGBB`, or `#RRGGBBAA` (with or without leading `#`).
    /// 8-digit `#RRGGBBAA` values are alpha pre-blended over `background` (default white).
    public init?(hex: String, blendedOver background: MPPColor = .white) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        let chars = Array(cleaned)
        switch chars.count {
        case 3:
            guard let r = UInt8(String([chars[0], chars[0]]), radix: 16),
                  let g = UInt8(String([chars[1], chars[1]]), radix: 16),
                  let b = UInt8(String([chars[2], chars[2]]), radix: 16) else { return nil }
            self.init(red: r, green: g, blue: b)
        case 6:
            guard let r = UInt8(String(chars[0...1]), radix: 16),
                  let g = UInt8(String(chars[2...3]), radix: 16),
                  let b = UInt8(String(chars[4...5]), radix: 16) else { return nil }
            self.init(red: r, green: g, blue: b)
        case 8:
            guard let r = UInt8(String(chars[0...1]), radix: 16),
                  let g = UInt8(String(chars[2...3]), radix: 16),
                  let b = UInt8(String(chars[4...5]), radix: 16),
                  let a = UInt8(String(chars[6...7]), radix: 16) else { return nil }
            self.init(
                red: Double(r) / 255.0,
                green: Double(g) / 255.0,
                blue: Double(b) / 255.0,
                alpha: Double(a) / 255.0,
                blendedOver: background
            )
        default:
            return nil
        }
    }

    private static func hexByte(_ byte: UInt8) -> String {
        let s = String(byte, radix: 16, uppercase: true)
        return s.count == 1 ? "0" + s : s
    }

    /// Hex string formatted as `"#RRGGBB"` (uppercase).
    public var hexString: String {
        "#\(Self.hexByte(red))\(Self.hexByte(green))\(Self.hexByte(blue))"
    }

    /// ARGB hex string formatted as `"FFRRGGBB"` (used inside `<TLViewData>` Timeline XML).
    public var argbHexString: String {
        "FF\(Self.hexByte(red))\(Self.hexByte(green))\(Self.hexByte(blue))"
    }

    // Standard Microsoft Project / Office presets
    public static let black = MPPColor(red: 0x00, green: 0x00, blue: 0x00)
    public static let white = MPPColor(red: 0xFF, green: 0xFF, blue: 0xFF)
    public static let projectBlue = MPPColor(red: 0x5B, green: 0x9B, blue: 0xD5)
    public static let progressBlue = MPPColor(red: 0x2F, green: 0x55, blue: 0x97)
    public static let criticalRed = MPPColor(red: 0xC0, green: 0x00, blue: 0x00)
    public static let summaryDarkGray = MPPColor(red: 0x33, green: 0x33, blue: 0x33)
    public static let nonWorkingGray = MPPColor(red: 0xF7, green: 0xF7, blue: 0xF7)

    // MARK: - Flexible Codable (supports "#RRGGBB" / "#RRGGBBAA" strings AND {red,green,blue} objects)

    private enum CodingKeys: String, CodingKey {
        case red, green, blue, alpha
        case r, g, b
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let hex = try? single.decode(String.self) {
            guard let parsed = MPPColor(hex: hex) else {
                throw DecodingError.dataCorruptedError(
                    in: single,
                    debugDescription: "Invalid MPPColor hex string '\(hex)'. Expected #RGB, #RRGGBB, or #RRGGBBAA."
                )
            }
            self = parsed
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rVal = try container.decodeIfPresent(Double.self, forKey: .red)
            ?? container.decode(Double.self, forKey: .r)
        let gVal = try container.decodeIfPresent(Double.self, forKey: .green)
            ?? container.decode(Double.self, forKey: .g)
        let bVal = try container.decodeIfPresent(Double.self, forKey: .blue)
            ?? container.decode(Double.self, forKey: .b)
        let aVal = try container.decodeIfPresent(Double.self, forKey: .alpha) ?? 1.0
        if rVal <= 1.0 && gVal <= 1.0 && bVal <= 1.0 && (rVal > 0 && rVal < 1 || gVal > 0 && gVal < 1 || bVal > 0 && bVal < 1) {
            self.init(red: rVal, green: gVal, blue: bVal, alpha: aVal)
        } else {
            self.init(red: rVal / 255.0, green: gVal / 255.0, blue: bVal / 255.0, alpha: aVal)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var single = encoder.singleValueContainer()
        try single.encode(hexString)
    }
}

/// Normalizes macOS system font family names to clean cross-platform Windows / Microsoft Office equivalents.
public enum MPPFontNormalizer: Sendable {
    public static func normalize(_ fontName: String, enabled: Bool = true) -> String {
        let trimmed = fontName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Calibri" }
        guard enabled else { return trimmed }
        switch trimmed.lowercased() {
        case "sf pro", "sf pro text", "sf pro display", "sf pro rounded",
             ".applesystemuifont", "-apple-system", "system", "san francisco", "sf compact":
            return "Calibri"
        case "helvetica neue", "helvetica", "neue haas grotesk":
            return "Arial"
        case "avenir", "avenir next":
            return "Segoe UI"
        case "sf mono", "menlo", "monaco":
            return "Consolas"
        case "times":
            return "Times New Roman"
        default:
            return trimmed
        }
    }
}

/// Cell / text-style background shading pattern codes used by Microsoft Project desktop.
public enum MPPBackgroundPattern: UInt16, Sendable, Hashable, Codable {
    case transparent = 0
    case solid = 1
    case lightDotted = 2
    case dotted = 3
    case heavyDotted = 4
    case backSlash = 5
    case forwardSlash = 6
    case inverseBackSlash = 7
    case inverseForwardSlash = 8
    case lightVerticalStripe = 9
    case heavyVerticalStripe = 10
    case checkered = 11
    case denseForwardSlash = 12
    case inverseCheckered = 13
}

/// Column title and data horizontal alignment inside Microsoft Project tables (`CTable`).
public enum MPPColumnAlignment: UInt8, Sendable, Hashable, Codable {
    case left = 0
    case center = 1
    case right = 2
}

/// Common Microsoft Project Task field IDs (`0x0B40xxxx`) for per-cell styling, Gantt bar text, and Entry table columns.
public enum MPPColumnField: UInt32, Sendable, Hashable, Codable {
    case id = 0x0B40_0017
    case indicators = 0x0B40_00CD
    case taskMode = 0x0B40_0501
    case name = 0x0B40_000E
    case duration = 0x0B40_001D
    case start = 0x0B40_0023
    case finish = 0x0B40_0024
    case actualStart = 0x0B40_0029
    case actualFinish = 0x0B40_002A
    case percentComplete = 0x0B40_0020
    case percentWorkComplete = 0x0B40_0021
    case predecessors = 0x0B40_0030
    case successors = 0x0B40_002F
    case resourceInitials = 0x0B40_0031
    case resourceNames = 0x0B40_0032
    case work = 0x0B40_0001
    case cost = 0x0B40_0005
    case wbs = 0x0B40_0010
    case outlineNumber = 0x0B40_0065
    case priority = 0x0B40_0019
    case deadline = 0x0B40_01B5
    case notes = 0x0B40_000C
    case text1 = 0x0B40_0033
    case text2 = 0x0B40_0036
    case text3 = 0x0B40_0039
}

/// Font family, point size, style flags, foreground colour, and cell background fill.
public struct MPPTextStyle: Sendable, Hashable, Codable {
    public var fontName: String?
    public var fontSize: Int?
    public var isBold: Bool?
    public var isItalic: Bool?
    public var isUnderline: Bool?
    public var isStrikethrough: Bool?
    public var textColor: MPPColor?
    public var backgroundColor: MPPColor?
    public var backgroundPattern: MPPBackgroundPattern?

    public init(
        fontName: String? = nil,
        fontSize: Int? = nil,
        isBold: Bool? = nil,
        isItalic: Bool? = nil,
        isUnderline: Bool? = nil,
        isStrikethrough: Bool? = nil,
        textColor: MPPColor? = nil,
        backgroundColor: MPPColor? = nil,
        backgroundPattern: MPPBackgroundPattern? = nil
    ) {
        self.fontName = fontName
        self.fontSize = fontSize
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderline = isUnderline
        self.isStrikethrough = isStrikethrough
        self.textColor = textColor
        self.backgroundColor = backgroundColor
        self.backgroundPattern = backgroundPattern
    }

    private enum CodingKeys: String, CodingKey {
        case fontName, fontSize
        case isBold, isItalic, isUnderline, isStrikethrough
        case bold, italic, underline, strikethrough
        case textColor, backgroundColor, backgroundPattern
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.fontName = try c.decodeIfPresent(String.self, forKey: .fontName)
        self.fontSize = try c.decodeIfPresent(Int.self, forKey: .fontSize)
        self.isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold)
            ?? c.decodeIfPresent(Bool.self, forKey: .bold)
        self.isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic)
            ?? c.decodeIfPresent(Bool.self, forKey: .italic)
        self.isUnderline = try c.decodeIfPresent(Bool.self, forKey: .isUnderline)
            ?? c.decodeIfPresent(Bool.self, forKey: .underline)
        self.isStrikethrough = try c.decodeIfPresent(Bool.self, forKey: .isStrikethrough)
            ?? c.decodeIfPresent(Bool.self, forKey: .strikethrough)
        self.textColor = try c.decodeIfPresent(MPPColor.self, forKey: .textColor)
        self.backgroundColor = try c.decodeIfPresent(MPPColor.self, forKey: .backgroundColor)
        self.backgroundPattern = try c.decodeIfPresent(MPPBackgroundPattern.self, forKey: .backgroundPattern)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(fontName, forKey: .fontName)
        try c.encodeIfPresent(fontSize, forKey: .fontSize)
        try c.encodeIfPresent(isBold, forKey: .isBold)
        try c.encodeIfPresent(isItalic, forKey: .isItalic)
        try c.encodeIfPresent(isUnderline, forKey: .isUnderline)
        try c.encodeIfPresent(isStrikethrough, forKey: .isStrikethrough)
        try c.encodeIfPresent(textColor, forKey: .textColor)
        try c.encodeIfPresent(backgroundColor, forKey: .backgroundColor)
        try c.encodeIfPresent(backgroundPattern, forKey: .backgroundPattern)
    }
}

/// Global Gantt Chart category text style slots inside `STYLE_DATA` (key `574619656`).
public enum MPPTextStyleCategory: String, Sendable, Hashable, Codable, CaseIterable {
    case highlightedTasks
    case rowAndColumnTitles
    case nonCriticalTasks
    case criticalTasks
    case summaryTasks
    case milestoneTasks
    case middleTimescale
    case bottomTimescale
    case barTextLeft
    case barTextRight
    case barTextTop
    case barTextBottom
    case barTextInside
    case markedTasks
    case projectSummaryTask

    internal var styleDataOffset: Int {
        switch self {
        case .highlightedTasks: return 26
        case .rowAndColumnTitles: return 58
        case .nonCriticalTasks: return 90
        case .criticalTasks: return 122
        case .summaryTasks: return 154
        case .milestoneTasks: return 186
        case .middleTimescale: return 218
        case .bottomTimescale: return 250
        case .barTextLeft: return 282
        case .barTextRight: return 314
        case .barTextTop: return 346
        case .barTextBottom: return 378
        case .barTextInside: return 410
        case .markedTasks: return 442
        case .projectSummaryTask: return 474
        }
    }
}

/// Per-row (`fieldID == nil`) or per-cell (`fieldID != nil`) formatting rule stored in `COLUMN_PROPERTIES` (key `574619660`).
public struct MPPCellStyle: Sendable, Hashable, Codable {
    public var taskUID: Int32
    /// Target column field ID (`0x0B40xxxx`), or `nil` (or `0xFFFFFFFF`) to format the entire task row.
    public var fieldID: UInt32?
    public var style: MPPTextStyle

    public init(taskUID: Int32, fieldID: UInt32? = nil, style: MPPTextStyle) {
        self.taskUID = taskUID
        self.fieldID = fieldID
        self.style = style
    }

    public init(taskUID: Int32, field: MPPColumnField? = nil, style: MPPTextStyle) {
        self.taskUID = taskUID
        self.fieldID = field?.rawValue
        self.style = style
    }
}

/// Middle shape codes for Microsoft Project Gantt bars.
public enum MPPGanttBarShape: UInt8, Sendable, Hashable, Codable {
    case none = 0
    case fullBar = 1
    case topHalfBar = 2
    case middleThirdBar = 3
    case bottomHalfBar = 4
    case topThinLine = 5
    case middleThinLine = 6
    case bottomThinLine = 7
}

/// Fill pattern codes for Microsoft Project Gantt bars.
public enum MPPGanttBarPattern: UInt8, Sendable, Hashable, Codable {
    case hollow = 0
    case solid = 1
    case lightDotted = 2
    case dotted = 3
    case heavyDotted = 4
    case backSlash = 5
    case forwardSlash = 6
    case inverseBackSlash = 7
    case inverseForwardSlash = 8
    case lightVerticalStripe = 9
    case heavyVerticalStripe = 10
    case checkered = 11
    case denseForwardSlash = 12
    case inverseCheckered = 13
}

/// Start / end cap shape codes for Microsoft Project Gantt bars and milestones.
public enum MPPGanttBarEndShape: UInt8, Sendable, Hashable, Codable {
    case none = 0
    case houseUp = 1
    case houseDown = 2
    case diamond = 3
    case upTriangle = 4
    case downTriangle = 5
    case rightTriangle = 6
    case leftTriangle = 7
    case arrowUp = 8
    case arrowDown = 9
    case bracketDown = 10
    case bracketUp = 11
    case verticalLine = 12
    case star = 13
    case deadlineArrow = 14
    case circle = 15
    case smallDiamond = 16
    case rightBracket = 17
    case leftBracket = 18
    case pentagonUp = 19
    case pentagonDown = 20
    case manualStartBracket = 21
    case manualFinishBracket = 22
}

/// Start / end cap fill style (`Solid`, `Framed`, `Dashed`).
public enum MPPGanttBarEndType: UInt8, Sendable, Hashable, Codable {
    case solid = 0
    case framed = 1
    case dashed = 2
}

/// Global Gantt bar style override (or new style in standalone mode) stored inside `STYLE_DATA` (offset `2255 + i * 195`).
///
/// When `name` is provided (e.g. `"Task"`, `"Critical"`, `"Milestone"`, `"Summary"`), `MPPWriter` matches
/// existing bar styles by case-insensitive name first (working across both standalone and `--template` `.mpp` files).
public struct MPPGanttBarStyle: Sendable, Hashable, Codable {
    public var id: UInt16?
    public var name: String?
    public var middleShape: MPPGanttBarShape?
    public var middlePattern: MPPGanttBarPattern?
    public var middleColor: MPPColor?
    public var startShape: MPPGanttBarEndShape?
    public var startType: MPPGanttBarEndType?
    public var startColor: MPPColor?
    public var endShape: MPPGanttBarEndShape?
    public var endType: MPPGanttBarEndType?
    public var endColor: MPPColor?
    public var leftTextFieldID: UInt32?
    public var rightTextFieldID: UInt32?
    public var topTextFieldID: UInt32?
    public var bottomTextFieldID: UInt32?
    public var insideTextFieldID: UInt32?
    public var row: UInt16?

    public init(
        id: UInt16? = nil,
        name: String? = nil,
        middleShape: MPPGanttBarShape? = nil,
        middlePattern: MPPGanttBarPattern? = nil,
        middleColor: MPPColor? = nil,
        startShape: MPPGanttBarEndShape? = nil,
        startType: MPPGanttBarEndType? = nil,
        startColor: MPPColor? = nil,
        endShape: MPPGanttBarEndShape? = nil,
        endType: MPPGanttBarEndType? = nil,
        endColor: MPPColor? = nil,
        leftTextFieldID: UInt32? = nil,
        rightTextFieldID: UInt32? = nil,
        topTextFieldID: UInt32? = nil,
        bottomTextFieldID: UInt32? = nil,
        insideTextFieldID: UInt32? = nil,
        row: UInt16? = nil
    ) {
        self.id = id
        self.name = name
        self.middleShape = middleShape
        self.middlePattern = middlePattern
        self.middleColor = middleColor
        self.startShape = startShape
        self.startType = startType
        self.startColor = startColor
        self.endShape = endShape
        self.endType = endType
        self.endColor = endColor
        self.leftTextFieldID = leftTextFieldID
        self.rightTextFieldID = rightTextFieldID
        self.topTextFieldID = topTextFieldID
        self.bottomTextFieldID = bottomTextFieldID
        self.insideTextFieldID = insideTextFieldID
        self.row = row
    }
}

/// Per-task Gantt bar formatting override (`BAR_EXCEPTION_STYLES`, key `574619661`).
///
/// Leave `barStyleID == nil` (recommended) to automatically target the appropriate bar style (`"Milestone"` for milestones,
/// `"Summary"` for summary tasks, `"Task"` for normal tasks) in both standalone and `--template` views.
public struct MPPTaskBarStyle: Sendable, Hashable, Codable {
    public var taskUID: Int32
    public var barStyleID: UInt16?
    public var middleShape: MPPGanttBarShape?
    public var middlePattern: MPPGanttBarPattern?
    public var middleColor: MPPColor?
    public var startShape: MPPGanttBarEndShape?
    public var startType: MPPGanttBarEndType?
    public var startColor: MPPColor?
    public var endShape: MPPGanttBarEndShape?
    public var endType: MPPGanttBarEndType?
    public var endColor: MPPColor?
    public var leftTextFieldID: UInt32?
    public var rightTextFieldID: UInt32?
    public var topTextFieldID: UInt32?
    public var bottomTextFieldID: UInt32?
    public var insideTextFieldID: UInt32?

    public init(
        taskUID: Int32,
        barStyleID: UInt16? = nil,
        middleShape: MPPGanttBarShape? = nil,
        middlePattern: MPPGanttBarPattern? = nil,
        middleColor: MPPColor? = nil,
        startShape: MPPGanttBarEndShape? = nil,
        startType: MPPGanttBarEndType? = nil,
        startColor: MPPColor? = nil,
        endShape: MPPGanttBarEndShape? = nil,
        endType: MPPGanttBarEndType? = nil,
        endColor: MPPColor? = nil,
        leftTextFieldID: UInt32? = nil,
        rightTextFieldID: UInt32? = nil,
        topTextFieldID: UInt32? = nil,
        bottomTextFieldID: UInt32? = nil,
        insideTextFieldID: UInt32? = nil
    ) {
        self.taskUID = taskUID
        self.barStyleID = barStyleID
        self.middleShape = middleShape
        self.middlePattern = middlePattern
        self.middleColor = middleColor
        self.startShape = startShape
        self.startType = startType
        self.startColor = startColor
        self.endShape = endShape
        self.endType = endType
        self.endColor = endColor
        self.leftTextFieldID = leftTextFieldID
        self.rightTextFieldID = rightTextFieldID
        self.topTextFieldID = topTextFieldID
        self.bottomTextFieldID = bottomTextFieldID
        self.insideTextFieldID = insideTextFieldID
    }
}

/// A task or milestone placed on Microsoft Project's native Timeline view (`Time&line`, `ViewType = 16`).
public struct MPPTimelineItem: Sendable, Hashable, Codable {
    public var taskUID: Int32
    /// When `true`, renders the task as a floating callout above/below the Timeline bar; otherwise inline on the bar.
    public var displayAsCallout: Bool
    /// 1-based Timeline bar index (`1` = primary Timeline bar, `2+` = additional stacked bars).
    public var barIndex: Int
    /// Optional 0-based vertical row/lane index (`ch` attribute in `<TLViewData>`).
    public var lane: Int?
    public var fillColor: MPPColor?
    public var borderColor: MPPColor?
    public var textColor: MPPColor?
    public var fontName: String?
    public var fontSize: Int?
    public var isBold: Bool?

    public init(
        taskUID: Int32,
        displayAsCallout: Bool = false,
        barIndex: Int = 1,
        lane: Int? = nil,
        fillColor: MPPColor? = nil,
        borderColor: MPPColor? = nil,
        textColor: MPPColor? = nil,
        fontName: String? = nil,
        fontSize: Int? = nil,
        isBold: Bool? = nil
    ) {
        self.taskUID = taskUID
        self.displayAsCallout = displayAsCallout
        self.barIndex = barIndex
        self.lane = lane
        self.fillColor = fillColor
        self.borderColor = borderColor
        self.textColor = textColor
        self.fontName = fontName
        self.fontSize = fontSize
        self.isBold = isBold
    }

    private enum CodingKeys: String, CodingKey {
        case taskUID, displayAsCallout, barIndex, lane
        case fillColor, borderColor, textColor
        case fontName, fontSize, isBold, bold
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.taskUID = try c.decode(Int32.self, forKey: .taskUID)
        self.displayAsCallout = try c.decodeIfPresent(Bool.self, forKey: .displayAsCallout) ?? false
        self.barIndex = try c.decodeIfPresent(Int.self, forKey: .barIndex) ?? 1
        self.lane = try c.decodeIfPresent(Int.self, forKey: .lane)
        self.fillColor = try c.decodeIfPresent(MPPColor.self, forKey: .fillColor)
        self.borderColor = try c.decodeIfPresent(MPPColor.self, forKey: .borderColor)
        self.textColor = try c.decodeIfPresent(MPPColor.self, forKey: .textColor)
        self.fontName = try c.decodeIfPresent(String.self, forKey: .fontName)
        self.fontSize = try c.decodeIfPresent(Int.self, forKey: .fontSize)
        self.isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold)
            ?? c.decodeIfPresent(Bool.self, forKey: .bold)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(taskUID, forKey: .taskUID)
        try c.encode(displayAsCallout, forKey: .displayAsCallout)
        try c.encode(barIndex, forKey: .barIndex)
        try c.encodeIfPresent(lane, forKey: .lane)
        try c.encodeIfPresent(fillColor, forKey: .fillColor)
        try c.encodeIfPresent(borderColor, forKey: .borderColor)
        try c.encodeIfPresent(textColor, forKey: .textColor)
        try c.encodeIfPresent(fontName, forKey: .fontName)
        try c.encodeIfPresent(fontSize, forKey: .fontSize)
        try c.encodeIfPresent(isBold, forKey: .isBold)
    }
}

/// Native Microsoft Project Timeline view configuration (`<TLViewData>` key `574619695`).
public struct MPPTimelineFormatting: Sendable, Hashable, Codable {
    public var showDates: Bool
    public var showToday: Bool
    public var showTaskProgress: Bool
    public var showOverlaps: Bool
    public var barLabels: [String]
    public var barStartDates: [String]
    public var barFinishDates: [String]
    public var defaultBarFillColor: MPPColor?
    public var defaultMilestoneColor: MPPColor?
    public var defaultCalloutColor: MPPColor?
    public var items: [MPPTimelineItem]

    public init(
        showDates: Bool = true,
        showToday: Bool = true,
        showTaskProgress: Bool = true,
        showOverlaps: Bool = true,
        barLabels: [String] = [],
        barStartDates: [String] = [],
        barFinishDates: [String] = [],
        defaultBarFillColor: MPPColor? = nil,
        defaultMilestoneColor: MPPColor? = nil,
        defaultCalloutColor: MPPColor? = nil,
        items: [MPPTimelineItem] = []
    ) {
        self.showDates = showDates
        self.showToday = showToday
        self.showTaskProgress = showTaskProgress
        self.showOverlaps = showOverlaps
        self.barLabels = barLabels
        self.barStartDates = barStartDates
        self.barFinishDates = barFinishDates
        self.defaultBarFillColor = defaultBarFillColor
        self.defaultMilestoneColor = defaultMilestoneColor
        self.defaultCalloutColor = defaultCalloutColor
        self.items = items
    }

    private enum CodingKeys: String, CodingKey {
        case showDates, showToday, showTaskProgress, showOverlaps
        case barLabels, barStartDates, barFinishDates
        case defaultBarFillColor, defaultMilestoneColor, defaultCalloutColor, items
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.showDates = try c.decodeIfPresent(Bool.self, forKey: .showDates) ?? true
        self.showToday = try c.decodeIfPresent(Bool.self, forKey: .showToday) ?? true
        self.showTaskProgress = try c.decodeIfPresent(Bool.self, forKey: .showTaskProgress) ?? true
        self.showOverlaps = try c.decodeIfPresent(Bool.self, forKey: .showOverlaps) ?? true
        self.barLabels = try c.decodeIfPresent([String].self, forKey: .barLabels) ?? []
        self.barStartDates = try c.decodeIfPresent([String].self, forKey: .barStartDates) ?? []
        self.barFinishDates = try c.decodeIfPresent([String].self, forKey: .barFinishDates) ?? []
        self.defaultBarFillColor = try c.decodeIfPresent(MPPColor.self, forKey: .defaultBarFillColor)
        self.defaultMilestoneColor = try c.decodeIfPresent(MPPColor.self, forKey: .defaultMilestoneColor)
        self.defaultCalloutColor = try c.decodeIfPresent(MPPColor.self, forKey: .defaultCalloutColor)
        self.items = try c.decodeIfPresent([MPPTimelineItem].self, forKey: .items) ?? []
    }
}

/// A column definition inside Microsoft Project's Entry table (`CTable`).
public struct MPPTableColumn: Sendable, Hashable, Codable {
    public var fieldID: UInt32
    public var title: String
    /// Character column width (`1...255`).
    public var width: UInt8
    public var titleAlignment: MPPColumnAlignment
    public var dataAlignment: MPPColumnAlignment

    public init(
        fieldID: UInt32,
        title: String = "",
        width: UInt8 = 14,
        titleAlignment: MPPColumnAlignment = .left,
        dataAlignment: MPPColumnAlignment = .left
    ) {
        self.fieldID = fieldID
        self.title = title
        self.width = width
        self.titleAlignment = titleAlignment
        self.dataAlignment = dataAlignment
    }

    public init(
        field: MPPColumnField,
        title: String = "",
        width: UInt8 = 14,
        titleAlignment: MPPColumnAlignment = .left,
        dataAlignment: MPPColumnAlignment = .left
    ) {
        self.init(
            fieldID: field.rawValue,
            title: title,
            width: width,
            titleAlignment: titleAlignment,
            dataAlignment: dataAlignment
        )
    }

    private enum CodingKeys: String, CodingKey {
        case fieldID, title, width, titleAlignment, dataAlignment
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.fieldID = try c.decode(UInt32.self, forKey: .fieldID)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.width = try c.decodeIfPresent(UInt8.self, forKey: .width) ?? 14
        self.titleAlignment = try c.decodeIfPresent(MPPColumnAlignment.self, forKey: .titleAlignment) ?? .left
        self.dataAlignment = try c.decodeIfPresent(MPPColumnAlignment.self, forKey: .dataAlignment) ?? .left
    }
}

/// Complete native Microsoft Project visual formatting & Timeline specification.
///
/// Works identically for standalone `.mpp` creation **and** overlaid on top of a `--template` `.mpp` file.
/// Can be constructed directly in Swift (`project.formatting` or `options.formatting`) or decoded from a JSON sidecar
/// (`MPPFormatting.decodeJSON(_:)` / CLI `--styles <styles.json>`).
public struct MPPFormatting: Sendable, Hashable, Codable {
    /// When `true` (default), macOS system fonts (`SF Pro`, `Helvetica Neue`, `Avenir`, `Menlo`, etc.)
    /// are automatically mapped to Windows / Office equivalents (`Calibri`, `Arial`, `Segoe UI`, `Consolas`).
    public var normalizeMacFonts: Bool
    /// Background shading colour for non-working days (weekends/holidays) in the Gantt chart timescale.
    public var nonWorkingTimeColor: MPPColor?
    /// Global category text styles (Summary tasks, Critical tasks, Milestones, Timescales, etc.).
    public var textStyles: [MPPTextStyleCategory: MPPTextStyle]
    /// Per-row (`fieldID == nil`) and per-cell (`fieldID != nil`) font, bold/italic/underline/strikethrough, and colour overrides.
    public var cellStyles: [MPPCellStyle]
    /// Global Gantt bar style overrides (matched by name first, then ID) or additions (standalone mode).
    public var barStyles: [MPPGanttBarStyle]
    /// Per-task Gantt bar colour, shape, and cap overrides (`BAR_EXCEPTION_STYLES`).
    public var taskBarStyles: [MPPTaskBarStyle]
    /// Optional native Timeline view configuration (`Time&line`, tasks/milestones/callouts, bar labels, and exact RGB colours).
    public var timeline: MPPTimelineFormatting?
    /// Optional custom Entry table columns and widths. Leave `nil` to keep the standard Entry table (or template table).
    public var columns: [MPPTableColumn]?
    /// When `true`, strips Baseline 0–10 Start/Finish/Duration columns (`0x0B400513..0x0B400533`) from template tables (`CTable`).
    public var stripBaselineColumns: Bool
    /// Task UIDs whose existing template `COLUMN_PROPERTIES` / `BAR_EXCEPTION_STYLES` records should be purged before applying `cellStyles` / `taskBarStyles`.
    public var clearedTaskUIDs: [Int32]

    public init(
        normalizeMacFonts: Bool = true,
        nonWorkingTimeColor: MPPColor? = nil,
        textStyles: [MPPTextStyleCategory: MPPTextStyle] = [:],
        cellStyles: [MPPCellStyle] = [],
        barStyles: [MPPGanttBarStyle] = [],
        taskBarStyles: [MPPTaskBarStyle] = [],
        timeline: MPPTimelineFormatting? = nil,
        columns: [MPPTableColumn]? = nil,
        stripBaselineColumns: Bool = false,
        clearedTaskUIDs: [Int32] = []
    ) {
        self.normalizeMacFonts = normalizeMacFonts
        self.nonWorkingTimeColor = nonWorkingTimeColor
        self.textStyles = textStyles
        self.cellStyles = cellStyles
        self.barStyles = barStyles
        self.taskBarStyles = taskBarStyles
        self.timeline = timeline
        self.columns = columns
        self.stripBaselineColumns = stripBaselineColumns
        self.clearedTaskUIDs = clearedTaskUIDs
    }

    /// Decodes an `MPPFormatting` specification from UTF-8 JSON data (compatible with the CLI `--styles` sidecar).
    public static func decodeJSON(_ data: Data) throws -> MPPFormatting {
        do {
            return try JSONDecoder().decode(MPPFormatting.self, from: data)
        } catch {
            throw MPPWriterError.invalidFormattingJSON(error.localizedDescription)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case normalizeMacFonts
        case nonWorkingTimeColor
        case textStyles
        case cellStyles
        case barStyles
        case taskBarStyles
        case timeline
        case columns
        case stripBaselineColumns
        case clearedTaskUIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.normalizeMacFonts = try c.decodeIfPresent(Bool.self, forKey: .normalizeMacFonts) ?? true
        self.nonWorkingTimeColor = try c.decodeIfPresent(MPPColor.self, forKey: .nonWorkingTimeColor)
        if let rawDict = try c.decodeIfPresent([String: MPPTextStyle].self, forKey: .textStyles) {
            var mapped: [MPPTextStyleCategory: MPPTextStyle] = [:]
            mapped.reserveCapacity(rawDict.count)
            for (k, v) in rawDict {
                if let cat = MPPTextStyleCategory(rawValue: k) {
                    mapped[cat] = v
                }
            }
            self.textStyles = mapped
        } else {
            self.textStyles = [:]
        }
        self.cellStyles = try c.decodeIfPresent([MPPCellStyle].self, forKey: .cellStyles) ?? []
        self.barStyles = try c.decodeIfPresent([MPPGanttBarStyle].self, forKey: .barStyles) ?? []
        self.taskBarStyles = try c.decodeIfPresent([MPPTaskBarStyle].self, forKey: .taskBarStyles) ?? []
        self.timeline = try c.decodeIfPresent(MPPTimelineFormatting.self, forKey: .timeline)
        self.columns = try c.decodeIfPresent([MPPTableColumn].self, forKey: .columns)
        self.stripBaselineColumns = try c.decodeIfPresent(Bool.self, forKey: .stripBaselineColumns) ?? false
        self.clearedTaskUIDs = try c.decodeIfPresent([Int32].self, forKey: .clearedTaskUIDs) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(normalizeMacFonts, forKey: .normalizeMacFonts)
        try c.encodeIfPresent(nonWorkingTimeColor, forKey: .nonWorkingTimeColor)
        if !textStyles.isEmpty {
            let stringMap = Dictionary(uniqueKeysWithValues: textStyles.map { ($0.key.rawValue, $0.value) })
            try c.encode(stringMap, forKey: .textStyles)
        }
        if !cellStyles.isEmpty {
            try c.encode(cellStyles, forKey: .cellStyles)
        }
        if !barStyles.isEmpty {
            try c.encode(barStyles, forKey: .barStyles)
        }
        if !taskBarStyles.isEmpty {
            try c.encode(taskBarStyles, forKey: .taskBarStyles)
        }
        try c.encodeIfPresent(timeline, forKey: .timeline)
        try c.encodeIfPresent(columns, forKey: .columns)
        if stripBaselineColumns {
            try c.encode(stripBaselineColumns, forKey: .stripBaselineColumns)
        }
        if !clearedTaskUIDs.isEmpty {
            try c.encode(clearedTaskUIDs, forKey: .clearedTaskUIDs)
        }
    }
}
