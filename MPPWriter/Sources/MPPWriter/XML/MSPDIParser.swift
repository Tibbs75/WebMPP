import Foundation

/// Streaming parser for standard Microsoft Project MSPDI XML (`http://schemas.microsoft.com/project`).
public enum MSPDIParser {
    public static func parse(data: Data) throws -> MPPProject {
        guard !data.isEmpty else {
            throw MPPWriterError.emptyXMLInput
        }
        let delegate = MSPDIXMLDelegate()
        do {
            try MiniXMLParser.parse(
                data: data,
                onStartElement: { name, attrs in
                    delegate.didStartElement(name, attributes: attrs)
                },
                onCharacters: { text in
                    delegate.foundCharacters(text)
                },
                onEndElement: { name in
                    delegate.didEndElement(name)
                }
            )
        } catch let err as MiniXMLParser.ParseError {
            throw MPPWriterError.invalidXML("Line \(err.line), column \(err.column): \(err.message)")
        }
        if let err = delegate.validationError {
            throw err
        }
        guard delegate.sawProjectRoot else {
            throw MPPWriterError.missingProjectRootElement
        }
        return delegate.project
    }

    public static func parse(string: String) throws -> MPPProject {
        guard let data = string.data(using: .utf8) else {
            throw MPPWriterError.invalidXML("Unable to UTF-8 encode XML string")
        }
        return try parse(data: data)
    }

    public static func parse(url: URL) throws -> MPPProject {
        let data = try Data(contentsOf: url)
        return try parse(data: data)
    }
}

// MARK: - Internal Streaming XML Delegate

private final class MSPDIXMLDelegate {
    var project = MPPProject()
    var sawProjectRoot = false
    var validationError: MPPWriterError?

    var elementStack: [String] = []
    private var textBuffer: String = ""

    private var curCalendar: MPPCalendar?
    private var curWeekDay: MPPWeekDay?
    private var curShiftFrom: MPPTimeOfDay?
    private var curShiftTo: MPPTimeOfDay?
    private var inWorkingTime = false
    private var curException: MPPCalendarException?

    private var curTask: MPPTask?
    private var curTaskHlText: String?
    private var curTaskHlAddr: String?
    private var curTaskHlSub: String?
    private var curPred: MPPPredecessorLink?
    private var curBaseline: MPPBaseline?
    private var curExtAttr: MPPExtendedAttribute?

    private var curResource: MPPResource?
    private var curRscIsCostFlag = false
    private var curRscHlText: String?
    private var curRscHlAddr: String?
    private var curRscHlSub: String?

    private var curAssignment: MPPAssignment?
    private var curAssnHlText: String?
    private var curAssnHlAddr: String?
    private var curAssnHlSub: String?

    private var inTimephasedData = false
    private var tpOwnerIsAssignment = false
    private var curTpType: Int = 1
    private var curTpStart: MPPLocalDateTime?
    private var curTpFinish: MPPLocalDateTime?
    private var curTpUnit: Int = 2
    private var curTpValueMinutes: Double = 0

    private static func stripPrefix(_ name: String) -> String {
        if let colon = name.firstIndex(of: ":") {
            return String(name[name.index(after: colon)...])
        }
        return name
    }

    private static func parseDouble(_ s: String) -> Double? {
        let normalized = s.replacingOccurrences(of: ",", with: ".")
        return Double(normalized)
    }

    private static func parseBool(_ s: String) -> Bool {
        let lower = s.lowercased()
        return lower == "1" || lower == "true"
    }

