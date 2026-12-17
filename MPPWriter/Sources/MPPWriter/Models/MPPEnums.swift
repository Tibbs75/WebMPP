#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

// MARK: - Wall-Clock Date & Time Types (Timezone-Immune)

/// Project-local wall-clock date and time (`YYYY-MM-DDTHH:MM:SS`), independent of host `TimeZone` or DST shifts.
public struct MPPLocalDateTime: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int
    public var hour: Int
    public var minute: Int
    public var second: Int

    public init(year: Int, month: Int, day: Int, hour: Int = 8, minute: Int = 0, second: Int = 0) {
        self.year = year
        self.month = month
        self.day = day
        self.hour = hour
        self.minute = minute
        self.second = second
    }

    /// Creates an `MPPLocalDateTime` from a `Date` using a fixed UTC offset in seconds (defaults to UTC).
    public init(date: Date, utcOffsetSeconds: Int = 0) {
        let totalSecs = Int64(date.timeIntervalSince1970.rounded(.down)) + Int64(utcOffsetSeconds)
        let daysSince1970 = Int(totalSecs >= 0 ? totalSecs / 86400 : (totalSecs - 86399) / 86400)
        var rem = Int(totalSecs - Int64(daysSince1970) * 86400)
        if rem < 0 { rem += 86400 }
        let z = daysSince1970 + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        self.year = y + (m <= 2 ? 1 : 0)
        self.month = m
        self.day = d
        self.hour = rem / 3600
        self.minute = (rem % 3600) / 60
        self.second = rem % 60
    }

    #if !canImport(FoundationEssentials)
    /// Creates an `MPPLocalDateTime` from a Foundation `Date` in the specified calendar/timeZone (defaults to UTC).
    public init(date: Date, timeZone: TimeZone = TimeZone(secondsFromGMT: 0)!) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        self.year = comps.year ?? 2026
        self.month = comps.month ?? 1
        self.day = comps.day ?? 1
        self.hour = comps.hour ?? 0
        self.minute = comps.minute ?? 0
        self.second = comps.second ?? 0
    }
    #endif

    /// Parses an ISO-8601 / MSPDI timestamp string such as `"2026-06-01T08:00:00"` or `"2026-06-01"`.
    public static func parse(_ string: String) -> MPPLocalDateTime? {
        let trimmed = string.mppTrimmed
        guard trimmed.count >= 10 else { return nil }
        let chars = Array(trimmed.utf8)
        guard chars.count >= 10,
              chars[4] == UInt8(ascii: "-"),
              chars[7] == UInt8(ascii: "-") else {
            return nil
        }
        guard let y = parseDigits(chars, range: 0..<4),
              let m = parseDigits(chars, range: 5..<7),
              let d = parseDigits(chars, range: 8..<10),
              (1...12).contains(m), (1...31).contains(d) else {
            return nil
        }
        var hh = 0, mm = 0, ss = 0
        if chars.count >= 16,
           (chars[10] == UInt8(ascii: "T") || chars[10] == UInt8(ascii: "t") || chars[10] == UInt8(ascii: " ")),
           chars[13] == UInt8(ascii: ":") {
            hh = parseDigits(chars, range: 11..<13) ?? 0
            mm = parseDigits(chars, range: 14..<16) ?? 0
            if chars.count >= 19 && chars[16] == UInt8(ascii: ":") {
                ss = parseDigits(chars, range: 17..<19) ?? 0
            }
        }
        return MPPLocalDateTime(year: y, month: m, day: d, hour: hh, minute: mm, second: ss)
    }

    private static func parseDigits(_ bytes: [UInt8], range: Range<Int>) -> Int? {
        guard range.upperBound <= bytes.count else { return nil }
        var acc = 0
        for i in range {
            let b = bytes[i]
            guard b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9") else { return nil }
            acc = acc * 10 + Int(b - UInt8(ascii: "0"))
        }
        return acc
    }

    /// Days elapsed since the Microsoft Project epoch (`1983-12-31`).
    public var daysSinceProjectEpoch: Int {
        Self.civilDaysSince1970(year: year, month: month, day: day) - Self.epochDaysSince1970
    }

    /// Tenths of a minute elapsed since midnight (`08:00:00` = `4800`).
    public var tenthsOfMinuteSinceMidnight: Int {
        ((hour * 3600) + (minute * 60) + second + 3) / 6
    }

    public var isoString: String {
        let ys = year < 1000 ? String(repeating: "0", count: max(0, 4 - String(year).count)) + String(year) : String(year)
        let p2: (Int) -> String = { $0 < 10 ? "0\($0)" : "\($0)" }
        return "\(ys)-\(p2(month))-\(p2(day))T\(p2(hour)):\(p2(minute)):\(p2(second))"
    }

    public var description: String { isoString }

    public static func < (lhs: MPPLocalDateTime, rhs: MPPLocalDateTime) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        if lhs.month != rhs.month { return lhs.month < rhs.month }
        if lhs.day != rhs.day { return lhs.day < rhs.day }
        if lhs.hour != rhs.hour { return lhs.hour < rhs.hour }
        if lhs.minute != rhs.minute { return lhs.minute < rhs.minute }
        return lhs.second < rhs.second
    }

    // Howard Hinnant's exact civil-from-days / days-from-civil algorithm (proleptic Gregorian)
    private static let epochDaysSince1970 = civilDaysSince1970(year: 1983, month: 12, day: 31)

    internal static func civilDaysSince1970(year: Int, month: Int, day: Int) -> Int {
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = month + (month > 2 ? -3 : 9)
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    internal static func fromProjectEpoch(days: Int, tenthsOfMinute: Int) -> MPPLocalDateTime {
        let z = days + epochDaysSince1970 + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        let yearOut = y + (m <= 2 ? 1 : 0)
        let totalSecs = max(0, tenthsOfMinute * 6) % 86400
        return MPPLocalDateTime(
            year: yearOut,
            month: m,
            day: d,
            hour: totalSecs / 3600,
            minute: (totalSecs % 3600) / 60,
            second: totalSecs % 60
        )
    }
}

