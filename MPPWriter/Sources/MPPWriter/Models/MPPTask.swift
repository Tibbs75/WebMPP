#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Predecessor dependency link attached to a successor task.
public struct MPPPredecessorLink: Sendable, Hashable, Codable {
    public var predecessorUID: Int32
    public var type: MPPRelationType
    /// Link lag in tenths of a minute (e.g. `4800` = +1 working day at 480 mins/day, `-2400` = -0.5 days).
    public var linkLagTenthsOfMinute: Int32
    public var lagFormat: MPPDurationUnits

    public init(
        predecessorUID: Int32,
        type: MPPRelationType = .finishToStart,
        linkLagTenthsOfMinute: Int32 = 0,
        lagFormat: MPPDurationUnits = .days
    ) {
        self.predecessorUID = predecessorUID
        self.type = type
        self.linkLagTenthsOfMinute = linkLagTenthsOfMinute
        self.lagFormat = lagFormat
    }
}

/// Baseline snapshot (`0` = Baseline, `1`...`10` = Baseline 1...10).
public struct MPPBaseline: Sendable, Hashable, Codable {
    public var number: Int
    public var start: MPPLocalDateTime?
    public var finish: MPPLocalDateTime?
    public var durationMinutes: Double?
    public var workMinutes: Double?
    /// Baseline cost in currency units (e.g. dollars).
    public var cost: Double?

    public init(
        number: Int = 0,
        start: MPPLocalDateTime? = nil,
        finish: MPPLocalDateTime? = nil,
        durationMinutes: Double? = nil,
        workMinutes: Double? = nil,
        cost: Double? = nil
    ) {
        self.number = number
        self.start = start
        self.finish = finish
        self.durationMinutes = durationMinutes
        self.workMinutes = workMinutes
        self.cost = cost
    }
}

/// Custom field value (`Text1..30`, `Number1..20`, `Cost1..10`, `Date1..10`, `Start1..10`, `Finish1..10`, `Duration1..10`, `Flag1..20`).
public struct MPPExtendedAttribute: Sendable, Hashable, Codable {
    /// Microsoft Project 32-bit field ID (e.g. `188743731` / `0x0B400033` for Task `Text1`).
    public var fieldID: Int32
    public var value: String
    public var durationFormat: MPPDurationUnits

    public init(fieldID: Int32, value: String, durationFormat: MPPDurationUnits = .days) {
        self.fieldID = fieldID
        self.value = value
        self.durationFormat = durationFormat
    }
}

/// Hyperlink metadata attached to a task, resource, or assignment.
public struct MPPHyperlink: Sendable, Hashable, Codable {
    public var displayText: String
    public var address: String
    public var subAddress: String
    public var screenTip: String

    public init(displayText: String = "", address: String, subAddress: String = "", screenTip: String = "") {
        self.displayText = displayText
        self.address = address
        self.subAddress = subAddress
        self.screenTip = screenTip
    }
}

/// A Microsoft Project task (summary task, work task, milestone, or blank/null row).
public struct MPPTask: Sendable, Hashable, Codable {
    public var uid: Int32?
    public var id: Int32?
    public var name: String?
    public var isActive: Bool
    /// `true` = Manually Scheduled, `false` = Auto Scheduled.
    public var isManual: Bool
    public var type: MPPTaskType
    public var isNull: Bool

    public var wbs: String?
    public var outlineLevel: Int16
    public var priority: UInt16

    public var start: MPPLocalDateTime?
    public var finish: MPPLocalDateTime?
    public var manualStart: MPPLocalDateTime?
    public var manualFinish: MPPLocalDateTime?

    /// Scheduled duration in minutes (`480` = 1 standard 8-hour day).
    public var durationMinutes: Double?
    public var durationFormat: MPPDurationUnits
    public var isEstimated: Bool

    public var workMinutes: Double
    public var actualStart: MPPLocalDateTime?
    public var actualFinish: MPPLocalDateTime?
    public var stop: MPPLocalDateTime?
    public var resume: MPPLocalDateTime?
    public var actualDurationMinutes: Double?
    public var actualWorkMinutes: Double
    public var remainingDurationMinutes: Double?
    public var remainingWorkMinutes: Double?

    public var earlyStart: MPPLocalDateTime?
    public var earlyFinish: MPPLocalDateTime?
    public var lateStart: MPPLocalDateTime?
    public var lateFinish: MPPLocalDateTime?

    public var percentComplete: UInt16
    public var percentWorkComplete: UInt16

    /// Total cost in currency units (e.g. dollars).
    public var cost: Double
    /// Fixed cost in currency units (e.g. dollars).
    public var fixedCost: Double
    public var fixedCostAccrual: MPPAccrueType
    public var actualCost: Double
    public var remainingCost: Double?