    func didStartElement(_ elementName: String, attributes attributeDict: [String: String] = [:]) {
        let local = Self.stripPrefix(elementName)
        let parent = elementStack.last ?? ""
        elementStack.append(local)
        textBuffer.removeAll(keepingCapacity: true)

        if local == "Project" && elementStack.count == 1 {
            sawProjectRoot = true
            return
        }

        if local == "Calendar" && parent == "Calendars" {
            curCalendar = MPPCalendar()
        } else if local == "WeekDay" && parent == "WeekDays" && curCalendar != nil
                    && elementStack.count >= 3 && elementStack[elementStack.count - 3] == "Calendar" {
            curWeekDay = MPPWeekDay(dayType: 0, isWorking: false, shifts: [])
        } else if local == "WorkingTime" && parent == "WorkingTimes" && (curWeekDay != nil || curException != nil) {
            inWorkingTime = true
            curShiftFrom = nil
            curShiftTo = nil
        } else if local == "Exception" && parent == "Exceptions" && curCalendar != nil {
            curException = MPPCalendarException(fromDate: MPPLocalDateTime(year: 2026, month: 1, day: 1))
        } else if local == "Task" && parent == "Tasks" {
            curTask = MPPTask()
            curTaskHlText = nil; curTaskHlAddr = nil; curTaskHlSub = nil
        } else if local == "PredecessorLink" && curTask != nil && parent == "Task" {
            curPred = MPPPredecessorLink(predecessorUID: 0)
        } else if local == "Baseline" && ((curTask != nil && parent == "Task") || (curAssignment != nil && parent == "Assignment")) {
            curBaseline = MPPBaseline(number: 0)
        } else if local == "TimephasedData" && (curAssignment != nil || curBaseline != nil || curTask != nil) {
            inTimephasedData = true
            tpOwnerIsAssignment = (curAssignment != nil && parent == "Assignment")
            curTpType = 1
            curTpStart = nil
            curTpFinish = nil
            curTpUnit = 2
            curTpValueMinutes = 0
        } else if local == "ExtendedAttribute" && ((curTask != nil && parent == "Task") || (curResource != nil && parent == "Resource") || (curAssignment != nil && parent == "Assignment")) {
            curExtAttr = MPPExtendedAttribute(fieldID: 0, value: "")
        } else if local == "Resource" && parent == "Resources" {
            curResource = MPPResource()
            curRscIsCostFlag = false
            curRscHlText = nil; curRscHlAddr = nil; curRscHlSub = nil
        } else if local == "Assignment" && parent == "Assignments" {
            curAssignment = MPPAssignment(taskUID: 0, resourceUID: MPPAssignment.nullResourceUID)
            curAssnHlText = nil; curAssnHlAddr = nil; curAssnHlSub = nil
        }
    }

    func foundCharacters(_ string: String) {
        textBuffer.append(string)
    }

