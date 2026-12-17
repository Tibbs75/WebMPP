#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Serializes an `MPPProject` into a Project 2010–2024+ (`ApplicationVersion = 14`) `.mpp` Compound File Binary container.
internal enum MPP14Serializer {
    private static let magicMeta: UInt32 = 0xFADF_ADBA

    internal struct GUIDGenerator {
        var deterministic: Bool
        var counter: UInt64 = 1

        mutating func next() -> Data {
            if !deterministic {
                return BinaryWriter.encodeGUID(UUID())
            }
            var w = BinaryWriter(capacity: 16)
            w.appendUInt64LE(0x4D50_5057_5249_5445) // "MPPWRITE"
            w.appendUInt64LE(counter)
            counter &+= 1
            return w.data
        }
    }

    internal struct PropsEntry {
        var fullKey: Int32
        var flag: UInt32
        var data: Data

        init(key: Int, flag: UInt32 = 0, data: Data) {
            self.fullKey = Int32(truncatingIfNeeded: key)
            self.flag = flag
            self.data = data
        }
    }

    internal struct VarEntry {
        var uid: Int32
        var fieldID: UInt16
        var data: Data
    }

    internal struct NormalizedTask {
        var task: MPPTask
        var uid: Int32
        var id: Int32
        var parentTaskUID: Int32
        var guid: Data
    }

    private struct NormalizedResource {
        var resource: MPPResource
        var uid: Int32
        var id: Int32
        var guid: Data
        var calendarGUID: Data
    }

    private struct CalendarRecord {
        var uid: Int32
        var baseUID: Int32
        var resourceUID: Int32
        var calendar: MPPCalendar
        var isBase: Bool
        var guid: Data
    }

    private struct RelationRecord {
        var uid: Int32
        var predecessorTaskUID: Int32
        var successorTaskUID: Int32
        var type: UInt16
        var lagUnits: UInt16
        var lagTenths: Int32
    }

    // MARK: - Entry Point

