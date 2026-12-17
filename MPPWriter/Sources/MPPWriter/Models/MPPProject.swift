#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// A Work, Material, or Cost project resource.
public struct MPPResource: Sendable, Hashable, Codable {
    public var uid: Int32?
    public var id: Int32?
    public var name: String?
    public var type: MPPResourceType
    public var isNull: Bool

    public var initials: String?
    public var group: String?
    public var code: String?
    public var materialLabel: String?
    public var emailAddress: String?

    /// Maximum availability ratio (`1.0` = `100%`, `0.5` = `50%`).
    public var maxUnits: Double
    /// Standard rate in currency units per hour (or per material unit).
    public var standardRate: Double
    public var standardRateFormat: UInt16
    public var overtimeRate: Double
    public var overtimeRateFormat: UInt16
    /// Cost per use in currency units (e.g. dollars).
    public var costPerUse: Double
    public var accrueAt: MPPAccrueType

    public var workMinutes: Double
    public var actualWorkMinutes: Double
    public var remainingWorkMinutes: Double?
    public var overtimeWorkMinutes: Double

    public var cost: Double
    public var actualCost: Double
    public var remainingCost: Double?

    public var calendarUID: Int32
    public var notes: String?
    public var hyperlink: MPPHyperlink?
    public var extendedAttributes: [MPPExtendedAttribute]

    public init(
        uid: Int32? = nil,
        id: Int32? = nil,
        name: String? = nil,
        type: MPPResourceType = .work,
        isNull: Bool = false,
        initials: String? = nil,
        group: String? = nil,
        code: String? = nil,
        materialLabel: String? = nil,
        emailAddress: String? = nil,
        maxUnits: Double = 1.0,
        standardRate: Double = 0,
        standardRateFormat: UInt16 = 2,
        overtimeRate: Double = 0,
        overtimeRateFormat: UInt16 = 2,
        costPerUse: Double = 0,
        accrueAt: MPPAccrueType = .prorated,
        workMinutes: Double = 0,
        actualWorkMinutes: Double = 0,
        remainingWorkMinutes: Double? = nil,
        overtimeWorkMinutes: Double = 0,
        cost: Double = 0,
        actualCost: Double = 0,
        remainingCost: Double? = nil,
        calendarUID: Int32 = -1,
        notes: String? = nil,
        hyperlink: MPPHyperlink? = nil,
        extendedAttributes: [MPPExtendedAttribute] = []
    ) {
        self.uid = uid
        self.id = id
        self.name = name
        self.type = type
        self.isNull = isNull
        self.initials = initials
        self.group = group
        self.code = code
        self.materialLabel = materialLabel
        self.emailAddress = emailAddress
        self.maxUnits = maxUnits
        self.standardRate = standardRate
        self.standardRateFormat = standardRateFormat
        self.overtimeRate = overtimeRate
        self.overtimeRateFormat = overtimeRateFormat
        self.costPerUse = costPerUse
        self.accrueAt = accrueAt
        self.workMinutes = workMinutes
        self.actualWorkMinutes = actualWorkMinutes
        self.remainingWorkMinutes = remainingWorkMinutes
        self.overtimeWorkMinutes = overtimeWorkMinutes
        self.cost = cost
        self.actualCost = actualCost
        self.remainingCost = remainingCost
        self.calendarUID = calendarUID
        self.notes = notes
        self.hyperlink = hyperlink
        self.extendedAttributes = extendedAttributes
    }
}

/// A timephased work or split-task segment attached to an assignment (`<TimephasedData>` in MSPDI XML).
public struct MPPTimephasedSegment: Sendable, Hashable, Codable {
    /// MSPDI TimephasedData `<Type>` (`1` = Assignment Remaining Work, `2` = Assignment Actual Work).
    public var type: Int
    /// Segment start wall-clock timestamp.
    public var start: MPPLocalDateTime
    /// Segment finish wall-clock timestamp.
    public var finish: MPPLocalDateTime
    /// MSPDI `<Unit>` code (`1` = minutes, `2` = hours, `3` = days, etc.).
    public var unit: Int
    /// Work amount for this segment in minutes (`0` during a split-task gap).
    public var valueMinutes: Double