    func didEndElement(_ elementName: String) {
        let local = Self.stripPrefix(elementName)
        let depth = elementStack.count
        let parent = depth >= 2 ? elementStack[depth - 2] : ""
        let val = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

        if depth == 2 && parent == "Project" {
            handleProjectProperty(local, val)
        } else if inWorkingTime {
            if local == "FromTime" {
                curShiftFrom = MPPTimeOfDay.parse(val)
            } else if local == "ToTime" {
                curShiftTo = MPPTimeOfDay.parse(val)
            } else if local == "WorkingTime" {
                if let f = curShiftFrom, let t = curShiftTo {
                    let shift = MPPTimeShift(from: f, to: t)
                    if curException != nil {
                        curException?.shifts.append(shift)
                        curException?.isWorking = true
                    } else if curWeekDay != nil {
                        curWeekDay?.shifts.append(shift)
                    }
                }
                inWorkingTime = false
            }
        } else if curException != nil {
            switch local {
            case "Name": curException?.name = val
            case "FromDate":
                if let dt = MPPLocalDateTime.parse(val) {
                    curException?.fromDate = dt
                    if curException?.toDate == MPPLocalDateTime(year: 2026, month: 1, day: 1) {
                        curException?.toDate = dt
                    }
                }
            case "ToDate":
                if let dt = MPPLocalDateTime.parse(val) { curException?.toDate = dt }
            case "DayWorking":
                curException?.isWorking = Self.parseBool(val)
            case "Exception":
                if let exc = curException { curCalendar?.exceptions.append(exc) }
                curException = nil
            default: break
            }
        } else if curWeekDay != nil {
            switch local {
            case "DayType": curWeekDay?.dayType = Int(val) ?? 0
            case "DayWorking": curWeekDay?.isWorking = Self.parseBool(val)
            case "WeekDay":
                if let wd = curWeekDay, (1...7).contains(wd.dayType) {
                    curCalendar?.weekDays.append(wd)
                }
                curWeekDay = nil
            default: break
            }
        } else if curCalendar != nil {
            switch local {
            case "UID": if let v = Int32(val) { curCalendar?.uid = v }
            case "Name": curCalendar?.name = val
            case "IsBaseCalendar": curCalendar?.isBaseCalendar = Self.parseBool(val)
            case "BaseCalendarUID": if let v = Int32(val) { curCalendar?.baseCalendarUID = v }
            case "Calendar" where parent == "Calendars":
                if let c = curCalendar { project.calendars.append(c) }
                curCalendar = nil
            default: break
            }
        } else if curPred != nil {
            switch local {
            case "PredecessorUID": if let v = Int32(val) { curPred?.predecessorUID = v }
            case "Type":
                if let v = UInt16(val), let rt = MPPRelationType(rawValue: v) { curPred?.type = rt }
            case "LinkLag": if let v = Int32(val) { curPred?.linkLagTenthsOfMinute = v }
            case "LagFormat": if let v = Int(val) { curPred?.lagFormat = MPPDurationUnits(mspdiCode: v) }
            case "PredecessorLink":
                if let p = curPred { curTask?.predecessors.append(p) }
                curPred = nil
            default: break
            }
        } else if inTimephasedData {
            switch local {
            case "Type": if let v = Int(val) { curTpType = v }
            case "Start": curTpStart = MPPLocalDateTime.parse(val)
            case "Finish": curTpFinish = MPPLocalDateTime.parse(val)
            case "Unit": if let v = Int(val) { curTpUnit = v }
            case "Value":
                if val.isEmpty {
                    curTpValueMinutes = 0
                } else if let m = ISODurationParser.parseMinutes(val) {
                    curTpValueMinutes = m
                } else if let d = Self.parseDouble(val) {
                    curTpValueMinutes = d
                }
            case "TimephasedData":
                if tpOwnerIsAssignment, let s = curTpStart, let f = curTpFinish {
                    curAssignment?.timephasedData.append(MPPTimephasedSegment(
                        type: curTpType,
                        start: s,
                        finish: f,
                        unit: curTpUnit,
                        valueMinutes: curTpValueMinutes
                    ))
                }
                inTimephasedData = false
                tpOwnerIsAssignment = false
            default: break
            }
        } else if curBaseline != nil {
            if parent == "Baseline" {
                switch local {
                case "Number": curBaseline?.number = Int(val) ?? 0
                case "Start": curBaseline?.start = MPPLocalDateTime.parse(val)
                case "Finish": curBaseline?.finish = MPPLocalDateTime.parse(val)
                case "Duration": curBaseline?.durationMinutes = ISODurationParser.parseMinutes(val)
                case "Work": curBaseline?.workMinutes = ISODurationParser.parseMinutes(val)
                case "Cost": if let v = Self.parseDouble(val) { curBaseline?.cost = v / 100.0 }
                default: break
                }
            } else if local == "Baseline" {
                if let b = curBaseline {
                    if curTask != nil { curTask?.baselines.append(b) }
                    else if curAssignment != nil { curAssignment?.baselines.append(b) }
                }
                curBaseline = nil
            }
        } else if curExtAttr != nil {
            switch local {
            case "FieldID":
                if let u = UInt32(val) { curExtAttr?.fieldID = Int32(bitPattern: u) }
                else if let s = Int32(val) { curExtAttr?.fieldID = s }
            case "Value": curExtAttr?.value = val
            case "DurationFormat": if let v = Int(val) { curExtAttr?.durationFormat = MPPDurationUnits(mspdiCode: v) }
            case "ExtendedAttribute":
                if let ea = curExtAttr, ea.fieldID != 0 {
                    if curTask != nil { curTask?.extendedAttributes.append(ea) }
                    else if curResource != nil { curResource?.extendedAttributes.append(ea) }
                    else if curAssignment != nil { curAssignment?.extendedAttributes.append(ea) }
                }
                curExtAttr = nil
            default: break
            }
        } else if curTask != nil {
            if parent == "Task" {
                handleTaskProperty(local, val)
            } else if local == "Task" && parent == "Tasks" {
                if var t = curTask {
                    if curTaskHlText != nil || curTaskHlAddr != nil || curTaskHlSub != nil {
                        t.hyperlink = MPPHyperlink(
                            displayText: curTaskHlText ?? "",
                            address: curTaskHlAddr ?? "",
                            subAddress: curTaskHlSub ?? ""
                        )
                    }
                    project.tasks.append(t)
                }
                curTask = nil
            }
        } else if curResource != nil {
            if parent == "Resource" {
                handleResourceProperty(local, val)
            } else if local == "Resource" && parent == "Resources" {
                if var r = curResource {
                    if r.type == .material && curRscIsCostFlag { r.type = .cost }
                    if curRscHlText != nil || curRscHlAddr != nil || curRscHlSub != nil {
                        r.hyperlink = MPPHyperlink(
                            displayText: curRscHlText ?? "",
                            address: curRscHlAddr ?? "",
                            subAddress: curRscHlSub ?? ""
                        )
                    }
                    project.resources.append(r)
                }
                curResource = nil
            }
        } else if curAssignment != nil {
            if parent == "Assignment" {
                handleAssignmentProperty(local, val)
            } else if local == "Assignment" && parent == "Assignments" {
                if var a = curAssignment {
                    if curAssnHlText != nil || curAssnHlAddr != nil || curAssnHlSub != nil {
                        a.hyperlink = MPPHyperlink(
                            displayText: curAssnHlText ?? "",
                            address: curAssnHlAddr ?? "",
                            subAddress: curAssnHlSub ?? ""
                        )
                    }
                    project.assignments.append(a)
                }
                curAssignment = nil
            }
        }

        if !elementStack.isEmpty {
            elementStack.removeLast()
        }
        textBuffer.removeAll(keepingCapacity: true)
    }