/// Time of day (`HH:MM:SS`) used for calendar shift boundaries and default start/finish times.
public struct MPPTimeOfDay: Sendable, Hashable, Codable {
    public var hour: Int
    public var minute: Int
    public var second: Int

    public init(hour: Int, minute: Int = 0, second: Int = 0) {
        self.hour = hour
        self.minute = minute
        self.second = second
    }

    public static func parse(_ string: String) -> MPPTimeOfDay? {
        let trimmed = string.mppTrimmed
        // Supports "08:00:00", "24:00:00", or full ISO "2026-01-01T08:00:00"
        let timePart: Substring
        if let tIdx = trimmed.firstIndex(of: "T") ?? trimmed.firstIndex(of: "t") {
            timePart = trimmed[trimmed.index(after: tIdx)...]
        } else {
            timePart = Substring(trimmed)
        }
        let parts = timePart.split(separator: ":")
        guard parts.count >= 2,
              let h = Int(parts[0]),
              let m = Int(parts[1]) else {
            return nil
        }
        let s = parts.count >= 3 ? (Int(parts[2].prefix(2)) ?? 0) : 0
        return MPPTimeOfDay(hour: h, minute: m, second: s)
    }

    /// Tenths of a minute since midnight (`24:00:00` = `14400`).
    public var tenthsOfMinute: UInt16 {
        if hour >= 24 { return 14400 }
        let val = ((hour * 3600) + (minute * 60) + second + 3) / 6
        return UInt16(clamping: max(0, val))
    }
}

// MARK: - Standard Microsoft Project Enumerations

/// Microsoft Project task calculation type (`Fixed Units`, `Fixed Duration`, `Fixed Work`).
public enum MPPTaskType: UInt16, Sendable, Codable {
    case fixedUnits = 0
    case fixedDuration = 1
    case fixedWork = 2
}

/// Microsoft Project task scheduling constraint type.
public enum MPPConstraintType: UInt16, Sendable, Codable {
    case asSoonAsPossible = 0
    case asLateAsPossible = 1
    case mustStartOn = 2
    case mustFinishOn = 3
    case startNoEarlierThan = 4
    case startNoLaterThan = 5
    case finishNoEarlierThan = 6
    case finishNoLaterThan = 7
}

/// Predecessor dependency link type (`FF`, `FS`, `SF`, `SS`).
public enum MPPRelationType: UInt16, Sendable, Codable {
    case finishToFinish = 0
    case finishToStart = 1
    case startToFinish = 2
    case startToStart = 3
}

/// Resource classification (`Material`, `Work`, `Cost`).
public enum MPPResourceType: Int, Sendable, Codable {
    case material = 0
    case work = 1
    case cost = 2
}

/// Cost accrual method (`Start`, `End`, `Prorated`).
public enum MPPAccrueType: UInt16, Sendable, Codable {
    case start = 1
    case end = 2
    case prorated = 3
}

/// Microsoft Project duration display unit code (matches MSPDI `DurationFormat` & MPP14 unit codes).
public enum MPPDurationUnits: UInt16, Sendable, Codable {
    case minutes = 3
    case elapsedMinutes = 4
    case hours = 5
    case elapsedHours = 6
    case days = 7
    case elapsedDays = 8
    case weeks = 9
    case elapsedWeeks = 10
    case months = 11
    case elapsedMonths = 12
    case percent = 19
    case elapsedPercent = 20
    case projectDefault = 21

    public init(mspdiCode: Int) {
        let baseCode = UInt16(mspdiCode & 0x1F)
        self = MPPDurationUnits(rawValue: baseCode) ?? .days
    }
}

/// Currency symbol placement in Microsoft Project.
public enum MPPCurrencySymbolPosition: UInt16, Sendable, Codable {
    case before = 0
    case after = 1
    case beforeWithSpace = 2
    case afterWithSpace = 3
}
