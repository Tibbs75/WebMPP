#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Pure-Swift native Microsoft Project `.mpp` (MPP14 / Project 2010–2024+) reader.
///
/// Reads `[MS-CFB]` `   114` (schedule, calendars, tasks, dependencies, resources, assignments, baselines)
/// and `   214` (Gantt cell/row formatting, bar colours, active table columns, and native `<TLViewData>` Timeline)
/// directly in Swift with zero external dependencies, emitting standard MSPDI XML with `<!--mppweb-src:...-->`.
internal enum MPP14Reader {
    // MARK: - Public Entry Point

    static func convertToMSPDIXML(mppData: Data) throws -> String {
        let root = try CFBContainer.deserialize(mppData)
        guard let storage114 = root.children.first(where: { $0.type == .storage && $0.name == "   114" }) else {
            throw MPPWriterError.invalidTemplateMPP(
                "This .mpp file is not in Microsoft Project 2010–2024 (MPP14) format. Please re-save it in Microsoft Project 2010 or later, or export it as Project XML."
            )
        }
        guard let props114Stream = storage114.children.first(where: { $0.type == .stream && $0.name == "Props" }) else {
            throw MPPWriterError.invalidTemplateMPP("Missing 114/Props stream in .mpp file.")
        }
        let p114 = parsePropsMap(props114Stream.data)

        // 1. Project properties
        let title = readUTF16(p114[0x0240_0008]) ?? ""
        let baseCalName = readUTF16(p114[0x0240_000E]) ?? "Standard"
        let projStart = decodeTimestamp(p114[0x0240_0002])
        let projFinish = decodeTimestamp(p114[0x0240_0003])
        let statusDate = decodeTimestamp(p114[0x0240_0045])
        let schedFromStart = (readInt16(p114[0x0240_0004]) ?? 1) != 0
        let defaultStartTenths = readUInt16(p114[0x0240_001C]) ?? 4800
        let defaultFinishTenths = readUInt16(p114[0x0240_0021]) ?? 10200
        let minutesPerDay = Int(readInt32(p114[0x0240_001D]) ?? 480)
        let minutesPerWeek = Int(readInt32(p114[0x0240_001E]) ?? 2400)
        let daysPerMonth = Int(readInt16(p114[0x0240_138F]) ?? 20)
        let weekStartDay = Int(readInt16(p114[0x0240_0025]) ?? 1)
        let newTasksManual = (readInt16(p114[0x0240_13C8]) ?? 0) != 0

        // 2. Resources (TBkndRsc) — parsed before calendars so resource calendars inherit their resource name
        let resources = parseResources(storage114: storage114, p114: p114)
        let resNameByUID = Dictionary(uniqueKeysWithValues: resources.map { ($0.uid, $0.name) })

        // 3. Calendars (TBkndCal)
        let calendars = parseCalendars(storage114: storage114, p114: p114, resNameByUID: resNameByUID)
        var resCalUIDByResUID: [Int32: Int32] = [:]
        for cal in calendars where !cal.isBase && cal.resUID > 0 {
            resCalUIDByResUID[cal.resUID] = cal.uid
        }
        let projCalUID: Int32 = calendars.first(where: { $0.isBase && $0.name.lowercased() == baseCalName.lowercased() })?.uid
            ?? calendars.first(where: { $0.isBase })?.uid
            ?? 1

        // 4. Predecessor Constraints (TBkndCons)
        let predsBySucc = parseConstraints(storage114: storage114, p114: p114)

        // 5. Tasks (TBkndTask)
        let tasks = parseTasks(storage114: storage114, p114: p114, predsBySucc: predsBySucc)

        // 6. Assignments (TBkndAssn)
        let assignments = parseAssignments(storage114: storage114, p114: p114)

        // 7. Formatting, Columns, and Timeline (   214)
        let storage214 = root.children.first(where: { $0.type == .storage && $0.name == "   214" })
        let liveUIDs = Set(tasks.map(\.uid))
        let milestoneUIDs = Set(tasks.filter(\.isMilestone).map(\.uid))
        let srcJson = storage214.flatMap { buildSrcMetadataJSON(storage214: $0, liveUIDs: liveUIDs, milestoneUIDs: milestoneUIDs) }

        // 8. Emit MSPDI XML
        var xml = String()
        xml.reserveCapacity(max(65536, tasks.count * 600))
        xml += "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        xml += "<Project xmlns=\"http://schemas.microsoft.com/project\">"
        if let srcJson, !srcJson.isEmpty {
            xml += "<!--mppweb-src:\(srcJson)-->"
        }
        xml += "\n"
        xml += "<SaveVersion>14</SaveVersion>\n"
        if !title.isEmpty { xml += "<Title>\(xmlEsc(title))</Title>\n" }
        xml += "<ScheduleFromStart>\(schedFromStart ? 1 : 0)</ScheduleFromStart>\n"
        if let ps = projStart { xml += "<StartDate>\(ps.isoString)</StartDate>\n" }
        if let pf = projFinish { xml += "<FinishDate>\(pf.isoString)</FinishDate>\n" }
        if let sd = statusDate { xml += "<StatusDate>\(sd.isoString)</StatusDate>\n" }
        xml += "<CalendarUID>\(projCalUID)</CalendarUID>\n"
        xml += "<DefaultStartTime>\(formatTenthsTime(defaultStartTenths))</DefaultStartTime>\n"
        xml += "<DefaultFinishTime>\(formatTenthsTime(defaultFinishTenths))</DefaultFinishTime>\n"
        xml += "<MinutesPerDay>\(minutesPerDay > 0 ? minutesPerDay : 480)</MinutesPerDay>\n"
        xml += "<MinutesPerWeek>\(minutesPerWeek > 0 ? minutesPerWeek : 2400)</MinutesPerWeek>\n"
        xml += "<DaysPerMonth>\(daysPerMonth > 0 ? daysPerMonth : 20)</DaysPerMonth>\n"
        xml += "<WeekStartDay>\(weekStartDay)</WeekStartDay>\n"
        xml += "<NewTasksAreManual>\(newTasksManual ? 1 : 0)</NewTasksAreManual>\n"

        // Calendars XML
        xml += "<Calendars>\n"
        for cal in calendars {
            xml += "<Calendar>\n"
            xml += "<UID>\(cal.uid)</UID>\n"
            xml += "<Name>\(xmlEsc(cal.name))</Name>\n"
            xml += "<IsBaseCalendar>\(cal.isBase ? 1 : 0)</IsBaseCalendar>\n"
            xml += "<BaseCalendarUID>\(cal.baseUID)</BaseCalendarUID>\n"
            if !cal.weekDays.isEmpty {
                xml += "<WeekDays>\n"
                for wd in cal.weekDays {
                    xml += "<WeekDay><DayType>\(wd.dayType)</DayType><DayWorking>\(wd.isWorking ? 1 : 0)</DayWorking>"
                    if wd.isWorking && !wd.shifts.isEmpty {
                        xml += "<WorkingTimes>"
                        for sh in wd.shifts {
                            xml += "<WorkingTime><FromTime>\(formatTenthsTime(sh.fromTenths))</FromTime><ToTime>\(formatTenthsTime(sh.toTenths))</ToTime></WorkingTime>"
                        }
                        xml += "</WorkingTimes>"
                    }
                    xml += "</WeekDay>\n"
                }
                xml += "</WeekDays>\n"
            }
            if !cal.exceptions.isEmpty {
                xml += "<Exceptions>\n"
                for ex in cal.exceptions {
                    xml += "<Exception><EnteredByOccurrences>0</EnteredByOccurrences>"
                    xml += "<TimePeriod><FromDate>\(ex.fromDate.isoString.prefix(10))T00:00:00</FromDate><ToDate>\(ex.toDate.isoString.prefix(10))T23:59:00</ToDate></TimePeriod>"
                    xml += "<Occurrences>1</Occurrences>"
                    if !ex.name.isEmpty { xml += "<Name>\(xmlEsc(ex.name))</Name>" }
                    xml += "<Type>1</Type><DayWorking>\(ex.isWorking ? 1 : 0)</DayWorking>"
                    if ex.isWorking && !ex.shifts.isEmpty {
                        xml += "<WorkingTimes>"
                        for sh in ex.shifts {
                            xml += "<WorkingTime><FromTime>\(formatTenthsTime(sh.fromTenths))</FromTime><ToTime>\(formatTenthsTime(sh.toTenths))</ToTime></WorkingTime>"
                        }
                        xml += "</WorkingTimes>"
                    }
                    xml += "</Exception>\n"
                }
                xml += "</Exceptions>\n"
            }
            xml += "</Calendar>\n"
        }
        xml += "</Calendars>\n"

        // Tasks XML
        xml += "<Tasks>\n"
        for t in tasks {
            xml += "<Task>\n"
            xml += "<UID>\(t.uid)</UID>\n"
            xml += "<ID>\(t.id)</ID>\n"
            if let name = t.name { xml += "<Name>\(xmlEsc(name))</Name>\n" }
            xml += "<Active>1</Active>\n"
            xml += "<Manual>\(t.isManual ? 1 : 0)</Manual>\n"
            xml += "<Type>\(t.type)</Type>\n"
            xml += "<IsNull>\(t.isNull ? 1 : 0)</IsNull>\n"
            if let wbs = t.wbs, !wbs.isEmpty { xml += "<WBS>\(xmlEsc(wbs))</WBS>\n" }
            xml += "<OutlineLevel>\(t.outlineLevel)</OutlineLevel>\n"
            xml += "<Priority>\(t.priority)</Priority>\n"
            if let s = t.start { xml += "<Start>\(s.isoString)</Start>\n" }
            if let f = t.finish { xml += "<Finish>\(f.isoString)</Finish>\n" }
            xml += "<Duration>\(formatIsoDur(tenthsOfMin: t.durationTenths))</Duration>\n"
            xml += "<DurationFormat>\(t.durationFormat)</DurationFormat>\n"
            if t.isManual {
                if let ms = t.manualStart ?? t.start { xml += "<ManualStart>\(ms.isoString)</ManualStart>\n" }
                if let mf = t.manualFinish ?? t.finish { xml += "<ManualFinish>\(mf.isoString)</ManualFinish>\n" }
                xml += "<ManualDuration>\(formatIsoDur(tenthsOfMin: t.manualDurationTenths ?? t.durationTenths))</ManualDuration>\n"
            }
            xml += "<Milestone>\(t.isMilestone ? 1 : 0)</Milestone>\n"
            xml += "<Summary>\(t.isSummary ? 1 : 0)</Summary>\n"
            xml += "<Estimated>\(t.isEstimated ? 1 : 0)</Estimated>\n"
            if t.isRollup { xml += "<Rollup>1</Rollup>\n" }
            if t.hideBar { xml += "<HideBar>1</HideBar>\n" }
            if t.workMinutes > 0 { xml += "<Work>\(formatIsoDur(tenthsOfMin: BinaryReader.clampDoubleToInt32(t.workMinutes * 10.0)))</Work>\n" }
            if let stopDt = t.stop { xml += "<Stop>\(stopDt.isoString)</Stop>\n" }
            if let resDt = t.resume { xml += "<Resume>\(resDt.isoString)</Resume>\n" }
            xml += "<PercentComplete>\(t.percentComplete)</PercentComplete>\n"
            xml += "<PercentWorkComplete>\(t.percentWorkComplete)</PercentWorkComplete>\n"
            if let aStart = t.actualStart { xml += "<ActualStart>\(aStart.isoString)</ActualStart>\n" }
            if let aFin = t.actualFinish { xml += "<ActualFinish>\(aFin.isoString)</ActualFinish>\n" }
            if t.actualDurationTenths > 0 { xml += "<ActualDuration>\(formatIsoDur(tenthsOfMin: t.actualDurationTenths))</ActualDuration>\n" }
            if t.actualWorkMinutes > 0 { xml += "<ActualWork>\(formatIsoDur(tenthsOfMin: BinaryReader.clampDoubleToInt32(t.actualWorkMinutes * 10.0)))</ActualWork>\n" }
            xml += "<RemainingDuration>\(formatIsoDur(tenthsOfMin: t.remainingDurationTenths))</RemainingDuration>\n"
            if t.workMinutes > 0 || t.remainingWorkMinutes > 0 {
                xml += "<RemainingWork>\(formatIsoDur(tenthsOfMin: BinaryReader.clampDoubleToInt32(t.remainingWorkMinutes * 10.0)))</RemainingWork>\n"
            }
            xml += "<EffortDriven>\(t.isEffortDriven ? 1 : 0)</EffortDriven>\n"
            xml += "<ConstraintType>\(t.constraintType)</ConstraintType>\n"
            if let cd = t.constraintDate, t.constraintType > 1 { xml += "<ConstraintDate>\(cd.isoString)</ConstraintDate>\n" }
            xml += "<CalendarUID>\(t.calendarUID)</CalendarUID>\n"
            xml += "<IgnoreResourceCalendar>\(t.ignoreResourceCalendar ? 1 : 0)</IgnoreResourceCalendar>\n"
            if t.isExternal { xml += "<ExternalTask>1</ExternalTask>\n" }
            if let notes = t.notes, !notes.isEmpty { xml += "<Notes>\(xmlEsc(notes))</Notes>\n" }
            for p in t.predecessors {
                xml += "<PredecessorLink><PredecessorUID>\(p.predUID)</PredecessorUID><Type>\(p.type)</Type><CrossProject>0</CrossProject><LinkLag>\(p.lagTenths)</LinkLag><LagFormat>\(p.lagFormat)</LagFormat></PredecessorLink>\n"
            }
            for bl in t.baselines {
                xml += "<Baseline><Number>\(bl.number)</Number>"
                if let bs = bl.start { xml += "<Start>\(bs.isoString)</Start>" }
                if let bf = bl.finish { xml += "<Finish>\(bf.isoString)</Finish>" }
                if let bd = bl.durTenths { xml += "<Duration>\(formatIsoDur(tenthsOfMin: bd))</Duration>" }
                xml += "</Baseline>\n"
            }
            xml += "</Task>\n"
        }
        xml += "</Tasks>\n"

        // Resources XML
        xml += "<Resources>\n"
        for r in resources {
            xml += "<Resource><UID>\(r.uid)</UID><ID>\(r.id)</ID>"
            if !r.name.isEmpty { xml += "<Name>\(xmlEsc(r.name))</Name>" }
            xml += "<Type>1</Type><IsNull>0</IsNull>"
            if !r.initials.isEmpty { xml += "<Initials>\(xmlEsc(r.initials))</Initials>" }
            xml += "<MaxUnits>\(formatDouble(r.maxUnits))</MaxUnits>"
            if let calUID = resCalUIDByResUID[r.uid] { xml += "<CalendarUID>\(calUID)</CalendarUID>" }
            xml += "</Resource>\n"
        }
        xml += "</Resources>\n"

        // Assignments XML
        xml += "<Assignments>\n"
        for a in assignments {
            xml += "<Assignment><UID>\(a.uid)</UID><TaskUID>\(a.taskUID)</TaskUID><ResourceUID>\(a.resourceUID)</ResourceUID>"
            if let s = a.start { xml += "<Start>\(s.isoString)</Start>" }
            if let f = a.finish { xml += "<Finish>\(f.isoString)</Finish>" }
            if a.hasActualStart, let s = a.start { xml += "<ActualStart>\(s.isoString)</ActualStart>" }
            if a.hasActualFinish, let f = a.finish { xml += "<ActualFinish>\(f.isoString)</ActualFinish>" }
            if let stp = a.stop { xml += "<Stop>\(stp.isoString)</Stop>" }
            if let res = a.resume { xml += "<Resume>\(res.isoString)</Resume>" }
            if a.workMinutes > 0 { xml += "<Work>\(formatIsoDur(tenthsOfMin: BinaryReader.clampDoubleToInt32(a.workMinutes * 10.0)))</Work>" }
            if a.regularWorkMinutes > 0 { xml += "<RegularWork>\(formatIsoDur(tenthsOfMin: BinaryReader.clampDoubleToInt32(a.regularWorkMinutes * 10.0)))</RegularWork>" }
            if a.actualWorkMinutes > 0 { xml += "<ActualWork>\(formatIsoDur(tenthsOfMin: BinaryReader.clampDoubleToInt32(a.actualWorkMinutes * 10.0)))</ActualWork>" }
            if a.workMinutes > 0 || a.remainingWorkMinutes > 0 {
                xml += "<RemainingWork>\(formatIsoDur(tenthsOfMin: BinaryReader.clampDoubleToInt32(a.remainingWorkMinutes * 10.0)))</RemainingWork>"
            }
            if a.hasActualFinish {
                xml += "<PercentWorkComplete>100</PercentWorkComplete>"
            } else if a.workMinutes > 0 && a.actualWorkMinutes > 0 {
                let pwc = min(100, max(0, Int((a.actualWorkMinutes / a.workMinutes * 100.0).rounded())))
                xml += "<PercentWorkComplete>\(pwc)</PercentWorkComplete>"
            }
            xml += "<Units>\(formatDouble(a.units))</Units></Assignment>\n"
        }
        xml += "</Assignments>\n"

        xml += "</Project>\n"
        return xml
    }