    private func handleProjectProperty(_ local: String, _ val: String) {
        switch local {
        case "Name": project.name = val
        case "Title": project.title = val
        case "Subject": project.subject = val
        case "Author": project.author = val
        case "Company": project.company = val
        case "Manager": project.manager = val
        case "Category": project.category = val
        case "Keywords": project.keywords = val
        case "Comments": project.comments = val
        case "StartDate": project.startDate = MPPLocalDateTime.parse(val)
        case "FinishDate": project.finishDate = MPPLocalDateTime.parse(val)
        case "StatusDate": project.statusDate = MPPLocalDateTime.parse(val)
        case "ScheduleFromStart": project.scheduleFromStart = (val != "0" && val.lowercased() != "false")
        case "CalendarUID": if let v = Int32(val) { project.calendarUID = v }
        case "MinutesPerDay": if let v = Int32(val), v > 0 { project.minutesPerDay = v }
        case "MinutesPerWeek": if let v = Int32(val), v > 0 { project.minutesPerWeek = v }
        case "DaysPerMonth": if let v = Int16(val), v > 0 { project.daysPerMonth = v }
        case "DurationFormat": if let v = Int(val) { project.defaultDurationUnits = MPPDurationUnits(mspdiCode: v) }
        case "WorkFormat": if let v = UInt16(val) { project.defaultWorkUnits = v }
        case "DefaultTaskType":
            if let v = UInt16(val), let tt = MPPTaskType(rawValue: v) { project.defaultTaskType = tt }
        case "DefaultStartTime": if let t = MPPTimeOfDay.parse(val) { project.defaultStartTime = t }
        case "DefaultFinishTime": if let t = MPPTimeOfDay.parse(val) { project.defaultFinishTime = t }
        case "DefaultStandardRate": if let v = Self.parseDouble(val) { project.defaultStandardRate = v }
        case "DefaultOvertimeRate": if let v = Self.parseDouble(val) { project.defaultOvertimeRate = v }
        case "CurrencyDigits": if let v = Int16(val) { project.currencyDigits = v }
        case "CurrencySymbol": project.currencySymbol = val
        case "CurrencyCode": project.currencyCode = val
        case "CurrencySymbolPosition":
            if let v = UInt16(val), let pos = MPPCurrencySymbolPosition(rawValue: v) {
                project.currencySymbolPosition = pos
            }
        case "HonorConstraints": project.honorConstraints = (val != "0" && val.lowercased() != "false")
        case "MultipleCriticalPaths": project.multipleCriticalPaths = Self.parseBool(val)
        case "NewTasksAreManual": project.newTasksAreManual = Self.parseBool(val)
        case "ShowProjectSummaryTask": project.showProjectSummaryTask = Self.parseBool(val)
        default: break
        }
    }