    static func serialize(project inputProject: MPPProject, options: MPPOptions) throws -> Data {
        var proj = inputProject
        var guids = GUIDGenerator(deterministic: options.deterministicGUIDs)
        let minPerDay = Double(proj.minutesPerDay > 0 ? proj.minutesPerDay : 480)

        // 1. Normalize Base & Resource Calendars
        if proj.calendars.isEmpty {
            proj.calendars.append(.standard(uid: 1, name: "Standard"))
        }
        let firstBaseIdx = proj.calendars.firstIndex(where: { $0.uid == proj.calendarUID && $0.isBaseCalendar })
            ?? proj.calendars.firstIndex(where: { $0.uid == proj.calendarUID })
            ?? proj.calendars.firstIndex(where: { $0.isBaseCalendar })
            ?? 0
        proj.calendars[firstBaseIdx].isBaseCalendar = true
        if proj.calendars[firstBaseIdx].name.isEmpty {
            proj.calendars[firstBaseIdx].name = "Standard"
        }
        let baseCal = proj.calendars[firstBaseIdx]

        // 2. Normalize Tasks, Project Summary Root Task (UID = 0), and Outline Hierarchy
        var rawTasks = proj.tasks
        var nextTaskUID: Int32 = (rawTasks.compactMap(\.uid).max() ?? 0) + 1
        for i in rawTasks.indices where rawTasks[i].uid == nil {
            rawTasks[i].uid = nextTaskUID
            nextTaskUID += 1
        }

        let existingRoot = rawTasks.first(where: { $0.uid == 0 })
        let nonRootRaw = rawTasks.filter { $0.uid != 0 }

        var earliestStart = proj.startDate
        var latestFinish = proj.finishDate
        for t in nonRootRaw where !t.isNull {
            if let s = t.start, earliestStart == nil || s < earliestStart! {
                earliestStart = s
            }
            if let f = t.finish, latestFinish == nil || latestFinish! < f {
                latestFinish = f
            }
        }
        let fallbackStart = earliestStart ?? MPPLocalDateTime(year: 2026, month: 1, day: 1, hour: 8, minute: 0)
        let fallbackFinish = latestFinish ?? fallbackStart
        let projStart = proj.startDate ?? fallbackStart
        let projFinish = proj.finishDate ?? fallbackFinish
        proj.startDate = projStart
        proj.finishDate = projFinish

        let defaultRootName: String = {
            if !proj.title.isEmpty { return proj.title }
            let stripped = proj.name.lowercased().hasSuffix(".mpp") ? String(proj.name.dropLast(4)) : proj.name
            return stripped.isEmpty ? "Project1" : stripped
        }()

        var rootTaskModel = existingRoot ?? MPPTask(
            uid: 0,
            id: 0,
            name: defaultRootName,
            isActive: true,
            isManual: false,
            type: .fixedDuration,
            wbs: "0",
            outlineLevel: 0,
            priority: 500,
            start: projStart,
            finish: projFinish,
            durationMinutes: 0,
            durationFormat: .projectDefault,
            isEstimated: true,
            isSummary: true
        )
        rootTaskModel.uid = 0
        rootTaskModel.id = 0
        rootTaskModel.outlineLevel = 0
        if rootTaskModel.name == nil || rootTaskModel.name!.isEmpty {
            rootTaskModel.name = defaultRootName
        }
        if rootTaskModel.start == nil { rootTaskModel.start = projStart }
        if rootTaskModel.finish == nil { rootTaskModel.finish = projFinish }

        var allTasks: [NormalizedTask] = [
            NormalizedTask(task: rootTaskModel, uid: 0, id: 0, parentTaskUID: -1, guid: guids.next())
        ]
        allTasks.reserveCapacity(1 + nonRootRaw.count)

        var levelStack: [(level: Int16, uid: Int32)] = [(0, 0)]
        for (idx, var t) in nonRootRaw.enumerated() {
            let uid = t.uid ?? Int32(idx + 1)
            let seqID = Int32(idx + 1)
            t.uid = uid
            t.id = seqID
            if !t.isNull {
                if t.outlineLevel < 1 { t.outlineLevel = 1 }
                while levelStack.count > 1 && levelStack.last!.level >= t.outlineLevel {
                    levelStack.removeLast()
                }
                let parentUID = levelStack.last!.uid
                levelStack.append((t.outlineLevel, uid))
                if t.start == nil { t.start = projStart }
                if t.finish == nil { t.finish = t.start }
                if t.durationMinutes == nil {
                    t.durationMinutes = t.isMilestone ? 0 : minPerDay
                }
                allTasks.append(NormalizedTask(task: t, uid: uid, id: seqID, parentTaskUID: parentUID, guid: guids.next()))
            } else {
                allTasks.append(NormalizedTask(task: t, uid: uid, id: seqID, parentTaskUID: -1, guid: guids.next()))
            }
        }

        var taskGUIDByUID: [Int32: Data] = [:]
        var taskByUID: [Int32: NormalizedTask] = [:]
        for nt in allTasks {
            taskGUIDByUID[nt.uid] = nt.guid
            taskByUID[nt.uid] = nt
        }

        // 3. Normalize Resources & Resource-Derived Calendars
        var rawResources: [MPPResource] = []
        rawResources.reserveCapacity(proj.resources.count + 1)
        var seenRscUIDs: Set<Int32> = []
        var nextRscUID: Int32 = (proj.resources.compactMap(\.uid).max() ?? 0) + 1
        for var r in proj.resources {
            let assignedUID: Int32
            if let existing = r.uid, !seenRscUIDs.contains(existing) {
                assignedUID = existing
            } else if r.uid == nil {
                while seenRscUIDs.contains(nextRscUID) { nextRscUID += 1 }
                assignedUID = nextRscUID
                nextRscUID += 1
            } else {
                continue
            }
            seenRscUIDs.insert(assignedUID)
            r.uid = assignedUID
            rawResources.append(r)
        }
        if !seenRscUIDs.contains(0) {
            rawResources.insert(MPPResource(uid: 0, id: 0, name: nil, type: .work), at: 0)
        }
        rawResources.sort { lhs, rhs in
            let lu = lhs.uid ?? 0
            let ru = rhs.uid ?? 0
            if lu == ru { return false }
            if lu == 0 { return true }
            if ru == 0 { return false }
            let li = lhs.id ?? lu
            let ri = rhs.id ?? ru
            if li != ri { return li < ri }
            return lu < ru
        }

        var calRecords: [CalendarRecord] = []
        var baseCalGUIDs: [Int32: Data] = [:]
        var baseCalByUID: [Int32: MPPCalendar] = [:]
        var nextCalUID: Int32 = (proj.calendars.map(\.uid).max() ?? 1) + 1
        for c in proj.calendars {
            let g = guids.next()
            if c.isBaseCalendar {
                baseCalGUIDs[c.uid] = g
                baseCalByUID[c.uid] = c
            }
            calRecords.append(CalendarRecord(
                uid: c.uid,
                baseUID: c.isBaseCalendar ? -1 : (c.baseCalendarUID > 0 ? c.baseCalendarUID : baseCal.uid),
                resourceUID: -1,
                calendar: c,
                isBase: c.isBaseCalendar,
                guid: g
            ))
        }
        let defaultBaseCalGUID = baseCalGUIDs[baseCal.uid] ?? calRecords[0].guid

        var resources: [NormalizedResource] = []
        resources.reserveCapacity(rawResources.count)
        var resourceGUIDByUID: [Int32: Data] = [:]
        var resourceCalendarByUID: [Int32: MPPCalendar] = [:]
        var rscSeqID: Int32 = 1
        for var r in rawResources {
            let uid = r.uid ?? 0
            let id: Int32 = (uid == 0) ? 0 : rscSeqID
            if uid != 0 { rscSeqID += 1 }
            r.uid = uid
            r.id = id
            let rGuid = guids.next()
            let calGuid: Data
            if r.calendarUID > 0,
               let existingIdx = calRecords.firstIndex(where: { $0.uid == r.calendarUID && !$0.isBase }) {
                calRecords[existingIdx].resourceUID = uid
                calGuid = calRecords[existingIdx].guid
                resourceCalendarByUID[uid] = calRecords[existingIdx].calendar
            } else if r.calendarUID > 0, let matchedBase = baseCalByUID[r.calendarUID] {
                let cg = guids.next()
                let derivedUID = nextCalUID
                nextCalUID += 1
                let derived = MPPCalendar(uid: derivedUID, name: r.name ?? "", isBaseCalendar: false, baseCalendarUID: matchedBase.uid)
                calRecords.append(CalendarRecord(
                    uid: derivedUID,
                    baseUID: matchedBase.uid,
                    resourceUID: uid,
                    calendar: derived,
                    isBase: false,
                    guid: cg
                ))
                calGuid = cg
                resourceCalendarByUID[uid] = derived
            } else {
                let cg = guids.next()
                let derivedUID = nextCalUID
                nextCalUID += 1
                let derived = MPPCalendar(uid: derivedUID, name: r.name ?? "", isBaseCalendar: false, baseCalendarUID: baseCal.uid)
                calRecords.append(CalendarRecord(
                    uid: derivedUID,
                    baseUID: baseCal.uid,
                    resourceUID: uid,
                    calendar: derived,
                    isBase: false,
                    guid: cg
                ))
                calGuid = cg
                resourceCalendarByUID[uid] = derived
            }
            resourceGUIDByUID[uid] = rGuid
            resources.append(NormalizedResource(resource: r, uid: uid, id: id, guid: rGuid, calendarGUID: calGuid))
        }

        // ======================================================================
        // 4A. Build TBkndCal Streams
        // ======================================================================
        var calFMItems: [Data] = []
        var calFD = BinaryWriter(capacity: 256)
        var calF2MItems: [Data] = []
        var calF2D = BinaryWriter(capacity: 512)
        var calVarEntries: [VarEntry] = []

        for i in 0..<4 {
            var fm = BinaryWriter(count: 10)
            fm.writeUInt32LE(4, at: 0)
            fm.writeUInt32LE(UInt32(calFD.count), at: 4)
            fm.writeUInt8(0x20, at: 8)
            calFMItems.append(fm.data)

            var fd = BinaryWriter(count: 16)
            fd.writeUInt16LE(UInt16(i), at: 0)
            fd.writeUInt16LE(0xFFFF, at: 2)
            calFD.appendBytes(fd.data)

            var f2m = BinaryWriter(count: 9)
            f2m.writeUInt32LE(UInt32(calF2D.count), at: 4)
            calF2MItems.append(f2m.data)
            calF2D.appendZeros(48)
        }

        let calPresMaps = MPPFieldSchema14.varPresenceMaps(for: 0x16)
        for cr in calRecords {
            var rowCalVars: [VarEntry] = []
            if cr.isBase || !cr.calendar.name.isEmpty {
                let calName = cr.calendar.name.isEmpty ? "Standard" : cr.calendar.name
                let encoded = BinaryWriter.encodeUTF16LEZ(calName)
                rowCalVars.append(VarEntry(uid: cr.uid, fieldID: 1, data: encoded))
            }
            if cr.isBase || !cr.calendar.weekDays.isEmpty || !cr.calendar.exceptions.isEmpty {
                rowCalVars.append(VarEntry(uid: cr.uid, fieldID: 8, data: encodeCalendarVarData8(cr.calendar, isBase: cr.isBase)))
            }
            let calRowVarCount = Set(rowCalVars.map(\.fieldID)).count
            calVarEntries.append(contentsOf: rowCalVars)

            var fm = BinaryWriter(count: 10)
            fm.writeUInt32LE(UInt32(calRowVarCount) << 16, at: 0)
            fm.writeUInt32LE(UInt32(calFD.count), at: 4)
            fm.writeUInt8(cr.isBase ? 0x4F : 0x07, at: 8)

            var fd = BinaryWriter(capacity: 12)
            fd.appendInt32LE(cr.uid)
            fd.appendInt32LE(cr.baseUID)
            fd.appendInt32LE(cr.resourceUID)
            calFD.appendBytes(fd.data)

            var f2m = BinaryWriter(count: 9)
            f2m.writeUInt32LE(UInt32(calF2D.count), at: 4)
            f2m.writeUInt8(cr.isBase ? 0x17 : 0x07, at: 8)
            applyVarPresenceBits(calPresMaps, entries: rowCalVars, fm: &fm, f2m: &f2m)
            calFMItems.append(fm.data)
            calF2MItems.append(f2m.data)

            var f2d = BinaryWriter(count: 48)
            f2d.writeBytes(cr.guid, at: 0)
            if !cr.isBase {
                f2d.writeBytes(cr.guid, at: 16)
                f2d.writeBytes(baseCalGUIDs[cr.baseUID] ?? defaultBaseCalGUID, at: 32)
            }
            calF2D.appendBytes(f2d.data)
        }
        let calFixedData = calFD.data
        let calFixedMeta = buildFixedMeta(items: calFMItems, totalFixedDataLen: calFixedData.count, unk4: 4)
        let calFixed2Data = calF2D.data
        let calFixed2Meta = buildFixedMeta(items: calF2MItems, totalFixedDataLen: calFixed2Data.count, unk4: 4)
        let (calVarMeta, calVar2Data) = buildVarDataStreams(calVarEntries, categoryHi16: 0x0D40)

        // ======================================================================
        // 4B. Build TBkndTask Streams & Collect Predecessor Links
        // ======================================================================
        var taskFMItems: [Data] = []
        var taskFD = BinaryWriter(capacity: allTasks.count * 206 + 64)
        var taskF2MItems: [Data] = []
        var taskF2D = BinaryWriter(capacity: (allTasks.count + 3) * 64)
        var taskVarEntries: [VarEntry] = []
        var allRelations: [RelationRecord] = []
        var nextRelUID: Int32 = 1

        for i in 0..<3 {
            var fm = BinaryWriter(count: 47)
            fm.writeUInt32LE(4, at: 0)
            fm.writeUInt32LE(UInt32(taskFD.count), at: 4)
            fm.writeUInt8(0x04, at: 8)
            taskFMItems.append(fm.data)

            var fd = BinaryWriter(count: 16)
            fd.writeUInt16LE(UInt16(i), at: 0)
            fd.writeUInt16LE(0xFFFF, at: 2)
            taskFD.appendBytes(fd.data)

            var f2m = BinaryWriter(count: 92)
            f2m.writeUInt32LE(UInt32(taskF2D.count), at: 4)
            taskF2MItems.append(f2m.data)
            taskF2D.appendZeros(64)
        }

        let namedAssignedTaskUIDs = Set(proj.assignments.filter { $0.resourceUID > 0 }.map(\.taskUID))
        // Precompute self-healed effective finish dates for elapsed-day (edays) tasks whose 08:00..next-day-08:00 span
        // was previously truncated by 15h to 08:00..same-day-17:00 (e.g. 1 eday -> 9h instead of 24h).
        var effFinishByUID: [Int32: MPPLocalDateTime] = [:]
        for nt in allTasks {
            let t = nt.task
            guard !t.isSummary, let st = t.start, let fi = t.finish else { continue }
            let durMin = t.durationMinutes ?? 0
            if (t.durationFormat.rawValue & 0x1F) == 8 && durMin >= 1440.0
                && st.hour == 8 && st.minute == 0 && fi.hour == 17 && fi.minute == 0 {
                let elapDays = Int((durMin / 1440.0).rounded())
                if abs(durMin - Double(elapDays) * 1440.0) < 1.0
                    && (fi.daysSinceProjectEpoch - st.daysSinceProjectEpoch) == (elapDays - 1) {
                    effFinishByUID[nt.uid] = MPPLocalDateTime.fromProjectEpoch(
                        days: st.daysSinceProjectEpoch + elapDays,
                        tenthsOfMinute: st.tenthsOfMinuteSinceMidnight
                    )
                }
            }
        }
        // Derive task work/actualWork from assignments when XML omitted Task <Work> on non-milestone tasks,
        // and roll up work bottom-up onto summary tasks (matching real MS Project).
        var derivedTaskWork: [Int32: (work: Double, actual: Double)] = [:]
        for a in proj.assignments where a.resourceUID > 0 {
            guard let nt = taskByUID[a.taskUID], !nt.task.isMilestone else { continue }
            let dur = nt.task.durationMinutes ?? 0
            let w = (a.workMinutes > 0) ? a.workMinutes : (dur > 0 ? dur * max(0.01, a.units) : 0)
            let aw: Double
            if nt.task.percentComplete >= 100 {
                aw = w
            } else if a.actualWorkMinutes > 0 {
                aw = a.actualWorkMinutes
            } else {
                aw = w * Double(nt.task.percentComplete) / 100.0
            }
            let cur = derivedTaskWork[a.taskUID] ?? (0, 0)
            derivedTaskWork[a.taskUID] = (cur.work + w, cur.actual + aw)
        }
        var rolledTaskWork: [Int32: (work: Double, actual: Double, rem: Double)] = [:]
        for nt in allTasks.reversed() {
            let t = nt.task
            if t.isNull && nt.uid != 0 { continue }
            let own = derivedTaskWork[nt.uid]
            let ownW = (t.workMinutes > 0) ? t.workMinutes : (own?.work ?? 0)
            let ownAW: Double
            if t.workMinutes > 0 || t.actualWorkMinutes > 0 {
                ownAW = (t.percentComplete >= 100 && t.actualWorkMinutes == 0 && ownW > 0) ? ownW : t.actualWorkMinutes
            } else {
                ownAW = own?.actual ?? 0
            }
            let ownRW = (t.percentComplete >= 100) ? 0.0 : ((t.workMinutes > 0 ? t.remainingWorkMinutes : nil) ?? max(0, ownW - ownAW))
            let cur = rolledTaskWork[nt.uid] ?? (0, 0, 0)
            let totalW = t.isSummary || nt.uid == 0 ? (t.workMinutes > 0 ? t.workMinutes : (cur.work + ownW)) : ownW
            let totalAW = t.isSummary || nt.uid == 0 ? (t.actualWorkMinutes > 0 ? t.actualWorkMinutes : (cur.actual + ownAW)) : ownAW
            let totalRW = t.isSummary || nt.uid == 0 ? (t.percentComplete >= 100 ? 0.0 : (cur.rem + ownRW)) : ownRW
            rolledTaskWork[nt.uid] = (totalW, totalAW, totalRW)
            if nt.parentTaskUID >= 0 {
                let p = rolledTaskWork[nt.parentTaskUID] ?? (0, 0, 0)
                rolledTaskWork[nt.parentTaskUID] = (p.work + totalW, p.actual + totalAW, p.rem + totalRW)
            }
        }
        let taskPresMaps = MPPFieldSchema14.varPresenceMaps(for: 0x14)
        for (idx, nt) in allTasks.enumerated() {
            let t = nt.task
            if t.isNull && nt.uid != 0 {
                var fm = BinaryWriter(count: 47)
                fm.writeUInt32LE(0, at: 0)
                fm.writeUInt32LE(UInt32(taskFD.count), at: 4)
                taskFMItems.append(fm.data)

                var fd = BinaryWriter(count: 16)
                fd.writeInt32LE(nt.uid, at: 0)
                fd.writeInt32LE(nt.id, at: 4)
                taskFD.appendBytes(fd.data)

                var f2m = BinaryWriter(count: 92)
                f2m.writeUInt32LE(UInt32(taskF2D.count), at: 4)
                taskF2MItems.append(f2m.data)
                taskF2D.appendZeros(64)
                continue
            }

            // Task VarData (built before FixedMeta so FixedMeta[2..3] records the exact VarMeta entry count)
            var rowTaskVars: [VarEntry] = []
            let bl0 = t.baselines.first(where: { $0.number == 0 })
            // Real MS Project always populates the 7 core baseline-0 & name VarMeta fields for every non-null task
            rowTaskVars.append(VarEntry(uid: nt.uid, fieldID: 1, data: f64Data((bl0?.workMinutes ?? 0) * 1000.0)))
            rowTaskVars.append(VarEntry(uid: nt.uid, fieldID: 6, data: f64Data((bl0?.cost ?? 0) * 100.0)))
            rowTaskVars.append(VarEntry(uid: nt.uid, fieldID: 14, data: BinaryWriter.encodeUTF16LEZ(t.name ?? "")))
            let bl0DurTenths = BinaryReader.clampDoubleToInt32((bl0?.durationMinutes ?? 0) * 10.0)
            rowTaskVars.append(VarEntry(uid: nt.uid, fieldID: 27, data: i32Data(bl0DurTenths)))
            rowTaskVars.append(VarEntry(uid: nt.uid, fieldID: 43, data: encodeTimestamp(bl0?.start)))
            rowTaskVars.append(VarEntry(uid: nt.uid, fieldID: 44, data: encodeTimestamp(bl0?.finish)))
            let bl0DurUnits: UInt16 = (bl0?.durationMinutes != nil)
                ? (t.durationFormat.rawValue & 0x1F)
                : (nt.uid == 0 ? 0x0035 : 0x0027)
            rowTaskVars.append(VarEntry(uid: nt.uid, fieldID: 179, data: u16Data(bl0DurUnits)))

            if let wbs = t.wbs, !wbs.isEmpty {
                rowTaskVars.append(VarEntry(uid: nt.uid, fieldID: 16, data: BinaryWriter.encodeUTF16LEZ(wbs)))
            }
            if let contact = t.contact, !contact.isEmpty {
                rowTaskVars.append(VarEntry(uid: nt.uid, fieldID: 112, data: BinaryWriter.encodeUTF16LEZ(contact)))
            }
            if let rtf = encodeRTFNotes(t.notes) {
                rowTaskVars.append(VarEntry(uid: nt.uid, fieldID: 15, data: rtf))
            }
            if let hlData = encodeHyperlink(t.hyperlink) {
                rowTaskVars.append(VarEntry(uid: nt.uid, fieldID: 215, data: hlData))
            }

            appendTaskBaselines(t.baselines, taskUID: nt.uid, defaultUnits: t.durationFormat, into: &rowTaskVars)
            appendTaskExtendedAttributes(t.extendedAttributes, taskUID: nt.uid, into: &rowTaskVars)

            let taskRowVarCount = Set(rowTaskVars.map(\.fieldID)).count
            taskVarEntries.append(contentsOf: rowTaskVars)

            let hasNamedResource = namedAssignedTaskUIDs.contains(nt.uid)
            let useF456 = (nt.uid == 0 || t.isSummary || t.percentComplete == 0 || (t.isMilestone && hasNamedResource))
            var fm = BinaryWriter(count: 47)
            fm.writeUInt32LE(UInt32(clamping: taskRowVarCount) << 16, at: 0)
            fm.writeUInt32LE(UInt32(taskFD.count), at: 4)
            fm.writeUInt8(0x03 | (nt.uid == 0 ? 0x40 : 0) | (t.isMilestone ? 0x20 : 0), at: 8)
            let b9: UInt8
            if nt.uid == 0 {
                b9 = 0x07 // F133 | F479 | SUMMARY
            } else if t.isSummary {
                b9 = 0x06 // F479 | SUMMARY
            } else {
                b9 = 0x02 | (!useF456 ? 0x80 : 0x00) // F479 | F386 (exact complement of F456)
            }
            fm.writeUInt8(b9, at: 9)
            let b10: UInt8 = 0x04 // F453 = 1 on all tasks in MS Project
                | (t.isRollup ? 0x08 : 0)
                | (t.ignoreResourceCalendar ? 0x02 : 0)
                | (t.hideBar ? 0x80 : 0)
                | (useF456 ? 0x10 : 0)
            fm.writeUInt8(b10, at: 10)
            fm.writeUInt8(t.isEffortDriven ? 0x10 : 0x00, at: 11)
            let b12: UInt8 = 0x01 // F210 = IS_VISIBLE_IN_OUTLINE (must be 1 on all visible tasks matching CEdl VIEW_CONTENTS!)
                | ((nt.uid == 0 || t.isSummary || hasNamedResource) ? 0x80 : 0x00) // F377
            fm.writeUInt8(b12, at: 12)
            let b13: UInt8 = 0xC6 // EARLY_FINISH | LATE_START | LEVELING_CAN_SPLIT | LEVEL_ASSIGNMENTS
                | ((!t.isSummary && nt.uid != 0 && hasNamedResource) ? 0x10 : 0x00) // F380
                | (t.isEstimated ? 0x20 : 0x00) // ESTIMATED
            fm.writeUInt8(b13, at: 13)
            fm.writeUInt8(0xFF, at: 14)
            fm.writeUInt8(0xFF, at: 15)
            fm.writeUInt8(0xFF, at: 16)
            fm.writeUInt8(0xFF, at: 17)
            fm.writeUInt8(0xFF, at: 18)
            fm.writeUInt8(0x03, at: 19)

            // Custom Flag1..Flag20 at FixedMeta offset 35 (bits 6..25)
            var flagBits: UInt32 = 0
            for ea in t.extendedAttributes {
                let fIdx = Int(UInt32(bitPattern: ea.fieldID) & 0xFFFF)
                let flagNum: Int
                if (72...81).contains(fIdx) {
                    flagNum = fIdx - 71
                } else if (292...301).contains(fIdx) {
                    flagNum = fIdx - 281
                } else {
                    flagNum = 0
                }
                if (1...20).contains(flagNum) && (ea.value == "1" || ea.value.lowercased() == "true") {
                    flagBits |= (1 << UInt32(flagNum + 5))
                }
            }
            if flagBits != 0 {
                fm.writeUInt32LE(flagBits, at: 35)
            }

            var fd = BinaryWriter(count: 206)
            for naOff in [16, 20, 72, 76, 80, 84, 114, 122] {
                fd.writeUInt32LE(0xFFFF_FFFF, at: naOff)
            }
            let effTaskFinish = effFinishByUID[nt.uid] ?? t.finish
            let finishHealed = effFinishByUID[nt.uid] != nil
            fd.writeInt32LE(nt.uid, at: 0)
            fd.writeInt32LE(nt.id, at: 4)
            fd.writeBytes(encodeTimestamp(finishHealed ? effTaskFinish : (t.earlyFinish ?? effTaskFinish)), at: 8)
            fd.writeBytes(encodeTimestamp(t.lateStart ?? t.start), at: 12)
            let effActStart = t.actualStart ?? (t.percentComplete > 0 ? t.start : nil)
            let effActFinish = finishHealed
                ? (t.percentComplete >= 100 ? effTaskFinish : t.actualFinish)
                : (t.actualFinish ?? (t.percentComplete >= 100 ? effTaskFinish : nil))
            let defaultStopResume = (t.percentComplete >= 100) ? (effActFinish ?? effTaskFinish) : (t.percentComplete > 0 ? effActStart : nil)
            let stopDate: MPPLocalDateTime?
            let resumeDate: MPPLocalDateTime?
            if !t.isSummary && nt.uid != 0 && t.percentComplete >= 100 {
                // Completed non-summary tasks must have Stop == Resume == ActualFinish (self-heals stale Stop=Start from older saves)
                stopDate = effActFinish ?? effTaskFinish
                resumeDate = effActFinish ?? effTaskFinish
            } else {
                stopDate = t.stop ?? defaultStopResume
                resumeDate = t.resume ?? defaultStopResume
            }
            if let stopDate {
                fd.writeBytes(encodeTimestamp(stopDate), at: 16)
            }
            if let resumeDate {
                fd.writeBytes(encodeTimestamp(resumeDate), at: 20)
            }
            fd.writeInt32LE(0, at: 24)
            fd.writeInt32LE(0, at: 28)
            fd.writeInt32LE(0, at: 32)
            fd.writeInt32LE(nt.parentTaskUID, at: 36)
            fd.writeInt16LE(t.outlineLevel, at: 40)

            let durMinutes = t.durationMinutes ?? 0
            let durTenths = BinaryReader.clampDoubleToInt32(durMinutes * 10.0)
            let pctRatio = Double(min(100, t.percentComplete)) / 100.0
            let actDurMinutes = (t.percentComplete >= 100) ? durMinutes : (t.actualDurationMinutes ?? (durMinutes * pctRatio))
            let actDurTenths = BinaryReader.clampDoubleToInt32(actDurMinutes * 10.0)
            let remDurTenths: Int32
            if t.percentComplete >= 100 {
                remDurTenths = 0
            } else if let remMin = t.remainingDurationMinutes {
                remDurTenths = BinaryReader.clampDoubleToInt32(remMin * 10.0)
            } else {
                remDurTenths = max(0, durTenths - actDurTenths)
            }
            let durUnitsCode: UInt16 = (t.durationFormat.rawValue & 0x1F) | (t.isEstimated ? 0x20 : 0)

            fd.writeInt32LE(durTenths, at: 42)
            fd.writeUInt16LE(durUnitsCode, at: 46)
            fd.writeInt32LE(actDurTenths, at: 48)
            fd.writeInt32LE(remDurTenths, at: 52)
            fd.writeUInt16LE(t.constraintType.rawValue, at: 56)
            fd.writeInt32LE(0, at: 58)
            fd.writeUInt16LE(8, at: 62)
            fd.writeBytes(encodeTimestamp(t.start), at: 64)
            fd.writeBytes(encodeTimestamp(effTaskFinish), at: 68)
            if let actS = effActStart { fd.writeBytes(encodeTimestamp(actS), at: 72) }
            if let actF = effActFinish { fd.writeBytes(encodeTimestamp(actF), at: 76) }
            if let conD = t.constraintDate { fd.writeBytes(encodeTimestamp(conD), at: 80) }
            fd.writeUInt16LE(t.priority, at: 88)
            let effPctWork = (t.percentWorkComplete == 0 && t.percentComplete > 0) ? t.percentComplete : t.percentWorkComplete
            fd.writeUInt16LE(min(100, t.percentComplete), at: 90)
            fd.writeUInt16LE(min(100, effPctWork), at: 92)
            fd.writeUInt16LE(t.type.rawValue, at: 94)
            fd.writeUInt16LE(t.fixedCostAccrual.rawValue, at: 96)
            fd.writeBytes(encodeTimestamp(projStart), at: 98)
            fd.writeUInt32LE(0x0000_0080, at: 102)
            fd.writeBytes(encodeTimestamp(t.earlyStart ?? t.start), at: 106)
            fd.writeBytes(encodeTimestamp(finishHealed ? effTaskFinish : (t.lateFinish ?? effTaskFinish)), at: 110)
            if !t.isSummary && nt.uid != 0 && t.percentComplete >= 100, let sp = effActStart ?? t.start {
                fd.writeBytes(encodeTimestamp(sp), at: 114) // SUMMARY_PROGRESS
            }
            fd.writeInt32LE(t.calendarUID > 0 ? t.calendarUID : -1, at: 118)
            if let dl = t.deadline { fd.writeBytes(encodeTimestamp(dl), at: 122) }

            let rolledTW = rolledTaskWork[nt.uid]
            let effTaskWork = rolledTW?.work ?? t.workMinutes
            let effTaskActWork = rolledTW?.actual ?? t.actualWorkMinutes
            let remWork = rolledTW?.rem ?? ((t.percentComplete >= 100) ? 0.0 : max(0, effTaskWork - effTaskActWork))
            fd.writeDoubleLE(effTaskWork * 1000.0, at: 126)
            fd.writeDoubleLE(effTaskActWork * 1000.0, at: 134)
            fd.writeDoubleLE(remWork * 1000.0, at: 142)
            fd.writeDoubleLE(t.cost * 100.0, at: 150)
            fd.writeDoubleLE(t.fixedCost * 100.0, at: 158)
            fd.writeDoubleLE(t.actualCost * 100.0, at: 166)
            let remCost = t.remainingCost ?? max(0, t.cost - t.actualCost)
            fd.writeDoubleLE(remCost * 100.0, at: 174)

            if bl0?.cost != nil {
                fd.writeDoubleLE(0, at: 198)
            }
            taskFD.appendBytes(fd.data)

            var f2m = BinaryWriter(count: 92)
            f2m.writeUInt32LE(UInt32(taskF2D.count), at: 4)
            var f2mByte8: UInt8 = 0xC3
            if t.isActive { f2mByte8 |= 0x04 }
            if t.isManual { f2mByte8 |= 0x08 }
            f2m.writeUInt8(f2mByte8, at: 8)
            f2m.writeUInt8(0x3F, at: 9)
            // Task EnterpriseFlag1..20 (FieldID low 16 bits 659..678) at Fixed2Meta offset 29 (bits 11..30)
            var efBits: UInt32 = 0
            for ea in t.extendedAttributes {
                let fIdx = Int(UInt32(bitPattern: ea.fieldID) & 0xFFFF)
                if (659...678).contains(fIdx) && (ea.value == "1" || ea.value.lowercased() == "true") {
                    efBits |= (1 << UInt32(10 + (fIdx - 658)))
                }
            }
            if efBits != 0 {
                f2m.writeUInt32LE(efBits, at: 29)
            }
            applyVarPresenceBits(taskPresMaps, entries: rowTaskVars, fm: &fm, f2m: &f2m)
            // Guard FixedMeta[10] bit 0x80 (HideBar) so var-presence bits never hide visible Gantt bars
            if !t.hideBar {
                let curB10 = BinaryReader(fm.data).readUInt8(at: 10)
                fm.writeUInt8(curB10 & ~0x80, at: 10)
            }
            taskFMItems.append(fm.data)
            taskF2MItems.append(f2m.data)

            var f2d = BinaryWriter(count: 64)
            f2d.writeBytes(nt.guid, at: 0)
            f2d.writeDoubleLE(Double(idx + 1), at: 16) // Unique monotonic task sort order key
            if nt.parentTaskUID >= 0, let parentGUID = taskGUIDByUID[nt.parentTaskUID] {
                f2d.writeBytes(parentGUID, at: 24) // Parent Task GUID (fid=1151)
            }
            f2d.writeUInt16LE(3, at: 40)
            let driverStatus: UInt32 = (nt.uid == 0 || t.isSummary) ? 64 : (t.percentComplete > 0 ? 1 : 8)
            f2d.writeUInt32LE(driverStatus, at: 42) // Task status/driver bitmask (fid=1250): 1=started/complete, 8=0%, 64=summary
            f2d.writeUInt32LE(0xFFFF_FFFF, at: 46)
            if t.isManual {
                f2d.writeBytes(encodeTimestamp(t.manualStart ?? t.start), at: 50)
                f2d.writeBytes(encodeTimestamp(t.manualFinish ?? t.finish), at: 54)
                f2d.writeInt32LE(durTenths, at: 58)
            } else {
                f2d.writeUInt32LE(0xFFFF_FFFF, at: 50)
                f2d.writeUInt32LE(0xFFFF_FFFF, at: 54)
                f2d.writeInt32LE(0, at: 58)
            }
            f2d.writeUInt16LE(durUnitsCode, at: 62)
            taskF2D.appendBytes(f2d.data)

            for p in t.predecessors {
                if p.predecessorUID > 0 && nt.uid > 0 && p.predecessorUID != nt.uid && taskGUIDByUID[p.predecessorUID] != nil {
                    allRelations.append(RelationRecord(
                        uid: nextRelUID,
                        predecessorTaskUID: p.predecessorUID,
                        successorTaskUID: nt.uid,
                        type: p.type.rawValue,
                        lagUnits: p.lagFormat.rawValue,
                        lagTenths: p.linkLagTenthsOfMinute
                    ))
                    nextRelUID += 1
                }
            }
        }

        let taskFixedData = taskFD.data
        let taskFixedMeta = buildFixedMeta(items: taskFMItems, totalFixedDataLen: taskFixedData.count, unk4: 4)
        let taskFixed2Data = taskF2D.data
        let taskFixed2Meta = buildFixedMeta(items: taskF2MItems, totalFixedDataLen: taskFixed2Data.count, unk4: 4)
        let (taskVarMeta, taskVar2Data) = buildVarDataStreams(taskVarEntries, categoryHi16: 0x0B40)
        let taskProps = buildProps14Stream(buildEmptyCustomFieldsProps(maxAssnKey: nil))

        // ======================================================================
        // 4C. Build TBkndCons Streams (Predecessor Dependencies)
        // ======================================================================
        var consFMItems: [Data] = []
        var consFD = BinaryWriter(capacity: allRelations.count * 20)
        var consF2MItems: [Data] = []
        var consF2D = BinaryWriter(capacity: allRelations.count * 48)

        for (i, rel) in allRelations.enumerated() {
            var fm = BinaryWriter(count: 10)
            fm.writeUInt32LE(0, at: 0)
            fm.writeUInt32LE(UInt32(i * 20), at: 4)
            fm.writeUInt8(0xF9, at: 8)
            consFMItems.append(fm.data)

            var fd = BinaryWriter(capacity: 20)
            fd.appendInt32LE(rel.uid)
            fd.appendInt32LE(rel.predecessorTaskUID)
            fd.appendInt32LE(rel.successorTaskUID)
            fd.appendUInt16LE(rel.type)
            fd.appendUInt16LE(rel.lagUnits)
            fd.appendInt32LE(rel.lagTenths)
            consFD.appendBytes(fd.data)

            var f2m = BinaryWriter(count: 9)
            f2m.writeUInt32LE(UInt32(i * 48), at: 4)
            f2m.writeUInt8(0x07, at: 8)
            consF2MItems.append(f2m.data)

            var f2d = BinaryWriter(count: 48)
            f2d.writeBytes(guids.next(), at: 0)
            if let pg = taskGUIDByUID[rel.predecessorTaskUID] { f2d.writeBytes(pg, at: 16) }
            if let sg = taskGUIDByUID[rel.successorTaskUID] { f2d.writeBytes(sg, at: 32) }
            consF2D.appendBytes(f2d.data)
        }
        let consFixedData = consFD.data
        let consFixedMeta = buildFixedMeta(items: consFMItems, totalFixedDataLen: consFixedData.count, unk4: 4)
        let consFixed2Data = consF2D.data
        let consFixed2Meta = buildFixedMeta(items: consF2MItems, totalFixedDataLen: consFixed2Data.count, unk4: 4)
        let (consVarMeta, consVar2Data) = buildVarDataStreams([], categoryHi16: 0x0E40)

        // ======================================================================
        // 4D. Build TBkndRsc Streams (Resources)
        // ======================================================================
        var rscFMItems: [Data] = []
        var rscFD = BinaryWriter(capacity: resources.count * 188 + 64)
        var rscF2MItems: [Data] = []
        var rscF2D = BinaryWriter(capacity: (resources.count + 3) * 40)
        var rscVarEntries: [VarEntry] = []

        for i in 0..<3 {
            var fm = BinaryWriter(count: 37)
            fm.writeUInt32LE(4, at: 0)
            fm.writeUInt32LE(UInt32(rscFD.count), at: 4)
            fm.writeUInt8(0x04, at: 8)
            rscFMItems.append(fm.data)

            var fd = BinaryWriter(count: 16)
            fd.writeUInt16LE(UInt16(i), at: 0)
            fd.writeUInt16LE(0xFFFF, at: 2)
            rscFD.appendBytes(fd.data)

            var f2m = BinaryWriter(count: 50)
            f2m.writeUInt32LE(UInt32(rscF2D.count), at: 4)
            rscF2MItems.append(f2m.data)
            rscF2D.appendZeros(40)
        }

        let rscPresMaps = MPPFieldSchema14.varPresenceMaps(for: 0x15)
        for (idx, nr) in resources.enumerated() {
            let r = nr.resource
            let isWork = (r.type == .work)
            let isCost = (r.type == .cost)

            // Build resource VarData first so FixedMeta[2..3] records exact VarMeta count
            var rowRscVars: [VarEntry] = []
            // Every resource (including UID 0) includes field 739 (16-byte GUID placeholder) so MPP14Reader discovers its UID
            rowRscVars.append(VarEntry(uid: nr.uid, fieldID: 739, data: Data(repeating: 0, count: 16)))
            if nr.uid != 0 {
                if let name = r.name, !name.isEmpty {
                    rowRscVars.append(VarEntry(uid: nr.uid, fieldID: 1, data: BinaryWriter.encodeUTF16LEZ(name)))
                }
                if let initials = r.initials, !initials.isEmpty {
                    rowRscVars.append(VarEntry(uid: nr.uid, fieldID: 2, data: BinaryWriter.encodeUTF16LEZ(initials)))
                }
                if let group = r.group, !group.isEmpty {
                    rowRscVars.append(VarEntry(uid: nr.uid, fieldID: 3, data: BinaryWriter.encodeUTF16LEZ(group)))
                }
                if let code = r.code, !code.isEmpty {
                    rowRscVars.append(VarEntry(uid: nr.uid, fieldID: 10, data: BinaryWriter.encodeUTF16LEZ(code)))
                }
                if let email = r.emailAddress, !email.isEmpty {
                    rowRscVars.append(VarEntry(uid: nr.uid, fieldID: 35, data: BinaryWriter.encodeUTF16LEZ(email)))
                }
                if let matLabel = r.materialLabel, !matLabel.isEmpty {
                    rowRscVars.append(VarEntry(uid: nr.uid, fieldID: 299, data: BinaryWriter.encodeUTF16LEZ(matLabel)))
                }
                if let rtf = encodeRTFNotes(r.notes) {
                    rowRscVars.append(VarEntry(uid: nr.uid, fieldID: 20, data: rtf))
                }
                if let hlData = encodeHyperlink(r.hyperlink) {
                    rowRscVars.append(VarEntry(uid: nr.uid, fieldID: 136, data: hlData))
                }
                appendResourceExtendedAttributes(r.extendedAttributes, resourceUID: nr.uid, into: &rowRscVars)
            }
            let rscRowVarCount = Set(rowRscVars.map(\.fieldID)).count
            rscVarEntries.append(contentsOf: rowRscVars)

            var fm = BinaryWriter(count: 37)
            fm.writeUInt32LE(UInt32(clamping: rscRowVarCount) << 16, at: 0)
            fm.writeUInt32LE(UInt32(rscFD.count), at: 4)
            fm.writeUInt8(0x03, at: 8)
            fm.writeUInt8(nr.uid == 0 ? 0x12 : (isWork ? 0x16 : 0x24), at: 9) // 0x16 => Work, 0x24 => Material/Cost
            fm.writeUInt8(0xFF, at: 10)
            fm.writeUInt8(0xFF, at: 11)
            fm.writeUInt8(0xFF, at: 12)
            fm.writeUInt8(0x07, at: 13)

            var fd = BinaryWriter(count: 188)
            fd.writeInt32LE(nr.uid, at: 0)
            fd.writeInt32LE(nr.id, at: 4)
            fd.writeUInt16LE(isWork ? (r.standardRateFormat == 0 ? 2 : r.standardRateFormat) : 4, at: 8)
            fd.writeUInt16LE(r.overtimeRateFormat == 0 ? 2 : r.overtimeRateFormat, at: 10)
            fd.writeUInt16LE(r.accrueAt.rawValue, at: 12)
            fd.writeUInt16LE(0, at: 14)
            fd.writeUInt16LE(2, at: 16)
            fd.writeUInt32LE(0xFFFF_FFFF, at: 20)
            fd.writeUInt32LE(0xFFFF_FFFF, at: 24)
            fd.writeDoubleLE(r.standardRate, at: 28)
            fd.writeDoubleLE(r.overtimeRate, at: 36)
            fd.writeDoubleLE(r.maxUnits * 10000.0, at: 44)
            fd.writeDoubleLE(r.workMinutes * 1000.0, at: 52)
            fd.writeDoubleLE(r.actualWorkMinutes * 1000.0, at: 60)
            fd.writeDoubleLE(r.overtimeWorkMinutes * 1000.0, at: 76)
            fd.writeDoubleLE(r.costPerUse * 100.0, at: 84)
            let rRemWork = r.remainingWorkMinutes ?? max(0, r.workMinutes - r.actualWorkMinutes)
            fd.writeDoubleLE(rRemWork * 1000.0, at: 92)
            fd.writeDoubleLE(r.workMinutes * 1000.0, at: 100)
            fd.writeDoubleLE(r.maxUnits * 10000.0, at: 124)
            fd.writeDoubleLE(r.actualCost * 100.0, at: 132)
            fd.writeDoubleLE(r.cost * 100.0, at: 140)
            let rRemCost = r.remainingCost ?? max(0, r.cost - r.actualCost)
            fd.writeDoubleLE(rRemCost * 100.0, at: 156)
            rscFD.appendBytes(fd.data)

            var f2m = BinaryWriter(count: 50)
            f2m.writeUInt32LE(UInt32(rscF2D.count), at: 4)
            f2m.writeUInt8((nr.uid == 0 ? 0x43 : 0x47) | (isCost ? 0x10 : 0), at: 8)
            applyVarPresenceBits(rscPresMaps, entries: rowRscVars, fm: &fm, f2m: &f2m)
            rscFMItems.append(fm.data)
            rscF2MItems.append(f2m.data)

            var f2d = BinaryWriter(count: 40)
            f2d.writeBytes(nr.guid, at: 0)
            f2d.writeDoubleLE(Double(idx + 1), at: 16)
            f2d.writeBytes(nr.calendarGUID, at: 24)
            rscF2D.appendBytes(f2d.data)
        }
        let rscFixedData = rscFD.data
        let rscFixedMeta = buildFixedMeta(items: rscFMItems, totalFixedDataLen: rscFixedData.count, unk4: 4)
        let rscFixed2Data = rscF2D.data
        let rscFixed2Meta = buildFixedMeta(items: rscF2MItems, totalFixedDataLen: rscFixed2Data.count, unk4: 4)
        let (rscVarMeta, rscVar2Data) = buildVarDataStreams(rscVarEntries, categoryHi16: 0x0C40)
        let rscProps = buildProps14Stream(Array(buildEmptyCustomFieldsProps(maxAssnKey: nil).dropFirst()))

        // ======================================================================
        // 4E. Build TBkndAssn Streams (Resource Assignments & Timephased / Splits)
        // ======================================================================
        let templateContoured: [AssnKey: TemplateContouredAssn]
        if let templateData = options.templateMPPData {
            templateContoured = extractTemplateContouredAssignments(templateData: templateData)
        } else {
            templateContoured = [:]
        }

        var effectiveAssignments = proj.assignments
        if !templateContoured.isEmpty {
            let existingKeys = Set(effectiveAssignments.map { AssnKey(taskUID: $0.taskUID, resourceUID: $0.resourceUID) })
            for (key, tpl) in templateContoured where key.resourceUID == -65535 && !existingKeys.contains(key) {
                guard let nt = taskByUID[key.taskUID],
                      sameCalendarDay(nt.task.start, tpl.start),
                      sameCalendarDay(nt.task.finish, tpl.finish),
                      tpl.isCompleted == (nt.task.percentComplete >= 100),
                      tpl.isStarted == (nt.task.percentComplete > 0) else { continue }
                effectiveAssignments.append(MPPAssignment(
                    uid: tpl.uid,
                    taskUID: key.taskUID,
                    resourceUID: -65535,
                    units: 1.0,
                    workMinutes: nt.task.durationMinutes ?? 0,
                    actualWorkMinutes: nt.task.actualDurationMinutes ?? 0,
                    remainingWorkMinutes: nt.task.remainingDurationMinutes,
                    start: nt.task.start,
                    finish: nt.task.finish,
                    stop: tpl.stop ?? nt.task.stop,
                    resume: tpl.resume ?? nt.task.resume
                ))
            }
        }
        // Real Microsoft Project creates a ResourceUID = -65535 placeholder assignment row in TBkndAssn
        // for EVERY non-summary task without a named resource. Without this row, MS Project Desktop
        // displays 100%-complete 0-day milestones as 99% complete!
        do {
            let coveredTaskUIDs = Set(effectiveAssignments.map(\.taskUID))
            for nt in allTasks where nt.uid > 0 && !nt.task.isNull && !nt.task.isSummary && !coveredTaskUIDs.contains(nt.uid) {
                let t = nt.task
                let durMin = t.isMilestone ? 0.0 : (t.durationMinutes ?? 0.0)
                let pctRatio = Double(min(100, t.percentComplete)) / 100.0
                let actMin = t.isMilestone ? 0.0 : (t.actualDurationMinutes ?? (durMin * pctRatio))
                let remMin = t.isMilestone ? 0.0 : (t.percentComplete >= 100 ? 0.0 : (t.remainingDurationMinutes ?? max(0.0, durMin - actMin)))
                let aS = t.actualStart ?? (t.percentComplete > 0 ? t.start : nil)
                let aF = t.actualFinish ?? (t.percentComplete >= 100 ? t.finish : nil)
                let stp = t.stop ?? (t.percentComplete >= 100 ? (aF ?? t.finish) : t.start)
                let res = t.resume ?? (t.percentComplete >= 100 ? (aF ?? t.finish) : t.start)
                effectiveAssignments.append(MPPAssignment(
                    uid: nil,
                    taskUID: nt.uid,
                    resourceUID: -65535,
                    units: 1.0,
                    workMinutes: durMin,
                    actualWorkMinutes: actMin,
                    remainingWorkMinutes: remMin,
                    start: t.start,
                    finish: t.finish,
                    actualStart: aS,
                    actualFinish: aF,
                    stop: stp,
                    resume: res
                ))
            }
        }

        var assnFMItems: [Data] = []
        var assnFD = BinaryWriter(capacity: effectiveAssignments.count * 110)
        var assnF2MItems: [Data] = []
        var assnF2D = BinaryWriter(capacity: effectiveAssignments.count * 48)
        var assnVarEntries: [VarEntry] = []
        var usedAssnUIDs: Set<Int32> = []
        var nextAssnUID: Int32 = 1

        let assnPresMaps = MPPFieldSchema14.varPresenceMaps(for: 0x17)
        for a in effectiveAssignments {
            guard let nt = taskByUID[a.taskUID] else { continue }
            let t = nt.task
            let rowIdx = assnFMItems.count

            // Guarantee strictly unique positive Assignment UIDs even if MSPDI XML contains UID=0 + UID=1
            let aUID: Int32
            if let explicit = a.uid, explicit > 0, !usedAssnUIDs.contains(explicit) {
                aUID = explicit
            } else {
                while usedAssnUIDs.contains(nextAssnUID) { nextAssnUID += 1 }
                aUID = nextAssnUID
            }
            usedAssnUIDs.insert(aUID)
            if nextAssnUID <= aUID { nextAssnUID = aUID + 1 }

            let isZeroMs = !t.isSummary && (t.isMilestone || (t.durationMinutes ?? 0) == 0)
            let healedFinish = effFinishByUID[nt.uid]
            let aStart: MPPLocalDateTime
            let aFinish: MPPLocalDateTime
            if isZeroMs {
                // 0-day milestones must have Start == Finish == Task.Start (never a stale 08:00..17:00 span!)
                aStart = t.start ?? a.start ?? projStart
                aFinish = t.finish ?? aStart
            } else if let hf = healedFinish {
                aStart = a.start ?? t.start ?? projStart
                aFinish = hf
            } else {
                aStart = a.start ?? t.start ?? projStart
                aFinish = a.finish ?? t.finish ?? aStart
            }
            let aActStart: MPPLocalDateTime?
            let aActFinish: MPPLocalDateTime?
            if t.percentComplete >= 100 {
                aActStart = isZeroMs ? aStart : (a.actualStart ?? t.actualStart ?? aStart)
                aActFinish = (isZeroMs || healedFinish != nil) ? aFinish : (a.actualFinish ?? t.actualFinish ?? aFinish)
            } else if t.percentComplete > 0 {
                aActStart = a.actualStart ?? t.actualStart ?? aStart
                aActFinish = a.actualFinish
            } else {
                aActStart = a.actualStart
                aActFinish = a.actualFinish
            }
            let defaultAssnStopResume = (t.percentComplete >= 100)
                ? (aActFinish ?? aFinish)
                : ((t.percentComplete > 0) ? (aActStart ?? aStart) : aStart)
            let aResume: MPPLocalDateTime
            let aStop: MPPLocalDateTime
            if t.percentComplete >= 100 {
                // Completed tasks & milestones must have Stop == Resume == ActualFinish (self-heals stale Stop=Start!)
                let doneTS = aActFinish ?? aFinish
                aStop = doneTS
                aResume = doneTS
            } else if isZeroMs {
                aStop = aStart
                aResume = aStart
            } else {
                aResume = a.resume ?? t.resume ?? defaultAssnStopResume
                aStop = a.stop ?? t.stop ?? defaultAssnStopResume
            }
            // If an assignment on a non-milestone task (including summary tasks with resources) omitted Work or had 0 Work,
            // derive Work = Duration * Units so MS Project does not see empty actual work or recalculate Duration to 0 days.
            let derivedWork = (!t.isMilestone && (t.durationMinutes ?? 0) > 0 && a.workMinutes <= 0 && a.actualWorkMinutes <= 0 && (a.remainingWorkMinutes ?? 0) <= 0)
                ? (t.durationMinutes ?? 0) * max(0.01, a.units)
                : a.workMinutes
            let aWorkMin = derivedWork
            let aActWorkMin: Double
            if t.percentComplete >= 100 {
                aActWorkMin = aWorkMin
            } else if derivedWork > 0 && a.workMinutes <= 0 && a.actualWorkMinutes <= 0 {
                aActWorkMin = derivedWork * Double(t.percentComplete) / 100.0
            } else {
                aActWorkMin = a.actualWorkMinutes
            }
            let aRemWork = (t.percentComplete >= 100) ? 0.0 : (a.remainingWorkMinutes ?? max(0, aWorkMin - aActWorkMin))
            let aRemCost = (t.percentComplete >= 100) ? 0.0 : (a.remainingCost ?? max(0, a.cost - a.actualCost))

            // Effective calendar for timephased / split-task working-minute calculation
            let effCal: MPPCalendar
            let effBaseCal: MPPCalendar
            if a.resourceUID >= 0, let rCal = resourceCalendarByUID[a.resourceUID] {
                effCal = rCal
                effBaseCal = baseCalByUID[rCal.baseCalendarUID] ?? baseCal
            } else if t.calendarUID > 0, let tCal = baseCalByUID[t.calendarUID] {
                effCal = tCal
                effBaseCal = tCal
            } else {
                effCal = baseCal
                effBaseCal = baseCal
            }

            // Build Assignment VarData first so FixedMeta[2..3] records the exact VarMeta count
            var rowAssnVars: [VarEntry] = []
            let bl0 = a.baselines.first(where: { $0.number == 0 })

            // Real MS Project always writes these 7 core VarMeta entries for every assignment
            rowAssnVars.append(VarEntry(uid: aUID, fieldID: 16, data: f64Data((bl0?.workMinutes ?? 0) * 1000.0)))
            rowAssnVars.append(VarEntry(uid: aUID, fieldID: 32, data: f64Data((bl0?.cost ?? 0) * 100.0)))

            let matchedTpl = a.timephasedData.isEmpty
                ? templateContoured[AssnKey(taskUID: a.taskUID, resourceUID: a.resourceUID)].flatMap { tpl in
                    (sameCalendarDay(aStart, tpl.start)
                     && sameCalendarDay(aFinish, tpl.finish)
                     && tpl.isCompleted == (t.percentComplete >= 100)
                     && tpl.isStarted == (t.percentComplete > 0 || aActWorkMin > 0)) ? tpl : nil
                }
                : nil

            let isContouredAssn: Bool
            if let tpl = matchedTpl {
                rowAssnVars.append(VarEntry(uid: aUID, fieldID: 49, data: tpl.f49))
                if let f50 = tpl.f50 {
                    rowAssnVars.append(VarEntry(uid: aUID, fieldID: 50, data: f50))
                }
                isContouredAssn = tpl.isContoured
            } else {
                let plannedTP = encodeTimephasedRemainingWork(
                    assignment: a,
                    isMilestone: t.isMilestone,
                    remainingWorkMinutes: aRemWork,
                    start: aResume,
                    finish: aFinish,
                    minutesPerDay: minPerDay,
                    calendar: effCal,
                    baseCalendar: effBaseCal
                )
                rowAssnVars.append(VarEntry(uid: aUID, fieldID: 49, data: plannedTP.data))

                let actualSegments = a.timephasedData.filter { $0.type == 2 }
                let emitField50 = (aActWorkMin > 0 || aActStart != nil || aActFinish != nil || t.percentComplete > 0 || !actualSegments.isEmpty || plannedTP.isContoured)
                if emitField50 {
                    let actualTPData = encodeTimephasedActualWork(
                        assignment: a,
                        actualWorkMinutes: aActWorkMin,
                        actualSegments: actualSegments,
                        start: aStart,
                        minutesPerDay: minPerDay,
                        calendar: effCal,
                        baseCalendar: effBaseCal
                    )
                    rowAssnVars.append(VarEntry(uid: aUID, fieldID: 50, data: actualTPData))
                }
                isContouredAssn = plannedTP.isContoured
            }

            rowAssnVars.append(VarEntry(uid: aUID, fieldID: 146, data: encodeTimestamp(bl0?.start)))
            rowAssnVars.append(VarEntry(uid: aUID, fieldID: 147, data: encodeTimestamp(bl0?.finish)))
            rowAssnVars.append(VarEntry(uid: aUID, fieldID: 267, data: f64Data(0.0)))
            rowAssnVars.append(VarEntry(uid: aUID, fieldID: 634, data: encodeTimestamp(projStart)))
            appendAssignmentBaselines(a.baselines, assignmentUID: aUID, into: &rowAssnVars)

            if let rtf = encodeRTFNotes(a.notes) {
                rowAssnVars.append(VarEntry(uid: aUID, fieldID: 71, data: rtf))
            }
            if let hlData = encodeHyperlink(a.hyperlink) {
                rowAssnVars.append(VarEntry(uid: aUID, fieldID: 150, data: hlData))
            }
            appendAssignmentExtendedAttributes(a.extendedAttributes, assignmentUID: aUID, into: &rowAssnVars)

            let assnRowVarCount = Set(rowAssnVars.map(\.fieldID)).count
            assnVarEntries.append(contentsOf: rowAssnVars)

            var fm = BinaryWriter(count: 34)
            fm.writeUInt32LE(UInt32(clamping: assnRowVarCount) << 16, at: 0) // meta[0] == 0, hi16 == exact VarMeta count
            fm.writeUInt32LE(UInt32(rowIdx * 110), at: 4)
            var fm8: UInt8 = 0x01
            if isContouredAssn { fm8 |= 0x10 } // bit 0x10 => contoured / split task (fid=40)
            if aActStart != nil || aActWorkMin > 0 { fm8 |= 0x20 } // bit 0x20 => actual work started (fid=41)
            if aActFinish != nil { fm8 |= 0x40 } // bit 0x40 => actual finish recorded (fid=42)
            fm.writeUInt8(fm8, at: 8)
            let fm9: UInt8 = ((aActFinish == nil && t.percentComplete < 100) ? 0x10 : 0x00) // fid=83
                | (a.resourceUID > 0 ? 0x20 : 0x00) // fid=84
                | 0x40 // fid=280
            fm.writeUInt8(fm9, at: 9)
            fm.writeUInt8(0xD0, at: 10)
            fm.writeUInt8(0xFF, at: 11)
            fm.writeUInt8(0xFF, at: 12)
            fm.writeUInt8(0x03, at: 13)

            var fd = BinaryWriter(count: 110)
            fd.writeInt32LE(aUID, at: 0)
            fd.writeInt32LE(a.taskUID, at: 4)
            fd.writeInt32LE(a.resourceUID, at: 8)
            fd.writeBytes(encodeTimestamp(aStart), at: 12)
            fd.writeBytes(encodeTimestamp(aFinish), at: 16)
            fd.writeBytes(encodeTimestamp(aResume), at: 20)             // RESUME (always populated in MS Project)
            fd.writeInt32LE(Int32(a.delayTenthsOfMinute), at: 24)       // ASSIGNMENT_DELAY (tenths of a minute)
            fd.writeUInt16LE(7, at: 28)                                 // LEVELING_DELAY_UNITS = days (7)
            fd.writeInt32LE(0, at: 30)                                  // LEVELING_DELAY
            fd.writeUInt16LE(a.costRateTable, at: 34)                   // COST_RATE_TABLE
            fd.writeBytes(encodeTimestamp(aStop), at: 36)               // STOP
            fd.writeDoubleLE(a.units * 10000.0, at: 46)
            fd.writeDoubleLE(aWorkMin * 1000.0, at: 54)
            fd.writeDoubleLE(aActWorkMin * 1000.0, at: 62)
            fd.writeDoubleLE((a.regularWorkMinutes ?? aWorkMin) * 1000.0, at: 70)
            fd.writeDoubleLE(aRemWork * 1000.0, at: 78)
            fd.writeDoubleLE(a.cost * 100.0, at: 86)
            fd.writeDoubleLE(a.actualCost * 100.0, at: 94)
            fd.writeDoubleLE(aRemCost * 100.0, at: 102)
            assnFD.appendBytes(fd.data)

            let rscGuid = (a.resourceUID >= 0) ? resourceGUIDByUID[a.resourceUID] : nil
            var f2m = BinaryWriter(count: 53)
            f2m.writeUInt32LE(UInt32(rowIdx * 48), at: 4)
            f2m.writeUInt8(rscGuid != nil ? 0x93 : 0x91, at: 8) // bit 0x02 => ASSIGNMENT_RESOURCE_GUID present
            f2m.writeUInt8(0x01, at: 9)
            applyVarPresenceBits(assnPresMaps, entries: rowAssnVars, fm: &fm, f2m: &f2m)
            assnFMItems.append(fm.data)
            assnF2MItems.append(f2m.data)

            var f2d = BinaryWriter(count: 48)
            f2d.writeBytes(guids.next(), at: 0)                         // ASSIGNMENT_GUID
            f2d.writeBytes(nt.guid, at: 16)                             // ASSIGNMENT_TASK_GUID
            if let rg = rscGuid {
                f2d.writeBytes(rg, at: 32)                              // ASSIGNMENT_RESOURCE_GUID
            }
            assnF2D.appendBytes(f2d.data)
        }
        let assnFixedData = assnFD.data
        let assnFixedMeta = buildFixedMeta(items: assnFMItems, totalFixedDataLen: assnFixedData.count, unk4: 4)
        let assnFixed2Data = assnF2D.data
        let assnFixed2Meta = buildFixedMeta(items: assnF2MItems, totalFixedDataLen: assnFixed2Data.count, unk4: 4)
        let (assnVarMeta, assnVar2Data) = buildVarDataStreams(assnVarEntries, categoryHi16: 0x0F40)
        let assnProps = buildProps14Stream(buildEmptyCustomFieldsProps(maxAssnKey: 0))

        // ======================================================================
        // 4F. Build TBkndOutlCode Streams (4 Default Records)
        // ======================================================================
        var ocFM: [Data] = []
        var ocFD = BinaryWriter(capacity: 64)
        var ocF2M: [Data] = []
        var ocF2D = BinaryWriter(capacity: 4 * 34)

        for i in 0..<3 {
            var fm = BinaryWriter(count: 10)
            fm.writeUInt32LE(4, at: 0)
            fm.writeUInt32LE(UInt32(ocFD.count), at: 4)
            fm.writeUInt8(0x04, at: 8)
            ocFM.append(fm.data)

            var fd = BinaryWriter(count: 16)
            fd.writeUInt16LE(UInt16(i), at: 0)
            fd.writeUInt16LE(0xFFFF, at: 2)
            fd.writeUInt16LE(0x0032, at: 14)
            ocFD.appendBytes(fd.data)

            var f2m = BinaryWriter(count: 10)
            f2m.writeUInt32LE(UInt32(i * 34), at: 4)
            ocF2M.append(f2m.data)
            ocF2D.appendZeros(34)
        }
        do {
            var fm = BinaryWriter(count: 10)
            fm.writeUInt32LE(0x0001_0000, at: 0)
            fm.writeUInt32LE(UInt32(ocFD.count), at: 4)
            fm.writeUInt8(0x93, at: 8)
            fm.writeUInt8(0x01, at: 9)
            ocFM.append(fm.data)

            var fd = BinaryWriter(count: 14)
            fd.writeUInt32LE(0xFFFF_FFFF, at: 8)
            ocFD.appendBytes(fd.data)

            var f2m = BinaryWriter(count: 10)
            f2m.writeUInt32LE(UInt32(3 * 34), at: 4)
            f2m.writeUInt8(0x0F, at: 8)
            ocF2M.append(f2m.data)

            var f2d = BinaryWriter(count: 34)
            f2d.writeBytes(guids.next(), at: 0)
            f2d.writeBytes(guids.next(), at: 16)
            ocF2D.appendBytes(f2d.data)
        }
        let ocFixedData = ocFD.data
        let ocFixedMeta = buildFixedMeta(items: ocFM, totalFixedDataLen: ocFixedData.count, unk4: 4)
        let ocFixed2Data = ocF2D.data
        let ocFixed2Meta = buildFixedMeta(items: ocF2M, totalFixedDataLen: ocFixed2Data.count, unk4: 4)
        let (ocVarMeta, ocVar2Data) = buildVarDataStreams(
            [VarEntry(uid: 0, fieldID: 23, data: Data(repeating: 0, count: 8))],
            categoryHi16: 0x1640
        )

        // ======================================================================
        // 4G. Build "   114/Props" (Full Release Project 2010 Properties + FieldMap14 + Table Stats)
        // ======================================================================
        let resolvedTitle = proj.title.isEmpty ? (rootTaskModel.name ?? "Project1") : proj.title
        let emptyZZ = Data(repeating: 0, count: 4)
        let naTS = Data(repeating: 0xFF, count: 4)
        let zero16 = Data(repeating: 0, count: 16)
        let prop00A2 = Data([0x10, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x0C, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        let prop00AE = Data([
            0x1C, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00,
            0x01, 0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00,
            0x01, 0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00
        ])
        let prop138C = Data([
            0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x00, 0x00
        ])
        let prop8ZeroHdr = Data([0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        let tsProjStart = encodeTimestamp(projStart)

        var p114Items: [PropsEntry] = [
            PropsEntry(key: 0x0240_03E8, data: BinaryWriter.encodeUTF16LEZ("TBkndTask,TBkndRsc,TBkndCal,TBkndAssn,TBkndCons,TBkndOutlCode")),
            PropsEntry(key: 0x0240_0000, data: BinaryWriter.encodeUTF16LEZZ(proj.company)),
            PropsEntry(key: 0x0240_0001, data: BinaryWriter.encodeUTF16LEZZ(proj.manager)),
            PropsEntry(key: 0x0240_0002, flag: 4, data: tsProjStart),
            PropsEntry(key: 0x0240_0003, flag: 4, data: encodeTimestamp(projFinish)),
            PropsEntry(key: 0x0240_0004, flag: 2, data: i16Data(proj.scheduleFromStart ? 1 : 0)),
            PropsEntry(key: 0x0240_0005, data: BinaryWriter.encodeUTF16LEZZ(proj.comments)),
            PropsEntry(key: 0x0240_0006, flag: 4, data: tsProjStart),
            PropsEntry(key: 0x0240_0007, flag: 4, data: tsProjStart),
            PropsEntry(key: 0x0240_0008, data: BinaryWriter.encodeUTF16LEZZ(resolvedTitle)),
            PropsEntry(key: 0x0240_0009, data: BinaryWriter.encodeUTF16LEZZ(proj.subject)),
            PropsEntry(key: 0x0240_000C, data: BinaryWriter.encodeUTF16LEZZ(proj.author)),
            PropsEntry(key: 0x0240_000D, data: BinaryWriter.encodeUTF16LEZZ(proj.keywords)),
            PropsEntry(key: 0x0240_000E, data: BinaryWriter.encodeUTF16LEZZ(baseCal.name)),
            PropsEntry(key: 0x0240_000F, flag: 2, data: i16Data(3)),
            PropsEntry(key: 0x0240_0010, data: BinaryWriter.encodeUTF16LEZZ(proj.currencySymbol.isEmpty ? "$" : proj.currencySymbol)),
            PropsEntry(key: 0x0240_0011, flag: 2, data: u16Data(proj.currencySymbolPosition.rawValue)),
            PropsEntry(key: 0x0240_0012, flag: 2, data: i16Data(proj.currencyDigits)),
            PropsEntry(key: 0x0240_0013, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0014, flag: 4, data: i32Data(0)),
            PropsEntry(key: 0x0240_0015, flag: 2, data: u16Data(proj.defaultDurationUnits.rawValue)),
            PropsEntry(key: 0x0240_0016, flag: 2, data: u16Data(proj.defaultWorkUnits)),
            PropsEntry(key: 0x0240_0017, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0018, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0019, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_001A, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_001B, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_001C, flag: 2, data: u16Data(proj.defaultStartTime.tenthsOfMinute)),
            PropsEntry(key: 0x0240_001D, flag: 4, data: i32Data(proj.minutesPerDay)),
            PropsEntry(key: 0x0240_001E, flag: 4, data: i32Data(proj.minutesPerWeek)),
            PropsEntry(key: 0x0240_001F, flag: 9, data: f64Data(proj.defaultStandardRate)),
            PropsEntry(key: 0x0240_0020, flag: 9, data: f64Data(proj.defaultOvertimeRate)),
            PropsEntry(key: 0x0240_0021, flag: 2, data: u16Data(proj.defaultFinishTime.tenthsOfMinute)),
            PropsEntry(key: 0x0240_0024, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0025, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0026, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0027, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0028, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0029, data: guids.next()),
            PropsEntry(key: 0x0240_002A, flag: 2, data: i16Data(-1)),
            PropsEntry(key: 0x0240_002B, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_002C, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_002D, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_002E, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_002F, flag: 2, data: i16Data(2)),
            PropsEntry(key: 0x0240_0030, flag: 2, data: i16Data(2)),
            PropsEntry(key: 0x0240_0031, flag: 2, data: u16Data(proj.defaultTaskType.rawValue)),
            PropsEntry(key: 0x0240_0032, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_0033, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_0034, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_0035, flag: 2, data: i16Data(2)),
            PropsEntry(key: 0x0240_0036, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_0037, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_0038, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_0039, flag: 2, data: i16Data(proj.multipleCriticalPaths ? 1 : 0)),
            PropsEntry(key: 0x0240_003A, flag: 2, data: i16Data(proj.honorConstraints ? 0 : 1)), // Inverted in MPP14!
            PropsEntry(key: 0x0240_003B, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_003C, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_003D, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_003E, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_003F, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_0041, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0042, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0043, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0044, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0045, flag: 4, data: encodeTimestamp(proj.statusDate)),
            PropsEntry(key: 0x0240_0046, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_0047, flag: 2, data: i16Data(3)),
            PropsEntry(key: 0x0240_0049, data: BinaryWriter.encodeUTF16LEZZ(proj.category)),
            PropsEntry(key: 0x0240_004B, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_004D, flag: 2, data: i16Data(2)),
            PropsEntry(key: 0x0240_004E, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_004F, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_0050, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_0051, flag: 4, data: i32Data(1033)),
            PropsEntry(key: 0x0240_0052, flag: 4, data: i32Data(1)),
            PropsEntry(key: 0x0240_0053, flag: 4, data: i32Data(1033)),
            PropsEntry(key: 0x0240_0054, flag: 4, data: i32Data(1)),
            PropsEntry(key: 0x0240_0055, flag: 4, data: i32Data(1200)),
            PropsEntry(key: 0x0240_0056, flag: 4, data: i32Data(1200)),
            PropsEntry(key: 0x0240_0057, flag: 4, data: i32Data(1033)),
            PropsEntry(key: 0x0240_0058, flag: 4, data: i32Data(1)),
            PropsEntry(key: 0x0240_0059, flag: 4, data: i32Data(1033)),
            PropsEntry(key: 0x0240_005A, flag: 4, data: i32Data(1)),
            PropsEntry(key: 0x0240_005B, flag: 4, data: i32Data(1200)),
            PropsEntry(key: 0x0240_005C, flag: 4, data: i32Data(1200)),
            PropsEntry(key: 0x0240_005D, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_005E, flag: 4, data: i32Data(1033)),
            PropsEntry(key: 0x0240_1394, data: encodeSystemTime16(projStart)),
            PropsEntry(key: 0x0240_00A2, data: prop00A2),
            PropsEntry(key: 0x0240_00AE, data: prop00AE),
            PropsEntry(key: 0x0240_0084, flag: 4, data: i32Data(0)),
            PropsEntry(key: 0x0240_00A4, flag: 4, data: i32Data(0)),
            PropsEntry(key: 0x0240_00A5, flag: 4, data: i32Data(0)),
            PropsEntry(key: 0x0240_00AF, flag: 4, data: i32Data(0)),
            PropsEntry(key: 0x0240_1388, data: encodeCalendarHours420(baseCal, isBase: true)),
            PropsEntry(key: 0x0240_1389, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_138A, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_138B, data: emptyZZ),
            PropsEntry(key: 0x0240_138C, data: prop138C),
            PropsEntry(key: 0x0240_138D, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_138E, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_138F, flag: 2, data: i16Data(proj.daysPerMonth)),
            PropsEntry(key: 0x0240_1395, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_1396, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_1397, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_1398, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_1399, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_139A, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_139B, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_139C, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_139D, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_139E, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_139F, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_13A0, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13A1, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13A2, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13A3, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13A4, flag: 2, data: i16Data(4)),
            PropsEntry(key: 0x0240_13A9, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13A5, data: emptyZZ),
            PropsEntry(key: 0x0240_13AB, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13AC, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13AD, data: emptyZZ),
            PropsEntry(key: 0x0240_13AE, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_13AF, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13B0, data: emptyZZ),
            PropsEntry(key: 0x0240_13B1, flag: 4, data: tsProjStart),
            PropsEntry(key: 0x0240_13B2, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13B3, data: emptyZZ),
            PropsEntry(key: 0x0240_13B5, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13B6, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13B7, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13B8, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13B9, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13BA, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13BB, data: BinaryWriter.encodeUTF16LEZZ(proj.currencyCode.isEmpty ? "USD" : proj.currencyCode)),
            PropsEntry(key: 0x0240_1390, data: prop8ZeroHdr),
            PropsEntry(key: 0x0240_13A8, data: prop8ZeroHdr),
            PropsEntry(key: 0x0240_13C5, data: Data(repeating: 0, count: 8)),
            PropsEntry(key: 0x0240_1391, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_1392, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_1393, data: BinaryWriter.encodeUTF16LEZZ(baseCal.name)),
            PropsEntry(key: 0x0240_13C2, data: defaultBaseCalGUID),
            PropsEntry(key: 0x0240_13BD, data: zero16),
            PropsEntry(key: 0x0240_13C3, data: zero16),
            PropsEntry(key: 0x0240_13BE, data: Data(repeating: 0, count: 2)),
            PropsEntry(key: 0x0240_13BF, flag: 4, data: naTS),
            PropsEntry(key: 0x0240_13C0, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13C1, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_13C8, flag: 2, data: i16Data(proj.newTasksAreManual ? 1 : 0)),
            PropsEntry(key: 0x0240_13C9, flag: 4, data: i32Data(0x0000_372E)),
            PropsEntry(key: 0x0240_13CA, flag: 4, data: i32Data(0)),
            PropsEntry(key: 0x0240_13CC, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_13CB, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_13CD, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_13CF, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13D0, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0240_13D1, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0240_13CE, flag: 4, data: naTS)
        ]

        let tableSpecs: [(tblId: Int, schemaId: Int, itemCnt: Int, v2dLen: Int, fdRow: Int, f2dRow: Int)] = [
            (1, 0x14, taskFMItems.count, taskVar2Data.count, 206, 64),
            (2, 0x15, rscFMItems.count,  rscVar2Data.count,  188, 40),
            (3, 0x16, calFMItems.count,  calVar2Data.count,  12,  48),
            (4, 0x17, assnFMItems.count, assnVar2Data.count, 110, 48),
            (5, 0x18, consFMItems.count, consVar2Data.count, 20,  48),
            (8, 0x19, ocFM.count,        ocVar2Data.count,   14,  34)
        ]
        for ts in tableSpecs {
            let sch = MPPFieldSchema14.dataSchema(for: ts.schemaId)
            p114Items.append(contentsOf: [
                PropsEntry(key: (0x0100 << 16) | ts.tblId, flag: 4, data: i32Data(Int32(ts.itemCnt))),
                PropsEntry(key: (0x0200 << 16) | ts.tblId, flag: 4, data: i32Data(0)),
                PropsEntry(key: (0x0080 << 16) | ts.tblId, flag: 4, data: i32Data(0)),
                PropsEntry(key: (0x0001 << 16) | ts.tblId, flag: 4, data: i32Data(Int32(ts.v2dLen))),
                PropsEntry(key: (0x0400 << 16) | ts.tblId, flag: 4, data: i32Data(Int32(sch.block0Count))),
                PropsEntry(key: (0x0040 << 16) | ts.tblId, flag: 4, data: i32Data(Int32(ts.fdRow))),
                PropsEntry(key: (0x0300 << 16) | ts.schemaId, flag: 0, data: sch.block0Data),
                PropsEntry(key: (0x0002 << 16) | ts.schemaId, flag: 0, data: sch.fullData),
                PropsEntry(key: (0x0003 << 16) | ts.tblId, flag: 4, data: i32Data(Int32(sch.totalCount))),
                PropsEntry(key: (0x0004 << 16) | ts.tblId, flag: 4, data: i32Data(Int32(ts.f2dRow))),
                PropsEntry(key: (0x0005 << 16) | ts.tblId, flag: 4, data: i32Data(-1))
            ])
        }
        let props114Stream = buildProps14Stream(p114Items)

        // ======================================================================
        // 4H. Build Root Props14 & [MS-OLEPS] PropertySet Streams
        // ======================================================================
        let props14Stream = buildProps14Stream([
            PropsEntry(key: 0x3540_000C, data: BinaryWriter.encodeUTF16LEZ("14,0,4751,1000")),
            PropsEntry(key: 0x3540_0010, data: BinaryWriter.encodeUTF16LEZ("14,0,4751,1000")),
            PropsEntry(key: 0x0240_000F, flag: 2, data: i16Data(3)),
            PropsEntry(key: 0x3540_0008, data: BinaryWriter.encodeUTF16LEZ(proj.name.isEmpty ? "Project1.mpp" : proj.name)),
            PropsEntry(key: 0x3540_0000, data: Data([0])),
            PropsEntry(key: 0x3540_0001, data: Data([0])),
            PropsEntry(key: 0x0240_0051, flag: 4, data: i32Data(1033)),
            PropsEntry(key: 0x0240_0052, flag: 4, data: i32Data(1)),
            PropsEntry(key: 0x0240_0053, flag: 4, data: i32Data(1033)),
            PropsEntry(key: 0x0240_0054, flag: 4, data: i32Data(1)),
            PropsEntry(key: 0x0240_0055, flag: 4, data: i32Data(1200)),
            PropsEntry(key: 0x0240_0056, flag: 4, data: i32Data(1200)),
            PropsEntry(key: 0x0240_0057, flag: 4, data: i32Data(1033)),
            PropsEntry(key: 0x0240_0058, flag: 4, data: i32Data(1)),
            PropsEntry(key: 0x0240_0059, flag: 4, data: i32Data(1033)),
            PropsEntry(key: 0x0240_005A, flag: 4, data: i32Data(1)),
            PropsEntry(key: 0x0240_005B, flag: 4, data: i32Data(1200)),
            PropsEntry(key: 0x0240_005C, flag: 4, data: i32Data(1200)),
            PropsEntry(key: 0x3540_0002, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x3540_000F, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x3540_000A, flag: 2, data: i16Data(1))
        ])

        let summaryInfoStream = OLEPropertySetWriter.build(
            fmtid: OLEPropertySetWriter.summaryInformationFMTID,
            stringProperties: [
                (2, resolvedTitle),
                (3, proj.subject),
                (4, proj.author),
                (5, proj.keywords),
                (6, proj.comments),
                (18, "Microsoft Office Project")
            ]
        )

        let docSummaryInfoStream = OLEPropertySetWriter.build(
            fmtid: OLEPropertySetWriter.docSummaryInformationFMTID,
            stringProperties: [
                (2, proj.category),
                (14, proj.manager),
                (15, proj.company)
            ]
        )

        // ======================================================================
        // 4I. Build or Merge "   214" View Presentation Storage
        // ======================================================================
        let visibleTaskUIDs = allTasks.dropFirst().map(\.uid)
        let cedlBuilt = buildCEdlNode(visibleTaskUIDs: visibleTaskUIDs, guids: &guids)

        var storage214: CFBNode
        let isTemplateMode: Bool
        if let templateData = options.templateMPPData {
            isTemplateMode = true
            storage214 = try extractAndUpdateTemplateViewStorage(
                templateData: templateData,
                cedlNode: cedlBuilt.node,
                cedlVar2DataLen: cedlBuilt.var2DataLength,
                showProjectSummaryTask: proj.showProjectSummaryTask
            )
        } else {
            isTemplateMode = false
            storage214 = buildSynthesized214Storage(
                baseCalendarName: baseCal.name,
                showProjectSummaryTask: proj.showProjectSummaryTask,
                cedlNode: cedlBuilt.node,
                cedlVar2DataLen: cedlBuilt.var2DataLength,
                guids: &guids
            )
        }
        if let activeFormatting = options.formatting ?? proj.formatting {
            applyFormatting(
                activeFormatting,
                to: &storage214,
                tasks: allTasks,
                baseCalendarName: baseCal.name,
                isTemplate: isTemplateMode,
                guids: &guids
            )
        }

        let storage114 = CFBNode.storage("   114", children: [
            .stream("Props", data: props114Stream),
            .storage("TBkndCal", children: [
                .stream("FixedMeta", data: calFixedMeta),
                .stream("FixedData", data: calFixedData),
                .stream("Fixed2Meta", data: calFixed2Meta),
                .stream("Fixed2Data", data: calFixed2Data),
                .stream("VarMeta", data: calVarMeta),
                .stream("Var2Data", data: calVar2Data)
            ]),
            .storage("TBkndTask", children: [
                .stream("Props", data: taskProps),
                .stream("FixedMeta", data: taskFixedMeta),
                .stream("FixedData", data: taskFixedData),
                .stream("Fixed2Meta", data: taskFixed2Meta),
                .stream("Fixed2Data", data: taskFixed2Data),
                .stream("VarMeta", data: taskVarMeta),
                .stream("Var2Data", data: taskVar2Data)
            ]),
            .storage("TBkndRsc", children: [
                .stream("Props", data: rscProps),
                .stream("FixedMeta", data: rscFixedMeta),
                .stream("FixedData", data: rscFixedData),
                .stream("Fixed2Meta", data: rscFixed2Meta),
                .stream("Fixed2Data", data: rscFixed2Data),
                .stream("VarMeta", data: rscVarMeta),
                .stream("Var2Data", data: rscVar2Data)
            ]),
            .storage("TBkndAssn", children: [
                .stream("Props", data: assnProps),
                .stream("FixedMeta", data: assnFixedMeta),
                .stream("FixedData", data: assnFixedData),
                .stream("Fixed2Meta", data: assnFixed2Meta),
                .stream("Fixed2Data", data: assnFixed2Data),
                .stream("VarMeta", data: assnVarMeta),
                .stream("Var2Data", data: assnVar2Data)
            ]),
            .storage("TBkndCons", children: [
                .stream("FixedMeta", data: consFixedMeta),
                .stream("FixedData", data: consFixedData),
                .stream("Fixed2Meta", data: consFixed2Meta),
                .stream("Fixed2Data", data: consFixed2Data),
                .stream("VarMeta", data: consVarMeta),
                .stream("Var2Data", data: consVar2Data)
            ]),
            .storage("TBkndOutlCode", children: [
                .stream("FixedMeta", data: ocFixedMeta),
                .stream("FixedData", data: ocFixedData),
                .stream("Fixed2Meta", data: ocFixed2Meta),
                .stream("Fixed2Data", data: ocFixed2Data),
                .stream("VarMeta", data: ocVarMeta),
                .stream("Var2Data", data: ocVar2Data)
            ])
        ])

        let root = CFBNode.root(children: [
            .stream("\u{0001}CompObj", data: buildCompObj()),
            .stream("\u{0005}SummaryInformation", data: summaryInfoStream),
            .stream("\u{0005}DocumentSummaryInformation", data: docSummaryInfoStream),
            .stream("Props14", data: props14Stream),
            storage114,
            storage214
        ])

        return CFBContainer.serialize(root)
    }

    // MARK: - View Storage ("   214") Synthesis & Template Merging

    private static func buildCEdlNode(visibleTaskUIDs: [Int32], guids: inout GUIDGenerator) -> (node: CFBNode, var2DataLength: Int) {
        var cedlFD = BinaryWriter(count: 160)
        cedlFD.writeUInt32LE(1, at: 0)
        cedlFD.writeUInt16LE(6, at: 108)
        cedlFD.writeUInt16LE(16, at: 110)
        cedlFD.writeUInt32LE(1, at: 116)
        cedlFD.writeUInt32LE(1, at: 120)
        cedlFD.writeUInt32LE(1, at: 124)
        cedlFD.writeUInt32LE(1, at: 128) // filterID = 1
        cedlFD.writeUInt32LE(1, at: 140)
        cedlFD.writeBytes(guids.next(), at: 144)

        var cedlFM0 = BinaryWriter(count: 11)
        cedlFM0.writeUInt32LE(0x0001_0000, at: 0)
        cedlFM0.writeUInt8(0xF7, at: 8)
        cedlFM0.writeUInt8(0xBF, at: 9)
        let cedlFM = buildFixedMeta(items: [cedlFM0.data], totalFixedDataLen: 160, unk4: 4)

        var viewContents = BinaryWriter(capacity: visibleTaskUIDs.count * 4 + 12)
        for uid in visibleTaskUIDs {
            viewContents.appendInt32LE(uid)
        }
        viewContents.appendUInt32LE(0x000F_FDC0)
        viewContents.appendUInt32LE(0)
        viewContents.appendUInt32LE(0)
        let cedlProps = buildProps14Stream([
            PropsEntry(key: 641728536, data: BinaryWriter.encodeUTF16LEZ("&Gantt Chart")),
            PropsEntry(key: 641728537, data: BinaryWriter.encodeUTF16LEZ("&Entry")),
            PropsEntry(key: 641728565, flag: 5, data: viewContents.data)
        ])
        let (cedlVM, cedlV2D) = buildVarDataStreams(
            [VarEntry(uid: 1, fieldID: 6, data: cedlProps)],
            categoryHi16: 0x2040
        )
        let node = CFBNode.storage("CEdl", children: [
            .stream("FixedMeta", data: cedlFM),
            .stream("FixedData", data: cedlFD.data),
            .stream("VarMeta", data: cedlVM),
            .stream("Var2Data", data: cedlV2D)
        ])
        return (node, cedlV2D.count)
    }

    private static func buildSynthesized214Storage(
        baseCalendarName: String,
        showProjectSummaryTask: Bool,
        cedlNode: CFBNode,
        cedlVar2DataLen: Int,
        guids: inout GUIDGenerator
    ) -> CFBNode {
        // CTable: 1 "&Entry" table
        let entryCols: [(fieldType: Int, width: UInt8, alignTitle: UInt8, alignData: UInt8, title: String)] = [
            (0x0B40_0017, 6,  1, 2, ""),
            (0x0B40_00CD, 6,  1, 0, ""),
            (0x0B40_0501, 8,  1, 0, ""),
            (0x0B40_000E, 24, 0, 0, "Task Name"),
            (0x0B40_001D, 12, 0, 2, "Duration"),
            (0x0B40_0023, 14, 0, 2, "Start"),
            (0x0B40_0024, 14, 0, 2, "Finish"),
            (0x0B40_0030, 12, 0, 0, "Predecessors"),
            (0x0B40_0032, 18, 0, 0, "Resource Names")
        ]
        var colWriter = BinaryWriter(capacity: 12 + entryCols.count * 115)
        colWriter.appendUInt32LE(1)
        colWriter.appendUInt16LE(UInt16(entryCols.count - 1))
        colWriter.appendUInt16LE(0xFF01)
        colWriter.appendUInt32LE(6)
        for col in entryCols {
            var cb = BinaryWriter(count: 115)
            cb.writeInt32LE(Int32(truncatingIfNeeded: col.fieldType), at: 0)
            cb.writeUInt8(col.width, at: 4)
            cb.writeUInt8(col.alignTitle, at: 5)
            cb.writeUInt8(col.alignData, at: 7)
            if !col.title.isEmpty {
                cb.writeBytes(BinaryWriter.encodeUTF16LEZ(col.title), at: 13)
            }
            colWriter.appendBytes(cb.data)
        }

        var ctableFD = BinaryWriter(count: 230)
        ctableFD.writeUInt32LE(1, at: 0)
        ctableFD.writeBytes(BinaryWriter.encodeUTF16LEZ("&Entry"), at: 4)
        ctableFD.writeUInt16LE(0, at: 108)
        ctableFD.writeBytes(guids.next(), at: 214)
        var ctableFM0 = BinaryWriter(count: 10)
        ctableFM0.writeUInt32LE(0x0001_0000, at: 0)
        ctableFM0.writeUInt8(0x9F, at: 8)
        let ctableFM = buildFixedMeta(items: [ctableFM0.data], totalFixedDataLen: 230, unk4: 4)
        let (ctableVM, ctableV2D) = buildVarDataStreams(
            [VarEntry(uid: 1, fieldID: 6, data: colWriter.data)],
            categoryHi16: 0x2040
        )

        // CFilter: 1 "&All Tasks" filter
        var cfilterFD = BinaryWriter(count: 230)
        cfilterFD.writeUInt32LE(1, at: 0)
        cfilterFD.writeBytes(BinaryWriter.encodeUTF16LEZ("&All Tasks"), at: 4)
        cfilterFD.writeBytes(guids.next(), at: 214)
        var cfilterFM0 = BinaryWriter(count: 10)
        cfilterFM0.writeUInt32LE(0x0001_0000, at: 0)
        cfilterFM0.writeUInt8(0x9F, at: 8)
        let cfilterFM = buildFixedMeta(items: [cfilterFM0.data], totalFixedDataLen: 230, unk4: 4)
        var cfilterCrit = BinaryWriter(count: 104)
        cfilterCrit.writeUInt32LE(1, at: 0)
        cfilterCrit.writeUInt8(1, at: 4)
        let (cfilterVM, cfilterV2D) = buildVarDataStreams(
            [VarEntry(uid: 1, fieldID: 6, data: cfilterCrit.data)],
            categoryHi16: 0x2040
        )

        // CGrouping: 2 "&No Group" entries (Task & Resource)
        var cgroupFD = BinaryWriter(count: 460)
        cgroupFD.writeUInt32LE(1, at: 0)
        cgroupFD.writeBytes(BinaryWriter.encodeUTF16LEZ("&No Group"), at: 4)
        cgroupFD.writeBytes(guids.next(), at: 214)
        cgroupFD.writeUInt32LE(2, at: 230)
        cgroupFD.writeBytes(BinaryWriter.encodeUTF16LEZ("&No Group"), at: 234)
        cgroupFD.writeUInt16LE(1, at: 230 + 108)
        cgroupFD.writeBytes(guids.next(), at: 444)
        var cgFM0 = BinaryWriter(count: 10)
        cgFM0.writeUInt32LE(0x0001_0000, at: 0)
        cgFM0.writeUInt32LE(0, at: 4)
        cgFM0.writeUInt8(0x9F, at: 8)
        var cgFM1 = BinaryWriter(count: 10)
        cgFM1.writeUInt32LE(0x0001_0000, at: 0)
        cgFM1.writeUInt32LE(230, at: 4)
        cgFM1.writeUInt8(0x9F, at: 8)
        let cgroupFM = buildFixedMeta(items: [cgFM0.data, cgFM1.data], totalFixedDataLen: 460, unk4: 4)
        var g1 = BinaryWriter(count: 12); g1.writeUInt32LE(1, at: 0); g1.writeUInt16LE(1, at: 9)
        var g2 = BinaryWriter(count: 12); g2.writeUInt32LE(2, at: 0); g2.writeUInt16LE(1, at: 9)
        let (cgroupVM, cgroupV2D) = buildVarDataStreams(
            [VarEntry(uid: 1, fieldID: 6, data: g1.data), VarEntry(uid: 2, fieldID: 6, data: g2.data)],
            categoryHi16: 0x2040
        )

        // CV_iew: 1 "&Gantt Chart" view (verified WINPROJ.EXE-native 41,363-byte STYLE_DATA & metadata flags)
        var cviewFD = BinaryWriter(count: 138)
        cviewFD.writeUInt32LE(1, at: 0)
        cviewFD.writeBytes(BinaryWriter.encodeUTF16LEZ("&Gantt Chart"), at: 4)
        cviewFD.writeUInt16LE(2, at: 108)
        cviewFD.writeUInt16LE(0, at: 110)
        cviewFD.writeUInt16LE(1, at: 112) // ViewType.GANTT_CHART = 1
        cviewFD.writeUInt16LE(0x00D2, at: 114)
        cviewFD.writeBytes(guids.next(), at: 122)
        var cvFM0 = BinaryWriter(count: 10)
        cvFM0.writeUInt32LE(0x0001_0000, at: 0)
        cvFM0.writeUInt8(0xFF, at: 8)
        cvFM0.writeUInt8(0x06, at: 9)
        let cviewFM = buildFixedMeta(items: [cvFM0.data], totalFixedDataLen: 138, unk4: 4)

        let styleData = buildDefaultGanttStyleData41363(baseCalendarName: baseCalendarName)

        let cviewProps = buildProps14Stream([
            PropsEntry(key: 574619655, flag: 23, data: ganttTableProps37),
            PropsEntry(key: 574619658, flag: 12, data: BinaryWriter.encodeUTF16LEZ("&Entry")),
            PropsEntry(key: 574619659, flag: 12, data: BinaryWriter.encodeUTF16LEZ("&All Tasks")),
            PropsEntry(key: 574619672, flag: 12, data: BinaryWriter.encodeUTF16LEZ("&No Group")),
            PropsEntry(key: 574619656, flag: 25, data: styleData)
        ])
        let (cviewVM, cviewV2D) = buildVarDataStreams(
            [VarEntry(uid: 1, fieldID: 6, data: cviewProps)],
            categoryHi16: 0x2040
        )

        let emptyFM16 = buildFixedMeta(items: [], totalFixedDataLen: 0, unk4: 4)
        let (emptyVM24, _) = buildVarDataStreams([], categoryHi16: 0x2040)

        // 214/Props: Full 8,710-byte FontBase table (u16=64 + 128 x 68-byte slots + 4 zero bytes)
        var fontBases = BinaryWriter(count: 2 + 128 * 68 + 4)
        fontBases.writeUInt16LE(64, at: 0)
        // Slot 0: Calibri 11pt
        fontBases.writeUInt16LE(2, at: 2)
        fontBases.writeUInt16LE(11, at: 4)
        fontBases.writeBytes(BinaryWriter.encodeUTF16LEZ("Calibri"), at: 6)
        // Slot 1: Arial 10pt
        fontBases.writeUInt16LE(2, at: 70)
        fontBases.writeUInt16LE(10, at: 72)
        fontBases.writeBytes(BinaryWriter.encodeUTF16LEZ("Arial"), at: 74)

        var viewGuidStr258 = BinaryWriter(count: 258)
        viewGuidStr258.writeBytes(BinaryWriter.encodeUTF16LEZ("{A1B2C3D4-E5F6-4789-ABCD-0123456789AB}"), at: 0)

        var activeView106 = BinaryWriter(count: 106)
        activeView106.writeBytes(BinaryWriter.encodeUTF16LEZ("&Gantt Chart"), at: 0)
        let emptyView106 = Data(repeating: 0, count: 106)
        let zeros514 = Data(repeating: 0, count: 514)
        let zeros522 = Data(repeating: 0, count: 522)
        let ribxHeader26 = Data([
            0x1A, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00,
            0x01, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00,
            0x58, 0x42, 0x49, 0x52, 0x0C, 0x00, 0x00, 0x00,
            0x00, 0x00
        ])

        var p214Items: [PropsEntry] = [
            PropsEntry(key: 0x0240_03E8, data: BinaryWriter.encodeUTF16LEZ("CV_iew,CFilter,CTable,CReport,CUdm,CEdl,CCommandBar,CMap,CVba,CGrouping")),
            PropsEntry(key: 0x0340_0000, data: fontBases.data),
            PropsEntry(key: 0x0340_0001, data: viewGuidStr258.data),
            PropsEntry(key: 0x0340_0002, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_0003, flag: 4, data: i32Data(0)),
            PropsEntry(key: 0x0340_0004, flag: 4, data: i32Data(0)),
            PropsEntry(key: 0x0340_0005, flag: 4, data: i32Data(1200)),
            PropsEntry(key: 0x0340_0006, flag: 4, data: i32Data(900)),
            PropsEntry(key: 0x0340_0007, data: activeView106.data),
            PropsEntry(key: 0x0340_0008, data: emptyView106),
            PropsEntry(key: 0x0340_0009, flag: 2, data: i16Data(showProjectSummaryTask ? 1 : 0)),
            PropsEntry(key: 0x0340_000A, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_000C, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0340_000D, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0340_000E, data: zeros514),
            PropsEntry(key: 0x0340_000F, data: zeros514),
            PropsEntry(key: 0x0340_0010, flag: 2, data: i16Data(12)),
            PropsEntry(key: 0x0340_0011, flag: 2, data: i16Data(5)),
            PropsEntry(key: 0x0340_0012, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_0014, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_0015, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_0016, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0340_0017, flag: 2, data: i16Data(-1)),
            PropsEntry(key: 0x0340_0018, flag: 2, data: i16Data(-1)),
            PropsEntry(key: 0x0340_0019, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_001A, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_001B, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_001C, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_001D, flag: 4, data: i32Data(-1)),
            PropsEntry(key: 0x0340_001E, flag: 4, data: i32Data(-1)),
            PropsEntry(key: 0x0340_001F, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0340_0020, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_0021, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0340_0026, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0340_0027, data: zeros522),
            PropsEntry(key: 0x0340_0028, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_0029, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0340_002A, data: zeros514),
            PropsEntry(key: 0x0340_002B, flag: 2, data: i16Data(0)),
            PropsEntry(key: 0x0340_002C, flag: 4, data: i32Data(0)),
            PropsEntry(key: 0x0340_002D, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_002E, flag: 2, data: i16Data(1)),
            PropsEntry(key: 0x0340_0031, flag: 4, data: i32Data(0x0080_0080)),
            PropsEntry(key: 0x0340_0032, flag: 4, data: i32Data(0x00FF_0000)),
            PropsEntry(key: 0x0340_0033, data: ribxHeader26)
        ]
        let v214Specs: [(id: Int, schemaId: Int?, cnt: Int, v2d: Int, fdRow: Int)] = [
            (1,  0x23, 1, cviewV2D.count,   138),
            (2,  0x26, 1, cfilterV2D.count, 230),
            (3,  0x24, 1, ctableV2D.count,  230),
            (4,  0x2A, 0, 0,                134),
            (5,  0x2C, 0, 0,                128),
            (7,  0x40, 1, cedlVar2DataLen,  160),
            (8,  0x4E, 0, 0,                20),
            (9,  0x6B, 0, 0,                126),
            (10, nil,  0, 0,                0),
            (11, 0xA2, 2, cgroupV2D.count,  230)
        ]
        for vs in v214Specs {
            let sch = vs.schemaId.map { MPPFieldSchema14.viewSchema(for: $0) }
            p214Items.append(contentsOf: [
                PropsEntry(key: (0x0100 << 16) | vs.id, flag: 4, data: i32Data(Int32(vs.cnt))),
                PropsEntry(key: (0x0200 << 16) | vs.id, flag: 4, data: i32Data(0)),
                PropsEntry(key: (0x0080 << 16) | vs.id, flag: 4, data: i32Data(0)),
                PropsEntry(key: (0x0001 << 16) | vs.id, flag: 4, data: i32Data(Int32(vs.v2d))),
                PropsEntry(key: (0x0400 << 16) | vs.id, flag: 4, data: i32Data(Int32((sch?.count ?? 0) / 28))),
                PropsEntry(key: (0x0040 << 16) | vs.id, flag: 4, data: i32Data(Int32(vs.fdRow)))
            ])
            if let sid = vs.schemaId, let sData = sch {
                p214Items.append(PropsEntry(key: (0x0300 << 16) | sid, flag: 0, data: sData))
            }
        }
        let props214Stream = buildProps14Stream(p214Items)

        return CFBNode.storage("   214", children: [
            .stream("Props", data: props214Stream),
            .storage("CTable", children: [
                .stream("FixedMeta", data: ctableFM),
                .stream("FixedData", data: ctableFD.data),
                .stream("VarMeta", data: ctableVM),
                .stream("Var2Data", data: ctableV2D)
            ]),
            .storage("CFilter", children: [
                .stream("FixedMeta", data: cfilterFM),
                .stream("FixedData", data: cfilterFD.data),
                .stream("VarMeta", data: cfilterVM),
                .stream("Var2Data", data: cfilterV2D)
            ]),
            .storage("CGrouping", children: [
                .stream("FixedMeta", data: cgroupFM),
                .stream("FixedData", data: cgroupFD.data),
                .stream("VarMeta", data: cgroupVM),
                .stream("Var2Data", data: cgroupV2D)
            ]),
            .storage("CV_iew", children: [
                .stream("FixedMeta", data: cviewFM),
                .stream("FixedData", data: cviewFD.data),
                .stream("VarMeta", data: cviewVM),
                .stream("Var2Data", data: cviewV2D)
            ]),
            cedlNode,
            .storage("CMap", children: [
                .stream("FixedMeta", data: emptyFM16),
                .stream("FixedData", data: Data()),
                .stream("VarMeta", data: emptyVM24),
                .stream("Var2Data", data: Data())
            ]),
            .storage("CUdm", children: [
                .stream("FixedMeta", data: emptyFM16),
                .stream("FixedData", data: Data()),
                .stream("VarMeta", data: emptyVM24),
                .stream("Var2Data", data: Data())
            ]),
            .storage("CReport", children: [
                .stream("FixedMeta", data: emptyFM16),
                .stream("FixedData", data: Data()),
                .stream("VarMeta", data: emptyVM24),
                .stream("Var2Data", data: Data())
            ]),
            .storage("CCommandBar", children: [
                .stream("FixedMeta", data: emptyFM16),
                .stream("FixedData", data: Data()),
                .stream("VarMeta", data: emptyVM24),
                .stream("2a400000_ffffffff", data: Data(repeating: 0, count: 8))
            ]),
            .storage("CVba", children: [])
        ])
    }

    private static func extractAndUpdateTemplateViewStorage(
        templateData: Data,
        cedlNode: CFBNode,
        cedlVar2DataLen: Int,
        showProjectSummaryTask: Bool
    ) throws -> CFBNode {
        let templateRoot = try CFBContainer.deserialize(templateData)
        guard var view214 = templateRoot.children.first(where: { $0.type == .storage && $0.name == "   214" }) else {
            throw MPPWriterError.invalidTemplateMPP("Template MPP does not contain an MPP14 '   214' view storage")
        }

        // Replace CEdl so saved view contents match the new project's task UIDs rather than stale template UIDs
        if let cedlIdx = view214.children.firstIndex(where: { $0.name == "CEdl" }) {
            view214.children[cedlIdx] = cedlNode
        } else {
            view214.children.append(cedlNode)
        }

        // Update CEdl item count (0x01000007), Var2Data length (0x00010007), FixedData row size (0x00400007),
        // CEdl schema (0x03000040 / 0x04000007), and ShowProjectSummaryTask (54525961) in 214/Props
        if let propsIdx = view214.children.firstIndex(where: { $0.type == .stream && $0.name == "Props" }) {
            var entries = parseProps14Stream(view214.children[propsIdx].data)
            let cntKey = Int32(truncatingIfNeeded: (0x0100 << 16) | 7)
            let aux1Key = Int32(truncatingIfNeeded: (0x0200 << 16) | 7)
            let aux2Key = Int32(truncatingIfNeeded: (0x0080 << 16) | 7)
            let v2dKey = Int32(truncatingIfNeeded: (0x0001 << 16) | 7)
            let fdRowKey = Int32(truncatingIfNeeded: (0x0040 << 16) | 7)
            let schCntKey = Int32(truncatingIfNeeded: (0x0400 << 16) | 7)
            let schDataKey = Int32(truncatingIfNeeded: (0x0300 << 16) | 0x40)
            let showSummaryKey: Int32 = 54525961
            let cedlSchema = MPPFieldSchema14.viewSchema(for: 0x40)
            var sawShowSummary = false

            for i in entries.indices {
                if entries[i].fullKey == cntKey {
                    entries[i].data = i32Data(1)
                } else if entries[i].fullKey == aux1Key || entries[i].fullKey == aux2Key {
                    entries[i].data = i32Data(0)
                } else if entries[i].fullKey == v2dKey {
                    entries[i].data = i32Data(Int32(cedlVar2DataLen))
                } else if entries[i].fullKey == fdRowKey {
                    entries[i].data = i32Data(160)
                } else if entries[i].fullKey == schCntKey {
                    entries[i].data = i32Data(Int32(cedlSchema.count / 28))
                } else if entries[i].fullKey == schDataKey {
                    entries[i].data = cedlSchema
                } else if entries[i].fullKey == showSummaryKey {
                    entries[i].data = i16Data(showProjectSummaryTask ? 1 : 0)
                    sawShowSummary = true
                }
            }
            if !sawShowSummary {
                entries.append(PropsEntry(key: Int(showSummaryKey), flag: 2, data: i16Data(showProjectSummaryTask ? 1 : 0)))
            }
            view214.children[propsIdx].data = buildProps14Stream(entries)
        }

        return view214
    }

    // MARK: - Task, Resource & Assignment Baselines and Extended Attributes

    private struct TaskBaselineFieldSet {
        let estStart: UInt16
        let estFin: UInt16
        let cost: UInt16
        let work: UInt16
        let estDur: UInt16
        let units: UInt16
        let start: UInt16
        let fin: UInt16
        let dur: UInt16
    }

    private static let taskBaselineFields: [TaskBaselineFieldSet] = [
        TaskBaselineFieldSet(estStart: 43,  estFin: 44,  cost: 6,   work: 1,   estDur: 27,  units: 179, start: 1299, fin: 1300, dur: 1301),
        TaskBaselineFieldSet(estStart: 482, estFin: 483, cost: 484, work: 485, estDur: 487, units: 488, start: 1302, fin: 1303, dur: 1304),
        TaskBaselineFieldSet(estStart: 493, estFin: 494, cost: 495, work: 496, estDur: 498, units: 499, start: 1305, fin: 1306, dur: 1307),
        TaskBaselineFieldSet(estStart: 504, estFin: 505, cost: 506, work: 507, estDur: 509, units: 510, start: 1308, fin: 1309, dur: 1310),
        TaskBaselineFieldSet(estStart: 515, estFin: 516, cost: 517, work: 518, estDur: 520, units: 521, start: 1311, fin: 1312, dur: 1313),
        TaskBaselineFieldSet(estStart: 526, estFin: 527, cost: 528, work: 529, estDur: 531, units: 532, start: 1314, fin: 1315, dur: 1316),
        TaskBaselineFieldSet(estStart: 544, estFin: 545, cost: 546, work: 547, estDur: 549, units: 550, start: 1317, fin: 1318, dur: 1319),
        TaskBaselineFieldSet(estStart: 555, estFin: 556, cost: 557, work: 558, estDur: 560, units: 561, start: 1320, fin: 1321, dur: 1322),
        TaskBaselineFieldSet(estStart: 566, estFin: 567, cost: 568, work: 569, estDur: 571, units: 572, start: 1323, fin: 1324, dur: 1325),
        TaskBaselineFieldSet(estStart: 577, estFin: 578, cost: 579, work: 580, estDur: 582, units: 583, start: 1326, fin: 1327, dur: 1328),
        TaskBaselineFieldSet(estStart: 588, estFin: 589, cost: 590, work: 591, estDur: 593, units: 594, start: 1329, fin: 1330, dur: 1331)
    ]

    private static func appendTaskBaselines(
        _ baselines: [MPPBaseline],
        taskUID: Int32,
        defaultUnits: MPPDurationUnits,
        into out: inout [VarEntry]
    ) {
        for bl in baselines where bl.number >= 0 && bl.number < taskBaselineFields.count {
            let k = taskBaselineFields[bl.number]
            if let s = bl.start {
                let ts = encodeTimestamp(s)
                out.append(VarEntry(uid: taskUID, fieldID: k.estStart, data: ts))
            }
            if let f = bl.finish {
                let ts = encodeTimestamp(f)
                out.append(VarEntry(uid: taskUID, fieldID: k.estFin, data: ts))
            }
            if let durMin = bl.durationMinutes {
                let db = i32Data(BinaryReader.clampDoubleToInt32(durMin * 10.0))
                let ub = u16Data(defaultUnits.rawValue & 0x1F)
                out.append(VarEntry(uid: taskUID, fieldID: k.estDur, data: db))
                out.append(VarEntry(uid: taskUID, fieldID: k.units, data: ub))
            }
            if let workMin = bl.workMinutes {
                out.append(VarEntry(uid: taskUID, fieldID: k.work, data: f64Data(workMin * 1000.0)))
            }
            if let cost = bl.cost {
                out.append(VarEntry(uid: taskUID, fieldID: k.cost, data: f64Data(cost * 100.0)))
            }
        }
    }

    private static func appendAssignmentBaselines(
        _ baselines: [MPPBaseline],
        assignmentUID: Int32,
        into out: inout [VarEntry]
    ) {
        // Assignment Baselines 1..10 (Baseline 0 is always emitted as core fields 16, 32, 146, 147)
        // FieldMap14 stride-9 pattern for k = 1..10: work=280+9k, cost=281+9k, start=286+9k, finish=287+9k
        for bl in baselines where (1...10).contains(bl.number) {
            let k = bl.number
            out.append(VarEntry(uid: assignmentUID, fieldID: UInt16(280 + 9 * k), data: f64Data((bl.workMinutes ?? 0) * 1000.0)))
            out.append(VarEntry(uid: assignmentUID, fieldID: UInt16(281 + 9 * k), data: f64Data((bl.cost ?? 0) * 100.0)))
            out.append(VarEntry(uid: assignmentUID, fieldID: UInt16(286 + 9 * k), data: encodeTimestamp(bl.start)))
            out.append(VarEntry(uid: assignmentUID, fieldID: UInt16(287 + 9 * k), data: encodeTimestamp(bl.finish)))
        }
    }

    private static let taskTextIDs: Set<Int> = [51, 54, 57, 60, 63, 66, 67, 68, 69, 70]
    private static let taskStartFinish1To5IDs: Set<Int> = [52, 53, 55, 56, 58, 59, 61, 62, 64, 65]

    private static func appendTaskExtendedAttributes(
        _ attrs: [MPPExtendedAttribute],
        taskUID: Int32,
        into out: inout [VarEntry]
    ) {
        for ea in attrs where !ea.value.isEmpty {
            let fIdx = Int(UInt32(bitPattern: ea.fieldID) & 0xFFFF)
            let fid = UInt16(truncatingIfNeeded: fIdx)
            if taskTextIDs.contains(fIdx) || (317...336).contains(fIdx) || (799...838).contains(fIdx) {
                out.append(VarEntry(uid: taskUID, fieldID: fid, data: BinaryWriter.encodeUTF16LEZ(ea.value)))
            } else if (87...91).contains(fIdx) || (302...316).contains(fIdx) || (699...738).contains(fIdx) {
                let v = Double(ea.value.mppReplacing(",", with: ".")) ?? 0
                out.append(VarEntry(uid: taskUID, fieldID: fid, data: f64Data(v)))
            } else if (106...108).contains(fIdx) || (258...264).contains(fIdx) || (599...608).contains(fIdx) {
                // MSPDI custom Cost1..10 & EnterpriseCost1..10 <Value> is already stored in cents (100x)
                let v = Double(ea.value.mppReplacing(",", with: ".")) ?? 0
                out.append(VarEntry(uid: taskUID, fieldID: fid, data: f64Data(v)))
            } else if taskStartFinish1To5IDs.contains(fIdx) || (265...274).contains(fIdx) || (282...291).contains(fIdx) || (609...638).contains(fIdx) {
                if let dt = MPPLocalDateTime.parse(ea.value) {
                    out.append(VarEntry(uid: taskUID, fieldID: fid, data: encodeTimestamp(dt)))
                }
            } else if (103...105).contains(fIdx) || (275...281).contains(fIdx) || (639...648).contains(fIdx) {
                if let dm = ISODurationParser.parseMinutes(ea.value) {
                    out.append(VarEntry(uid: taskUID, fieldID: fid, data: i32Data(BinaryReader.clampDoubleToInt32(dm * 10.0))))
                    if (103...105).contains(fIdx) {
                        out.append(VarEntry(uid: taskUID, fieldID: UInt16(fIdx + 6), data: u16Data(ea.durationFormat.rawValue)))
                    } else if (639...648).contains(fIdx) {
                        out.append(VarEntry(uid: taskUID, fieldID: UInt16(fIdx + 10), data: u16Data(ea.durationFormat.rawValue)))
                    }
                }
            }
        }
    }

    private static func appendResourceExtendedAttributes(
        _ attrs: [MPPExtendedAttribute],
        resourceUID: Int32,
        into out: inout [VarEntry]
    ) {
        for ea in attrs where !ea.value.isEmpty {
            let fIdx = Int(UInt32(bitPattern: ea.fieldID) & 0xFFFF)
            let fid = UInt16(truncatingIfNeeded: fIdx)
            if fIdx == 8 || fIdx == 9 || (30...32).contains(fIdx) || (97...101).contains(fIdx) || (225...244).contains(fIdx) {
                out.append(VarEntry(uid: resourceUID, fieldID: fid, data: BinaryWriter.encodeUTF16LEZ(ea.value)))
            } else if (112...116).contains(fIdx) || (205...219).contains(fIdx) {
                let v = Double(ea.value.mppReplacing(",", with: ".")) ?? 0
                out.append(VarEntry(uid: resourceUID, fieldID: fid, data: f64Data(v)))
            } else if (123...125).contains(fIdx) || (166...172).contains(fIdx) {
                let v = Double(ea.value.mppReplacing(",", with: ".")) ?? 0
                out.append(VarEntry(uid: resourceUID, fieldID: fid, data: f64Data(v)))
            } else if (102...111).contains(fIdx) || (173...182).contains(fIdx) || (190...194).contains(fIdx) || (220...224).contains(fIdx) {
                if let dt = MPPLocalDateTime.parse(ea.value) {
                    out.append(VarEntry(uid: resourceUID, fieldID: fid, data: encodeTimestamp(dt)))
                }
            } else if (117...119).contains(fIdx) || (183...189).contains(fIdx) {
                if let dm = ISODurationParser.parseMinutes(ea.value) {
                    out.append(VarEntry(uid: resourceUID, fieldID: fid, data: i32Data(BinaryReader.clampDoubleToInt32(dm * 10.0))))
                    let unitField = (117...119).contains(fIdx) ? UInt16(fIdx + 3) : UInt16(fIdx + 62)
                    out.append(VarEntry(uid: resourceUID, fieldID: unitField, data: u16Data(ea.durationFormat.rawValue)))
                }
            }
        }
    }

    private static func appendAssignmentExtendedAttributes(
        _ attrs: [MPPExtendedAttribute],
        assignmentUID: Int32,
        into out: inout [VarEntry]
    ) {
        for ea in attrs where !ea.value.isEmpty {
            let fIdx = Int(UInt32(bitPattern: ea.fieldID) & 0xFFFF)
            let fid = UInt16(truncatingIfNeeded: fIdx)
            if (88...97).contains(fIdx) || (218...237).contains(fIdx) {
                out.append(VarEntry(uid: assignmentUID, fieldID: fid, data: BinaryWriter.encodeUTF16LEZ(ea.value)))
            } else if (108...112).contains(fIdx) || (198...212).contains(fIdx) {
                let v = Double(ea.value.mppReplacing(",", with: ".")) ?? 0
                out.append(VarEntry(uid: assignmentUID, fieldID: fid, data: f64Data(v)))
            } else if (119...121).contains(fIdx) || (159...165).contains(fIdx) {
                let v = Double(ea.value.mppReplacing(",", with: ".")) ?? 0
                out.append(VarEntry(uid: assignmentUID, fieldID: fid, data: f64Data(v)))
            } else if (98...107).contains(fIdx) || (166...175).contains(fIdx) || (183...187).contains(fIdx) || (213...217).contains(fIdx) {
                if let dt = MPPLocalDateTime.parse(ea.value) {
                    out.append(VarEntry(uid: assignmentUID, fieldID: fid, data: encodeTimestamp(dt)))
                }
            } else if (113...115).contains(fIdx) || (176...182).contains(fIdx) {
                if let dm = ISODurationParser.parseMinutes(ea.value) {
                    out.append(VarEntry(uid: assignmentUID, fieldID: fid, data: i32Data(BinaryReader.clampDoubleToInt32(dm * 10.0))))
                }
            }
        }
    }

    // MARK: - Binary Primitives & Stream Helpers

    private static func i16Data(_ value: Int16) -> Data {
        var w = BinaryWriter(capacity: 2)
        w.appendInt16LE(value)
        return w.data
    }

    private static func u16Data(_ value: UInt16) -> Data {
        var w = BinaryWriter(capacity: 2)
        w.appendUInt16LE(value)
        return w.data
    }

    internal static func i32Data(_ value: Int32) -> Data {
        var w = BinaryWriter(capacity: 4)
        w.appendInt32LE(value)
        return w.data
    }

    private static func f64Data(_ value: Double) -> Data {
        var w = BinaryWriter(capacity: 8)
        w.appendDoubleLE(value)
        return w.data
    }

    private static func encodeTimestamp(_ dt: MPPLocalDateTime?) -> Data {
        guard let dt else { return Data(repeating: 0xFF, count: 4) }
        let days = dt.daysSinceProjectEpoch
        guard days >= 1 && days < 65535 else { return Data(repeating: 0xFF, count: 4) }
        let tenths = UInt16(clamping: max(0, dt.tenthsOfMinuteSinceMidnight))
        var w = BinaryWriter(capacity: 4)
        w.appendUInt16LE(tenths)
        w.appendUInt16LE(UInt16(days))
        return w.data
    }

    private static func encodeDate16(_ dt: MPPLocalDateTime?) -> UInt16 {
        guard let dt else { return 0xFFFF }
        let days = dt.daysSinceProjectEpoch
        return (days >= 1 && days < 65535) ? UInt16(days) : 0xFFFF
    }

    private static func encodeSystemTime16(_ dt: MPPLocalDateTime) -> Data {
        let dow = ((dt.daysSinceProjectEpoch + 6) % 7 + 7) % 7 // 0 = Sunday ... 6 = Saturday
        var w = BinaryWriter(capacity: 16)
        w.appendUInt16LE(UInt16(clamping: dt.year))
        w.appendUInt16LE(UInt16(clamping: dt.month))
        w.appendUInt16LE(UInt16(dow))
        w.appendUInt16LE(UInt16(clamping: dt.day))
        w.appendUInt16LE(UInt16(clamping: dt.hour))
        w.appendUInt16LE(UInt16(clamping: dt.minute))
        w.appendUInt16LE(UInt16(clamping: dt.second))
        w.appendUInt16LE(0)
        return w.data
    }

    // MARK: - Calendar Working-Time & Timephased / Split-Task Encoding

    private static let defaultWorkShifts: [MPPTimeShift] = [
        MPPTimeShift(from: MPPTimeOfDay(hour: 8, minute: 0), to: MPPTimeOfDay(hour: 12, minute: 0)),
        MPPTimeShift(from: MPPTimeOfDay(hour: 13, minute: 0), to: MPPTimeOfDay(hour: 17, minute: 0))
    ]

    private static func shiftsForDay(
        dayEpoch: Int,
        calendar: MPPCalendar,
        baseCalendar: MPPCalendar
    ) -> [MPPTimeShift] {
        for ex in calendar.exceptions {
            if ex.fromDate.daysSinceProjectEpoch <= dayEpoch && dayEpoch <= ex.toDate.daysSinceProjectEpoch {
                return ex.isWorking ? ex.shifts : []
            }
        }
        if calendar.uid != baseCalendar.uid {
            for ex in baseCalendar.exceptions {
                if ex.fromDate.daysSinceProjectEpoch <= dayEpoch && dayEpoch <= ex.toDate.daysSinceProjectEpoch {
                    return ex.isWorking ? ex.shifts : []
                }
            }
        }
        let dayType = (((dayEpoch + 6) % 7 + 7) % 7) + 1 // 1 = Sunday ... 7 = Saturday
        if let wd = calendar.weekDays.first(where: { $0.dayType == dayType }) {
            return wd.isWorking ? wd.shifts : []
        }
        if calendar.uid != baseCalendar.uid, let wd = baseCalendar.weekDays.first(where: { $0.dayType == dayType }) {
            return wd.isWorking ? wd.shifts : []
        }
        return (2...6).contains(dayType) ? defaultWorkShifts : []
    }

    private static func workingMinutes(
        from start: MPPLocalDateTime,
        to finish: MPPLocalDateTime,
        calendar: MPPCalendar,
        baseCalendar: MPPCalendar
    ) -> Double {
        guard start < finish else { return 0 }
        let startDay = start.daysSinceProjectEpoch
        let endDay = finish.daysSinceProjectEpoch
        guard endDay >= startDay && (endDay - startDay) <= 36500 else { return 0 }

        var totalTenths = 0
        for d in startDay...endDay {
            let dayStart = (d == startDay) ? start.tenthsOfMinuteSinceMidnight : 0
            let dayEnd = (d == endDay) ? finish.tenthsOfMinuteSinceMidnight : 14400
            if dayEnd <= dayStart { continue }
            let shifts = shiftsForDay(dayEpoch: d, calendar: calendar, baseCalendar: baseCalendar)
            for s in shifts {
                let sFrom = Int(s.from.tenthsOfMinute)
                let rawTo = Int(s.to.tenthsOfMinute)
                let sTo = (rawTo == 0) ? 14400 : rawTo
                let lo = max(dayStart, sFrom)
                let hi = min(dayEnd, sTo)
                if hi > lo {
                    totalTenths += (hi - lo)
                }
            }
        }
        return Double(totalTenths) / 10.0
    }

    private struct TimephasedBlock {
        var start: MPPLocalDateTime
        var finish: MPPLocalDateTime
        var workMinutes: Double
        var elapsedMinutes: Double
        var rateRatio: Double // workMinutes / elapsedMinutes (0.0 for split gap, 1.0 for 100% units)
    }

    private static func coalesceTimephasedSegments(
        _ segments: [MPPTimephasedSegment],
        defaultUnits: Double,
        calendar: MPPCalendar,
        baseCalendar: MPPCalendar
    ) -> [TimephasedBlock] {
        let sorted = segments.sorted { $0.start < $1.start }
        var rawBlocks: [TimephasedBlock] = []
        rawBlocks.reserveCapacity(sorted.count)

        for seg in sorted {
            let wMin = max(0.0, seg.valueMinutes)
            let calMin = workingMinutes(from: seg.start, to: seg.finish, calendar: calendar, baseCalendar: baseCalendar)
            if calMin <= 0.001 && wMin <= 0.001 {
                continue
            }
            let elapMin: Double
            if calMin > 0.001 {
                elapMin = calMin
            } else {
                let u = defaultUnits > 0 ? defaultUnits : 1.0
                elapMin = wMin / u
            }
            let ratio = elapMin > 0 ? (wMin / elapMin) : 0.0

            // Insert an explicit split-gap block if MSPDI XML omitted the zero-work gap between working blocks
            if let prev = rawBlocks.last, prev.finish < seg.start {
                let gapMin = workingMinutes(from: prev.finish, to: seg.start, calendar: calendar, baseCalendar: baseCalendar)
                if gapMin > 0.5 {
                    rawBlocks.append(TimephasedBlock(
                        start: prev.finish,
                        finish: seg.start,
                        workMinutes: 0,
                        elapsedMinutes: gapMin,
                        rateRatio: 0
                    ))
                }
            }
            rawBlocks.append(TimephasedBlock(
                start: seg.start,
                finish: seg.finish,
                workMinutes: wMin,
                elapsedMinutes: elapMin,
                rateRatio: ratio
            ))
        }

        // Trim leading and trailing zero-work blocks
        while let first = rawBlocks.first, first.workMinutes <= 0.001 {
            rawBlocks.removeFirst()
        }
        while let last = rawBlocks.last, last.workMinutes <= 0.001 {
            rawBlocks.removeLast()
        }

        // Coalesce adjacent blocks with matching work rate
        var merged: [TimephasedBlock] = []
        for blk in rawBlocks {
            if var prev = merged.last, abs(prev.rateRatio - blk.rateRatio) < 0.001 {
                prev.finish = blk.finish
                prev.workMinutes += blk.workMinutes
                prev.elapsedMinutes += blk.elapsedMinutes
                prev.rateRatio = prev.elapsedMinutes > 0 ? (prev.workMinutes / prev.elapsedMinutes) : 0
                merged[merged.count - 1] = prev
            } else {
                merged.append(blk)
            }
        }
        return merged
    }

    /// Encodes `TBkndAssn` VarData field `49` (`RAW_TIMEPHASED_REMAINING_REGULAR_WORK`) in both flat (72B) and split-task/contoured multi-segment format.
    private static func encodeTimephasedRemainingWork(
        assignment a: MPPAssignment,
        isMilestone: Bool,
        remainingWorkMinutes aRemWork: Double,
        start: MPPLocalDateTime,
        finish: MPPLocalDateTime,
        minutesPerDay: Double,
        calendar: MPPCalendar,
        baseCalendar: MPPCalendar
    ) -> (data: Data, isContoured: Bool) {
        let hoursPerDay = minutesPerDay > 0 ? (minutesPerDay / 60.0) : 8.0
        let units = max(0.0, a.units)
        let baseRatePerDay20000 = hoursPerDay * 20000.0 * units

        let type1Segments = a.timephasedData.filter { $0.type == 1 }
        let blocks = coalesceTimephasedSegments(
            type1Segments,
            defaultUnits: units,
            calendar: calendar,
            baseCalendar: baseCalendar
        )

        let isSplitOrContoured: Bool
        if blocks.count >= 2 {
            isSplitOrContoured = true
        } else if let only = blocks.first, units > 0, abs(only.rateRatio - units) > 0.01 {
            isSplitOrContoured = true
        } else {
            isSplitOrContoured = false
        }

        if !isSplitOrContoured {
            // Standard 72-byte flat timephased remaining work block (blockCount = 0), matching real MS Project
            let calElapMin = workingMinutes(from: start, to: finish, calendar: calendar, baseCalendar: baseCalendar)
            let flatElapMin: Double
            if aRemWork <= 0.001 {
                flatElapMin = 0
            } else if calElapMin > 0 {
                flatElapMin = calElapMin
            } else if units > 0 {
                flatElapMin = aRemWork / units
            } else {
                flatElapMin = aRemWork
            }
            let flatBaseRate = ((a.resourceUID < 0 && aRemWork <= 0.001) || (aRemWork <= 0.001 && !isMilestone))
                ? 0.0
                : baseRatePerDay20000
            var w = BinaryWriter(count: 72)
            w.writeUInt16LE(0, at: 0)                              // blockCount = 0 (flat)
            w.writeUInt16LE(0x0020, at: 2)
            w.writeUInt32LE(0x0000_002C, at: 4)
            w.writeDoubleLE(flatBaseRate, at: 8)
            w.writeDoubleLE(aRemWork * 1000.0, at: 16)             // total remaining work (1000ths/min)
            w.writeInt32LE(BinaryReader.clampDoubleToInt32(flatElapMin * 80.0), at: 24)
            w.writeUInt16LE(0, at: 28)                             // WorkContour.FLAT = 0
            w.writeUInt32LE(1, at: 32)
            return (w.data, false)
        }

        // Multi-segment split-task / contoured timephased remaining work block
        let totalWorkMin = blocks.reduce(0.0) { $0 + $1.workMinutes }
        let totalElapMin = blocks.reduce(0.0) { $0 + $1.elapsedMinutes }
        let totalBytes = 16 + 28 + blocks.count * 28 + 24
        var w = BinaryWriter(count: totalBytes)

        // 16-byte header
        w.writeUInt16LE(UInt16(clamping: blocks.count), at: 0)
        w.writeUInt16LE(0x0020, at: 2)
        w.writeUInt32LE(0x0000_002C, at: 4)
        w.writeDoubleLE(baseRatePerDay20000, at: 8)

        // 28-byte summary block at offset 16..43
        w.writeDoubleLE(totalWorkMin * 1000.0, at: 16)
        w.writeInt32LE(BinaryReader.clampDoubleToInt32(totalElapMin * 80.0), at: 24)

        // N x 28-byte cumulative blocks starting at offset 44
        var cumWorkMin = 0.0
        var cumElapMin = 0.0
        for (idx, blk) in blocks.enumerated() {
            let off = 44 + idx * 28
            cumWorkMin += blk.workMinutes
            cumElapMin += blk.elapsedMinutes
            let segRate = blk.workMinutes <= 0.001 ? 0.0 : (blk.rateRatio * hoursPerDay * 20000.0)
            w.writeDoubleLE(cumWorkMin * 1000.0, at: off)
            w.writeDoubleLE(segRate, at: off + 8)
            if blk.workMinutes <= 0.001 {
                w.writeUInt32LE(1, at: off + 16) // split-gap marker
            }
            w.writeInt32LE(BinaryReader.clampDoubleToInt32(cumElapMin * 80.0), at: off + 24)
        }

        // 24-byte trailer
        let tailOff = 44 + blocks.count * 28
        w.writeUInt32LE(1, at: tailOff)
        return (w.data, true)
    }

    /// Encodes `TBkndAssn` VarData field `50` (`RAW_TIMEPHASED_ACTUAL_REGULAR_WORK`).
    private static func encodeTimephasedActualWork(
        assignment a: MPPAssignment,
        actualWorkMinutes actWorkMin: Double,
        actualSegments: [MPPTimephasedSegment],
        start: MPPLocalDateTime,
        minutesPerDay: Double,
        calendar: MPPCalendar,
        baseCalendar: MPPCalendar
    ) -> Data {
        let units = max(0.0, a.units)
        var blocks = coalesceTimephasedSegments(
            actualSegments,
            defaultUnits: units,
            calendar: calendar,
            baseCalendar: baseCalendar
        )
        if blocks.isEmpty && actWorkMin > 0.001 {
            let u = units > 0 ? units : 1.0
            let elapMin = actWorkMin / u
            blocks = [TimephasedBlock(
                start: start,
                finish: start,
                workMinutes: actWorkMin,
                elapsedMinutes: elapMin,
                rateRatio: u
            )]
        }

        if blocks.isEmpty {
            // Empty 56-byte actual regular work block (matches real MS Project split tasks with 0% complete)
            var w = BinaryWriter(count: 56)
            w.writeUInt16LE(0, at: 0)
            w.writeUInt16LE(0x0018, at: 2)
            w.writeUInt32LE(0x0000_0024, at: 4)
            return w.data
        }

        let totalWorkMin = blocks.reduce(0.0) { $0 + $1.workMinutes }
        let totalElapMin = blocks.reduce(0.0) { $0 + $1.elapsedMinutes }
        let totalBytes = 16 + 20 + blocks.count * 20 + 16
        var w = BinaryWriter(count: totalBytes)

        // 16-byte header
        w.writeUInt16LE(UInt16(clamping: blocks.count), at: 0)
        w.writeUInt16LE(0x0018, at: 2)
        w.writeUInt32LE(0x0000_0024, at: 4)
        w.writeDoubleLE(10000.0 * units, at: 8)

        // 20-byte summary block at offset 16..35
        w.writeDoubleLE(totalWorkMin * 1000.0, at: 16)
        w.writeInt32LE(BinaryReader.clampDoubleToInt32(totalElapMin * 80.0), at: 24)

        // N x 20-byte cumulative blocks starting at offset 36
        var cumWorkMin = 0.0
        var cumElapMin = 0.0
        for (idx, blk) in blocks.enumerated() {
            let off = 36 + idx * 20
            cumWorkMin += blk.workMinutes
            cumElapMin += blk.elapsedMinutes
            let workPerHour10000 = blk.rateRatio * 10000.0
            w.writeDoubleLE(cumWorkMin * 1000.0, at: off)
            w.writeDoubleLE(workPerHour10000, at: off + 8)
            w.writeInt32LE(BinaryReader.clampDoubleToInt32(cumElapMin * 80.0), at: off + 16)
        }
        return w.data
    }

    private static func encodeRTFNotes(_ text: String?) -> Data? {
        guard let text, !text.isEmpty else { return nil }
        if text.hasPrefix("{\\rtf") {
            var bytes = Array(text.utf8)
            if bytes.last != 0 { bytes.append(0) }
            return Data(bytes)
        }
        var rtfBody = ""
        rtfBody.reserveCapacity(text.count + 32)
        for u in text.utf16 {
            switch u {
            case 0x005C: rtfBody.append("\\\\") // '\'
            case 0x007B: rtfBody.append("\\{")  // '{'
            case 0x007D: rtfBody.append("\\}")  // '}'
            case 0x000A: rtfBody.append("\\par\r\n")
            case 0x000D: continue
            case 0x0020..<0x007F:
                rtfBody.append(Character(UnicodeScalar(u)!))
            default:
                let signed = Int16(bitPattern: u)
                rtfBody.append("\\u\(signed)?")
            }
        }
        let full = "{\\rtf1\\ansi\\ansicpg1252\\deff0\\deflang1033{\\fonttbl{\\f0\\fnil\\fcharset0 Calibri;}}\r\n\\viewkind4\\uc1\\pard\\f0\\fs22 \(rtfBody)\\par\r\n}\0"
        return Data(full.utf8)
    }

    private static func encodeHyperlink(_ hl: MPPHyperlink?) -> Data? {
        guard let hl, (!hl.displayText.isEmpty || !hl.address.isEmpty || !hl.subAddress.isEmpty) else {
            return nil
        }
        let display = hl.displayText.isEmpty ? hl.address : hl.displayText
        let parts = [display, hl.address, hl.subAddress, hl.screenTip]
        var writer = BinaryWriter(capacity: 128)
        writer.appendZeros(12)
        for part in parts {
            let strData = BinaryWriter.encodeUTF16LEZ(part)
            var tag = BinaryWriter(count: 12)
            tag.writeUInt32LE(UInt32(strData.count), at: 0)
            writer.appendBytes(tag.data)
            writer.appendBytes(strData)
        }
        return writer.data
    }

    private static func encodeCalendarHours420(_ cal: MPPCalendar, isBase: Bool) -> Data {
        var writer = BinaryWriter(count: 420)
        var byDayType: [Int: MPPWeekDay] = [:]
        for wd in cal.weekDays where (1...7).contains(wd.dayType) {
            byDayType[wd.dayType] = wd
        }
        for dayIdx in 0..<7 {
            let dayType = dayIdx + 1 // 1 = Sunday ... 7 = Saturday
            let off = dayIdx * 60
            if let wd = byDayType[dayType] {
                writer.writeUInt16LE(0, at: off)
                let shifts = wd.isWorking ? Array(wd.shifts.prefix(5)) : []
                writer.writeUInt16LE(UInt16(shifts.count), at: off + 2)
                var cum: UInt32 = 0
                for (sIdx, shift) in shifts.enumerated() {
                    let st = shift.from.tenthsOfMinute
                    let rawEt = shift.to.tenthsOfMinute
                    let et: UInt32 = (rawEt == 0) ? 14400 : UInt32(rawEt)
                    let dur = et > UInt32(st) ? (et - UInt32(st)) : 0
                    cum &+= dur
                    writer.writeUInt16LE(st, at: off + 8 + sIdx * 2)
                    writer.writeUInt32LE(dur, at: off + 20 + sIdx * 4)
                    writer.writeUInt32LE(cum, at: off + 40 + sIdx * 4)
                }
                writer.writeUInt32LE(cum, at: off + 4)
            } else if !isBase {
                writer.writeUInt16LE(1, at: off) // Inherit day schedule from base calendar
            } else {
                let isWork = (2...6).contains(dayType)
                writer.writeUInt16LE(0, at: off)
                writer.writeUInt16LE(isWork ? 2 : 0, at: off + 2)
                if isWork {
                    writer.writeUInt32LE(4800, at: off + 4)   // 8h total
                    writer.writeUInt16LE(4800, at: off + 8)   // 08:00
                    writer.writeUInt16LE(7800, at: off + 10)  // 13:00
                    writer.writeUInt32LE(2400, at: off + 20)  // 4h
                    writer.writeUInt32LE(2400, at: off + 24)  // 4h
                    writer.writeUInt32LE(2400, at: off + 40)  // cumulative 4h
                    writer.writeUInt32LE(4800, at: off + 44)  // cumulative 8h
                }
            }
        }
        return writer.data
    }

    private static func encodeCalendarVarData8(_ cal: MPPCalendar, isBase: Bool) -> Data {
        var out = BinaryWriter(capacity: 428 + cal.exceptions.count * 128)
        out.appendBytes(encodeCalendarHours420(cal, isBase: isBase))
        out.appendUInt16LE(UInt16(clamping: cal.exceptions.count))
        out.appendUInt16LE(0)

        for (exIdx, ex) in cal.exceptions.enumerated() {
            let nameBuf = ex.name.isEmpty ? Data() : BinaryWriter.encodeUTF16LEZ(ex.name)
            let alignedLen = (nameBuf.count + 3) & ~3
            var eb = BinaryWriter(count: 92 + alignedLen)
            eb.writeUInt16LE(encodeDate16(ex.fromDate), at: 0)
            eb.writeUInt16LE(encodeDate16(ex.toDate), at: 2)
            eb.writeUInt16LE(1, at: 4)
            let shifts = ex.isWorking ? Array(ex.shifts.prefix(5)) : []
            eb.writeUInt16LE(UInt16(shifts.count), at: 14)
            var cum: UInt32 = 0
            for (sIdx, shift) in shifts.enumerated() {
                let st = shift.from.tenthsOfMinute
                let rawEt = shift.to.tenthsOfMinute
                let et: UInt32 = (rawEt == 0) ? 14400 : UInt32(rawEt)
                let dur: UInt32 = et > UInt32(st) ? (et - UInt32(st)) : 0
                cum &+= dur
                eb.writeUInt16LE(st, at: 20 + sIdx * 2)
                eb.writeUInt32LE(dur, at: 32 + sIdx * 4)
                eb.writeUInt32LE(cum, at: 52 + sIdx * 4)
            }
            eb.writeUInt32LE(cum, at: 16)
            eb.writeUInt16LE(1, at: 72)
            eb.writeUInt32LE(UInt32(exIdx + 1), at: 80)
            eb.writeUInt32LE(UInt32(nameBuf.count), at: 88)
            if !nameBuf.isEmpty {
                eb.writeBytes(nameBuf, at: 92)
            }
            out.appendBytes(eb.data)
        }
        out.appendZeros(4) // 0 custom work-weeks
        return out.data
    }

    private static func applyVarPresenceBits(
        _ maps: MPPFieldSchema14.PresenceMaps,
        entries: [VarEntry],
        fm: inout BinaryWriter,
        f2m: inout BinaryWriter
    ) {
        for entry in entries {
            if let b1 = maps.s1[entry.fieldID] {
                fm.orUInt8(1 << UInt8(b1 & 7), at: 8 + (b1 >> 3))
            }
            if let b2 = maps.s2[entry.fieldID] {
                f2m.orUInt8(1 << UInt8(b2 & 7), at: 8 + (b2 >> 3))
            }
        }
    }

    private static func buildEmptyCustomFieldsProps(maxAssnKey: UInt32?) -> [PropsEntry] {
        // Real MS Project 44-byte empty custom fields block: three 12-byte [8, 8, 0] records at offsets 0, 12, 24 + 8 zero bytes
        var emptyCF = BinaryWriter(count: 44)
        for off in [0, 4, 12, 16, 24, 28] {
            emptyCF.writeUInt32LE(8, at: off)
        }
        var items: [PropsEntry] = []
        if let maxKey = maxAssnKey {
            var b4 = BinaryWriter(capacity: 4)
            b4.appendUInt32LE(maxKey)
            items.append(PropsEntry(key: 0x3540_0011, flag: 4, data: b4.data))
        } else {
            items.append(PropsEntry(key: 0x0440_0000, flag: 2, data: Data(repeating: 0, count: 2)))
        }
        items.append(PropsEntry(key: 0x0440_0001, flag: 0, data: emptyCF.data))
        return items
    }

    internal static func buildProps14Stream(_ entries: [PropsEntry]) -> Data {
        var body = BinaryWriter(capacity: entries.count * 24)
        for entry in entries {
            body.appendUInt32LE(UInt32(entry.data.count))
            body.appendInt32LE(entry.fullKey)
            body.appendUInt32LE(entry.flag)
            body.appendBytes(entry.data)
            if entry.data.count % 2 == 1 {
                body.appendUInt8(0)
            }
        }
        var top = BinaryWriter(capacity: 16 + body.count)
        let payloadPlus12 = UInt32(body.count + 12)
        top.appendUInt32LE(payloadPlus12)
        top.appendUInt32LE(payloadPlus12)
        top.appendUInt16LE(0)
        top.appendUInt16LE(1)
        top.appendUInt16LE(UInt16(clamping: entries.count))
        top.appendUInt16LE(0)
        top.appendBytes(body.data)
        return top.data
    }

    internal static func parseProps14Stream(_ data: Data) -> [PropsEntry] {
        guard data.count >= 16 else { return [] }
        let r = BinaryReader(data)
        let itemCount = Int(r.readUInt16LE(at: 12))
        var entries: [PropsEntry] = []
        entries.reserveCapacity(min(itemCount, max(0, (data.count - 16) / 12)))
        var pos = 16
        for _ in 0..<itemCount {
            guard pos + 12 <= data.count else { break }
            guard let len = r.readSafeUInt32AsInt(at: pos) else { break }
            let fullKey = r.readInt32LE(at: pos + 4)
            let flag = r.readUInt32LE(at: pos + 8)
            pos += 12
            guard len >= 0 && pos + len <= data.count else { break }
            let payload = r.slice(at: pos, length: len)
            entries.append(PropsEntry(key: Int(fullKey), flag: flag, data: payload))
            pos += len + (len % 2)
        }
        return entries
    }

    internal static func buildFixedMeta(items: [Data], totalFixedDataLen: Int, unk4: UInt32) -> Data {
        let itemBytes = items.reduce(0) { $0 + $1.count }
        var w = BinaryWriter(capacity: 16 + itemBytes)
        w.appendUInt32LE(magicMeta)
        w.appendUInt32LE(unk4)
        w.appendUInt32LE(UInt32(items.count))
        w.appendUInt32LE(UInt32(totalFixedDataLen))
        for item in items {
            w.appendBytes(item)
        }
        return w.data
    }

    internal static func buildVarDataStreams(_ entries: [VarEntry], categoryHi16: UInt16) -> (varMeta: Data, var2Data: Data) {
        // Deduplicate (uid, fieldID) keeping the latest entry so VarMeta count matches FixedMeta[2..3] exactly
        var dedupMap: [UInt64: VarEntry] = [:]
        dedupMap.reserveCapacity(entries.count)
        for item in entries {
            let key = (UInt64(UInt32(bitPattern: item.uid)) << 16) | UInt64(item.fieldID)
            dedupMap[key] = item
        }
        let sorted = dedupMap.values.sorted { lhs, rhs in
            if lhs.uid != rhs.uid { return lhs.uid < rhs.uid }
            return lhs.fieldID < rhs.fieldID
        }
        var vm = BinaryWriter(capacity: 24 + sorted.count * 12)
        vm.appendUInt32LE(magicMeta)
        vm.appendUInt32LE(0)
        vm.appendUInt32LE(UInt32(sorted.count))
        vm.appendUInt32LE(0)
        vm.appendUInt32LE(0)
        vm.appendUInt32LE(0) // patched at offset 20 after packing Var2Data

        let totalPayloadEst = sorted.reduce(0) { $0 + 4 + $1.data.count }
        var v2d = BinaryWriter(capacity: totalPayloadEst)
        for item in sorted {
            vm.appendInt32LE(item.uid)
            vm.appendUInt32LE(UInt32(v2d.count))
            vm.appendUInt16LE(item.fieldID)
            vm.appendUInt16LE(categoryHi16)

            v2d.appendUInt32LE(UInt32(item.data.count))
            v2d.appendBytes(item.data)
        }
        vm.writeUInt32LE(UInt32(v2d.count), at: 20)
        return (vm.data, v2d.data)
    }

    private struct AssnKey: Hashable {
        let taskUID: Int32
        let resourceUID: Int32
    }

    private struct TemplateContouredAssn {
        let uid: Int32
        let start: MPPLocalDateTime?
        let finish: MPPLocalDateTime?
        let stop: MPPLocalDateTime?
        let resume: MPPLocalDateTime?
        let isContoured: Bool
        let isStarted: Bool
        let isCompleted: Bool
        let f49: Data
        let f50: Data?
    }

    private static func sameCalendarDay(_ a: MPPLocalDateTime?, _ b: MPPLocalDateTime?) -> Bool {
        guard let a, let b else { return false }
        return a.year == b.year && a.month == b.month && a.day == b.day
    }

    private static func decodeTemplateTimestamp(_ data: Data) -> MPPLocalDateTime? {
        guard data.count >= 4 else { return nil }
        let r = BinaryReader(data)
        let tenths = r.readUInt16LE(at: 0)
        let days = r.readUInt16LE(at: 2)
        guard days >= 1 && days < 65535 else { return nil }
        let z = Int(days) + 5112 + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        let year = y + (m <= 2 ? 1 : 0)
        let totalMin = Int(tenths) / 10
        let sec = (Int(tenths) % 10) * 6
        return MPPLocalDateTime(year: year, month: m, day: d, hour: totalMin / 60, minute: totalMin % 60, second: sec)
    }

    /// Extracts contoured / split-task timephased work blocks (`Var2Data` fields 49 & 50, including unassigned `ResUID = -65535` splits)
    /// from a template `.mpp`'s `   114/TBkndAssn` so untouched split tasks keep their exact schedule dates in Microsoft Project Desktop.
    private static func extractTemplateContouredAssignments(templateData: Data) -> [AssnKey: TemplateContouredAssn] {
        guard let root = try? CFBContainer.deserialize(templateData),
              let s114 = root.children.first(where: { $0.type == .storage && $0.name == "   114" }),
              let assnNode = s114.children.first(where: { $0.type == .storage && $0.name == "TBkndAssn" }),
              let fm = assnNode.children.first(where: { $0.name == "FixedMeta" })?.data,
              let fd = assnNode.children.first(where: { $0.name == "FixedData" })?.data,
              let vm = assnNode.children.first(where: { $0.name == "VarMeta" })?.data,
              let vd = assnNode.children.first(where: { $0.name == "Var2Data" })?.data,
              fm.count >= 16, vm.count >= 24 else { return [:] }

        // Index fields 49 & 50 from VarMeta / Var2Data
        let vmR = BinaryReader(vm)
        let vdR = BinaryReader(vd)
        let varCount = min(vmR.readSafeUInt32AsInt(at: 8) ?? 0, max(0, (vm.count - 24) / 12))
        var f49Map: [Int32: Data] = [:]
        var f50Map: [Int32: Data] = [:]
        for i in 0..<varCount {
            let p = 24 + i * 12
            guard p + 12 <= vm.count else { break }
            let fid = vmR.readUInt16LE(at: p + 8)
            guard fid == 49 || fid == 50 else { continue }
            let uid = vmR.readInt32LE(at: p)
            guard let off = vmR.readSafeUInt32AsInt(at: p + 4), off + 4 <= vd.count else { continue }
            guard let len = vdR.readSafeUInt32AsInt(at: off), len > 0 && off + 4 + len <= vd.count else { continue }
            let slice = vdR.slice(at: off + 4, length: len)
            if fid == 49 { f49Map[uid] = slice } else { f50Map[uid] = slice }
        }

        let p114 = s114.children.first(where: { $0.name == "Props" }).map { MPP14Reader.parsePropsMap($0.data) } ?? [:]
        let fmap = MPP14Reader.parseFieldMap(p114: p114, key0: 0x0300_0017, keyFull: 0x0002_0017)
        let uidOff = (fmap[0]?.offset ?? -1) >= 0 ? fmap[0]!.offset : 0
        let taskOff = (fmap[1]?.offset ?? -1) >= 0 ? fmap[1]!.offset : 4
        let resOff = (fmap[2]?.offset ?? -1) >= 0 ? fmap[2]!.offset : 8
        let startOff = (fmap[20]?.offset ?? -1) >= 0 ? fmap[20]!.offset : 12
        let finOff = (fmap[21]?.offset ?? -1) >= 0 ? fmap[21]!.offset : 16
        let resumeOff = (fmap[24]?.offset ?? -1) >= 0 ? fmap[24]!.offset : 20
        let stopOff = (fmap[264]?.offset ?? -1) >= 0 ? fmap[264]!.offset : 36
        let maxOff = max(uidOff, taskOff, resOff, startOff, finOff, resumeOff, stopOff) + 4

        let fmR = BinaryReader(fm)
        let fdR = BinaryReader(fd)
        let rowCount = min(fmR.readSafeUInt32AsInt(at: 8) ?? 0, max(0, (fm.count - 16) / 8))
        guard rowCount > 0 else { return [:] }
        let stride = max(10, (fm.count - 16) / rowCount)

        func tplMetaBit(_ fid: UInt16, fmOff: Int) -> Bool {
            guard let loc = fmap[fid], loc.block == 0 else { return false }
            let byteOff = 8 + (loc.indexInBlock >> 3)
            guard byteOff < stride, fmOff + byteOff < fm.count else { return false }
            return (fmR.readUInt8(at: fmOff + byteOff) & (1 << UInt8(loc.indexInBlock & 7))) != 0
        }

        var out: [AssnKey: TemplateContouredAssn] = [:]
        for i in 0..<rowCount {
            let fmo = 16 + i * stride
            guard fmo + 8 <= fm.count else { break }
            guard let fdo = fmR.readSafeUInt32AsInt(at: fmo + 4), fdo + maxOff <= fd.count else { continue }
            let uid = fdR.readInt32LE(at: fdo + uidOff)
            let taskUID = fdR.readInt32LE(at: fdo + taskOff)
            let resUID = fdR.readInt32LE(at: fdo + resOff)
            guard taskUID > 0 else { continue }
            guard let d49 = f49Map[uid], d49.count >= 2 else { continue }
            let d50 = f50Map[uid]
            let n49 = BinaryReader(d49).readUInt16LE(at: 0)
            let n50 = (d50 != nil && d50!.count >= 2) ? BinaryReader(d50!).readUInt16LE(at: 0) : 0
            let tplContoured = tplMetaBit(40, fmOff: fmo)
            // Only preserve genuinely contoured / split assignments (NOT flat 100% tasks with n49==0 && n50==1)
            guard n49 > 0 || n50 >= 2 || tplContoured else { continue }
            let start = decodeTemplateTimestamp(fdR.slice(at: fdo + startOff, length: 4))
            let finish = decodeTemplateTimestamp(fdR.slice(at: fdo + finOff, length: 4))
            let stop = decodeTemplateTimestamp(fdR.slice(at: fdo + stopOff, length: 4))
            let resume = decodeTemplateTimestamp(fdR.slice(at: fdo + resumeOff, length: 4))
            let isStarted = tplMetaBit(41, fmOff: fmo)
            let isCompleted = tplMetaBit(42, fmOff: fmo)
            out[AssnKey(taskUID: taskUID, resourceUID: resUID)] = TemplateContouredAssn(
                uid: uid, start: start, finish: finish, stop: stop, resume: resume,
                isContoured: tplContoured || n49 >= 2 || n50 >= 2,
                isStarted: isStarted, isCompleted: isCompleted,
                f49: d49, f50: d50
            )
        }
        return out
    }

    private static func buildCompObj() -> Data {
        var b = BinaryWriter(count: 115)
        b.writeUInt16LE(1, at: 0)
        b.writeUInt16LE(0xFFFE, at: 2)
        b.writeUInt32LE(0x0000_0A03, at: 4)
        b.writeInt32LE(-1, at: 8)
        b.writeBytes(CFBNode.mpp14RootCLSID, at: 12)
        var pos = 28
        for ansiStr in ["Microsoft.Project 14.0", "MSProject.MPP14", "MSProject.Project.9"] {
            var bytes = Array(ansiStr.utf8)
            bytes.append(0)
            b.writeUInt32LE(UInt32(bytes.count), at: pos)
            b.writeBytes(Data(bytes), at: pos + 4)
            pos += 4 + bytes.count
        }
        b.writeUInt32LE(0x71B2_39F4, at: pos)
        return b.data
    }
}