    // MARK: - FieldMap14 Schema Decoding

    internal struct FieldLoc {
        let block: Int        // 0 = FixedData/FixedMeta, 1 = Fixed2Data/Fixed2Meta
        let offset: Int       // byte offset in FixedData/Fixed2Data, or -1 if var/bit
        let kind: UInt16      // 10 = fixed, 18/19 = bitfield
        let mask: UInt32
        let indexInBlock: Int
    }

    internal static func parseFieldMap(p114: [UInt32: Data], key0: UInt32, keyFull: UInt32) -> [UInt16: FieldLoc] {
        guard let b0 = p114[key0] else { return [:] }
        let bf = p114[keyFull] ?? b0
        let n0 = b0.count / 28
        let nf = bf.count / 28
        let r = BinaryReader(bf)
        var out: [UInt16: FieldLoc] = [:]
        out.reserveCapacity(nf)
        for i in 0..<nf {
            let off = i * 28
            let mask = r.readUInt32LE(at: off)
            let loc = r.readUInt16LE(at: off + 4)
            let kind = r.readUInt16LE(at: off + 8)
            let fid = r.readUInt16LE(at: off + 12)
            let blk = i < n0 ? 0 : 1
            out[fid] = FieldLoc(
                block: blk,
                offset: loc == 0xFFFF ? -1 : Int(loc),
                kind: kind,
                mask: mask,
                indexInBlock: blk == 0 ? i : (i - n0)
            )
        }
        return out
    }

    // MARK: - Table Stream Readers