    private func handleTaskProperty(_ local: String, _ val: String) {
        switch local {
        case "UID": curTask?.uid = Int32(val)
        case "ID": curTask?.id = Int32(val)
        case "Name": curTask?.name = val
        case "Active": curTask?.isActive = (val != "0" && val.lowercased() != "false")
        case "Manual": curTask?.isManual = Self.parseBool(val)
        case "Type":
            if let v = UInt16(val), let tt = MPPTaskType(rawValue: v) { curTask?.type = tt }
        case "IsNull": curTask?.isNull = Self.parseBool(val)
        case "WBS": curTask?.wbs = val
        case "OutlineLevel": if let v = Int16(val) { curTask?.outlineLevel = v }
        case "Priority": if let v = UInt16(val) { curTask?.priority = v }
        case "Start": curTask?.start = MPPLocalDateTime.parse(val)
        case "Finish": curTask?.finish = MPPLocalDateTime.parse(val)
        case "ManualStart": curTask?.manualStart = MPPLocalDateTime.parse(val)
        case "ManualFinish": curTask?.manualFinish = MPPLocalDateTime.parse(val)
        case "Duration": curTask?.durationMinutes = ISODurationParser.parseMinutes(val)
        case "DurationFormat":
            if let v = Int(val) {
                curTask?.durationFormat = MPPDurationUnits(mspdiCode: v)
                if (v & 0x20) != 0 { curTask?.isEstimated = true }
            }
        case "Estimated": curTask?.isEstimated = Self.parseBool(val)
        case "Work": if let m = ISODurationParser.parseMinutes(val) { curTask?.workMinutes = m }
        case "ActualStart": curTask?.actualStart = MPPLocalDateTime.parse(val)
        case "ActualFinish": curTask?.actualFinish = MPPLocalDateTime.parse(val)
        case "Stop": curTask?.stop = MPPLocalDateTime.parse(val)
        case "Resume": curTask?.resume = MPPLocalDateTime.parse(val)
        case "ActualDuration": curTask?.actualDurationMinutes = ISODurationParser.parseMinutes(val)
        case "ActualWork": if let m = ISODurationParser.parseMinutes(val) { curTask?.actualWorkMinutes = m }
        case "RemainingDuration": curTask?.remainingDurationMinutes = ISODurationParser.parseMinutes(val)
        case "RemainingWork": curTask?.remainingWorkMinutes = ISODurationParser.parseMinutes(val)
        case "EarlyStart": curTask?.earlyStart = MPPLocalDateTime.parse(val)
        case "EarlyFinish": curTask?.earlyFinish = MPPLocalDateTime.parse(val)
        case "LateStart": curTask?.lateStart = MPPLocalDateTime.parse(val)
        case "LateFinish": curTask?.lateFinish = MPPLocalDateTime.parse(val)
        case "PercentComplete":
            if let d = Self.parseDouble(val) { curTask?.percentComplete = UInt16(clamping: Int(d.rounded())) }
        case "PercentWorkComplete":
            if let d = Self.parseDouble(val) { curTask?.percentWorkComplete = UInt16(clamping: Int(d.rounded())) }
        case "Cost": if let d = Self.parseDouble(val) { curTask?.cost = d / 100.0 }
        case "FixedCost": if let d = Self.parseDouble(val) { curTask?.fixedCost = d / 100.0 }
        case "FixedCostAccrual":
            if let v = UInt16(val), let a = MPPAccrueType(rawValue: v) { curTask?.fixedCostAccrual = a }
        case "ActualCost": if let d = Self.parseDouble(val) { curTask?.actualCost = d / 100.0 }
        case "RemainingCost": if let d = Self.parseDouble(val) { curTask?.remainingCost = d / 100.0 }
        case "Milestone": curTask?.isMilestone = Self.parseBool(val)
        case "Summary": curTask?.isSummary = Self.parseBool(val)
        case "Rollup": curTask?.isRollup = Self.parseBool(val)
        case "EffortDriven": curTask?.isEffortDriven = Self.parseBool(val)
        case "HideBar": curTask?.hideBar = Self.parseBool(val)
        case "IgnoreResourceCalendar": curTask?.ignoreResourceCalendar = Self.parseBool(val)
        case "ConstraintType":
            if let v = UInt16(val), let ct = MPPConstraintType(rawValue: v) { curTask?.constraintType = ct }
        case "ConstraintDate": curTask?.constraintDate = MPPLocalDateTime.parse(val)
        case "Deadline": curTask?.deadline = MPPLocalDateTime.parse(val)
        case "CalendarUID": if let v = Int32(val) { curTask?.calendarUID = v }
        case "Contact": curTask?.contact = val
        case "Notes": if !val.isEmpty { curTask?.notes = textBuffer }
        case "Hyperlink": if !val.isEmpty { curTaskHlText = val }
        case "HyperlinkAddress": if !val.isEmpty { curTaskHlAddr = val }
        case "HyperlinkSubAddress": if !val.isEmpty { curTaskHlSub = val }
        default: break
        }
    }