    public init(
        type: Int = 1,
        start: MPPLocalDateTime,
        finish: MPPLocalDateTime,
        unit: Int = 2,
        valueMinutes: Double
    ) {
        self.type = type
        self.start = start
        self.finish = finish
        self.unit = unit
        self.valueMinutes = valueMinutes
    }
}

/// Assignment of a resource to a task.
public struct MPPAssignment: Sendable, Hashable, Codable {
    public static let nullResourceUID: Int32 = -65535

    public var uid: Int32?
    public var taskUID: Int32
    public var resourceUID: Int32

    /// Assignment allocation ratio (`1.0` = `100%`, `0.25` = `25%`).
    public var units: Double
    public var workMinutes: Double
    public var actualWorkMinutes: Double
    public var remainingWorkMinutes: Double?
    public var regularWorkMinutes: Double?

    public var start: MPPLocalDateTime?
    public var finish: MPPLocalDateTime?
    public var actualStart: MPPLocalDateTime?
    public var actualFinish: MPPLocalDateTime?
    public var stop: MPPLocalDateTime?
    public var resume: MPPLocalDateTime?

    /// Total cost in currency units (e.g. dollars).
    public var cost: Double
    public var actualCost: Double
    public var remainingCost: Double?
    public var percentWorkComplete: UInt16
    public var delayTenthsOfMinute: Int16
    public var costRateTable: UInt16

    public var notes: String?
    public var hyperlink: MPPHyperlink?
    public var baselines: [MPPBaseline]
    public var extendedAttributes: [MPPExtendedAttribute]
    /// Timephased work segments (e.g. split tasks and custom work contours).
    public var timephasedData: [MPPTimephasedSegment]

    public init(
        uid: Int32? = nil,
        taskUID: Int32,
        resourceUID: Int32 = MPPAssignment.nullResourceUID,
        units: Double = 1.0,
        workMinutes: Double = 0,
        actualWorkMinutes: Double = 0,
        remainingWorkMinutes: Double? = nil,
        regularWorkMinutes: Double? = nil,
        start: MPPLocalDateTime? = nil,
        finish: MPPLocalDateTime? = nil,
        actualStart: MPPLocalDateTime? = nil,
        actualFinish: MPPLocalDateTime? = nil,
        stop: MPPLocalDateTime? = nil,
        resume: MPPLocalDateTime? = nil,
        cost: Double = 0,
        actualCost: Double = 0,
        remainingCost: Double? = nil,
        percentWorkComplete: UInt16 = 0,
        delayTenthsOfMinute: Int16 = 0,
        costRateTable: UInt16 = 0,
        notes: String? = nil,
        hyperlink: MPPHyperlink? = nil,
        baselines: [MPPBaseline] = [],
        extendedAttributes: [MPPExtendedAttribute] = [],
        timephasedData: [MPPTimephasedSegment] = []
    ) {
        self.uid = uid
        self.taskUID = taskUID
        self.resourceUID = resourceUID
        self.units = units
        self.workMinutes = workMinutes
        self.actualWorkMinutes = actualWorkMinutes
        self.remainingWorkMinutes = remainingWorkMinutes
        self.regularWorkMinutes = regularWorkMinutes
        self.start = start
        self.finish = finish
        self.actualStart = actualStart
        self.actualFinish = actualFinish
        self.stop = stop
        self.resume = resume
        self.cost = cost
        self.actualCost = actualCost
        self.remainingCost = remainingCost
        self.percentWorkComplete = percentWorkComplete
        self.delayTenthsOfMinute = delayTenthsOfMinute
        self.costRateTable = costRateTable
        self.notes = notes
        self.hyperlink = hyperlink
        self.baselines = baselines
        self.extendedAttributes = extendedAttributes
        self.timephasedData = timephasedData
    }
}

/// Complete Microsoft Project schedule model.
public struct MPPProject: Sendable, Hashable, Codable {
    public var name: String
    public var title: String
    public var subject: String
    public var author: String
    public var company: String
    public var manager: String
    public var category: String
    public var keywords: String
    public var comments: String

    public var startDate: MPPLocalDateTime?
    public var finishDate: MPPLocalDateTime?
    public var statusDate: MPPLocalDateTime?
    public var scheduleFromStart: Bool
    public var calendarUID: Int32