    private struct VarLookup {
        private var map: [UInt64: Data] = [:]
        init(varMeta: Data?, var2Data: Data?) {
            guard let vm = varMeta, let vd = var2Data, vm.count >= 24 else { return }
            let vmR = BinaryReader(vm)
            let vdR = BinaryReader(vd)
            let count = min(vmR.readSafeUInt32AsInt(at: 8) ?? 0, max(0, (vm.count - 24) / 12))
            map.reserveCapacity(count)
            for i in 0..<count {
                let p = 24 + i * 12
                guard p + 12 <= vm.count else { break }
                let uid = vmR.readInt32LE(at: p)
                guard let off = vmR.readSafeUInt32AsInt(at: p + 4) else { continue }
                let fid = vmR.readUInt16LE(at: p + 8)
                guard off + 4 <= vd.count, let len = vdR.readSafeUInt32AsInt(at: off) else { continue }
                guard len >= 0 && off + 4 + len <= vd.count else { continue }
                let key = (UInt64(UInt32(bitPattern: uid)) << 16) | UInt64(fid)
                map[key] = vdR.slice(at: off + 4, length: len)
            }
        }
        func get(uid: Int32, fid: UInt16) -> Data? {
            let key = (UInt64(UInt32(bitPattern: uid)) << 16) | UInt64(fid)
            return map[key]
        }
    }

    private struct FixedTable {
        let fm: Data
        let fd: Data
        let f2m: Data?
        let f2d: Data?
        let rowCount: Int
        let fmStride: Int
        let f2mStride: Int

        init?(storage: CFBNode) {
            guard let fmNode = storage.children.first(where: { $0.name == "FixedMeta" }),
                  let fdNode = storage.children.first(where: { $0.name == "FixedData" }),
                  fmNode.data.count >= 16 else { return nil }
            self.fm = fmNode.data
            self.fd = fdNode.data
            self.f2m = storage.children.first(where: { $0.name == "Fixed2Meta" })?.data
            self.f2d = storage.children.first(where: { $0.name == "Fixed2Data" })?.data
            let cnt = min(BinaryReader(fm).readSafeUInt32AsInt(at: 8) ?? 0, max(0, (fm.count - 16) / 8))
            self.rowCount = cnt
            self.fmStride = cnt > 0 ? max(8, (fm.count - 16) / cnt) : 0
            if let f2m, f2m.count >= 16, cnt > 0 {
                self.f2mStride = max(8, (f2m.count - 16) / cnt)
            } else {
                self.f2mStride = 0
            }
        }

        func fixedRowOffset(_ i: Int) -> (offset: Int, length: Int) {
            let r = BinaryReader(fm)
            let p = 16 + i * fmStride + 4
            guard p + 4 <= fm.count, let off = r.readSafeUInt32AsInt(at: p), off <= fd.count else { return (fd.count, 0) }
            let nextP = 16 + (i + 1) * fmStride + 4
            let nextOff = (i + 1 < rowCount && nextP + 4 <= fm.count)
                ? (r.readSafeUInt32AsInt(at: nextP) ?? fd.count) : fd.count
            let len = nextOff >= off ? (nextOff - off) : max(0, fd.count - off)
            return (off, len)
        }

        func fixed2RowOffset(_ i: Int) -> (offset: Int, length: Int)? {
            guard let f2m, let f2d, f2mStride > 0, 16 + i * f2mStride + 8 <= f2m.count else { return nil }
            let r = BinaryReader(f2m)
            guard let off = r.readSafeUInt32AsInt(at: 16 + i * f2mStride + 4), off <= f2d.count else { return nil }
            let nextOff = (i + 1 < rowCount && 16 + (i + 1) * f2mStride + 8 <= f2m.count)
                ? (r.readSafeUInt32AsInt(at: 16 + (i + 1) * f2mStride + 4) ?? f2d.count) : f2d.count
            let len = nextOff >= off ? (nextOff - off) : max(0, f2d.count - off)
            return (off, len)
        }
    }

    // MARK: - Calendars (TBkndCal)

    private struct CalShift { let fromTenths: UInt16; let toTenths: UInt16 }
    private struct CalWeekDay { let dayType: Int; let isWorking: Bool; let shifts: [CalShift] }
    private struct CalException { let name: String; let fromDate: MPPLocalDateTime; let toDate: MPPLocalDateTime; let isWorking: Bool; let shifts: [CalShift] }
    private struct ParsedCalendar {
        let uid: Int32
        let baseUID: Int32
        let resUID: Int32
        let isBase: Bool
        let name: String
        let weekDays: [CalWeekDay]
        let exceptions: [CalException]
    }

    private static func parseCalendars(storage114: CFBNode, p114: [UInt32: Data], resNameByUID: [Int32: String]) -> [ParsedCalendar] {
        guard let calNode = storage114.children.first(where: { $0.type == .storage && $0.name == "TBkndCal" }),
              let tbl = FixedTable(storage: calNode) else { return [] }
        let fmap = parseFieldMap(p114: p114, key0: 0x0300_0016, keyFull: 0x0002_0016)
        let baseOff = fmap[6]?.offset ?? 0
        let resOff = fmap[7]?.offset ?? 4
        let uidOff = fmap[9]?.offset ?? 8
        let vars = VarLookup(
            varMeta: calNode.children.first(where: { $0.name == "VarMeta" })?.data,
            var2Data: calNode.children.first(where: { $0.name == "Var2Data" })?.data
        )
        let fdR = BinaryReader(tbl.fd)
        var out: [ParsedCalendar] = []
        for i in 0..<tbl.rowCount {
            let (off, len) = tbl.fixedRowOffset(i)
            guard len >= 12, off + len <= tbl.fd.count else { continue }
            // Sentinel rows are 16 bytes with 0xFFFF at offset +2
            if len == 16 && fdR.readUInt16LE(at: off + 2) == 0xFFFF { continue }
            guard uidOff + 4 <= len, baseOff + 4 <= len, resOff + 4 <= len else { continue }
            let uid = fdR.readInt32LE(at: off + uidOff)
            let baseUID = fdR.readInt32LE(at: off + baseOff)
            let resUID = fdR.readInt32LE(at: off + resOff)
            guard uid > 0 else { continue }
            let isBase = (baseUID == -1 || baseUID == 0) && resUID <= 0
            let rawName = readUTF16(vars.get(uid: uid, fid: 1)) ?? ""
            let name = !rawName.isEmpty ? rawName : (isBase ? "Standard" : (resNameByUID[resUID] ?? (resUID == 0 ? "Unnamed Resource" : "")))
            var weekDays: [CalWeekDay] = []
            var exceptions: [CalException] = []
            if let blob = vars.get(uid: uid, fid: 8), blob.count >= 424 {
                let br = BinaryReader(blob)
                for dIdx in 0..<7 {
                    let doff = dIdx * 60
                    let flag = br.readUInt16LE(at: doff)
                    let shiftCount = Int(br.readUInt16LE(at: doff + 2))
                    let dayType = dIdx + 1 // 1=Sun..7=Sat
                    if flag == 1 {
                        if isBase {
                            let isWork = (2...6).contains(dayType)
                            let shifts = isWork ? [CalShift(fromTenths: 4800, toTenths: 7200), CalShift(fromTenths: 7800, toTenths: 10200)] : []
                            weekDays.append(CalWeekDay(dayType: dayType, isWorking: isWork, shifts: shifts))
                        }
                    } else {
                        var shifts: [CalShift] = []
                        for s in 0..<min(5, shiftCount) {
                            let st = br.readUInt16LE(at: doff + 8 + s * 2)
                            let dur = br.readUInt32LE(at: doff + 20 + s * 4)
                            if dur > 0 {
                                let et = UInt16(clamping: (UInt32(st) + dur) % 14400)
                                shifts.append(CalShift(fromTenths: st, toTenths: et))
                            }
                        }
                        weekDays.append(CalWeekDay(dayType: dayType, isWorking: !shifts.isEmpty, shifts: shifts))
                    }
                }
                let excCount = Int(br.readUInt16LE(at: 420))
                var pos = 424
                for _ in 0..<excCount {
                    guard pos + 92 <= blob.count else { break }
                    let fromD16 = br.readUInt16LE(at: pos)
                    let toD16 = br.readUInt16LE(at: pos + 2)
                    let sCount = Int(br.readUInt16LE(at: pos + 14))
                    var shifts: [CalShift] = []
                    for s in 0..<min(5, sCount) {
                        let st = br.readUInt16LE(at: pos + 20 + s * 2)
                        let dur = br.readUInt32LE(at: pos + 32 + s * 4)
                        if dur > 0 {
                            let et = UInt16(clamping: (UInt32(st) + dur) % 14400)
                            shifts.append(CalShift(fromTenths: st, toTenths: et))
                        }
                    }
                    guard let nameLen = br.readSafeUInt32AsInt(at: pos + 88), pos + 92 + nameLen <= blob.count else { break }
                    let aligned = (nameLen + 3) & ~3
                    var exName = ""
                    if nameLen > 0 && pos + 92 + nameLen <= blob.count {
                        exName = br.readUTF16LEZ(at: pos + 92, maxBytes: nameLen)
                    }
                    if let fd = decodeDate16(fromD16), let td = decodeDate16(toD16) {
                        exceptions.append(CalException(name: exName, fromDate: fd, toDate: td, isWorking: !shifts.isEmpty, shifts: shifts))
                    }
                    pos += 92 + aligned
                }
            }
            out.append(ParsedCalendar(uid: uid, baseUID: isBase ? -1 : baseUID, resUID: resUID, isBase: isBase, name: name, weekDays: weekDays, exceptions: exceptions))
        }
        return out
    }