    private func handleResourceProperty(_ local: String, _ val: String) {
        switch local {
        case "UID": curResource?.uid = Int32(val)
        case "ID": curResource?.id = Int32(val)
        case "Name": curResource?.name = val
        case "Type":
            if let v = Int(val), let rt = MPPResourceType(rawValue: v) { curResource?.type = rt }
        case "IsCostResource": curRscIsCostFlag = Self.parseBool(val)
        case "IsNull": curResource?.isNull = Self.parseBool(val)
        case "Initials": curResource?.initials = val
        case "Group": curResource?.group = val
        case "Code": curResource?.code = val
        case "MaterialLabel": curResource?.materialLabel = val
        case "EmailAddress": curResource?.emailAddress = val
        case "MaxUnits": if let d = Self.parseDouble(val) { curResource?.maxUnits = d }
        case "StandardRate": if let d = Self.parseDouble(val) { curResource?.standardRate = d }
        case "StandardRateFormat": if let v = UInt16(val) { curResource?.standardRateFormat = v }
        case "OvertimeRate": if let d = Self.parseDouble(val) { curResource?.overtimeRate = d }
        case "OvertimeRateFormat": if let v = UInt16(val) { curResource?.overtimeRateFormat = v }
        case "CostPerUse": if let d = Self.parseDouble(val) { curResource?.costPerUse = d / 100.0 }
        case "AccrueAt":
            if let v = UInt16(val), let a = MPPAccrueType(rawValue: v) { curResource?.accrueAt = a }
        case "Work": if let m = ISODurationParser.parseMinutes(val) { curResource?.workMinutes = m }
        case "ActualWork": if let m = ISODurationParser.parseMinutes(val) { curResource?.actualWorkMinutes = m }
        case "RemainingWork": curResource?.remainingWorkMinutes = ISODurationParser.parseMinutes(val)
        case "OvertimeWork": if let m = ISODurationParser.parseMinutes(val) { curResource?.overtimeWorkMinutes = m }
        case "Cost": if let d = Self.parseDouble(val) { curResource?.cost = d / 100.0 }
        case "ActualCost": if let d = Self.parseDouble(val) { curResource?.actualCost = d / 100.0 }
        case "RemainingCost": if let d = Self.parseDouble(val) { curResource?.remainingCost = d / 100.0 }
        case "CalendarUID": if let v = Int32(val) { curResource?.calendarUID = v }
        case "Notes": if !val.isEmpty { curResource?.notes = textBuffer }
        case "Hyperlink": if !val.isEmpty { curRscHlText = val }
        case "HyperlinkAddress": if !val.isEmpty { curRscHlAddr = val }
        case "HyperlinkSubAddress": if !val.isEmpty { curRscHlSub = val }
        default: break
        }
    }

