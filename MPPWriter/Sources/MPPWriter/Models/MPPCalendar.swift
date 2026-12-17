#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// A working-hours shift inside a calendar day or calendar exception.
public struct MPPTimeShift: Sendable, Hashable, Codable {
    public var from: MPPTimeOfDay
    public var to: MPPTimeOfDay

    public init(from: MPPTimeOfDay, to: MPPTimeOfDay) {
        self.from = from
        self.to = to
    }
}

/// Working-day configuration for a day of the week (`1 = Sunday` ... `7 = Saturday`).
public struct MPPWeekDay: Sendable, Hashable, Codable {
    /// Day of week (`1 = Sunday`, `2 = Monday`, ..., `7 = Saturday`).
    public var dayType: Int
    /// Whether this day has working shifts.
    public var isWorking: Bool
    /// Up to 5 working shifts for the day.
    public var shifts: [MPPTimeShift]

    public init(dayType: Int, isWorking: Bool, shifts: [MPPTimeShift] = []) {
        self.dayType = dayType
        self.isWorking = isWorking
        self.shifts = shifts
    }
}

/// A calendar holiday or working-hours exception over a date range.
public struct MPPCalendarException: Sendable, Hashable, Codable {
    public var name: String
    public var fromDate: MPPLocalDateTime
    public var toDate: MPPLocalDateTime
    public var isWorking: Bool
    public var shifts: [MPPTimeShift]

    public init(
        name: String = "",
        fromDate: MPPLocalDateTime,
        toDate: MPPLocalDateTime? = nil,
        isWorking: Bool = false,
        shifts: [MPPTimeShift] = []
    ) {
        self.name = name
        self.fromDate = fromDate
        self.toDate = toDate ?? fromDate
        self.isWorking = isWorking
        self.shifts = shifts
    }
}

/// Base or resource-derived Microsoft Project calendar.
public struct MPPCalendar: Sendable, Hashable, Codable {
    public var uid: Int32
    public var name: String
    public var isBaseCalendar: Bool
    public var baseCalendarUID: Int32
    public var weekDays: [MPPWeekDay]
    public var exceptions: [MPPCalendarException]

    public init(
        uid: Int32 = 1,
        name: String = "Standard",
        isBaseCalendar: Bool = true,
        baseCalendarUID: Int32 = -1,
        weekDays: [MPPWeekDay] = [],
        exceptions: [MPPCalendarException] = []
    ) {
        self.uid = uid
        self.name = name
        self.isBaseCalendar = isBaseCalendar
        self.baseCalendarUID = baseCalendarUID
        self.weekDays = weekDays
        self.exceptions = exceptions
    }

    /// Standard Monday–Friday 08:00–12:00, 13:00–17:00 base calendar.
    public static func standard(uid: Int32 = 1, name: String = "Standard") -> MPPCalendar {
        let defaultShifts = [
            MPPTimeShift(from: MPPTimeOfDay(hour: 8, minute: 0), to: MPPTimeOfDay(hour: 12, minute: 0)),
            MPPTimeShift(from: MPPTimeOfDay(hour: 13, minute: 0), to: MPPTimeOfDay(hour: 17, minute: 0))
        ]
        let days: [MPPWeekDay] = (1...7).map { d in
            let work = (2...6).contains(d)
            return MPPWeekDay(dayType: d, isWorking: work, shifts: work ? defaultShifts : [])
        }
        return MPPCalendar(uid: uid, name: name, isBaseCalendar: true, baseCalendarUID: -1, weekDays: days)
    }
}