    // MARK: - Predecessor Links (TBkndCons)

    private struct ParsedPred { let predUID: Int32; let type: UInt16; let lagFormat: UInt16; let lagTenths: Int32 }

    private static func parseConstraints(storage114: CFBNode, p114: [UInt32: Data]) -> [Int32: [ParsedPred]] {
        guard let consNode = storage114.children.first(where: { $0.type == .storage && $0.name == "TBkndCons" }),
              let tbl = FixedTable(storage: consNode) else { return [:] }
        let fmap = parseFieldMap(p114: p114, key0: 0x0300_0018, keyFull: 0x0002_0018)
        let predOff = fmap[2]?.offset ?? 4
        let succOff = fmap[5]?.offset ?? 8
        let typeOff = fmap[7]?.offset ?? 12
        let lagOff = fmap[9]?.offset ?? 14
        let lagUnitsOff = fmap[10]?.offset ?? 18
        let fdR = BinaryReader(tbl.fd)
        var out: [Int32: [ParsedPred]] = [:]
        for i in 0..<tbl.rowCount {
            let (off, len) = tbl.fixedRowOffset(i)
            guard len >= 20, off + len <= tbl.fd.count else { continue }
            guard predOff + 4 <= len, succOff + 4 <= len, typeOff + 2 <= len else { continue }
            let pUid = fdR.readInt32LE(at: off + predOff)
            let sUid = fdR.readInt32LE(at: off + succOff)
            guard pUid > 0 && sUid > 0 && pUid != sUid else { continue }
            let typ = fdR.readUInt16LE(at: off + typeOff)
            let lag = (lagOff + 4 <= len) ? fdR.readInt32LE(at: off + lagOff) : 0
            let lu = (lagUnitsOff + 2 <= len) ? (fdR.readUInt16LE(at: off + lagUnitsOff) & 0x1F) : 7
            out[sUid, default: []].append(ParsedPred(predUID: pUid, type: typ, lagFormat: lu == 0 ? 7 : lu, lagTenths: lag))
        }
        return out
    }

    private static func readMetaBool(
        fmap: [UInt16: FieldLoc],
        fid: UInt16,
        fm: BinaryReader,
        fmOff: Int,
        fmStride: Int,
        f2m: BinaryReader?,
        f2mOff: Int,
        f2mStride: Int
    ) -> Bool? {
        guard let loc = fmap[fid] else { return nil }
        let byteOff = 8 + (loc.indexInBlock >> 3)
        let bitMask: UInt8 = 1 << UInt8(loc.indexInBlock & 7)
        if loc.block == 0 {
            guard byteOff < fmStride, fmOff + byteOff < fm.count else { return nil }
            return (fm.readUInt8(at: fmOff + byteOff) & bitMask) != 0
        } else {
            guard let f2m, byteOff < f2mStride, f2mOff + byteOff < f2m.count else { return nil }
            return (f2m.readUInt8(at: f2mOff + byteOff) & bitMask) != 0
        }
    }

    // MARK: - Tasks (TBkndTask)

    private struct ParsedBaseline { let number: Int; let start: MPPLocalDateTime?; let finish: MPPLocalDateTime?; let durTenths: Int32? }
    private struct ParsedTask {
        let uid: Int32
        let id: Int32
        let name: String?
        let wbs: String?
        let outlineLevel: Int16
        let priority: UInt16
        let start: MPPLocalDateTime?
        let finish: MPPLocalDateTime?
        let durationTenths: Int32
        let durationFormat: UInt16
        let actualStart: MPPLocalDateTime?
        let actualFinish: MPPLocalDateTime?
        let stop: MPPLocalDateTime?
        let resume: MPPLocalDateTime?
        let actualDurationTenths: Int32
        let remainingDurationTenths: Int32
        let workMinutes: Double
        let actualWorkMinutes: Double
        let remainingWorkMinutes: Double
        let percentComplete: UInt16
        let percentWorkComplete: UInt16
        let constraintType: UInt16
        let constraintDate: MPPLocalDateTime?
        let calendarUID: Int32
        let type: UInt16
        var isMilestone: Bool
        var isSummary: Bool
        let isEstimated: Bool
        let isRollup: Bool
        let hideBar: Bool
        let isManual: Bool
        let isExternal: Bool
        let isEffortDriven: Bool
        let ignoreResourceCalendar: Bool
        let isNull: Bool
        let notes: String?
        let manualStart: MPPLocalDateTime?
        let manualFinish: MPPLocalDateTime?
        let manualDurationTenths: Int32?
        let predecessors: [ParsedPred]
        let baselines: [ParsedBaseline]
    }

    private static let baselineFields: [(num: Int, start: UInt16, fin: UInt16, dur: UInt16)] = [
        (0, 43, 44, 27), (1, 482, 483, 487), (2, 493, 494, 498), (3, 504, 505, 509),
        (4, 515, 516, 520), (5, 526, 527, 531), (6, 544, 545, 549), (7, 555, 556, 560),
        (8, 566, 567, 571), (9, 577, 578, 582), (10, 588, 589, 593)
    ]