    private func handleAssignmentProperty(_ local: String, _ val: String) {
        switch local {
        case "UID": curAssignment?.uid = Int32(val)
        case "TaskUID": if let v = Int32(val) { curAssignment?.taskUID = v }
        case "ResourceUID": if let v = Int32(val) { curAssignment?.resourceUID = v }
        case "Units": if let d = Self.parseDouble(val) { curAssignment?.units = d }
        case "Work": if let m = ISODurationParser.parseMinutes(val) { curAssignment?.workMinutes = m }
        case "ActualWork": if let m = ISODurationParser.parseMinutes(val) { curAssignment?.actualWorkMinutes = m }
        case "RemainingWork": curAssignment?.remainingWorkMinutes = ISODurationParser.parseMinutes(val)
        case "RegularWork": curAssignment?.regularWorkMinutes = ISODurationParser.parseMinutes(val)
        case "Start": curAssignment?.start = MPPLocalDateTime.parse(val)
        case "Finish": curAssignment?.finish = MPPLocalDateTime.parse(val)
        case "ActualStart": curAssignment?.actualStart = MPPLocalDateTime.parse(val)
        case "ActualFinish": curAssignment?.actualFinish = MPPLocalDateTime.parse(val)
        case "Stop": curAssignment?.stop = MPPLocalDateTime.parse(val)
        case "Resume": curAssignment?.resume = MPPLocalDateTime.parse(val)
        case "Cost": if let d = Self.parseDouble(val) { curAssignment?.cost = d / 100.0 }
        case "ActualCost": if let d = Self.parseDouble(val) { curAssignment?.actualCost = d / 100.0 }
        case "RemainingCost": if let d = Self.parseDouble(val) { curAssignment?.remainingCost = d / 100.0 }
        case "PercentWorkComplete":
            if let d = Self.parseDouble(val) { curAssignment?.percentWorkComplete = UInt16(clamping: Int(d.rounded())) }
        case "Delay": if let v = Int32(val) { curAssignment?.delayTenthsOfMinute = Int16(clamping: v) }
        case "CostRateTable": if let v = UInt16(val) { curAssignment?.costRateTable = v }
        case "Notes": if !val.isEmpty { curAssignment?.notes = textBuffer }
        case "Hyperlink": if !val.isEmpty { curAssnHlText = val }
        case "HyperlinkAddress": if !val.isEmpty { curAssnHlAddr = val }
        case "HyperlinkSubAddress": if !val.isEmpty { curAssnHlSub = val }
        default: break
        }
    }
}