    public var minutesPerDay: Int32
    public var minutesPerWeek: Int32
    public var daysPerMonth: Int16
    public var defaultDurationUnits: MPPDurationUnits
    public var defaultWorkUnits: UInt16
    public var defaultTaskType: MPPTaskType
    public var defaultStartTime: MPPTimeOfDay
    public var defaultFinishTime: MPPTimeOfDay
    public var defaultStandardRate: Double
    public var defaultOvertimeRate: Double

    public var currencyDigits: Int16
    public var currencySymbol: String
    public var currencyCode: String
    public var currencySymbolPosition: MPPCurrencySymbolPosition

    public var honorConstraints: Bool
    public var multipleCriticalPaths: Bool
    public var newTasksAreManual: Bool
    public var showProjectSummaryTask: Bool

    public var calendars: [MPPCalendar]
    public var tasks: [MPPTask]
    public var resources: [MPPResource]
    public var assignments: [MPPAssignment]
    /// Optional native Microsoft Project visual formatting & Timeline configuration.
    public var formatting: MPPFormatting?

    public init(
        name: String = "Project1.mpp",
        title: String = "",
        subject: String = "",
        author: String = "",
        company: String = "",
        manager: String = "",
        category: String = "",
        keywords: String = "",
        comments: String = "",
        startDate: MPPLocalDateTime? = nil,
        finishDate: MPPLocalDateTime? = nil,
        statusDate: MPPLocalDateTime? = nil,
        scheduleFromStart: Bool = true,
        calendarUID: Int32 = 1,
        minutesPerDay: Int32 = 480,
        minutesPerWeek: Int32 = 2400,
        daysPerMonth: Int16 = 20,
        defaultDurationUnits: MPPDurationUnits = .days,
        defaultWorkUnits: UInt16 = 2,
        defaultTaskType: MPPTaskType = .fixedUnits,
        defaultStartTime: MPPTimeOfDay = MPPTimeOfDay(hour: 8, minute: 0),
        defaultFinishTime: MPPTimeOfDay = MPPTimeOfDay(hour: 17, minute: 0),
        defaultStandardRate: Double = 0,
        defaultOvertimeRate: Double = 0,
        currencyDigits: Int16 = 2,
        currencySymbol: String = "$",
        currencyCode: String = "USD",
        currencySymbolPosition: MPPCurrencySymbolPosition = .before,
        honorConstraints: Bool = true,
        multipleCriticalPaths: Bool = false,
        newTasksAreManual: Bool = false,
        showProjectSummaryTask: Bool = false,
        calendars: [MPPCalendar] = [],
        tasks: [MPPTask] = [],
        resources: [MPPResource] = [],
        assignments: [MPPAssignment] = [],
        formatting: MPPFormatting? = nil
    ) {
        self.name = name
        self.title = title
        self.subject = subject
        self.author = author
        self.company = company
        self.manager = manager
        self.category = category
        self.keywords = keywords
        self.comments = comments
        self.startDate = startDate
        self.finishDate = finishDate
        self.statusDate = statusDate
        self.scheduleFromStart = scheduleFromStart
        self.calendarUID = calendarUID
        self.minutesPerDay = minutesPerDay
        self.minutesPerWeek = minutesPerWeek
        self.daysPerMonth = daysPerMonth
        self.defaultDurationUnits = defaultDurationUnits
        self.defaultWorkUnits = defaultWorkUnits
        self.defaultTaskType = defaultTaskType
        self.defaultStartTime = defaultStartTime
        self.defaultFinishTime = defaultFinishTime
        self.defaultStandardRate = defaultStandardRate
        self.defaultOvertimeRate = defaultOvertimeRate
        self.currencyDigits = currencyDigits
        self.currencySymbol = currencySymbol
        self.currencyCode = currencyCode
        self.currencySymbolPosition = currencySymbolPosition
        self.honorConstraints = honorConstraints
        self.multipleCriticalPaths = multipleCriticalPaths
        self.newTasksAreManual = newTasksAreManual
        self.showProjectSummaryTask = showProjectSummaryTask
        self.calendars = calendars
        self.tasks = tasks
        self.resources = resources
        self.assignments = assignments
        self.formatting = formatting
    }
}