    private static func parseTasks(storage114: CFBNode, p114: [UInt32: Data], predsBySucc: [Int32: [ParsedPred]]) -> [ParsedTask] {
        guard let taskNode = storage114.children.first(where: { $0.type == .storage && $0.name == "TBkndTask" }),
              let tbl = FixedTable(storage: taskNode) else { return [] }
        let fmap = parseFieldMap(p114: p114, key0: 0x0300_0014, keyFull: 0x0002_0014)
        let vars = VarLookup(
            varMeta: taskNode.children.first(where: { $0.name == "VarMeta" })?.data,
            var2Data: taskNode.children.first(where: { $0.name == "Var2Data" })?.data
        )
        let fmR = BinaryReader(tbl.fm)
        let fdR = BinaryReader(tbl.fd)
        let f2mR = tbl.f2m.map { BinaryReader($0) }
        let f2dR = tbl.f2d.map { BinaryReader($0) }

        func off0(_ fid: UInt16, fallback: Int) -> Int {
            if let f = fmap[fid], f.block == 0, f.offset >= 0 { return f.offset }
            return fallback
        }
        func off1(_ fid: UInt16, fallback: Int) -> Int {
            if let f = fmap[fid], f.block == 1, f.offset >= 0 { return f.offset }
            return fallback
        }

        let idOff = off0(0x0017, fallback: 4)
        let uidOff = off0(0x0056, fallback: 0)
        let olOff = off0(0x00F9, fallback: 40)
        let durOff = off0(0x001D, fallback: 42)
        let duOff = off0(0x00B5, fallback: 46)
        let actDurOff = off0(0x001C, fallback: 48)
        let remDurOff = off0(0x001F, fallback: 52)
        let ctOff = off0(0x0011, fallback: 56)
        let cdOff = off0(0x0012, fallback: 80)
        let startOff = off0(0x0023, fallback: 64)
        let finOff = off0(0x0024, fallback: 68)
        let actStartOff = off0(0x0029, fallback: 72)
        let actFinOff = off0(0x002A, fallback: 76)
        let stopOff = off0(0x0064, fallback: 16)
        let resumeOff = off0(0x0063, fallback: 20)
        let prioOff = off0(0x0019, fallback: 88)
        let pctOff = off0(0x0020, fallback: 90)
        let pctWorkOff = off0(0x0021, fallback: 92)
        let typeOff = off0(0x0080, fallback: 94)
        let calOff = off0(0x0191, fallback: 118)
        let workOff = off0(0x0000, fallback: 126)
        let actWorkOff = off0(0x0002, fallback: 134)
        let remWorkOff = off0(0x0004, fallback: 142)
        let mStartOff = off1(0x0503, fallback: 50)
        let mFinOff = off1(0x0504, fallback: 54)
        let mDurOff = off1(0x0508, fallback: 58)

        var raw: [ParsedTask] = []
        raw.reserveCapacity(tbl.rowCount)

        for i in 0..<tbl.rowCount {
            let fmOff = 16 + i * tbl.fmStride
            let (off, len) = tbl.fixedRowOffset(i)
            guard len >= 8, off + len <= tbl.fd.count else { continue }
            // Skip 3 sentinel rows (0xFFFF at +2)
            if fdR.readUInt16LE(at: off + 2) == 0xFFFF { continue }
            let uid = fdR.readInt32LE(at: off + uidOff)
            let id = fdR.readInt32LE(at: off + idOff)
            if uid < 0 || id < 0 { continue }
            // Null/blank spacer rows have tiny FixedData (<= 16 bytes)
            if len < 64 && uid != 0 { continue }

            func rI16(_ o: Int) -> Int16 { (o + 2 <= len) ? fdR.readInt16LE(at: off + o) : 0 }
            func rU16(_ o: Int) -> UInt16 { (o + 2 <= len) ? fdR.readUInt16LE(at: off + o) : 0 }
            func rI32(_ o: Int) -> Int32 { (o + 4 <= len) ? fdR.readInt32LE(at: off + o) : 0 }
            func rF64(_ o: Int) -> Double { (o + 8 <= len) ? fdR.readDoubleLE(at: off + o) : 0 }
            func rTS(_ o: Int) -> MPPLocalDateTime? { (o + 4 <= len) ? decodeTimestamp(fdR.slice(at: off + o, length: 4)) : nil }

            let f2mOff = 16 + i * tbl.f2mStride
            func metaBool(_ fid: UInt16) -> Bool? {
                readMetaBool(fmap: fmap, fid: fid, fm: fmR, fmOff: fmOff, fmStride: tbl.fmStride, f2m: f2mR, f2mOff: f2mOff, f2mStride: tbl.f2mStride)
            }

            let rawDurTenths = rI32(durOff)
            let rawDuFull = rU16(duOff)
            let rawDu = rawDuFull & 0x1F
            let durFmt: UInt16 = (rawDu == 0 || rawDu == 21) ? 7 : rawDu
            let isEstimated = (rawDuFull & 0x20) != 0
            let isManual = metaBool(1280) ?? false
            let isEffortDriven = metaBool(132) ?? false
            let ignoreResCal = metaBool(399) ?? false
            let isExternal = metaBool(232) ?? false
            let isRollup = metaBool(82) ?? false
            let hideBar = metaBool(109) ?? false

            var mStart: MPPLocalDateTime?
            var mFin: MPPLocalDateTime?
            var mDur: Int32?
            if let f2dR, let f2Info = tbl.fixed2RowOffset(i), f2Info.offset + f2Info.length <= (tbl.f2d?.count ?? 0) {
                if mStartOff + 4 <= f2Info.length { mStart = decodeTimestamp(f2dR.slice(at: f2Info.offset + mStartOff, length: 4)) }
                if mFinOff + 4 <= f2Info.length { mFin = decodeTimestamp(f2dR.slice(at: f2Info.offset + mFinOff, length: 4)) }
                if mDurOff + 4 <= f2Info.length { mDur = f2dR.readInt32LE(at: f2Info.offset + mDurOff) }
            }
            let effStart = (isManual ? mStart : nil) ?? rTS(startOff)
            let effFin = (isManual ? mFin : nil) ?? rTS(finOff)
            let durTenths = (isManual ? mDur : nil) ?? rawDurTenths
            let isMilestone = (durTenths == 0 && uid != 0)

            let name = readUTF16(vars.get(uid: uid, fid: 14))
            let wbs = readUTF16(vars.get(uid: uid, fid: 16))
            let notes = vars.get(uid: uid, fid: 15).flatMap { decodeRTFNotes($0) }

            var baselines: [ParsedBaseline] = []
            for bf in baselineFields {
                let bs = decodeTimestamp(vars.get(uid: uid, fid: bf.start))
                let bfDt = decodeTimestamp(vars.get(uid: uid, fid: bf.fin))
                let bd: Int32? = vars.get(uid: uid, fid: bf.dur).flatMap { $0.count >= 4 ? BinaryReader($0).readInt32LE(at: 0) : nil }
                if bs != nil || bfDt != nil {
                    baselines.append(ParsedBaseline(number: bf.num, start: bs, finish: bfDt, durTenths: bd))
                }
            }

            let calUID = rI32(calOff)
            raw.append(ParsedTask(
                uid: uid,
                id: id,
                name: name,
                wbs: wbs,
                outlineLevel: uid == 0 ? 0 : max(1, rI16(olOff)),
                priority: rU16(prioOff) == 0 ? 500 : rU16(prioOff),
                start: effStart,
                finish: effFin,
                durationTenths: durTenths,
                durationFormat: durFmt,
                actualStart: rTS(actStartOff),
                actualFinish: rTS(actFinOff),
                stop: rTS(stopOff),
                resume: rTS(resumeOff),
                actualDurationTenths: rI32(actDurOff),
                remainingDurationTenths: rI32(remDurOff),
                workMinutes: max(0, rF64(workOff) / 1000.0),
                actualWorkMinutes: max(0, rF64(actWorkOff) / 1000.0),
                remainingWorkMinutes: max(0, rF64(remWorkOff) / 1000.0),
                percentComplete: min(100, rU16(pctOff)),
                percentWorkComplete: min(100, rU16(pctWorkOff)),
                constraintType: rU16(ctOff),
                constraintDate: rTS(cdOff),
                calendarUID: calUID > 0 ? calUID : -1,
                type: rU16(typeOff),
                isMilestone: isMilestone,
                isSummary: uid == 0,
                isEstimated: isEstimated,
                isRollup: isRollup,
                hideBar: hideBar,
                isManual: isManual,
                isExternal: isExternal,
                isEffortDriven: isEffortDriven,
                ignoreResourceCalendar: ignoreResCal,
                isNull: false,
                notes: notes,
                manualStart: mStart,
                manualFinish: mFin,
                manualDurationTenths: mDur,
                predecessors: predsBySucc[uid] ?? [],
                baselines: baselines
            ))
        }

        raw.sort { $0.id < $1.id }
        for i in 0..<raw.count where raw[i].uid != 0 {
            if i + 1 < raw.count && raw[i + 1].outlineLevel > raw[i].outlineLevel {
                raw[i].isSummary = true
                raw[i].isMilestone = false
            }
        }
        return raw
    }

    // MARK: - Resources (TBkndRsc)

    private struct ParsedResource { let uid: Int32; let id: Int32; let name: String; let initials: String; let maxUnits: Double }

    private static func parseResources(storage114: CFBNode, p114: [UInt32: Data]) -> [ParsedResource] {
        guard let rscNode = storage114.children.first(where: { $0.type == .storage && $0.name == "TBkndRsc" }),
              let tbl = FixedTable(storage: rscNode) else { return [] }
        let fmap = parseFieldMap(p114: p114, key0: 0x0300_0015, keyFull: 0x0002_0015)
        let vars = VarLookup(
            varMeta: rscNode.children.first(where: { $0.name == "VarMeta" })?.data,
            var2Data: rscNode.children.first(where: { $0.name == "Var2Data" })?.data
        )
        let uidOff = fmap[0x0000]?.offset ?? 0
        let idOff = fmap[0x001B]?.offset ?? 4
        let fdR = BinaryReader(tbl.fd)
        var out: [ParsedResource] = []
        for i in 0..<tbl.rowCount {
            let (off, len) = tbl.fixedRowOffset(i)
            guard len >= 20, off + len <= tbl.fd.count else { continue }
            if fdR.readUInt16LE(at: off + 2) == 0xFFFF { continue }
            let uid = fdR.readInt32LE(at: off + uidOff)
            let id = fdR.readInt32LE(at: off + idOff)
            guard uid > 0 else { continue }
            let name = readUTF16(vars.get(uid: uid, fid: 1)) ?? ""
            guard !name.isEmpty else { continue }
            let initials = readUTF16(vars.get(uid: uid, fid: 2)) ?? String(name.prefix(1)).uppercased()
            out.append(ParsedResource(uid: uid, id: id, name: name, initials: initials, maxUnits: 1.0))
        }
        out.sort { $0.id < $1.id }
        return out
    }

    // MARK: - Assignments (TBkndAssn)

    private struct ParsedAssignment {
        let uid: Int32
        let taskUID: Int32
        let resourceUID: Int32
        let start: MPPLocalDateTime?
        let finish: MPPLocalDateTime?
        let stop: MPPLocalDateTime?
        let resume: MPPLocalDateTime?
        let units: Double
        let workMinutes: Double
        let actualWorkMinutes: Double
        let regularWorkMinutes: Double
        let remainingWorkMinutes: Double
        let hasActualStart: Bool
        let hasActualFinish: Bool
    }

    private static func parseAssignments(storage114: CFBNode, p114: [UInt32: Data]) -> [ParsedAssignment] {
        guard let assnNode = storage114.children.first(where: { $0.type == .storage && $0.name == "TBkndAssn" }),
              let tbl = FixedTable(storage: assnNode) else { return [] }
        let fmap = parseFieldMap(p114: p114, key0: 0x0300_0017, keyFull: 0x0002_0017)
        let uidOff = fmap[0]?.offset ?? 0
        let taskOff = fmap[1]?.offset ?? 4
        let resOff = fmap[2]?.offset ?? 8
        let startOff = fmap[20]?.offset ?? 12
        let finOff = fmap[21]?.offset ?? 16
        let resumeOff = fmap[24]?.offset ?? 20
        let stopOff = fmap[264]?.offset ?? 36
        let unitsOff = fmap[7]?.offset ?? 46
        let workOff = fmap[8]?.offset ?? 54
        let actWorkOff = fmap[10]?.offset ?? 62
        let regWorkOff = fmap[11]?.offset ?? 70
        let remWorkOff = fmap[12]?.offset ?? 78
        let fmR = BinaryReader(tbl.fm)
        let fdR = BinaryReader(tbl.fd)
        let f2mR = tbl.f2m.map { BinaryReader($0) }
        var out: [ParsedAssignment] = []
        for i in 0..<tbl.rowCount {
            let (off, len) = tbl.fixedRowOffset(i)
            guard len >= 54, off + len <= tbl.fd.count else { continue }
            let uid = fdR.readInt32LE(at: off + uidOff)
            let tUid = fdR.readInt32LE(at: off + taskOff)
            let rUid = fdR.readInt32LE(at: off + resOff)
            guard tUid > 0 && rUid > 0 else { continue }
            let fmOff = 16 + i * tbl.fmStride
            let f2mOff = 16 + i * tbl.f2mStride
            let st = (startOff + 4 <= len) ? decodeTimestamp(fdR.slice(at: off + startOff, length: 4)) : nil
            let fn = (finOff + 4 <= len) ? decodeTimestamp(fdR.slice(at: off + finOff, length: 4)) : nil
            let stp = (stopOff + 4 <= len) ? decodeTimestamp(fdR.slice(at: off + stopOff, length: 4)) : nil
            let res = (resumeOff + 4 <= len) ? decodeTimestamp(fdR.slice(at: off + resumeOff, length: 4)) : nil
            let rawUnits = (unitsOff + 8 <= len) ? fdR.readDoubleLE(at: off + unitsOff) : 10000.0
            let units = (rawUnits > 0 && rawUnits.isFinite) ? (rawUnits / 10000.0) : 1.0
            let wMin = (workOff + 8 <= len) ? max(0, fdR.readDoubleLE(at: off + workOff) / 1000.0) : 0
            let awMin = (actWorkOff + 8 <= len) ? max(0, fdR.readDoubleLE(at: off + actWorkOff) / 1000.0) : 0
            let regMin = (regWorkOff + 8 <= len) ? max(0, fdR.readDoubleLE(at: off + regWorkOff) / 1000.0) : 0
            let remMin = (remWorkOff + 8 <= len) ? max(0, fdR.readDoubleLE(at: off + remWorkOff) / 1000.0) : 0
            let hasAS = readMetaBool(fmap: fmap, fid: 41, fm: fmR, fmOff: fmOff, fmStride: tbl.fmStride, f2m: f2mR, f2mOff: f2mOff, f2mStride: tbl.f2mStride) ?? false
            let hasAF = readMetaBool(fmap: fmap, fid: 42, fm: fmR, fmOff: fmOff, fmStride: tbl.fmStride, f2m: f2mR, f2mOff: f2mOff, f2mStride: tbl.f2mStride) ?? false
            out.append(ParsedAssignment(
                uid: uid, taskUID: tUid, resourceUID: rUid,
                start: st, finish: fn, stop: stp, resume: res,
                units: units, workMinutes: wMin, actualWorkMinutes: awMin,
                regularWorkMinutes: regMin, remainingWorkMinutes: remMin,
                hasActualStart: hasAS, hasActualFinish: hasAF
            ))
        }
        return out
    }