    public var isMilestone: Bool
    public var isSummary: Bool
    public var isRollup: Bool
    public var isEffortDriven: Bool
    public var hideBar: Bool
    public var ignoreResourceCalendar: Bool

    public var constraintType: MPPConstraintType
    public var constraintDate: MPPLocalDateTime?
    public var deadline: MPPLocalDateTime?
    public var calendarUID: Int32

    public var contact: String?
    public var notes: String?
    public var hyperlink: MPPHyperlink?

    public var predecessors: [MPPPredecessorLink]
    public var baselines: [MPPBaseline]
    public var extendedAttributes: [MPPExtendedAttribute]

    public init(
        uid: Int32? = nil,
        id: Int32? = nil,
        name: String? = nil,
        isActive: Bool = true,
        isManual: Bool = false,
        type: MPPTaskType = .fixedUnits,
        isNull: Bool = false,
        wbs: String? = nil,
        outlineLevel: Int16 = 1,
        priority: UInt16 = 500,
        start: MPPLocalDateTime? = nil,
        finish: MPPLocalDateTime? = nil,
        manualStart: MPPLocalDateTime? = nil,
        manualFinish: MPPLocalDateTime? = nil,
        durationMinutes: Double? = nil,
        durationFormat: MPPDurationUnits = .days,
        isEstimated: Bool = false,
        workMinutes: Double = 0,
        actualStart: MPPLocalDateTime? = nil,
        actualFinish: MPPLocalDateTime? = nil,
        stop: MPPLocalDateTime? = nil,
        resume: MPPLocalDateTime? = nil,
        actualDurationMinutes: Double? = nil,
        actualWorkMinutes: Double = 0,
        remainingDurationMinutes: Double? = nil,
        remainingWorkMinutes: Double? = nil,
        earlyStart: MPPLocalDateTime? = nil,
        earlyFinish: MPPLocalDateTime? = nil,
        lateStart: MPPLocalDateTime? = nil,
        lateFinish: MPPLocalDateTime? = nil,
        percentComplete: UInt16 = 0,
        percentWorkComplete: UInt16 = 0,
        cost: Double = 0,
        fixedCost: Double = 0,
        fixedCostAccrual: MPPAccrueType = .prorated,
        actualCost: Double = 0,
        remainingCost: Double? = nil,
        isMilestone: Bool = false,
        isSummary: Bool = false,
        isRollup: Bool = false,
        isEffortDriven: Bool = false,
        hideBar: Bool = false,
        ignoreResourceCalendar: Bool = false,
        constraintType: MPPConstraintType = .asSoonAsPossible,
        constraintDate: MPPLocalDateTime? = nil,
        deadline: MPPLocalDateTime? = nil,
        calendarUID: Int32 = -1,
        contact: String? = nil,
        notes: String? = nil,
        hyperlink: MPPHyperlink? = nil,
        predecessors: [MPPPredecessorLink] = [],
        baselines: [MPPBaseline] = [],
        extendedAttributes: [MPPExtendedAttribute] = []
    ) {
        self.uid = uid
        self.id = id
        self.name = name
        self.isActive = isActive
        self.isManual = isManual
        self.type = type
        self.isNull = isNull
        self.wbs = wbs
        self.outlineLevel = outlineLevel
        self.priority = priority
        self.start = start
        self.finish = finish
        self.manualStart = manualStart
        self.manualFinish = manualFinish
        self.durationMinutes = durationMinutes
        self.durationFormat = durationFormat
        self.isEstimated = isEstimated
        self.workMinutes = workMinutes
        self.actualStart = actualStart
        self.actualFinish = actualFinish
        self.stop = stop
        self.resume = resume
        self.actualDurationMinutes = actualDurationMinutes
        self.actualWorkMinutes = actualWorkMinutes
        self.remainingDurationMinutes = remainingDurationMinutes
        self.remainingWorkMinutes = remainingWorkMinutes
        self.earlyStart = earlyStart
        self.earlyFinish = earlyFinish
        self.lateStart = lateStart
        self.lateFinish = lateFinish
        self.percentComplete = percentComplete
        self.percentWorkComplete = percentWorkComplete
        self.cost = cost
        self.fixedCost = fixedCost
        self.fixedCostAccrual = fixedCostAccrual
        self.actualCost = actualCost
        self.remainingCost = remainingCost
        self.isMilestone = isMilestone
        self.isSummary = isSummary
        self.isRollup = isRollup
        self.isEffortDriven = isEffortDriven
        self.hideBar = hideBar
        self.ignoreResourceCalendar = ignoreResourceCalendar
        self.constraintType = constraintType
        self.constraintDate = constraintDate
        self.deadline = deadline
        self.calendarUID = calendarUID
        self.contact = contact
        self.notes = notes
        self.hyperlink = hyperlink
        self.predecessors = predecessors
        self.baselines = baselines
        self.extendedAttributes = extendedAttributes
    }
}