    // MARK: - Formatting, Columns & Timeline (   214 -> <!--mppweb-src:...-->)

    private static let mppFieldToColKey: [UInt32: String] = [
        0x0B40_0017: "id", 0x0B40_00CD: "ind", 0x0B40_0500: "mode", 0x0B40_0501: "mode",
        0x0B40_000E: "name", 0x0B40_001D: "dur", 0x0B40_0507: "dur",
        0x0B40_0023: "start", 0x0B40_0505: "start", 0x0B40_0024: "finish", 0x0B40_0506: "finish",
        0x0B40_0020: "pct", 0x0B40_002F: "preds", 0x0B40_0030: "succs",
        0x0B40_0031: "res", 0x0B40_0032: "res", 0x0B40_0010: "wbs",
        0x0B40_005E: "notes", 0x0B40_000C: "notes", 0x0B40_0011: "ctype", 0x0B40_0012: "cdate",
        0x0B40_0191: "tcal", 0x0B40_0015: "slack"
    ]

    private static func buildSrcMetadataJSON(storage214: CFBNode, liveUIDs: Set<Int32>, milestoneUIDs: Set<Int32>) -> String? {
        var parts: [String] = []

        // 1. Timeline (<TLViewData> inside CV_iew/Var2Data)
        if let cvNode = storage214.children.first(where: { $0.type == .storage && $0.name == "CV_iew" }),
           let tlJson = extractTimelineJSON(cvNode: cvNode, liveUIDs: liveUIDs, milestoneUIDs: milestoneUIDs) {
            parts.append("\"tlbars\":\(tlJson)")
        }

        // 2. Active Gantt view formatting & columns
        if let lookJson = extractGanttLookJSON(storage214: storage214, milestoneUIDs: milestoneUIDs) {
            parts.append(lookJson)
        }

        guard !parts.isEmpty else { return nil }
        return "{\(parts.joined(separator: ","))}"
    }

    private static func extractTimelineJSON(cvNode: CFBNode, liveUIDs: Set<Int32>, milestoneUIDs: Set<Int32>) -> String? {
        guard let vm = cvNode.children.first(where: { $0.name == "VarMeta" })?.data,
              let vd = cvNode.children.first(where: { $0.name == "Var2Data" })?.data,
              vm.count >= 24 else { return nil }
        let magic = Data("<TLViewData".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        let vmR = BinaryReader(vm)
        let vdR = BinaryReader(vd)
        let count = min(vmR.readSafeUInt32AsInt(at: 8) ?? 0, max(0, (vm.count - 24) / 12))
        var tlXML: String?
        for i in 0..<count {
            let p = 24 + i * 12
            guard p + 12 <= vm.count else { break }
            guard let off = vmR.readSafeUInt32AsInt(at: p + 4), off + 4 <= vd.count else { continue }
            guard let len = vdR.readSafeUInt32AsInt(at: off) else { continue }
            guard len >= magic.count && off + 4 + len <= vd.count else { continue }
            let slice = vdR.slice(at: off + 4, length: len)
            if slice.prefix(magic.count) == magic {
                tlXML = BinaryReader.decodeUTF16LE(slice).mppReplacing("\0", with: "")
                break
            }
        }
        guard let tlXML else { return nil }
        return TimelineXMLParser.parseToJSON(xml: tlXML, liveUIDs: liveUIDs, milestoneUIDs: milestoneUIDs)
    }

    private static func extractGanttLookJSON(storage214: CFBNode, milestoneUIDs: Set<Int32>) -> String? {
        guard let cvNode = storage214.children.first(where: { $0.type == .storage && $0.name == "CV_iew" }),
              let fm = cvNode.children.first(where: { $0.name == "FixedMeta" })?.data,
              let fd = cvNode.children.first(where: { $0.name == "FixedData" })?.data,
              let vm = cvNode.children.first(where: { $0.name == "VarMeta" })?.data,
              let vd = cvNode.children.first(where: { $0.name == "Var2Data" })?.data,
              fm.count >= 16 else { return nil }

        let p214 = storage214.children.first(where: { $0.name == "Props" }).map { parsePropsMap($0.data) } ?? [:]
        let savedViewName = readUTF16(p214[0x0340_0007])?.mppReplacing("&", with: "") ?? ""

        let fmR = BinaryReader(fm)
        let fdR = BinaryReader(fd)
        let rowCount = min(fmR.readSafeUInt32AsInt(at: 8) ?? 0, max(0, (fm.count - 16) / 8))
        let stride = rowCount > 0 ? max(10, (fm.count - 16) / rowCount) : 10

        var chosenUID: Int32?
        var chosenName = "Gantt Chart"
        var fallbackUID: Int32?
        var fallbackName = "Gantt Chart"
        var ganttUID: Int32?

        for i in 0..<rowCount {
            let fmo = 16 + i * stride
            guard fmo + 8 <= fm.count else { break }
            guard let fdo = fmR.readSafeUInt32AsInt(at: fmo + 4), fdo + 114 <= fd.count else { continue }
            let uid = fdR.readInt32LE(at: fdo)
            let isSplit = fdR.readUInt16LE(at: fdo + 110) != 0
            let vType = fdR.readUInt16LE(at: fdo + 112)
            guard vType == 1 && !isSplit else { continue }
            let name = fdR.readUTF16LEZ(at: fdo + 4, maxBytes: 104).mppReplacing("&", with: "")
            if fallbackUID == nil { fallbackUID = uid; fallbackName = name }
            if ganttUID == nil && name.lowercased() == "gantt chart" { ganttUID = uid }
            if !savedViewName.isEmpty && name.lowercased() == savedViewName.lowercased() {
                chosenUID = uid; chosenName = name
            }
        }
        guard let viewUID = chosenUID ?? ganttUID ?? fallbackUID else { return nil }
        if chosenUID == nil { chosenName = (ganttUID != nil) ? "Gantt Chart" : fallbackName }

        let cvVars = VarLookup(varMeta: vm, var2Data: vd)
        guard let viewPropsData = cvVars.get(uid: viewUID, fid: 6) else { return nil }
        let vProps = parsePropsMap(viewPropsData)

        // Parse COLUMN_PROPERTIES (key 574619660)
        var fmtByUID: [Int32: [String: [String: String]]] = [:]
        var formattedFieldIDs = Set<UInt32>()
        if let cp = vProps[574619660] {
            let r = BinaryReader(cp)
            let nrec = cp.count / 44
            for i in 0..<nrec {
                let off = i * 44
                let tUid = r.readInt32LE(at: off)
                let fid = r.readUInt32LE(at: off + 4)
                let styleMask = r.readUInt8(at: off + 11)
                let chg = r.readUInt16LE(at: off + 40)
                let target: String
                if fid == 0xFFFF_FFFF {
                    target = "row"
                } else {
                    formattedFieldIDs.insert(fid)
                    guard let k = mppFieldToColKey[fid] else { continue }
                    target = k
                }
                var m: [String: String] = [:]
                if (chg & 0x0008) != 0 && r.readUInt8(at: off + 15) == 0 {
                    let hex = formatHexRGB(r.readUInt8(at: off + 12), r.readUInt8(at: off + 13), r.readUInt8(at: off + 14))
                    if hex != "#000000" { m["c"] = jsonStr(hex) }
                }
                if (chg & 0x0040) != 0 && r.readUInt8(at: off + 27) == 0 {
                    let hex = formatHexRGB(r.readUInt8(at: off + 24), r.readUInt8(at: off + 25), r.readUInt8(at: off + 26))
                    if hex != "#ffffff" { m["bg"] = jsonStr(hex) }
                }
                if (styleMask & 0x01) != 0 { m["b"] = "true" }
                if (styleMask & 0x02) != 0 { m["i"] = "true" }
                if !m.isEmpty {
                    fmtByUID[tUid, default: [:]][target] = m
                }
            }
        }

        // Parse BAR_EXCEPTION_STYLES (key 574619661)
        var barByUID: [Int32: String] = [:]
        if let be = vProps[574619661] {
            let r = BinaryReader(be)
            let nrec = be.count / 71
            for i in 0..<nrec {
                let off = i * 71
                let tUid = r.readInt32LE(at: off)
                guard barByUID[tUid] == nil else { continue }
                let colOff = milestoneUIDs.contains(tUid) ? (off + 21) : (off + 8)
                if r.readUInt8(at: colOff + 3) == 0 {
                    barByUID[tUid] = formatHexRGB(r.readUInt8(at: colOff), r.readUInt8(at: colOff + 1), r.readUInt8(at: colOff + 2))
                }
            }
        }

        var fmtEntries: [String] = []
        let allUids = Set(fmtByUID.keys).union(barByUID.keys).sorted()
        for uid in allUids {
            var tParts: [String] = []
            let cols = fmtByUID[uid] ?? [:]
            if let rowSt = cols["row"] { tParts.append("\"row\":\(jsonObj(rowSt))") }
            var cellParts: [String] = []
            for (k, v) in cols.sorted(by: { $0.key < $1.key }) where k != "row" && v != cols["row"] {
                cellParts.append("\(jsonStr(k)):\(jsonObj(v))")
            }
            if !cellParts.isEmpty { tParts.append("\"cells\":{\(cellParts.joined(separator: ","))}") }
            if let bar = barByUID[uid] { tParts.append("\"bar\":\(jsonStr(bar))") }
            if !tParts.isEmpty { fmtEntries.append("\"\(uid)\":{\(tParts.joined(separator: ","))}") }
        }

        // Columns from CTable
        var colsJson: String?
        if let ctNode = storage214.children.first(where: { $0.type == .storage && $0.name == "CTable" }),
           let ctVM = ctNode.children.first(where: { $0.name == "VarMeta" })?.data,
           let ctVD = ctNode.children.first(where: { $0.name == "Var2Data" })?.data {
            let ctR = BinaryReader(ctVM)
            let vdR = BinaryReader(ctVD)
            let cnt = ctVM.count >= 24 ? min(ctR.readSafeUInt32AsInt(at: 8) ?? 0, max(0, (ctVM.count - 24) / 12)) : 0
            var bestBlob: Data?
            var bestScore = -1
            for i in 0..<cnt {
                let p = 24 + i * 12
                guard p + 12 <= ctVM.count else { break }
                let fid = ctR.readUInt16LE(at: p + 8)
                guard fid == 6 else { continue }
                guard let off = ctR.readSafeUInt32AsInt(at: p + 4), off + 4 <= ctVD.count else { continue }
                guard let len = vdR.readSafeUInt32AsInt(at: off) else { continue }
                guard len >= 12 + 115 && (len - 12) % 115 == 0 && off + 4 + len <= ctVD.count else { continue }
                let blob = vdR.slice(at: off + 4, length: len)
                let br = BinaryReader(blob)
                let nCols = (len - 12) / 115
                var score = 0
                for c in 0..<nCols {
                    let cfid = br.readUInt32LE(at: 12 + c * 115)
                    if formattedFieldIDs.contains(cfid) { score += 1 }
                }
                if score > bestScore { bestScore = score; bestBlob = blob }
            }
            if let blob = bestBlob {
                let br = BinaryReader(blob)
                let nCols = (blob.count - 12) / 115
                var seen = Set<String>()
                var colItems: [String] = []
                for c in 0..<nCols {
                    let off = 12 + c * 115
                    let cfid = br.readUInt32LE(at: off)
                    guard let k = mppFieldToColKey[cfid], seen.insert(k).inserted else { continue }
                    let chW = Int(br.readUInt8(at: off + 4))
                    let pxW = max(28, Int((Double(chW) * 7.5).rounded()))
                    colItems.append("{\"k\":\(jsonStr(k)),\"w\":\(pxW)}")
                }
                if !colItems.isEmpty { colsJson = "[\(colItems.joined(separator: ","))]" }
            }
        }

        var outParts = ["\"view\":\(jsonStr(chosenName))"]
        if !fmtEntries.isEmpty { outParts.append("\"fmt\":{\(fmtEntries.joined(separator: ","))}") }
        if let colsJson { outParts.append("\"cols\":\(colsJson)") }
        return outParts.joined(separator: ",")
    }

    // MARK: - Helpers (Props, Timestamps, RTF, JSON/XML Escaping)

    internal static func parsePropsMap(_ data: Data) -> [UInt32: Data] {
        guard data.count >= 16 else { return [:] }
        let r = BinaryReader(data)
        // Props14 header stores item count as UInt16 at offset 12 (bytes 14..15 hold view/stream flags, e.g. 0xB101).
        let count = Int(r.readUInt16LE(at: 12))
        var pos = 16
        var out: [UInt32: Data] = [:]
        out.reserveCapacity(min(count, max(0, (data.count - 16) / 12)))
        for _ in 0..<count {
            guard pos + 12 <= data.count else { break }
            guard let sz = r.readSafeUInt32AsInt(at: pos) else { break }
            let key = r.readUInt32LE(at: pos + 4)
            pos += 12
            guard sz >= 0 && pos + sz <= data.count else { break }
            out[key] = r.slice(at: pos, length: sz)
            pos += (sz + 1) & ~1
        }
        return out
    }

    private static func readUTF16(_ data: Data?) -> String? {
        guard let d = data, d.count >= 2 else { return nil }
        let s = BinaryReader(d).readUTF16LEZ(at: 0, maxBytes: d.count)
        return s.isEmpty ? nil : s
    }

    private static func readInt16(_ data: Data?) -> Int16? {
        guard let d = data, d.count >= 2 else { return nil }
        return BinaryReader(d).readInt16LE(at: 0)
    }

    private static func readUInt16(_ data: Data?) -> UInt16? {
        guard let d = data, d.count >= 2 else { return nil }
        return BinaryReader(d).readUInt16LE(at: 0)
    }

    private static func readInt32(_ data: Data?) -> Int32? {
        guard let d = data, d.count >= 4 else { return nil }
        return BinaryReader(d).readInt32LE(at: 0)
    }

    private static func decodeDate16(_ days: UInt16) -> MPPLocalDateTime? {
        guard days >= 1 && days < 65535 else { return nil }
        return dateFromProjectEpochDays(Int(days), hour: 0, minute: 0, second: 0)
    }

    private static func decodeTimestamp(_ data: Data?) -> MPPLocalDateTime? {
        guard let d = data, d.count >= 4 else { return nil }
        let r = BinaryReader(d)
        let tenths = r.readUInt16LE(at: 0)
        let days = r.readUInt16LE(at: 2)
        guard days >= 1 && days < 65535 else { return nil }
        let totalMin = Int(tenths) / 10
        let sec = (Int(tenths) % 10) * 6
        return dateFromProjectEpochDays(Int(days), hour: totalMin / 60, minute: totalMin % 60, second: sec)
    }

    /// Inverse of `daysSinceProjectEpoch` (1983-12-31 = day 0, 1984-01-01 = day 1).
    private static func dateFromProjectEpochDays(_ days: Int, hour: Int, minute: Int, second: Int) -> MPPLocalDateTime {
        // Howard Hinnant civil_from_days: 1983-12-31 is Unix day 5112
        let z = days + 5112 + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        let year = y + (m <= 2 ? 1 : 0)
        return MPPLocalDateTime(year: year, month: m, day: d, hour: hour, minute: minute, second: second)
    }

    private static func pad2(_ v: Int) -> String {
        v < 10 ? "0\(v)" : "\(v)"
    }

    private static func hex2(_ b: UInt8) -> String {
        let digits: [UInt8] = Array("0123456789abcdef".utf8)
        return String(decoding: [digits[Int(b >> 4)], digits[Int(b & 0x0F)]], as: UTF8.self)
    }

    private static func formatHexRGB(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> String {
        "#\(hex2(r))\(hex2(g))\(hex2(b))"
    }

    private static func formatHexU4(_ v: UInt32) -> String {
        let digits: [UInt8] = Array("0123456789abcdef".utf8)
        let bytes: [UInt8] = [
            digits[Int((v >> 12) & 0xF)],
            digits[Int((v >> 8) & 0xF)],
            digits[Int((v >> 4) & 0xF)],
            digits[Int(v & 0xF)]
        ]
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func decodeCP1252(_ data: Data) -> String {
        // Pure-Swift Windows-1252 decoder (zero ICU / FoundationInternationalization dependency)
        let map80: [UInt16] = [
            0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
            0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
            0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
            0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178
        ]
        var s = ""
        s.reserveCapacity(data.count)
        for b in data {
            if b >= 0x80 && b <= 0x9F {
                if let sc = UnicodeScalar(map80[Int(b - 0x80)]) { s.unicodeScalars.append(sc) }
            } else if let sc = UnicodeScalar(UInt32(b)) {
                s.unicodeScalars.append(sc)
            }
        }
        return s
    }

    private static func formatTenthsTime(_ tenths: UInt16) -> String {
        let m = Int(tenths) / 10
        let s = (Int(tenths) % 10) * 6
        return "\(pad2(m / 60)):\(pad2(m % 60)):\(pad2(s))"
    }

    private static func formatIsoDur(tenthsOfMin: Int32) -> String {
        let totalSec = max(0, Int64(tenthsOfMin) * 6)
        let h = totalSec / 3600
        let m = (totalSec % 3600) / 60
        let s = totalSec % 60
        return "PT\(h)H\(m)M\(s)S"
    }

    private static func formatDouble(_ v: Double) -> String {
        guard v.isFinite else { return "0" }
        if v.rounded() == v && abs(v) < 9e15 { return String(Int64(v)) }
        let neg = v < 0
        let scaled = Int64(min(9e15, (abs(v) * 100.0).rounded()))
        let whole = scaled / 100
        let frac = Int(scaled % 100)
        return "\(neg ? "-" : "")\(whole).\(pad2(frac))"
    }

    private static func decodeRTFNotes(_ data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        let raw = BinaryReader.decodeUTF8Strict(data) ?? decodeCP1252(data)
        let trimmed = raw.mppReplacing("\0", with: "").mppTrimmed
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.hasPrefix("{\\rtf") { return trimmed }
        // Fast pure-Swift RTF -> plain text stripper (zero AppKit dependency)
        var out = ""
        var i = trimmed.startIndex
        var depth = 0
        var skipDepth: Int? = nil
        var ucCount = 1
        let skipGroups: Set<String> = ["fonttbl", "colortbl", "stylesheet", "info", "pict", "header", "footer", "*"]
        while i < trimmed.endIndex {
            let ch = trimmed[i]
            if ch == "{" {
                depth += 1
                i = trimmed.index(after: i)
                continue
            } else if ch == "}" {
                if let sd = skipDepth, depth == sd { skipDepth = nil }
                depth -= 1
                i = trimmed.index(after: i)
                continue
            } else if ch.isNewline {
                i = trimmed.index(after: i)
                continue
            } else if ch == "\\" {
                i = trimmed.index(after: i)
                guard i < trimmed.endIndex else { break }
                let next = trimmed[i]
                if next == "\\" || next == "{" || next == "}" {
                    if skipDepth == nil { out.append(next) }
                    i = trimmed.index(after: i)
                } else if next == "'" {
                    // Hex escape \'xx
                    let hStart = trimmed.index(after: i)
                    if let hEnd = trimmed.index(hStart, offsetBy: 2, limitedBy: trimmed.endIndex),
                       let byte = UInt8(trimmed[hStart..<hEnd], radix: 16) {
                        if skipDepth == nil { out.append(Character(UnicodeScalar(byte))) }
                        i = hEnd
                    } else {
                        i = hStart
                    }
                } else if next == "*" {
                    if skipDepth == nil { skipDepth = depth }
                    i = trimmed.index(after: i)
                } else if next.isLetter {
                    let wStart = i
                    while i < trimmed.endIndex && trimmed[i].isLetter { i = trimmed.index(after: i) }
                    let word = String(trimmed[wStart..<i])
                    var paramVal: Int? = nil
                    if i < trimmed.endIndex && (trimmed[i] == "-" || trimmed[i].isNumber) {
                        let pStart = i
                        if trimmed[i] == "-" { i = trimmed.index(after: i) }
                        while i < trimmed.endIndex && trimmed[i].isNumber { i = trimmed.index(after: i) }
                        paramVal = Int(trimmed[pStart..<i])
                    }
                    if i < trimmed.endIndex && trimmed[i] == " " { i = trimmed.index(after: i) }
                    if skipGroups.contains(word) && skipDepth == nil { skipDepth = depth }
                    else if skipDepth == nil {
                        if word == "par" || word == "line" { out.append("\n") }
                        else if word == "tab" { out.append("\t") }
                        else if word == "uc", let n = paramVal { ucCount = max(0, n) }
                        else if word == "u", let n = paramVal {
                            let codeUnit = UInt16(bitPattern: Int16(truncatingIfNeeded: n))
                            if let scalar = UnicodeScalar(codeUnit) { out.append(Character(scalar)) }
                            var rem = ucCount
                            while rem > 0 && i < trimmed.endIndex {
                                if trimmed[i] == "\\" {
                                    let n1 = trimmed.index(after: i)
                                    if n1 < trimmed.endIndex && trimmed[n1] == "'",
                                       let n3 = trimmed.index(n1, offsetBy: 3, limitedBy: trimmed.endIndex) {
                                        i = n3
                                    } else if n1 < trimmed.endIndex {
                                        i = trimmed.index(after: n1)
                                    } else { break }
                                } else {
                                    i = trimmed.index(after: i)
                                }
                                rem -= 1
                            }
                        }
                    }
                } else {
                    i = trimmed.index(after: i)
                }
            } else {
                if skipDepth == nil { out.append(ch) }
                i = trimmed.index(after: i)
            }
        }
        let cleaned = out.mppTrimmed
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func xmlEsc(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for u in s.unicodeScalars {
            switch u.value {
            case 0x26: out += "&amp;"
            case 0x3C: out += "&lt;"
            case 0x3E: out += "&gt;"
            case 0x22: out += "&quot;"
            case 0x09, 0x0A, 0x0D, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF:
                out.unicodeScalars.append(u)
            default:
                break // strip invalid XML 1.0 control chars
            }
        }
        return out
    }

    fileprivate static func jsonStr(_ s: String) -> String {
        var o = "\""
        for u in s.unicodeScalars {
            if u == "\"" || u == "\\" { o += "\\\(u)" }
            else if u.value < 0x20 || u == "-" || u.value > 0x7E { o += "\\u\(formatHexU4(u.value))" }
            else { o.unicodeScalars.append(u) }
        }
        return o + "\""
    }

    private static func jsonObj(_ m: [String: String]) -> String {
        "{" + m.sorted(by: { $0.key < $1.key }).map { "\"\($0.key)\":\($0.value)" }.joined(separator: ",") + "}"
    }
}

// MARK: - Lightweight <TLViewData> XML Parser

private final class TimelineXMLParser {
    private var colors: [String: String] = [:]
    private var defaultColor: String?
    private struct BarDef { let id: String; let name: String; let from: String?; let to: String? }
    private var bars: [BarDef] = []
    private struct TaskEntry { let uid: Int32; let barId: String; let ch: Int?; let fmt: String }
    private var tasks: [TaskEntry] = []

    static func parseToJSON(xml: String, liveUIDs: Set<Int32>, milestoneUIDs: Set<Int32>) -> String? {
        let data = Data(xml.utf8)
        let p = TimelineXMLParser()
        do {
            try MiniXMLParser.parse(
                data: data,
                onStartElement: { name, attrs in
                    p.handleStart(elementName: name, attributes: attrs)
                },
                onCharacters: { _ in },
                onEndElement: { _ in }
            )
        } catch {
            return nil
        }

        var itemsByBar: [String: [String]] = [:]
        for t in p.tasks where liveUIDs.contains(t.uid) {
            let rowStr = t.ch.map { String($0) } ?? "null"
            var color = p.colors[t.fmt]
            if color == nil && !milestoneUIDs.contains(t.uid) { color = p.defaultColor }
            let colJson = color.map { MPP14Reader.jsonStr($0) } ?? "null"
            itemsByBar[t.barId, default: []].append("[\(t.uid),0,\(rowStr),\(colJson)]")
        }

        var out: [String] = []
        for b in p.bars {
            let items = itemsByBar[b.id] ?? []
            if items.isEmpty && b.from == nil { continue }
            let fromJ = b.from.map { MPP14Reader.jsonStr($0) } ?? "null"
            let toJ = b.to.map { MPP14Reader.jsonStr($0) } ?? "null"
            out.append("{\"name\":\(MPP14Reader.jsonStr(b.name)),\"from\":\(fromJ),\"to\":\(toJ),\"items\":[\(items.joined(separator: ","))]}")
        }
        return out.isEmpty ? nil : "[\(out.joined(separator: ","))]"
    }

    private func handleStart(elementName: String, attributes: [String: String]) {
        switch elementName {
        case "fmt":
            if let id = attributes["id"], let clr = attributes["clr"], clr.count == 8 {
                colors[id] = "#" + String(clr.dropFirst(2)).lowercased()
            }
        case "tl":
            guard let id = attributes["id"] else { return }
            let custom = attributes["useCustomDates"] == "1"
            let label = (attributes["label"] ?? "").isEmpty ? "Timeline" : attributes["label"]!
            bars.append(BarDef(
                id: id,
                name: label,
                from: custom ? parseYMD(attributes["startDate"]) : nil,
                to: custom ? parseYMD(attributes["finishDate"]) : nil
            ))
        case "t":
            if attributes["uid"] == "4294967295", let f = attributes["fmt"] {
                defaultColor = colors[f]
                return
            }
            guard attributes["onTL"] == "1",
                  let uStr = attributes["uid"], let uid = Int32(uStr),
                  let barId = attributes["barid"] else { return }
            let ch = attributes["ch"].flatMap { Int($0) }.flatMap { ($0 >= 0 && $0 < 100) ? $0 : nil }
            tasks.append(TaskEntry(uid: uid, barId: barId, ch: ch, fmt: attributes["fmt"] ?? ""))
        default:
            break
        }
    }

    private func parseYMD(_ s: String?) -> String? {
        guard let s else { return nil }
        let parts = s.split(whereSeparator: { !$0.isNumber })
        guard parts.count >= 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        let ys = y < 1000 ? String(repeating: "0", count: max(0, 4 - String(y).count)) + String(y) : String(y)
        let ms = m < 10 ? "0\(m)" : "\(m)"
        let ds = d < 10 ? "0\(d)" : "\(d)"
        return "\(ys)-\(ms)-\(ds)"
    }
}
