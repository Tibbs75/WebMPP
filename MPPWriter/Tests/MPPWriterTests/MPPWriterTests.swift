import Foundation
import XCTest
@testable import MPPWriter

final class MPPWriterTests: XCTestCase {

    // MARK: - 1. Epoch & Duration Primitives

    func testProjectEpochAndCivilDateRoundTrip() {
        let epochNextDay = MPPLocalDateTime(year: 1984, month: 1, day: 1, hour: 8, minute: 0, second: 0)
        XCTAssertEqual(epochNextDay.daysSinceProjectEpoch, 1)
        XCTAssertEqual(epochNextDay.tenthsOfMinuteSinceMidnight, 4800)

        let leapDate = MPPLocalDateTime.parse("2024-02-29T17:30:00")
        XCTAssertNotNil(leapDate)
        XCTAssertEqual(leapDate?.tenthsOfMinuteSinceMidnight, 10500)

        if let ld = leapDate {
            let roundTripped = MPPLocalDateTime.fromProjectEpoch(
                days: ld.daysSinceProjectEpoch,
                tenthsOfMinute: ld.tenthsOfMinuteSinceMidnight
            )
            XCTAssertEqual(roundTripped, ld)
        }
    }

    func testISODurationParser() {
        XCTAssertEqual(ISODurationParser.parseMinutes("PT8H0M0S"), 480.0)
        XCTAssertEqual(ISODurationParser.parseMinutes("PT40H0M0S"), 2400.0)
        XCTAssertEqual(ISODurationParser.parseMinutes("P2DT4H30M"), 3150.0)
        XCTAssertEqual(ISODurationParser.parseMinutes("-PT4H0M0S"), -240.0)
        XCTAssertNil(ISODurationParser.parseMinutes(""))
        XCTAssertNil(ISODurationParser.parseMinutes("INVALID"))
    }

    // MARK: - 2. MS-CFB Container & DIFAT Verification

    func testCFBContainerRoundTripAndDIFATLargeStreams() throws {
        // Verify [MS-CFB] Section 2.6.4 length-first uppercase UTF-16 sibling ordering
        XCTAssertLessThan(CFBNode.compareNames("Props", "   114"), 0)
        XCTAssertLessThan(CFBNode.compareNames("   114", "Props14"), 0)

        let miniPayload = Data((0..<1500).map { UInt8($0 & 0xFF) })
        let cutoffMinusOne = Data(repeating: 0xAA, count: 4095)
        let cutoffExact = Data(repeating: 0xBB, count: 4096)
        // > 7.1 MB payload forces > 109 FAT sectors and DIFAT sector allocation
        let hugePayload = Data(repeating: 0x5A, count: 7_300_000)

        let tree = CFBNode.root(children: [
            .stream("Empty", data: Data()),
            .stream("Mini", data: miniPayload),
            .stream("Edge4095", data: cutoffMinusOne),
            .stream("Edge4096", data: cutoffExact),
            .storage("SubStorage", children: [
                .stream("HugeStream", data: hugePayload)
            ])
        ])

        let serialized = CFBContainer.serialize(tree)
        let headerReader = BinaryReader(serialized)
        let numDIFATSectors = headerReader.readUInt32LE(at: 0x48)
        XCTAssertGreaterThan(numDIFATSectors, 0, "7.3 MB CFB container must allocate at least 1 DIFAT sector")

        let decoded = try CFBContainer.deserialize(serialized)
        XCTAssertEqual(decoded.clsid, CFBNode.mpp14RootCLSID)

        let byName = Dictionary(uniqueKeysWithValues: decoded.children.map { ($0.name, $0) })
        XCTAssertEqual(byName["Empty"]?.data.count, 0)
        XCTAssertEqual(byName["Mini"]?.data, miniPayload)
        XCTAssertEqual(byName["Edge4095"]?.data, cutoffMinusOne)
        XCTAssertEqual(byName["Edge4096"]?.data, cutoffExact)

        let sub = byName["SubStorage"]
        XCTAssertEqual(sub?.children.first?.name, "HugeStream")
        XCTAssertEqual(sub?.children.first?.data.count, hugePayload.count)
        XCTAssertEqual(sub?.children.first?.data.prefix(64), hugePayload.prefix(64))
        XCTAssertEqual(sub?.children.first?.data.suffix(64), hugePayload.suffix(64))
    }

    // MARK: - 3. MSPDI XML Parsing & Currency/Units Scaling

    func testMSPDIParserRichXMLAndNamespacePrefixes() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <p:Project xmlns:p="http://schemas.microsoft.com/project">
          <p:Name>AerospaceLaunch.mpp</p:Name>
          <p:Title>Orbital Launch Schedule</p:Title>
          <p:Author>Flight Dynamics</p:Author>
          <p:StartDate>2026-06-01T08:00:00</p:StartDate>
          <p:CurrencySymbol>$</p:CurrencySymbol>
          <p:Tasks>
            <p:Task>
              <p:UID>1</p:UID>
              <p:ID>1</p:ID>
              <p:Name>Phase 1</p:Name>
              <p:OutlineLevel>1</p:OutlineLevel>
              <p:Summary>1</p:Summary>
              <p:Start>2026-06-01T08:00:00</p:Start>
              <p:Finish>2026-06-05T17:00:00</p:Finish>
              <p:Duration>PT40H0M0S</p:Duration>
            </p:Task>
            <p:Task>
              <p:UID>2</p:UID>
              <p:ID>2</p:ID>
              <p:Name>Propulsion Test</p:Name>
              <p:OutlineLevel>2</p:OutlineLevel>
              <p:Start>2026-06-01T08:00:00</p:Start>
              <p:Finish>2026-06-03T17:00:00</p:Finish>
              <p:Duration>PT24H0M0S</p:Duration>
              <p:Work>PT24H0M0S</p:Work>
              <p:Cost>250050</p:Cost>
              <p:FixedCost>10000</p:FixedCost>
              <p:PercentComplete>50</p:PercentComplete>
              <p:Notes> Valve check &amp; telemetry — Café </p:Notes>
              <p:Hyperlink>Spec Doc</p:Hyperlink>
              <p:HyperlinkAddress>https://example.com/spec</p:HyperlinkAddress>
              <p:ExtendedAttribute>
                <p:FieldID>188743731</p:FieldID>
                <p:Value>ENG-42</p:Value>
              </p:ExtendedAttribute>
              <p:ExtendedAttribute>
                <p:FieldID>188743752</p:FieldID>
                <p:Value>1</p:Value>
              </p:ExtendedAttribute>
            </p:Task>
            <p:Task>
              <p:UID>3</p:UID>
              <p:ID>3</p:ID>
              <p:Name>Flight Readiness Gate</p:Name>
              <p:OutlineLevel>2</p:OutlineLevel>
              <p:Milestone>1</p:Milestone>
              <p:Start>2026-06-05T17:00:00</p:Start>
              <p:Finish>2026-06-05T17:00:00</p:Finish>
              <p:Duration>PT0H0M0S</p:Duration>
              <p:PredecessorLink>
                <p:PredecessorUID>2</p:PredecessorUID>
                <p:Type>1</p:Type>
                <p:LinkLag>4800</p:LinkLag>
                <p:LagFormat>7</p:LagFormat>
              </p:PredecessorLink>
            </p:Task>
          </p:Tasks>
          <p:Resources>
            <p:Resource>
              <p:UID>1</p:UID>
              <p:ID>1</p:ID>
              <p:Name>Lead Engineer</p:Name>
              <p:Type>1</p:Type>
              <p:MaxUnits>1.0</p:MaxUnits>
              <p:StandardRate>100</p:StandardRate>
              <p:CostPerUse>5000</p:CostPerUse>
            </p:Resource>
            <p:Resource>
              <p:UID>2</p:UID>
              <p:ID>2</p:ID>
              <p:Name>Travel Grant</p:Name>
              <p:Type>0</p:Type>
              <p:IsCostResource>1</p:IsCostResource>
            </p:Resource>
          </p:Resources>
          <p:Assignments>
            <p:Assignment>
              <p:UID>1</p:UID>
              <p:TaskUID>2</p:TaskUID>
              <p:ResourceUID>1</p:ResourceUID>
              <p:Units>1.0</p:Units>
              <p:Work>PT24H0M0S</p:Work>
              <p:Cost>245000</p:Cost>
            </p:Assignment>
          </p:Assignments>
        </p:Project>
        """

        let project = try MSPDIParser.parse(string: xml)
        XCTAssertEqual(project.title, "Orbital Launch Schedule")
        XCTAssertEqual(project.tasks.count, 3)
        XCTAssertEqual(project.tasks[1].cost, 2500.50, accuracy: 0.001)
        XCTAssertEqual(project.tasks[1].fixedCost, 100.0, accuracy: 0.001)
        XCTAssertTrue(project.tasks[2].isMilestone)
        XCTAssertEqual(project.tasks[2].predecessors.first?.linkLagTenthsOfMinute, 4800)

        XCTAssertEqual(project.resources.count, 2)
        XCTAssertEqual(project.resources[0].type, .work)
        XCTAssertEqual(project.resources[0].standardRate, 100.0, accuracy: 0.001)
        XCTAssertEqual(project.resources[0].costPerUse, 50.0, accuracy: 0.001)
        XCTAssertEqual(project.resources[1].type, .cost)

        // Convert to binary MPP14 with deterministic GUIDs and inspect internal tables
        let opts = MPPOptions(deterministicGUIDs: true)
        let mpp1 = try MPPWriter.convert(xmlString: xml, options: opts)
        let mpp2 = try MPPWriter.convert(xmlString: xml, options: opts)
        XCTAssertEqual(mpp1, mpp2, "Deterministic GUID option must produce byte-identical .mpp files")

        let root = try CFBContainer.deserialize(mpp1)
        let storage114 = try XCTUnwrap(root.children.first { $0.name == "   114" })
        let taskStorage = try XCTUnwrap(storage114.children.first { $0.name == "TBkndTask" })
        let taskFM = BinaryReader(try XCTUnwrap(taskStorage.children.first { $0.name == "FixedMeta" }).data)
        let taskFD = BinaryReader(try XCTUnwrap(taskStorage.children.first { $0.name == "FixedData" }).data)
        let taskF2D = BinaryReader(try XCTUnwrap(taskStorage.children.first { $0.name == "Fixed2Data" }).data)
        let taskV2D = try XCTUnwrap(taskStorage.children.first { $0.name == "Var2Data" }).data

        // 3 sentinels + 1 root task (UID 0) + 3 user tasks = 7 rows
        XCTAssertEqual(taskFM.readUInt32LE(at: 0), 0xFADF_ADBA)
        XCTAssertEqual(taskFM.readUInt32LE(at: 8), 7)

        // Check Task UID=2 (row index 5 -> FixedData offset = 3*16 + 206 + 206 = 460)
        let uid2Off = 16 + (5 * 47)
        let fdStart = Int(taskFM.readUInt32LE(at: uid2Off + 4))
        XCTAssertEqual(taskFD.readInt32LE(at: fdStart + 0), 2)          // UID = 2
        XCTAssertEqual(taskFD.readInt32LE(at: fdStart + 36), 1)         // parentTaskUID = 1 (Phase 1)
        XCTAssertEqual(taskFD.readInt16LE(at: fdStart + 40), 2)         // OutlineLevel = 2
        XCTAssertEqual(taskFD.readInt32LE(at: fdStart + 42), 14400)     // 24h = 1440m = 14400 tenths
        XCTAssertEqual(taskFD.readUInt16LE(at: fdStart + 90), 50)       // 50% complete
        XCTAssertEqual(taskFD.readDoubleLE(at: fdStart + 150), 250050, accuracy: 0.01) // Cost in cents

        // Sort keys in Fixed2Data + 16 must be strictly increasing
        let sortKey0 = taskF2D.readDoubleLE(at: 3 * 64 + 16)
        let sortKey1 = taskF2D.readDoubleLE(at: 4 * 64 + 16)
        let sortKey2 = taskF2D.readDoubleLE(at: 5 * 64 + 16)
        XCTAssertLessThan(sortKey0, sortKey1)
        XCTAssertLessThan(sortKey1, sortKey2)

        // Verify RTF notes with Unicode escape for 'é' (\u233?) was written to Var2Data
        let v2dASCII = String(decoding: taskV2D, as: UTF8.self)
        XCTAssertTrue(v2dASCII.contains("{\\rtf1\\ansi"))
        XCTAssertTrue(v2dASCII.contains("\\u233?"))

        // Check TBkndCons has 1 predecessor link with lagTenths = 4800 at offset 16
        let consStorage = try XCTUnwrap(storage114.children.first { $0.name == "TBkndCons" })
        let consFD = BinaryReader(try XCTUnwrap(consStorage.children.first { $0.name == "FixedData" }).data)
        XCTAssertEqual(consFD.count, 20)
        XCTAssertEqual(consFD.readInt32LE(at: 4), 2)
        XCTAssertEqual(consFD.readInt32LE(at: 8), 3)
        XCTAssertEqual(consFD.readUInt16LE(at: 14), 7)
        XCTAssertEqual(consFD.readInt32LE(at: 16), 4800)
    }

    // MARK: - 4. Programmatic Builder & Template View Preservation

    func testProgrammaticBuilderAndTemplateViewPreservation() throws {
        var templateProj = MPPProject(name: "Template.mpp", title: "Base Template")
        templateProj.tasks = [MPPTask(uid: 99, name: "Old Stale Task", durationMinutes: 480)]
        var templateCFB = try CFBContainer.deserialize(try MPPWriter.write(project: templateProj))

        // Inject a custom VBA/View stream inside template's "   214/CVba" storage to prove preservation
        let markerPayload = Data("CUSTOM_VBA_AND_VIEW_MARKER".utf8)
        let idx214 = try XCTUnwrap(templateCFB.children.firstIndex { $0.name == "   214" })
        let idxVba = try XCTUnwrap(templateCFB.children[idx214].children.firstIndex { $0.name == "CVba" })
        templateCFB.children[idx214].children[idxVba].children.append(.stream("CustomMacro", data: markerPayload))
        let customTemplateBytes = CFBContainer.serialize(templateCFB)

        // Build a brand-new schedule programmatically using customtemplate
        let newProject = MPPProject(
            name: "MacAppSchedule.mpp",
            title: "macOS Release Plan",
            author: "Engineering",
            startDate: MPPLocalDateTime(year: 2026, month: 9, day: 1, hour: 8, minute: 0),
            showProjectSummaryTask: true,
            tasks: [
                MPPTask(uid: 10, name: "Design Swift Package", outlineLevel: 1, durationMinutes: 960),
                MPPTask(uid: 20, name: "Ship v1.0", outlineLevel: 1, durationMinutes: 0, isMilestone: true, predecessors: [
                    MPPPredecessorLink(predecessorUID: 10, type: .finishToStart)
                ])
            ]
        )

        let mergedMPP = try MPPWriter.write(
            project: newProject,
            options: MPPOptions(templateMPPData: customTemplateBytes, deterministicGUIDs: true)
        )
        let mergedRoot = try CFBContainer.deserialize(mergedMPP)
        let merged214 = try XCTUnwrap(mergedRoot.children.first { $0.name == "   214" })
        let mergedVba = try XCTUnwrap(merged214.children.first { $0.name == "CVba" })
        XCTAssertEqual(mergedVba.children.first?.name, "CustomMacro")
        XCTAssertEqual(mergedVba.children.first?.data, markerPayload)
    }

    // MARK: - 5. Error Handling

    func testErrorHandling() {
        XCTAssertThrowsError(try MPPWriter.convert(xmlData: Data())) { err in
            XCTAssertEqual(err as? MPPWriterError, .emptyXMLInput)
        }
        XCTAssertThrowsError(try MPPWriter.convert(xmlString: "<NotAProject/>")) { err in
            XCTAssertEqual(err as? MPPWriterError, .missingProjectRootElement)
        }
        XCTAssertThrowsError(try MPPWriter.convert(xmlString: "<Project><Unclosed>")) { err in
            guard case .invalidXML = err as? MPPWriterError else {
                return XCTFail("Expected .invalidXML, got \(err)")
            }
        }
        XCTAssertThrowsError(
            try MPPWriter.write(project: MPPProject(), options: MPPOptions(templateMPPData: Data([1, 2, 3])))
        ) { err in
            guard case .invalidTemplateMPP = err as? MPPWriterError else {
                return XCTFail("Expected .invalidTemplateMPP, got \(err)")
            }
        }
    }

    // MARK: - 6. Resource Assignments (TBkndAssn), UID Collision Safety & FixedMeta Invariants

    func testResourceAssignmentsFourteenRealAndPlaceholdersAndUIDCollisionSafety() throws {
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Project xmlns="http://schemas.microsoft.com/project">
          <Name>Mobile-App-Launch.mpp</Name>
          <Title>Mobile App Launch</Title>
          <StartDate>2026-01-05T08:00:00</StartDate>
          <FinishDate>2026-02-20T17:00:00</FinishDate>
          <Tasks>
        """
        for t in 1...8 {
            xml += """
              <Task>
                <UID>\(t)</UID><ID>\(t)</ID><Name>Task \(t)</Name><OutlineLevel>1</OutlineLevel>
                <Start>2026-01-05T08:00:00</Start><Finish>2026-01-09T17:00:00</Finish>
                <Duration>PT40H0M0S</Duration><Work>PT40H0M0S</Work>
              </Task>
            """
        }
        xml += "</Tasks><Resources>"
        for r in 1...4 {
            xml += """
              <Resource>
                <UID>\(r)</UID><ID>\(r)</ID><Name>Engineer \(r)</Name><Type>1</Type>
                <MaxUnits>1.0</MaxUnits><StandardRate>120</StandardRate>
              </Resource>
            """
        }
        xml += "</Resources><Assignments>"
        // Include UID=0 followed by UID=1 to verify zero UID collision!
        // 14 real resource assignments + 2 unassigned (-65535) placeholders = 16 assignments
        let pairs: [(Int, Int, Int)] = [
            (0, 1, 1), (1, 1, 2), (2, 2, 1), (3, 2, 3),
            (4, 3, 2), (5, 3, 4), (6, 4, 1), (7, 4, 2),
            (8, 5, 3), (9, 5, 4), (10, 6, 1), (11, 6, 3),
            (12, 7, 2), (13, 7, 4), (14, 8, -65535), (15, 1, -65535)
        ]
        for (uid, tUid, rUid) in pairs {
            xml += """
              <Assignment>
                <UID>\(uid)</UID><TaskUID>\(tUid)</TaskUID><ResourceUID>\(rUid)</ResourceUID>
                <Units>1.0</Units><Work>PT16H0M0S</Work><RemainingWork>PT16H0M0S</RemainingWork>
                <Start>2026-01-05T08:00:00</Start><Finish>2026-01-06T17:00:00</Finish>
                <Delay>0</Delay>
              </Assignment>
            """
        }
        xml += "</Assignments></Project>"

        let mpp = try MPPWriter.convert(xmlString: xml, options: MPPOptions(deterministicGUIDs: true))
        let root = try CFBContainer.deserialize(mpp)
        let s114 = try XCTUnwrap(root.children.first { $0.name == "   114" })
        let assnDir = try XCTUnwrap(s114.children.first { $0.name == "TBkndAssn" })

        let fm = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "FixedMeta" }).data)
        let fd = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "FixedData" }).data)
        let f2m = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "Fixed2Meta" }).data)
        let f2d = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "Fixed2Data" }).data)
        let vm = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "VarMeta" }).data)
        let v2d = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "Var2Data" }).data)

        // Header invariants: unk4 == 4, count == 16, FixedData == 16 * 110
        XCTAssertEqual(fm.readUInt32LE(at: 4), 4)
        XCTAssertEqual(fm.readUInt32LE(at: 8), 16)
        XCTAssertEqual(fd.count, 16 * 110)
        XCTAssertEqual(f2d.count, 16 * 48)

        // Count VarMeta entries per Assignment UID
        let vmCount = Int(vm.readUInt32LE(at: 8))
        var varFieldsByUID: [Int32: Set<UInt16>] = [:]
        for i in 0..<vmCount {
            let p = 24 + i * 12
            let u = vm.readInt32LE(at: p)
            let f = vm.readUInt16LE(at: p + 8)
            varFieldsByUID[u, default: []].insert(f)
        }

        var seenUIDs: Set<Int32> = []
        let zero16 = Data(repeating: 0, count: 16)
        for row in 0..<16 {
            let fmOff = 16 + row * 34
            let fdOff = row * 110
            let f2mOff = 16 + row * 53
            let f2dOff = row * 48

            let aUID = fd.readInt32LE(at: fdOff)
            let rscUID = fd.readInt32LE(at: fdOff + 8)
            XCTAssertGreaterThan(aUID, 0)
            XCTAssertTrue(seenUIDs.insert(aUID).inserted, "Assignment UIDs must be strictly unique")

            // FixedMeta[0] == 0 (active) and FixedMeta[2..3] == exact VarMeta count (7 for flat)
            XCTAssertEqual(fm.readUInt8(at: fmOff), 0)
            let declaredVarCnt = Int(fm.readUInt16LE(at: fmOff + 2))
            let actualFields = varFieldsByUID[aUID] ?? []
            XCTAssertEqual(declaredVarCnt, actualFields.count)
            XCTAssertTrue(actualFields.isSuperset(of: [16, 32, 49, 146, 147, 267, 634]))

            // RESUME@20 and STOP@36 must be valid timestamps (not 0xFFFFFFFF), ASSIGNMENT_DELAY@24 == 0
            XCTAssertNotEqual(fd.readUInt32LE(at: fdOff + 20), 0xFFFF_FFFF)
            XCTAssertEqual(fd.readInt32LE(at: fdOff + 24), 0)
            XCTAssertEqual(fd.readUInt16LE(at: fdOff + 28), 7)
            XCTAssertNotEqual(fd.readUInt32LE(at: fdOff + 36), 0xFFFF_FFFF)

            // Fixed2Data: Task GUID always non-zero; Resource GUID non-zero iff real resource
            XCTAssertNotEqual(f2d.slice(at: f2dOff + 16, length: 16), zero16)
            if rscUID >= 0 {
                XCTAssertEqual(f2m.readUInt8(at: f2mOff + 8), 0x93)
                XCTAssertNotEqual(f2d.slice(at: f2dOff + 32, length: 16), zero16)
            } else {
                XCTAssertEqual(f2m.readUInt8(at: f2mOff + 8), 0x91)
                XCTAssertEqual(f2d.slice(at: f2dOff + 32, length: 16), zero16)
            }
            XCTAssertEqual(f2m.readUInt8(at: f2mOff + 35), 0x02)
        }
        XCTAssertGreaterThan(v2d.count, 16 * 100)
    }

    // MARK: - 7. Split Tasks (TimephasedData) & Baseline/WorkWeek Scoping

    func testSplitTaskTimephasedDataEncodingAndScoping() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Project xmlns="http://schemas.microsoft.com/project">
          <Name>SplitTask.mpp</Name>
          <StartDate>2026-01-05T08:00:00</StartDate>
          <FinishDate>2026-01-20T17:00:00</FinishDate>
          <Calendars>
            <Calendar>
              <UID>1</UID><Name>Standard</Name><IsBaseCalendar>1</IsBaseCalendar>
              <WeekDays>
                <WeekDay><DayType>1</DayType><DayWorking>0</DayWorking></WeekDay>
                <WeekDay><DayType>2</DayType><DayWorking>1</DayWorking><WorkingTimes><WorkingTime><FromTime>08:00:00</FromTime><ToTime>12:00:00</ToTime></WorkingTime><WorkingTime><FromTime>13:00:00</FromTime><ToTime>17:00:00</ToTime></WorkingTime></WorkingTimes></WeekDay>
                <WeekDay><DayType>3</DayType><DayWorking>1</DayWorking><WorkingTimes><WorkingTime><FromTime>08:00:00</FromTime><ToTime>12:00:00</ToTime></WorkingTime><WorkingTime><FromTime>13:00:00</FromTime><ToTime>17:00:00</ToTime></WorkingTime></WorkingTimes></WeekDay>
                <WeekDay><DayType>4</DayType><DayWorking>1</DayWorking><WorkingTimes><WorkingTime><FromTime>08:00:00</FromTime><ToTime>12:00:00</ToTime></WorkingTime><WorkingTime><FromTime>13:00:00</FromTime><ToTime>17:00:00</ToTime></WorkingTime></WorkingTimes></WeekDay>
                <WeekDay><DayType>5</DayType><DayWorking>1</DayWorking><WorkingTimes><WorkingTime><FromTime>08:00:00</FromTime><ToTime>12:00:00</ToTime></WorkingTime><WorkingTime><FromTime>13:00:00</FromTime><ToTime>17:00:00</ToTime></WorkingTime></WorkingTimes></WeekDay>
                <WeekDay><DayType>6</DayType><DayWorking>1</DayWorking><WorkingTimes><WorkingTime><FromTime>08:00:00</FromTime><ToTime>12:00:00</ToTime></WorkingTime><WorkingTime><FromTime>13:00:00</FromTime><ToTime>17:00:00</ToTime></WorkingTime></WorkingTimes></WeekDay>
                <WeekDay><DayType>7</DayType><DayWorking>0</DayWorking></WeekDay>
              </WeekDays>
              <WorkWeeks>
                <WorkWeek>
                  <Name>Holiday Week</Name>
                  <WeekDays><WeekDay><DayType>2</DayType><DayWorking>0</DayWorking></WeekDay></WeekDays>
                </WorkWeek>
              </WorkWeeks>
            </Calendar>
          </Calendars>
          <Tasks>
            <Task>
              <UID>1</UID><ID>1</ID><Name>Split Work Task</Name><OutlineLevel>1</OutlineLevel>
              <Start>2026-01-05T08:00:00</Start><Finish>2026-01-20T17:00:00</Finish>
              <Duration>PT80H0M0S</Duration><Work>PT80H0M0S</Work>
              <Baseline>
                <Number>0</Number>
                <Start>2026-01-05T08:00:00</Start>
                <Finish>2026-01-20T17:00:00</Finish>
                <TimephasedData><Type>4</Type><Start>2026-01-05T08:00:00</Start><Finish>2026-01-06T17:00:00</Finish><Value>PT16H0M0S</Value></TimephasedData>
              </Baseline>
            </Task>
          </Tasks>
          <Assignments>
            <Assignment>
              <UID>1</UID><TaskUID>1</TaskUID><ResourceUID>-65535</ResourceUID>
              <Units>1.0</Units><Work>PT80H0M0S</Work><RemainingWork>PT80H0M0S</RemainingWork>
              <Start>2026-01-05T08:00:00</Start><Finish>2026-01-20T17:00:00</Finish>
              <TimephasedData><Type>1</Type><Start>2026-01-05T08:00:00</Start><Finish>2026-01-08T17:00:00</Finish><Unit>2</Unit><Value>PT32H0M0S</Value></TimephasedData>
              <TimephasedData><Type>1</Type><Start>2026-01-09T08:00:00</Start><Finish>2026-01-12T17:00:00</Finish><Unit>2</Unit><Value>PT0H0M0S</Value></TimephasedData>
              <TimephasedData><Type>1</Type><Start>2026-01-13T08:00:00</Start><Finish>2026-01-20T17:00:00</Finish><Unit>2</Unit><Value>PT48H0M0S</Value></TimephasedData>
            </Assignment>
          </Assignments>
        </Project>
        """

        let parsed = try MSPDIParser.parse(string: xml)
        // WorkWeek must NOT overwrite base calendar Monday (DayType=2 stays working)
        let cal = try XCTUnwrap(parsed.calendars.first)
        XCTAssertEqual(cal.weekDays.count, 7)
        XCTAssertTrue(cal.weekDays.first(where: { $0.dayType == 2 })?.isWorking == true)
        // Baseline/TimephasedData must NOT overwrite Baseline Finish
        XCTAssertEqual(parsed.tasks[0].baselines.first?.finish?.day, 20)
        // Assignment TimephasedData parsed cleanly
        XCTAssertEqual(parsed.assignments[0].timephasedData.count, 3)

        let mpp = try MPPWriter.write(project: parsed, options: MPPOptions(deterministicGUIDs: true))
        let root = try CFBContainer.deserialize(mpp)
        let s114 = try XCTUnwrap(root.children.first { $0.name == "   114" })
        let assnDir = try XCTUnwrap(s114.children.first { $0.name == "TBkndAssn" })
        let fm = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "FixedMeta" }).data)
        let vm = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "VarMeta" }).data)
        let v2d = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "Var2Data" }).data)

        // Split task sets contoured flag 0x10 at FixedMeta[8] and emits field 50 (FixedMeta[14] == 0x05)
        XCTAssertEqual(fm.readUInt8(at: 16 + 8), 0x11)
        XCTAssertEqual(fm.readUInt8(at: 16 + 14), 0x05)
        XCTAssertEqual(fm.readUInt16LE(at: 16 + 2), 8) // 7 core + field 50

        // Locate field 49 blob and verify 3 segments (work -> split gap -> work)
        let vmCount = Int(vm.readUInt32LE(at: 8))
        var field49: BinaryReader?
        for i in 0..<vmCount {
            let p = 24 + i * 12
            if vm.readUInt16LE(at: p + 8) == 49 {
                let off = Int(vm.readUInt32LE(at: p + 4))
                let len = Int(v2d.readUInt32LE(at: off))
                field49 = BinaryReader(v2d.slice(at: off + 4, length: len))
            }
        }
        let f49 = try XCTUnwrap(field49)
        XCTAssertEqual(f49.readUInt16LE(at: 0), 3) // 3 blocks
        XCTAssertEqual(f49.count, 16 + 28 + 3 * 28 + 24) // 152 bytes
        // Segment 0: 32h = 1920 min -> 1,920,000; rate = 160,000
        XCTAssertEqual(f49.readDoubleLE(at: 44), 1_920_000.0, accuracy: 1.0)
        XCTAssertEqual(f49.readDoubleLE(at: 44 + 8), 160_000.0, accuracy: 1.0)
        // Segment 1 (split gap): cumulative work unchanged, rate == 0, split marker == 1
        XCTAssertEqual(f49.readDoubleLE(at: 72), 1_920_000.0, accuracy: 1.0)
        XCTAssertEqual(f49.readDoubleLE(at: 72 + 8), 0.0, accuracy: 0.01)
        XCTAssertEqual(f49.readUInt32LE(at: 72 + 16), 1)
        // Segment 2: 80h = 4800 min -> 4,800,000
        XCTAssertEqual(f49.readDoubleLE(at: 100), 4_800_000.0, accuracy: 1.0)
    }

    // MARK: - 8. Clean Release Props14 / 114/Props / TBkndCons/Var2Data

    func testProps14And114PropsCleanReleaseStructure() throws {
        let mpp = try MPPWriter.write(
            project: MPPProject(name: "CleanCheck.mpp", title: "Release Structure", tasks: [
                MPPTask(uid: 1, name: "Alpha", durationMinutes: 480)
            ]),
            options: MPPOptions(deterministicGUIDs: true)
        )
        let root = try CFBContainer.deserialize(mpp)
        let p14 = BinaryReader(try XCTUnwrap(root.children.first { $0.name == "Props14" }).data)
        // Clean 00 00 header padding (no 0xF5F5 debug bytes) & 21 keys
        XCTAssertEqual(p14.readUInt16LE(at: 8), 0)
        XCTAssertEqual(p14.readUInt16LE(at: 12), 21)
        XCTAssertEqual(p14.readUInt16LE(at: 14), 0)

        let s114 = try XCTUnwrap(root.children.first { $0.name == "   114" })
        let p114 = BinaryReader(try XCTUnwrap(s114.children.first { $0.name == "Props" }).data)
        XCTAssertEqual(p114.readUInt16LE(at: 8), 0)
        XCTAssertEqual(p114.readUInt16LE(at: 14), 0)
        XCTAssertGreaterThanOrEqual(p114.readUInt16LE(at: 12), 200)

        // TBkndCons/Var2Data must exist (0 bytes when empty) for Project 365 desktop compatibility
        let cons = try XCTUnwrap(s114.children.first { $0.name == "TBkndCons" })
        XCTAssertNotNil(cons.children.first { $0.name == "Var2Data" })

        // TBkndOutlCode/VarMeta uses fieldID 23
        let oc = try XCTUnwrap(s114.children.first { $0.name == "TBkndOutlCode" })
        let ocVM = BinaryReader(try XCTUnwrap(oc.children.first { $0.name == "VarMeta" }).data)
        XCTAssertEqual(ocVM.readUInt16LE(at: 24 + 8), 23)

        // TBkndCal field 1 (NAME) is exact UTF-16LEZ ("Standard" = 18 bytes), not zero-padded to 512 bytes
        let cal = try XCTUnwrap(s114.children.first { $0.name == "TBkndCal" })
        let calVM = BinaryReader(try XCTUnwrap(cal.children.first { $0.name == "VarMeta" }).data)
        let calV2D = BinaryReader(try XCTUnwrap(cal.children.first { $0.name == "Var2Data" }).data)
        let calCnt = Int(calVM.readUInt32LE(at: 8))
        var foundStandard = false
        for i in 0..<calCnt {
            let p = 24 + i * 12
            if calVM.readUInt16LE(at: p + 8) == 1 {
                let off = Int(calVM.readUInt32LE(at: p + 4))
                let len = Int(calV2D.readUInt32LE(at: off))
                XCTAssertEqual(len, 18) // "Standard\0" in UTF-16LE
                foundStandard = true
            }
        }
        XCTAssertTrue(foundStandard)
    }

    // MARK: - 9. Assignment Baselines 1..10 & Task Enterprise Flags

    func testAssignmentBaselines1To10AndEnterpriseFlags() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Project xmlns="http://schemas.microsoft.com/project">
          <Name>EnterpriseBaselines.mpp</Name>
          <StartDate>2026-06-01T08:00:00</StartDate>
          <FinishDate>2026-06-12T17:00:00</FinishDate>
          <Tasks>
            <Task>
              <UID>1</UID><ID>1</ID><Name>Enterprise Task</Name><OutlineLevel>1</OutlineLevel>
              <Start>2026-06-01T08:00:00</Start><Finish>2026-06-05T17:00:00</Finish>
              <Duration>PT40H0M0S</Duration><Work>PT40H0M0S</Work>
              <ExtendedAttribute><FieldID>188744339</FieldID><Value>1</Value></ExtendedAttribute>
              <ExtendedAttribute><FieldID>188744479</FieldID><Value>EntAlpha</Value></ExtendedAttribute>
            </Task>
          </Tasks>
          <Resources>
            <Resource><UID>1</UID><ID>1</ID><Name>Engineer</Name><Type>1</Type></Resource>
          </Resources>
          <Assignments>
            <Assignment>
              <UID>10</UID><TaskUID>1</TaskUID><ResourceUID>1</ResourceUID>
              <Units>1.0</Units><Work>PT40H0M0S</Work><RemainingWork>PT40H0M0S</RemainingWork>
              <Start>2026-06-01T08:00:00</Start><Finish>2026-06-05T17:00:00</Finish>
              <Baseline>
                <Number>0</Number>
                <Start>2026-06-01T08:00:00</Start><Finish>2026-06-05T17:00:00</Finish>
                <Work>PT40H0M0S</Work><Cost>250000</Cost>
              </Baseline>
              <Baseline>
                <Number>1</Number>
                <Start>2026-06-02T08:00:00</Start><Finish>2026-06-06T17:00:00</Finish>
                <Work>PT32H0M0S</Work><Cost>200000</Cost>
              </Baseline>
            </Assignment>
          </Assignments>
        </Project>
        """

        let mpp = try MPPWriter.convert(xmlString: xml, options: MPPOptions(deterministicGUIDs: true))
        let root = try CFBContainer.deserialize(mpp)
        let s114 = try XCTUnwrap(root.children.first { $0.name == "   114" })

        // Verify Task Fixed2Meta offset 29 has ENTERPRISE_FLAG1 bit (0x800) set on UID=1 (row 4: 3 sentinels + root + task 1)
        let taskDir = try XCTUnwrap(s114.children.first { $0.name == "TBkndTask" })
        let taskF2M = BinaryReader(try XCTUnwrap(taskDir.children.first { $0.name == "Fixed2Meta" }).data)
        XCTAssertEqual(taskF2M.readUInt32LE(at: 16 + 4 * 92 + 29) & 0x0000_0800, 0x0000_0800)

        // Verify Task EnterpriseText1 (fieldID 799 = 188744479 & 0xFFFF) written to TBkndTask/VarMeta
        let taskVM = BinaryReader(try XCTUnwrap(taskDir.children.first { $0.name == "VarMeta" }).data)
        var sawEntText1 = false
        for i in 0..<Int(taskVM.readUInt32LE(at: 8)) {
            let p = 24 + i * 12
            if taskVM.readInt32LE(at: p) == 1 && taskVM.readUInt16LE(at: p + 8) == 799 {
                sawEntText1 = true
            }
        }
        XCTAssertTrue(sawEntText1)

        // Verify Assignment Baseline 1 fields (289=work, 290=cost, 295=start, 296=finish) & exact FixedMeta[2..3] == 11
        let assnDir = try XCTUnwrap(s114.children.first { $0.name == "TBkndAssn" })
        let assnFM = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "FixedMeta" }).data)
        let assnVM = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "VarMeta" }).data)
        let assnV2D = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "Var2Data" }).data)
        XCTAssertEqual(assnFM.readUInt16LE(at: 16 + 2), 11) // 7 core + 4 BL1 fields
        var bl1Fields: [UInt16: Data] = [:]
        for i in 0..<Int(assnVM.readUInt32LE(at: 8)) {
            let p = 24 + i * 12
            let fid = assnVM.readUInt16LE(at: p + 8)
            if [289, 290, 295, 296].contains(fid) {
                let off = Int(assnVM.readUInt32LE(at: p + 4))
                let len = Int(assnV2D.readUInt32LE(at: off))
                bl1Fields[fid] = assnV2D.slice(at: off + 4, length: len)
            }
        }
        XCTAssertEqual(bl1Fields.count, 4)
        XCTAssertEqual(BinaryReader(try XCTUnwrap(bl1Fields[289])).readDoubleLE(at: 0), 32.0 * 60.0 * 1000.0, accuracy: 0.1)
        XCTAssertEqual(BinaryReader(try XCTUnwrap(bl1Fields[290])).readDoubleLE(at: 0), 200_000.0, accuracy: 0.1)
    }

    // MARK: - 10. 24-Hour & Night-Shift Midnight-Ending Calendar Shifts

    func testTwentyFourHourAndNightShiftCalendarEncoding() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Project xmlns="http://schemas.microsoft.com/project">
          <Name>Cal24h.mpp</Name>
          <StartDate>2026-06-01T08:00:00</StartDate>
          <Calendars>
            <Calendar>
              <UID>1</UID><Name>24 Hours</Name><IsBaseCalendar>1</IsBaseCalendar>
              <WeekDays>
                <WeekDay>
                  <DayType>2</DayType><DayWorking>1</DayWorking>
                  <WorkingTimes><WorkingTime><FromTime>00:00:00</FromTime><ToTime>00:00:00</ToTime></WorkingTime></WorkingTimes>
                </WeekDay>
                <WeekDay>
                  <DayType>3</DayType><DayWorking>1</DayWorking>
                  <WorkingTimes><WorkingTime><FromTime>23:00:00</FromTime><ToTime>00:00:00</ToTime></WorkingTime></WorkingTimes>
                </WeekDay>
              </WeekDays>
            </Calendar>
          </Calendars>
          <Tasks><Task><UID>1</UID><ID>1</ID><Name>Shift Task</Name><OutlineLevel>1</OutlineLevel></Task></Tasks>
        </Project>
        """
        let mpp = try MPPWriter.convert(xmlString: xml, options: MPPOptions(deterministicGUIDs: true))
        let root = try CFBContainer.deserialize(mpp)
        let s114 = try XCTUnwrap(root.children.first { $0.name == "   114" })
        let cal = try XCTUnwrap(s114.children.first { $0.name == "TBkndCal" })
        let vm = BinaryReader(try XCTUnwrap(cal.children.first { $0.name == "VarMeta" }).data)
        let v2d = BinaryReader(try XCTUnwrap(cal.children.first { $0.name == "Var2Data" }).data)
        var calData8: BinaryReader?
        for i in 0..<Int(vm.readUInt32LE(at: 8)) {
            let p = 24 + i * 12
            if vm.readInt32LE(at: p) == 1 && vm.readUInt16LE(at: p + 8) == 8 {
                let off = Int(vm.readUInt32LE(at: p + 4))
                let len = Int(v2d.readUInt32LE(at: off))
                calData8 = BinaryReader(v2d.slice(at: off + 4, length: len))
            }
        }
        let d8 = try XCTUnwrap(calData8)
        // Monday (dayIdx=1, off=60): 00:00 -> 00:00 = st 0, dur 14400
        XCTAssertEqual(d8.readUInt16LE(at: 60 + 2), 1)
        XCTAssertEqual(d8.readUInt16LE(at: 60 + 8), 0)
        XCTAssertEqual(d8.readUInt32LE(at: 60 + 20), 14400)
        // Tuesday (dayIdx=2, off=120): 23:00 -> 00:00 = st 13800, dur 600
        XCTAssertEqual(d8.readUInt16LE(at: 120 + 2), 1)
        XCTAssertEqual(d8.readUInt16LE(at: 120 + 8), 13800)
        XCTAssertEqual(d8.readUInt32LE(at: 120 + 20), 600)
    }

    // MARK: - 11. Microsoft Project Desktop (WINPROJ.EXE) Binary Invariants

    func testWinprojDesktopCompatibilityInvariants() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Project xmlns="http://schemas.microsoft.com/project">
          <Name>DesktopCheck.mpp</Name>
          <CalendarUID>37</CalendarUID>
          <StartDate>2026-08-24T08:00:00</StartDate>
          <FinishDate>2026-09-11T17:00:00</FinishDate>
          <Calendars>
            <Calendar><UID>1</UID><Name>Standard</Name><IsBaseCalendar>1</IsBaseCalendar></Calendar>
            <Calendar><UID>37</UID><Name>UK Custom</Name><IsBaseCalendar>1</IsBaseCalendar></Calendar>
          </Calendars>
          <Tasks>
            <Task>
              <UID>1</UID><ID>1</ID><Name>In-Progress Split Task</Name><OutlineLevel>1</OutlineLevel>
              <Start>2026-08-24T08:00:00</Start><Finish>2026-09-11T17:00:00</Finish>
              <ActualStart>2026-08-24T08:00:00</ActualStart>
              <Stop>2026-08-28T17:00:00</Stop><Resume>2026-09-01T08:00:00</Resume>
              <Duration>PT80H0M0S</Duration><Work>PT80H0M0S</Work><ActualWork>PT40H0M0S</ActualWork>
            </Task>
          </Tasks>
          <Resources>
            <Resource><UID>1</UID><ID>1</ID><Name>Alice</Name><Type>1</Type></Resource>
          </Resources>
          <Assignments>
            <Assignment>
              <UID>10</UID><TaskUID>1</TaskUID><ResourceUID>1</ResourceUID>
              <Units>1.0</Units><Work>PT80H0M0S</Work><ActualWork>PT40H0M0S</ActualWork><RemainingWork>PT40H0M0S</RemainingWork>
              <Start>2026-08-24T08:00:00</Start><Finish>2026-09-11T17:00:00</Finish>
              <ActualStart>2026-08-24T08:00:00</ActualStart>
              <Stop>2026-08-28T17:00:00</Stop><Resume>2026-09-01T08:00:00</Resume>
            </Assignment>
          </Assignments>
        </Project>
        """

        func parseProps(_ data: Data) -> [Int32: (flag: UInt32, data: Data)] {
            let r = BinaryReader(data)
            let cnt = Int(r.readUInt16LE(at: 12))
            var out: [Int32: (flag: UInt32, data: Data)] = [:]
            var pos = 16
            for _ in 0..<cnt {
                let len = Int(r.readUInt32LE(at: pos))
                let key = r.readInt32LE(at: pos + 4)
                let flag = r.readUInt32LE(at: pos + 8)
                pos += 12
                out[key] = (flag, r.slice(at: pos, length: len))
                pos += len + (len % 2)
            }
            return out
        }

        let mpp = try MPPWriter.convert(xmlString: xml, options: MPPOptions(deterministicGUIDs: true))
        let root = try CFBContainer.deserialize(mpp)
        let s114 = try XCTUnwrap(root.children.first { $0.name == "   114" })
        let s214 = try XCTUnwrap(root.children.first { $0.name == "   214" })

        // 1. Custom-fields Props (0x04400001) must place UInt32(8) at [0, 4, 12, 16, 24, 28]
        for tableName in ["TBkndTask", "TBkndRsc", "TBkndAssn"] {
            let tbl = try XCTUnwrap(s114.children.first { $0.name == tableName })
            let props = parseProps(try XCTUnwrap(tbl.children.first { $0.name == "Props" }).data)
            let cf = BinaryReader(try XCTUnwrap(props[0x0440_0001]).data)
            XCTAssertEqual(cf.count, 44)
            for off in [0, 4, 12, 16, 24, 28] {
                XCTAssertEqual(cf.readUInt32LE(at: off), 8, "\(tableName) custom fields offset \(off)")
            }
            XCTAssertEqual(cf.readUInt32LE(at: 8), 0)
            XCTAssertEqual(cf.readUInt32LE(at: 20), 0)
            XCTAssertEqual(cf.readUInt32LE(at: 32), 0)
        }

        // 2. 214/Props FontBase table (0x03400000) must be full 8,710 bytes (u16=64) and table list includes CVba
        let p214 = parseProps(try XCTUnwrap(s214.children.first { $0.name == "Props" }).data)
        let fontBase = BinaryReader(try XCTUnwrap(p214[0x0340_0000]).data)
        XCTAssertEqual(fontBase.count, 8710)
        XCTAssertEqual(fontBase.readUInt16LE(at: 0), 64)
        XCTAssertEqual(fontBase.readUTF16LEZ(at: 6, maxBytes: 32), "Calibri")
        XCTAssertEqual(fontBase.readUTF16LEZ(at: 74, maxBytes: 32), "Arial")
        let tblList = BinaryReader(try XCTUnwrap(p214[0x0240_03E8]).data).readUTF16LEZ()
        XCTAssertTrue(tblList.contains("CVba"))

        // 3. CEdl VIEW_CONTENTS (key 641728565) has flag == 5 and 12-byte [0x000FFDC0, 0, 0] trailer (even for 1 task)
        let cedl = try XCTUnwrap(s214.children.first { $0.name == "CEdl" })
        let cedlV2D = BinaryReader(try XCTUnwrap(cedl.children.first { $0.name == "Var2Data" }).data)
        let cedlLen = Int(cedlV2D.readUInt32LE(at: 0))
        let cedlProps = parseProps(cedlV2D.slice(at: 4, length: cedlLen))
        let viewContentsEntry = try XCTUnwrap(cedlProps[641728565])
        XCTAssertEqual(viewContentsEntry.flag, 5)
        let vc = BinaryReader(viewContentsEntry.data)
        XCTAssertEqual(vc.count, 16) // 1 task UID (4B) + 12B sentinel trailer
        XCTAssertEqual(vc.readInt32LE(at: 0), 1)
        XCTAssertEqual(vc.readUInt32LE(at: 4), 0x000F_FDC0)
        XCTAssertEqual(vc.readUInt32LE(at: 8), 0)
        XCTAssertEqual(vc.readUInt32LE(at: 12), 0)

        // 4. Project CalendarUID=37 selects "UK Custom" (not first calendar "Standard")
        let p114 = parseProps(try XCTUnwrap(s114.children.first { $0.name == "Props" }).data)
        XCTAssertEqual(BinaryReader(try XCTUnwrap(p114[0x0240_000E]).data).readUTF16LEZ(), "UK Custom")

        // 5. Schema-driven presence bitmaps & assignment started/Stop/Resume flags
        let taskDir = try XCTUnwrap(s114.children.first { $0.name == "TBkndTask" })
        let taskFM = BinaryReader(try XCTUnwrap(taskDir.children.first { $0.name == "FixedMeta" }).data)
        let row1FMOff = 16 + 4 * 47 // 3 sentinels + root task + Task UID=1
        XCTAssertNotEqual(taskFM.readUInt8(at: row1FMOff + 20) & 0x10, 0, "Task Name (fid=14) presence bit must be set")
        XCTAssertNotEqual(taskFM.readUInt8(at: row1FMOff + 10) & 0x10, 0, "Assigned task bit (fm[10] & 0x10) must be set")

        let assnDir = try XCTUnwrap(s114.children.first { $0.name == "TBkndAssn" })
        let assnFM = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "FixedMeta" }).data)
        let assnFD = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "FixedData" }).data)
        XCTAssertNotEqual(assnFM.readUInt8(at: 16 + 8) & 0x20, 0, "Started assignment bit (fm[8] & 0x20) must be set")
        // Resume (Sep 1) > Stop (Aug 28)
        XCTAssertGreaterThan(assnFD.readUInt16LE(at: 22), assnFD.readUInt16LE(at: 38))
    }

    // MARK: - 12. Native Visual Formatting, Timeline View, Template Overlay & JSON Sidecar

    func testNativeFormattingStandaloneTemplateAndJSON() throws {
        // 1. Color hex parsing + alpha pre-blending over white (#FFC00040 -> #FFEFBF) & macOS font normalization
        let pastel = try XCTUnwrap(MPPColor(hex: "#FFC00040"))
        XCTAssertEqual(pastel.hexString, "#FFEFBF")
        XCTAssertEqual(pastel.argbHexString, "FFFFEFBF")
        XCTAssertEqual(MPPFontNormalizer.normalize("SF Pro"), "Calibri")
        XCTAssertEqual(MPPFontNormalizer.normalize("Helvetica Neue"), "Arial")
        XCTAssertEqual(MPPFontNormalizer.normalize("SF Mono"), "Consolas")
        XCTAssertEqual(MPPFontNormalizer.normalize("SF Pro", enabled: false), "SF Pro")

        // 2. Decode MPPFormatting from JSON sidecar (same schema as CLI --styles)
        let stylesJSON = """
        {
          "normalizeMacFonts": true,
          "nonWorkingTimeColor": "#F2F4F8",
          "textStyles": {
            "summaryTasks": { "fontName": "SF Pro", "fontSize": 11, "bold": true, "textColor": "#114488", "backgroundColor": "#EDF2FA" },
            "criticalTasks": { "isBold": true, "textColor": "#B80000" },
            "milestoneTasks": { "bold": true, "italic": true, "textColor": "#6B21A8" }
          },
          "barStyles": [
            { "name": "Task", "middleColor": "#2563EB" },
            { "name": "Critical", "middleColor": "#DC2626" }
          ],
          "cellStyles": [
            { "taskUID": 2, "fieldID": null, "style": { "fontName": "Helvetica Neue", "fontSize": 12, "bold": true, "italic": true, "textColor": "#CC2200", "backgroundColor": "#FFC00040" } },
            { "taskUID": 3, "fieldID": 188743694, "style": { "bold": true, "underline": true, "strikethrough": true, "textColor": "#006633", "backgroundColor": "#DDEEFF" } }
          ],
          "taskBarStyles": [
            { "taskUID": 2, "middleColor": "#FF5500" },
            { "taskUID": 5, "startShape": 3, "startType": 0, "startColor": "#9900CC" }
          ],
          "timeline": {
            "showDates": true,
            "showToday": true,
            "showTaskProgress": true,
            "barLabels": ["Executive Milestones"],
            "items": [
              { "taskUID": 2, "displayAsCallout": false, "barIndex": 1, "fillColor": "#FF5500", "textColor": "#FFFFFF", "bold": true },
              { "taskUID": 3, "displayAsCallout": true, "barIndex": 1, "fillColor": "#2E8B57", "textColor": "#0F5132" },
              { "taskUID": 5, "displayAsCallout": false, "barIndex": 1, "fillColor": "#9900CC", "textColor": "#4C1D95" }
            ]
          },
          "columns": [
            { "fieldID": 188743703, "width": 6, "titleAlignment": 1, "dataAlignment": 2, "title": "" },
            { "fieldID": 188743694, "width": 32, "titleAlignment": 0, "dataAlignment": 0, "title": "Task Name" },
            { "fieldID": 188743709, "width": 12, "titleAlignment": 0, "dataAlignment": 2, "title": "Duration" }
          ]
        }
        """
        let formatting = try MPPFormatting.decodeJSON(Data(stylesJSON.utf8))
        XCTAssertEqual(formatting.nonWorkingTimeColor?.hexString, "#F2F4F8")
        XCTAssertEqual(formatting.textStyles[.summaryTasks]?.textColor?.hexString, "#114488")
        XCTAssertEqual(formatting.cellStyles.count, 2)
        XCTAssertEqual(formatting.timeline?.items.count, 3)
        XCTAssertEqual(formatting.columns?.count, 3)

        let project = MPPProject(
            name: "FormattedPlan.mpp",
            title: "Formatted Showcase",
            startDate: MPPLocalDateTime(year: 2026, month: 6, day: 1, hour: 8, minute: 0),
            finishDate: MPPLocalDateTime(year: 2026, month: 6, day: 15, hour: 17, minute: 0),
            showProjectSummaryTask: true,
            tasks: [
                MPPTask(uid: 1, name: "Phase 1", outlineLevel: 1, durationMinutes: 5280, isSummary: true),
                MPPTask(uid: 2, name: "Design", outlineLevel: 2, durationMinutes: 2400),
                MPPTask(uid: 3, name: "Build", outlineLevel: 2, durationMinutes: 2400),
                MPPTask(uid: 5, name: "Launch", outlineLevel: 2, durationMinutes: 0, isMilestone: true)
            ],
            formatting: formatting
        )

        func parseProps(_ data: Data) -> [Int32: (flag: UInt32, data: Data)] {
            let r = BinaryReader(data)
            let cnt = Int(r.readUInt16LE(at: 12))
            var out: [Int32: (flag: UInt32, data: Data)] = [:]
            var pos = 16
            for _ in 0..<cnt {
                let len = Int(r.readUInt32LE(at: pos))
                let key = r.readInt32LE(at: pos + 4)
                let flag = r.readUInt32LE(at: pos + 8)
                pos += 12
                out[key] = (flag, r.slice(at: pos, length: len))
                pos += len + (len % 2)
            }
            return out
        }

        // 3. Standalone formatted MPP verification
        let standaloneData = try MPPWriter.write(project: project, options: MPPOptions(deterministicGUIDs: true))
        let root = try CFBContainer.deserialize(standaloneData)
        let s214 = try XCTUnwrap(root.children.first { $0.name == "   214" })

        // Verify FontBase slot 2 registered "Arial" 12pt (normalized from "Helvetica Neue")
        let p214 = parseProps(try XCTUnwrap(s214.children.first { $0.name == "Props" }).data)
        let fb = BinaryReader(try XCTUnwrap(p214[0x0340_0000]).data)
        XCTAssertEqual(fb.count, 8710)
        XCTAssertEqual(fb.readUInt16LE(at: 2 + 2 * 68 + 2), 12)
        XCTAssertEqual(fb.readUTF16LEZ(at: 2 + 2 * 68 + 4, maxBytes: 32), "Arial")

        // Verify CV_iew now contains 2 views: Gantt Chart (type 1) + Time&line (type 16)
        let cv = try XCTUnwrap(s214.children.first { $0.name == "CV_iew" })
        let cvFM = BinaryReader(try XCTUnwrap(cv.children.first { $0.name == "FixedMeta" }).data)
        let cvFD = BinaryReader(try XCTUnwrap(cv.children.first { $0.name == "FixedData" }).data)
        let cvVM = BinaryReader(try XCTUnwrap(cv.children.first { $0.name == "VarMeta" }).data)
        let cvV2D = BinaryReader(try XCTUnwrap(cv.children.first { $0.name == "Var2Data" }).data)
        XCTAssertEqual(cvFM.readUInt32LE(at: 8), 2)
        XCTAssertEqual(cvFD.readUInt16LE(at: 112), 1)       // View 1 = Gantt Chart
        XCTAssertEqual(cvFD.readUInt16LE(at: 114), 0x00D2)  // WINPROJ-native Gantt flags
        XCTAssertEqual(cvFD.readUInt16LE(at: 138 + 112), 16) // View 2 = Timeline

        // Inspect Gantt view Props (uid=1, fid=6) & Timeline view Props (uid=2, fid=6)
        var ganttProps: [Int32: (flag: UInt32, data: Data)] = [:]
        var tlProps: [Int32: (flag: UInt32, data: Data)] = [:]
        for i in 0..<Int(cvVM.readUInt32LE(at: 8)) {
            let p = 24 + i * 12
            let uid = cvVM.readInt32LE(at: p)
            let off = Int(cvVM.readUInt32LE(at: p + 4))
            let len = Int(cvV2D.readUInt32LE(at: off))
            let parsed = parseProps(cvV2D.slice(at: off + 4, length: len))
            if uid == 1 { ganttProps = parsed }
            if uid == 2 { tlProps = parsed }
        }

        // STYLE_DATA: exact 41,363 bytes, flag 25, custom non-working #F2F4F8, Summary fg #114488, Task bar #2563EB
        let sdEntry = try XCTUnwrap(ganttProps[574619656])
        XCTAssertEqual(sdEntry.flag, 25)
        XCTAssertEqual(sdEntry.data.count, 41363)
        let sd = BinaryReader(sdEntry.data)
        XCTAssertEqual(sd.readUInt8(at: 2223), 0xF2)
        XCTAssertEqual(sd.readUInt8(at: 2224), 0xF4)
        XCTAssertEqual(sd.readUInt8(at: 2225), 0xF8)
        XCTAssertEqual(sd.readUInt8(at: 158), 0x11) // Summary text fg R
        XCTAssertEqual(sd.readUInt8(at: 159), 0x44)
        XCTAssertEqual(sd.readUInt8(at: 160), 0x88)
        XCTAssertEqual(sd.readUInt8(at: 2243), 9)    // 9 bar styles
        XCTAssertEqual(sd.readUInt8(at: 2255 + 2), 0x25) // Task bar #2563EB
        XCTAssertEqual(sd.readUInt8(at: 2255 + 3), 0x63)
        XCTAssertEqual(sd.readUInt8(at: 2255 + 4), 0xEB)

        // COLUMN_PROPERTIES: 3 x 44-byte records (whole row UID 2 = 2 records + cell UID 3 Name = 1 record)
        let cp = BinaryReader(try XCTUnwrap(ganttProps[574619660]).data)
        XCTAssertEqual(cp.count, 3 * 44)
        XCTAssertEqual(cp.readInt32LE(at: 0), 2)
        XCTAssertEqual(cp.readUInt32LE(at: 4), 0x0B40_0017)
        XCTAssertEqual(cp.readUInt8(at: 8), 2) // Arial 12pt slot
        XCTAssertEqual(cp.readUInt8(at: 24), 0xFF) // Alpha-blended #FFEFBF
        XCTAssertEqual(cp.readUInt8(at: 25), 0xEF)
        XCTAssertEqual(cp.readUInt8(at: 26), 0xBF)
        XCTAssertEqual(cp.readInt32LE(at: 44), 2)
        XCTAssertEqual(cp.readUInt32LE(at: 44 + 4), 0xFFFF_FFFF)
        XCTAssertEqual(cp.readInt32LE(at: 88), 3)
        XCTAssertEqual(cp.readUInt32LE(at: 88 + 4), 0x0B40_000E)
        XCTAssertEqual(cp.readUInt8(at: 88 + 11), 0x0D) // Bold + Underline + Strikethrough

        // BAR_EXCEPTION_STYLES: 2 x 71-byte records with auto-resolved barStyleID (Task=1, Milestone=4)
        let be = BinaryReader(try XCTUnwrap(ganttProps[574619661]).data)
        XCTAssertEqual(be.count, 2 * 71)
        XCTAssertEqual(be.readInt32LE(at: 0), 2)
        XCTAssertEqual(be.readUInt16LE(at: 4), 1)    // Auto-resolved "Task" barStyleID = 1
        XCTAssertEqual(be.readUInt8(at: 8), 0xFF)    // #FF5500
        XCTAssertEqual(be.readInt32LE(at: 71), 5)
        XCTAssertEqual(be.readUInt16LE(at: 71 + 4), 4) // Auto-resolved "Milestone" barStyleID = 4
        XCTAssertEqual(be.readUInt8(at: 71 + 6), 0)    // Milestone middleShape = none
        XCTAssertEqual(be.readUInt8(at: 71 + 20), 3)   // Diamond startShape = 3
        XCTAssertEqual(be.readUInt8(at: 71 + 21), 0x99) // #9900CC

        // Native Timeline XML (key 574619695) with thm="0000" and custom colours
        let tlXML = BinaryReader(try XCTUnwrap(tlProps[574619695]).data).readUTF16LEZ()
        XCTAssertTrue(tlXML.contains("<TLViewData"))
        XCTAssertTrue(tlXML.contains("Executive Milestones"))
        XCTAssertTrue(tlXML.contains("thm=\"0000\""))
        XCTAssertTrue(tlXML.contains("clr=\"FFFF5500\""))
        XCTAssertTrue(tlXML.contains("clr=\"FF2E8B57\""))
        XCTAssertTrue(tlXML.contains("clr=\"FF9900CC\""))

        // Custom Entry table columns (3 columns, Task Name width 32)
        let ct = try XCTUnwrap(s214.children.first { $0.name == "CTable" })
        let ctV2D = BinaryReader(try XCTUnwrap(ct.children.first { $0.name == "Var2Data" }).data)
        XCTAssertEqual(ctV2D.readUInt32LE(at: 0), UInt32(12 + 3 * 115))
        XCTAssertEqual(ctV2D.readUInt8(at: 4 + 12 + 115 + 4), 32)

        // 4. Template overlay mode: preserve template streams while overlaying new formatting via MPPOptions.formatting
        let overlayFmt = MPPFormatting(
            nonWorkingTimeColor: MPPColor(hex: "#E5F0FF"),
            cellStyles: [MPPCellStyle(taskUID: 2, field: .name, style: MPPTextStyle(isBold: true, textColor: MPPColor(hex: "#003399")))],
            taskBarStyles: [MPPTaskBarStyle(taskUID: 2, middleColor: MPPColor(hex: "#009966"))]
        )
        let overlayData = try MPPWriter.write(
            project: MPPProject(name: "Overlay.mpp", tasks: project.tasks),
            options: MPPOptions(templateMPPData: standaloneData, deterministicGUIDs: true, formatting: overlayFmt)
        )
        let ovRoot = try CFBContainer.deserialize(overlayData)
        let ov214 = try XCTUnwrap(ovRoot.children.first { $0.name == "   214" })
        let ovCV = try XCTUnwrap(ov214.children.first { $0.name == "CV_iew" })
        let ovVM = BinaryReader(try XCTUnwrap(ovCV.children.first { $0.name == "VarMeta" }).data)
        let ovV2D = BinaryReader(try XCTUnwrap(ovCV.children.first { $0.name == "Var2Data" }).data)
        var ovGanttProps: [Int32: (flag: UInt32, data: Data)] = [:]
        for i in 0..<Int(ovVM.readUInt32LE(at: 8)) {
            let p = 24 + i * 12
            if ovVM.readInt32LE(at: p) == 1 {
                let off = Int(ovVM.readUInt32LE(at: p + 4))
                let len = Int(ovV2D.readUInt32LE(at: off))
                ovGanttProps = parseProps(ovV2D.slice(at: off + 4, length: len))
            }
        }
        let ovSD = BinaryReader(try XCTUnwrap(ovGanttProps[574619656]).data)
        XCTAssertEqual(ovSD.readUInt8(at: 2223), 0xE5) // Overridden non-working color #E5F0FF
        // Existing Task 3 cell style from template preserved + new Task 2 Name cell style appended (4 records)
        let ovCP = BinaryReader(try XCTUnwrap(ovGanttProps[574619660]).data)
        XCTAssertEqual(ovCP.count, 4 * 44)
        // Existing Task 2 bar exception deduplicated & replaced with #009966 + existing Task 5 preserved, sorted by taskUID (2 records)
        let ovBE = BinaryReader(try XCTUnwrap(ovGanttProps[574619661]).data)
        XCTAssertEqual(ovBE.count, 2 * 71)
        XCTAssertEqual(ovBE.readInt32LE(at: 0), 2)
        XCTAssertEqual(ovBE.readUInt8(at: 8), 0x00)
        XCTAssertEqual(ovBE.readUInt8(at: 9), 0x99)
        XCTAssertEqual(ovBE.readUInt8(at: 10), 0x66)
        XCTAssertEqual(ovBE.readInt32LE(at: 71), 5)
        XCTAssertEqual(ovBE.readUInt8(at: 71 + 21), 0x99)
    }

    // MARK: - 13. Completed Milestones (Unassigned -65535 & Assigned VarFID 50) & MPP14Reader Round-Trip

    func testCompletedMilestonesUnassignedAndAssignedAndReaderRoundTrip() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Project xmlns="http://schemas.microsoft.com/project">
          <Name>MilestoneCompletion.mpp</Name>
          <CalendarUID>1</CalendarUID>
          <StartDate>2023-09-04T08:00:00</StartDate>
          <FinishDate>2023-09-15T17:00:00</FinishDate>
          <MinutesPerDay>480</MinutesPerDay>
          <MinutesPerWeek>2400</MinutesPerWeek>
          <DaysPerMonth>20</DaysPerMonth>
          <Calendars>
            <Calendar><UID>1</UID><Name>Standard</Name><IsBaseCalendar>1</IsBaseCalendar></Calendar>
            <Calendar><UID>2</UID><Name>PTA</Name><IsBaseCalendar>0</IsBaseCalendar><BaseCalendarUID>1</BaseCalendarUID></Calendar>
          </Calendars>
          <Tasks>
            <Task>
              <UID>1</UID><ID>1</ID><Name>Stage 1b</Name><OutlineLevel>1</OutlineLevel><Summary>1</Summary>
              <Start>2023-09-04T08:00:00</Start><Finish>2023-09-15T17:00:00</Finish>
              <Duration>PT80H0M0S</Duration><PercentComplete>80</PercentComplete>
            </Task>
            <Task>
              <UID>2</UID><ID>2</ID><Name>Unassigned Done Milestone</Name><OutlineLevel>2</OutlineLevel>
              <Milestone>1</Milestone><Duration>PT0H0M0S</Duration><PercentComplete>100</PercentComplete>
              <Start>2023-09-04T08:00:00</Start><Finish>2023-09-04T08:00:00</Finish>
              <ActualStart>2023-09-04T08:00:00</ActualStart><ActualFinish>2023-09-04T08:00:00</ActualFinish>
              <Stop>2023-09-04T08:00:00</Stop><Resume>2023-09-04T08:00:00</Resume>
            </Task>
            <Task>
              <UID>3</UID><ID>3</ID><Name>Assigned Done Milestone</Name><OutlineLevel>2</OutlineLevel>
              <Milestone>1</Milestone><Duration>PT0H0M0S</Duration><PercentComplete>100</PercentComplete>
              <Start>2023-09-08T17:00:00</Start><Finish>2023-09-08T17:00:00</Finish>
              <ActualStart>2023-09-08T17:00:00</ActualStart><ActualFinish>2023-09-08T17:00:00</ActualFinish>
              <Stop>2023-09-08T17:00:00</Stop><Resume>2023-09-08T17:00:00</Resume>
            </Task>
            <Task>
              <UID>4</UID><ID>4</ID><Name>Unstarted Milestone</Name><OutlineLevel>2</OutlineLevel>
              <Milestone>1</Milestone><Duration>PT0H0M0S</Duration><PercentComplete>0</PercentComplete>
              <Start>2023-09-15T17:00:00</Start><Finish>2023-09-15T17:00:00</Finish>
            </Task>
            <Task>
              <UID>5</UID><ID>5</ID><Name>Completed Predecessor Task</Name><OutlineLevel>2</OutlineLevel>
              <Duration>PT16H0M0S</Duration><Work>PT16H0M0S</Work><ActualWork>PT16H0M0S</ActualWork><RemainingWork>PT0H0M0S</RemainingWork>
              <PercentComplete>100</PercentComplete><PercentWorkComplete>100</PercentWorkComplete>
              <Start>2023-09-04T08:00:00</Start><Finish>2023-09-05T17:00:00</Finish>
              <ActualStart>2023-09-04T08:00:00</ActualStart><ActualFinish>2023-09-05T17:00:00</ActualFinish>
              <Stop>2023-09-05T17:00:00</Stop><Resume>2023-09-05T17:00:00</Resume>
            </Task>
          </Tasks>
          <Resources>
            <Resource><UID>1</UID><ID>1</ID><Name>PTA</Name><Type>1</Type><CalendarUID>2</CalendarUID></Resource>
          </Resources>
          <Assignments>
            <Assignment>
              <UID>10</UID><TaskUID>3</TaskUID><ResourceUID>1</ResourceUID><Units>1</Units>
              <Work>PT0H0M0S</Work><ActualWork>PT0H0M0S</ActualWork><RemainingWork>PT0H0M0S</RemainingWork>
              <Start>2023-09-08T17:00:00</Start><Finish>2023-09-08T17:00:00</Finish>
              <ActualStart>2023-09-08T17:00:00</ActualStart><ActualFinish>2023-09-08T17:00:00</ActualFinish>
            </Assignment>
            <Assignment>
              <UID>11</UID><TaskUID>5</TaskUID><ResourceUID>1</ResourceUID><Units>1</Units>
              <Work>PT16H0M0S</Work><RegularWork>PT16H0M0S</RegularWork><ActualWork>PT16H0M0S</ActualWork><RemainingWork>PT0H0M0S</RemainingWork>
              <PercentWorkComplete>100</PercentWorkComplete>
              <Start>2023-09-04T08:00:00</Start><Finish>2023-09-05T17:00:00</Finish>
              <ActualStart>2023-09-04T08:00:00</ActualStart><ActualFinish>2023-09-05T17:00:00</ActualFinish>
              <Stop>2023-09-05T17:00:00</Stop><Resume>2023-09-05T17:00:00</Resume>
            </Assignment>
          </Assignments>
        </Project>
        """

        let mpp = try MPPWriter.convert(xmlString: xml, options: MPPOptions(deterministicGUIDs: true))
        let root = try CFBContainer.deserialize(mpp)
        let s114 = try XCTUnwrap(root.children.first { $0.name == "   114" })

        // 1. Inspect TBkndTask FixedMeta & Fixed2Data (fid=1250 status bitmask, Parent GUID, mutually exclusive fid=456/386)
        let taskDir = try XCTUnwrap(s114.children.first { $0.name == "TBkndTask" })
        let taskFM = BinaryReader(try XCTUnwrap(taskDir.children.first { $0.name == "FixedMeta" }).data)
        let taskFD = BinaryReader(try XCTUnwrap(taskDir.children.first { $0.name == "FixedData" }).data)
        let taskF2D = BinaryReader(try XCTUnwrap(taskDir.children.first { $0.name == "Fixed2Data" }).data)

        var taskRowByUID: [Int32: (fmOff: Int, fdOff: Int, f2dOff: Int)] = [:]
        let taskCount = Int(taskFM.readUInt32LE(at: 8))
        for i in 0..<taskCount {
            let fmOff = 16 + i * 47
            let fdOff = Int(taskFM.readUInt32LE(at: fmOff + 4))
            guard fdOff + 4 <= taskFD.count else { continue }
            let uid = taskFD.readInt32LE(at: fdOff)
            if i >= 3 { // skip 3 sentinel rows
                let f2dOff = (i - 3) * 64 + 3 * 64
                taskRowByUID[uid] = (fmOff, fdOff, f2dOff)
            }
        }
        let r1 = try XCTUnwrap(taskRowByUID[1])
        let r2 = try XCTUnwrap(taskRowByUID[2])
        let r3 = try XCTUnwrap(taskRowByUID[3])
        let r4 = try XCTUnwrap(taskRowByUID[4])
        let r5 = try XCTUnwrap(taskRowByUID[5])

        // Fixed2Data[42] (fid=1250): 64=summary, 1=started/completed, 8=0% unstarted
        XCTAssertEqual(taskF2D.readUInt32LE(at: r1.f2dOff + 42), 64)
        XCTAssertEqual(taskF2D.readUInt32LE(at: r2.f2dOff + 42), 1)
        XCTAssertEqual(taskF2D.readUInt32LE(at: r3.f2dOff + 42), 1)
        XCTAssertEqual(taskF2D.readUInt32LE(at: r4.f2dOff + 42), 8)
        XCTAssertEqual(taskF2D.readUInt32LE(at: r5.f2dOff + 42), 1)
        // Parent Task GUID (Fixed2Data[24..39]) of Task 2 equals Summary Task 1's GUID (Fixed2Data[0..15])
        XCTAssertEqual(taskF2D.slice(at: r2.f2dOff + 24, length: 16), taskF2D.slice(at: r1.f2dOff, length: 16))
        // F456 (FM[10]&0x10) and F386 (FM[9]&0x80) are mutually exclusive on all non-summary tasks:
        // unassigned completed milestone (r2) & completed multi-day task (r5) -> F456=0, F386=1;
        // assigned completed milestone (r3) & unstarted milestone (r4) -> F456=1, F386=0.
        XCTAssertEqual(taskFM.readUInt8(at: r2.fmOff + 10) & 0x10, 0)
        XCTAssertNotEqual(taskFM.readUInt8(at: r2.fmOff + 9) & 0x80, 0)
        XCTAssertNotEqual(taskFM.readUInt8(at: r3.fmOff + 10) & 0x10, 0)
        XCTAssertEqual(taskFM.readUInt8(at: r3.fmOff + 9) & 0x80, 0)
        XCTAssertNotEqual(taskFM.readUInt8(at: r4.fmOff + 10) & 0x10, 0)
        XCTAssertEqual(taskFM.readUInt8(at: r4.fmOff + 9) & 0x80, 0)
        XCTAssertEqual(taskFM.readUInt8(at: r5.fmOff + 10) & 0x10, 0)
        XCTAssertNotEqual(taskFM.readUInt8(at: r5.fmOff + 9) & 0x80, 0)
        // SUMMARY_PROGRESS (FixedData[114..117]) on multi-day completed Task 5 equals ActualStart (FixedData[72..75])
        XCTAssertEqual(taskFD.readUInt32LE(at: r5.fdOff + 114), taskFD.readUInt32LE(at: r5.fdOff + 72))

        // 2. Inspect TBkndAssn: 4 rows (synthesized -65535 for unassigned milestones 2 & 4 + assigned 3 & 5)
        let assnDir = try XCTUnwrap(s114.children.first { $0.name == "TBkndAssn" })
        let assnFM = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "FixedMeta" }).data)
        let assnFD = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "FixedData" }).data)
        let assnVM = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "VarMeta" }).data)
        let assnV2D = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "Var2Data" }).data)

        let assnCount = Int(assnFM.readUInt32LE(at: 8))
        XCTAssertEqual(assnCount, 4, "Every non-summary task (including unassigned milestones) must have a TBkndAssn row")

        var assnVarsByUID: [Int32: [UInt16: Data]] = [:]
        for i in 0..<Int(assnVM.readUInt32LE(at: 8)) {
            let p = 24 + i * 12
            let aUID = assnVM.readInt32LE(at: p)
            let off = Int(assnVM.readUInt32LE(at: p + 4))
            let fid = assnVM.readUInt16LE(at: p + 8)
            let len = Int(assnV2D.readUInt32LE(at: off))
            assnVarsByUID[aUID, default: [:]][fid] = assnV2D.slice(at: off + 4, length: len)
        }

        var assnByTaskUID: [Int32: (aUID: Int32, resUID: Int32, fmOff: Int, fdOff: Int)] = [:]
        for i in 0..<assnCount {
            let fmOff = 16 + i * 34
            let fdOff = Int(assnFM.readUInt32LE(at: fmOff + 4))
            let aUID = assnFD.readInt32LE(at: fdOff)
            let tUID = assnFD.readInt32LE(at: fdOff + 4)
            let rUID = assnFD.readInt32LE(at: fdOff + 8)
            assnByTaskUID[tUID] = (aUID, rUID, fmOff, fdOff)
        }

        // Unassigned 100% milestone (Task 2): synthesized ResourceUID=-65535, FM[8]=0x61, FM[9]=0x40, Var49=72B clean, Var50=56B
        let a2 = try XCTUnwrap(assnByTaskUID[2])
        XCTAssertEqual(a2.resUID, -65535)
        XCTAssertEqual(assnFM.readUInt8(at: a2.fmOff + 8), 0x61)
        XCTAssertEqual(assnFM.readUInt8(at: a2.fmOff + 9), 0x40)
        XCTAssertNotEqual(assnFM.readUInt8(at: a2.fmOff + 14) & 0x04, 0, "VarFID 50 presence bit required on completed milestone")
        let a2v49 = try XCTUnwrap(assnVarsByUID[a2.aUID]?[49])
        XCTAssertEqual(a2v49.count, 72)
        XCTAssertEqual(a2v49.suffix(6), Data(repeating: 0, count: 6), "VarFID 49 must not contain 0xEE garbage bytes")
        let a2v50 = try XCTUnwrap(assnVarsByUID[a2.aUID]?[50])
        XCTAssertEqual(a2v50.count, 56, "Completed 0-work milestone must emit 56-byte empty VarFID 50 block")

        // Assigned 100% milestone (Task 3, like Task 907): ResourceUID=1, FM[8]=0x61, FM[9]=0x60, Var49=72B, Var50=56B
        let a3 = try XCTUnwrap(assnByTaskUID[3])
        XCTAssertEqual(a3.resUID, 1)
        XCTAssertEqual(assnFM.readUInt8(at: a3.fmOff + 8), 0x61)
        XCTAssertEqual(assnFM.readUInt8(at: a3.fmOff + 9), 0x60)
        XCTAssertNotEqual(assnFM.readUInt8(at: a3.fmOff + 14) & 0x04, 0)
        XCTAssertEqual(assnVarsByUID[a3.aUID]?[49]?.count, 72)
        XCTAssertEqual(assnVarsByUID[a3.aUID]?[50]?.count, 56)

        // Unstarted 0% milestone (Task 4): ResourceUID=-65535, FM[8]=0x01, FM[9]=0x50, NO VarFID 50
        let a4 = try XCTUnwrap(assnByTaskUID[4])
        XCTAssertEqual(a4.resUID, -65535)
        XCTAssertEqual(assnFM.readUInt8(at: a4.fmOff + 8), 0x01)
        XCTAssertEqual(assnFM.readUInt8(at: a4.fmOff + 9), 0x50)
        XCTAssertEqual(assnFM.readUInt8(at: a4.fmOff + 14) & 0x04, 0)
        XCTAssertNil(assnVarsByUID[a4.aUID]?[50])

        // Completed multi-day task (Task 5): Resume == Stop == Finish, VarFID 50 has non-empty actual work block (72B)
        let a5 = try XCTUnwrap(assnByTaskUID[5])
        XCTAssertEqual(assnFM.readUInt8(at: a5.fmOff + 8), 0x61)
        XCTAssertEqual(assnFM.readUInt8(at: a5.fmOff + 9), 0x60)
        XCTAssertEqual(assnFD.readUInt32LE(at: a5.fdOff + 20), assnFD.readUInt32LE(at: a5.fdOff + 16), "Resume must equal Finish on 100% task")
        XCTAssertEqual(assnFD.readUInt32LE(at: a5.fdOff + 36), assnFD.readUInt32LE(at: a5.fdOff + 16), "Stop must equal Finish on 100% task")
        XCTAssertEqual(assnVarsByUID[a5.aUID]?[50]?.count, 72)

        // 3. Round-trip through MPP14Reader -> MSPDI XML -> MSPDIParser
        let roundTripXML = try MPPWriter.readToMSPDIXML(mppData: mpp)
        XCTAssertTrue(roundTripXML.contains("<CalendarUID>2</CalendarUID>"), "Resource derived CalendarUID must survive MPP14Reader")
        let rtProject = try MSPDIParser.parse(string: roundTripXML)
        let rtByUID = Dictionary(uniqueKeysWithValues: rtProject.tasks.map { ($0.uid, $0) })

        let rt2 = try XCTUnwrap(rtByUID[2])
        XCTAssertTrue(rt2.isMilestone)
        XCTAssertEqual(rt2.percentComplete, 100)
        XCTAssertFalse(rt2.ignoreResourceCalendar, "Milestone bit must not leak into IgnoreResourceCalendar")
        XCTAssertFalse(rt2.isEffortDriven, "EffortDriven bit must not be falsely set on milestones")

        let rt5 = try XCTUnwrap(rtByUID[5])
        XCTAssertEqual(rt5.workMinutes, 960, accuracy: 0.1)
        XCTAssertEqual(rt5.actualWorkMinutes, 960, accuracy: 0.1)
        XCTAssertEqual(rt5.remainingWorkMinutes ?? -1, 0, accuracy: 0.1)
        XCTAssertNotNil(rt5.stop)
        XCTAssertNotNil(rt5.resume)

        let rtA5 = try XCTUnwrap(rtProject.assignments.first { $0.taskUID == 5 })
        XCTAssertEqual(rtA5.units, 1.0, accuracy: 0.001, "Assignment Units must read from fmap[7], not RemainingWork")
        XCTAssertEqual(rtA5.workMinutes, 960, accuracy: 0.1)
        XCTAssertEqual(rtA5.actualWorkMinutes, 960, accuracy: 0.1)
    }

    // MARK: - 14. Outline Visibility, Self-Healing Stale Milestone/Task Stop & edays, and Summary Work Rollup (v1.0.6)

    func testOutlineVisibilityAndSelfHealingStaleAssignmentsAndSummaryWork() throws {
        // Mirrors real bugs found in Draft 117.mpp:
        // - Leaf & summary tasks must ALL have FM[12] & 0x01 (IS_VISIBLE_IN_OUTLINE) = 1 and & 0x02 (IS_COLLAPSED) = 0
        // - 100% milestone with stale 08:00..17:00 assignment & Stop=08:00 (like Tasks 176-178 & 907) must clamp to Task 17:00
        // - 100% multi-day task with stale Stop=Start must self-heal Stop=Resume=Finish
        // - Summary task with 0-work resource assignment (like 583/611) must derive Work=Duration*Units & emit 72B VarFID 50
        // - Morning-start 1-eday task truncated to 08:00..17:00 (like 590) must self-heal Finish to next-day 08:00
        // - Summary task with pct=100 & stale ActualDuration<Duration (like 574) must fix ActualDuration==Duration & roll up Work
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Project xmlns="http://schemas.microsoft.com/project">
          <Name>SelfHeal106.mpp</Name>
          <CalendarUID>1</CalendarUID>
          <StartDate>2022-11-07T08:00:00</StartDate>
          <FinishDate>2022-11-11T17:00:00</FinishDate>
          <MinutesPerDay>480</MinutesPerDay>
          <MinutesPerWeek>2400</MinutesPerWeek>
          <DaysPerMonth>20</DaysPerMonth>
          <Calendars>
            <Calendar><UID>1</UID><Name>Standard</Name><IsBaseCalendar>1</IsBaseCalendar></Calendar>
          </Calendars>
          <Tasks>
            <Task>
              <UID>1</UID><ID>1</ID><Name>Stage 0 Readiness</Name><OutlineLevel>1</OutlineLevel><Summary>1</Summary>
              <Start>2022-11-07T08:00:00</Start><Finish>2022-11-11T17:00:00</Finish>
              <Duration>PT40H0M0S</Duration><ActualDuration>PT8H0M0S</ActualDuration><RemainingDuration>PT0H0M0S</RemainingDuration>
              <PercentComplete>100</PercentComplete>
            </Task>
            <Task>
              <UID>2</UID><ID>2</ID><Name>Ingress Summary</Name><OutlineLevel>2</OutlineLevel><Summary>1</Summary>
              <Start>2022-11-07T08:00:00</Start><Finish>2022-11-09T17:00:00</Finish>
              <Duration>PT24H0M0S</Duration><PercentComplete>100</PercentComplete>
            </Task>
            <Task>
              <UID>3</UID><ID>3</ID><Name>PTA DR Event</Name><OutlineLevel>3</OutlineLevel>
              <Duration>PT24H0M0S</Duration><DurationFormat>8</DurationFormat><PercentComplete>100</PercentComplete>
              <Start>2022-11-08T08:00:00</Start><Finish>2022-11-08T17:00:00</Finish>
              <ActualStart>2022-11-08T08:00:00</ActualStart><ActualFinish>2022-11-08T17:00:00</ActualFinish>
              <Stop>2022-11-08T08:00:00</Stop><Resume>2022-11-08T08:00:00</Resume>
            </Task>
            <Task>
              <UID>4</UID><ID>4</ID><Name>FAT Script Sign-off</Name><OutlineLevel>2</OutlineLevel>
              <Milestone>1</Milestone><Duration>PT0H0M0S</Duration><PercentComplete>100</PercentComplete>
              <Start>2022-11-11T17:00:00</Start><Finish>2022-11-11T17:00:00</Finish>
              <ActualStart>2022-11-11T17:00:00</ActualStart><ActualFinish>2022-11-11T17:00:00</ActualFinish>
              <Stop>2022-11-11T17:00:00</Stop><Resume>2022-11-11T17:00:00</Resume>
            </Task>
          </Tasks>
          <Resources>
            <Resource><UID>1</UID><ID>1</ID><Name>PTA</Name><Type>1</Type></Resource>
          </Resources>
          <Assignments>
            <Assignment>
              <UID>10</UID><TaskUID>2</TaskUID><ResourceUID>1</ResourceUID><Units>1</Units>
              <Work>PT0H0M0S</Work><ActualWork>PT0H0M0S</ActualWork><RemainingWork>PT0H0M0S</RemainingWork>
              <Start>2022-11-07T08:00:00</Start><Finish>2022-11-09T17:00:00</Finish>
              <Stop>2022-11-07T08:00:00</Stop><Resume>2022-11-07T08:00:00</Resume>
            </Assignment>
            <Assignment>
              <UID>11</UID><TaskUID>3</TaskUID><ResourceUID>1</ResourceUID><Units>1</Units>
              <Work>PT24H0M0S</Work><ActualWork>PT24H0M0S</ActualWork><RemainingWork>PT0H0M0S</RemainingWork>
              <Start>2022-11-08T08:00:00</Start><Finish>2022-11-08T17:00:00</Finish>
              <Stop>2022-11-08T08:00:00</Stop><Resume>2022-11-08T08:00:00</Resume>
            </Assignment>
            <Assignment>
              <UID>12</UID><TaskUID>4</TaskUID><ResourceUID>1</ResourceUID><Units>1</Units>
              <Work>PT0H0M0S</Work><ActualWork>PT0H0M0S</ActualWork><RemainingWork>PT0H0M0S</RemainingWork>
              <Start>2022-11-11T08:00:00</Start><Finish>2022-11-11T17:00:00</Finish>
              <ActualStart>2022-11-11T08:00:00</ActualStart><ActualFinish>2022-11-11T17:00:00</ActualFinish>
              <Stop>2022-11-11T08:00:00</Stop><Resume>2022-11-11T08:00:00</Resume>
            </Assignment>
          </Assignments>
        </Project>
        """

        let mpp = try MPPWriter.convert(xmlString: xml, options: MPPOptions(deterministicGUIDs: true))
        let root = try CFBContainer.deserialize(mpp)
        let s114 = try XCTUnwrap(root.children.first { $0.name == "   114" })

        let taskDir = try XCTUnwrap(s114.children.first { $0.name == "TBkndTask" })
        let taskFM = BinaryReader(try XCTUnwrap(taskDir.children.first { $0.name == "FixedMeta" }).data)
        let taskFD = BinaryReader(try XCTUnwrap(taskDir.children.first { $0.name == "FixedData" }).data)

        var taskByUID: [Int32: (fmOff: Int, fdOff: Int)] = [:]
        for i in 3..<Int(taskFM.readUInt32LE(at: 8)) {
            let fmOff = 16 + i * 47
            let fdOff = Int(taskFM.readUInt32LE(at: fmOff + 4))
            let uid = taskFD.readInt32LE(at: fdOff)
            taskByUID[uid] = (fmOff, fdOff)
            // 1. Every task (root, summary, AND leaf) must have IS_VISIBLE_IN_OUTLINE (FM[12] & 0x01) == 1 and IS_COLLAPSED (0x02) == 0
            XCTAssertNotEqual(taskFM.readUInt8(at: fmOff + 12) & 0x01, 0, "Task UID \(uid) must be visible in outline (FM[12] & 0x01)")
            XCTAssertEqual(taskFM.readUInt8(at: fmOff + 12) & 0x02, 0, "Task UID \(uid) must be expanded (FM[12] & 0x02 == 0)")
        }

        // 2. Summary UID 1: ActualDuration fixed to equal Duration (24000 tenths) and rolled-up Work == 2880 min (24h summary + 24h child)
        let r1 = try XCTUnwrap(taskByUID[1])
        XCTAssertEqual(taskFD.readInt32LE(at: r1.fdOff + 48), taskFD.readInt32LE(at: r1.fdOff + 42))
        XCTAssertEqual(taskFD.readInt32LE(at: r1.fdOff + 52), 0)
        XCTAssertEqual(taskFD.readDoubleLE(at: r1.fdOff + 126), 2880_000.0, accuracy: 1.0)
        XCTAssertEqual(taskFD.readDoubleLE(at: r1.fdOff + 134), 2880_000.0, accuracy: 1.0)

        // 3. Task UID 3 (1 eday morning start): Finish self-healed to 2022-11-09 08:00 (not 2022-11-08 17:00), Stop == Resume == Finish
        let r3 = try XCTUnwrap(taskByUID[3])
        let expNov9 = MPPLocalDateTime(year: 2022, month: 11, day: 9, hour: 8, minute: 0, second: 0)
        let expNov9Raw = UInt32(expNov9.tenthsOfMinuteSinceMidnight) | (UInt32(expNov9.daysSinceProjectEpoch) << 16)
        XCTAssertEqual(taskFD.readUInt32LE(at: r3.fdOff + 68), expNov9Raw, "1 eday Finish must self-heal to next-day 08:00")
        XCTAssertEqual(taskFD.readUInt32LE(at: r3.fdOff + 76), expNov9Raw, "1 eday ActualFinish must self-heal to next-day 08:00")
        XCTAssertEqual(taskFD.readUInt32LE(at: r3.fdOff + 16), expNov9Raw, "100% Task Stop must self-heal to Finish")
        XCTAssertEqual(taskFD.readUInt32LE(at: r3.fdOff + 20), expNov9Raw, "100% Task Resume must self-heal to Finish")

        // 4. Inspect TBkndAssn:
        let assnDir = try XCTUnwrap(s114.children.first { $0.name == "TBkndAssn" })
        let assnFM = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "FixedMeta" }).data)
        let assnFD = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "FixedData" }).data)
        let assnVM = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "VarMeta" }).data)
        let assnV2D = BinaryReader(try XCTUnwrap(assnDir.children.first { $0.name == "Var2Data" }).data)

        var assnVars: [Int32: [UInt16: Data]] = [:]
        for i in 0..<Int(assnVM.readUInt32LE(at: 8)) {
            let p = 24 + i * 12
            let aUID = assnVM.readInt32LE(at: p)
            let off = Int(assnVM.readUInt32LE(at: p + 4))
            let fid = assnVM.readUInt16LE(at: p + 8)
            let len = Int(assnV2D.readUInt32LE(at: off))
            assnVars[aUID, default: [:]][fid] = assnV2D.slice(at: off + 4, length: len)
        }
        var assnByTask: [Int32: (aUID: Int32, fdOff: Int)] = [:]
        for i in 0..<Int(assnFM.readUInt32LE(at: 8)) {
            let fdOff = Int(assnFM.readUInt32LE(at: 16 + i * 34 + 4))
            assnByTask[assnFD.readInt32LE(at: fdOff + 4)] = (assnFD.readInt32LE(at: fdOff), fdOff)
        }

        // Summary assignment UID 2: Work derived as 1440 min (24h), ActualWork == Work, Stop == Finish, VarFID 50 == 72B
        let a2 = try XCTUnwrap(assnByTask[2])
        XCTAssertEqual(assnFD.readDoubleLE(at: a2.fdOff + 54), 1440_000.0, accuracy: 1.0)
        XCTAssertEqual(assnFD.readDoubleLE(at: a2.fdOff + 62), 1440_000.0, accuracy: 1.0)
        XCTAssertEqual(assnFD.readUInt32LE(at: a2.fdOff + 36), assnFD.readUInt32LE(at: a2.fdOff + 16))
        XCTAssertEqual(assnVars[a2.aUID]?[50]?.count, 72)

        // 1-eday assignment UID 3: Finish/Stop/Resume == 2022-11-09 08:00
        let a3 = try XCTUnwrap(assnByTask[3])
        XCTAssertEqual(assnFD.readUInt32LE(at: a3.fdOff + 16), expNov9Raw)
        XCTAssertEqual(assnFD.readUInt32LE(at: a3.fdOff + 20), expNov9Raw)
        XCTAssertEqual(assnFD.readUInt32LE(at: a3.fdOff + 36), expNov9Raw)

        // Milestone assignment UID 4 (like 176-178 & 907): stale 08:00..17:00 clamped to 17:00..17:00 & Stop==Resume==17:00
        let a4 = try XCTUnwrap(assnByTask[4])
        let expNov11 = MPPLocalDateTime(year: 2022, month: 11, day: 11, hour: 17, minute: 0, second: 0)
        let expNov11Raw = UInt32(expNov11.tenthsOfMinuteSinceMidnight) | (UInt32(expNov11.daysSinceProjectEpoch) << 16)
        XCTAssertEqual(assnFD.readUInt32LE(at: a4.fdOff + 12), expNov11Raw, "Milestone Assn Start must match Task 17:00")
        XCTAssertEqual(assnFD.readUInt32LE(at: a4.fdOff + 16), expNov11Raw, "Milestone Assn Finish must match Task 17:00")
        XCTAssertEqual(assnFD.readUInt32LE(at: a4.fdOff + 20), expNov11Raw, "Milestone Assn Resume must match Task 17:00")
        XCTAssertEqual(assnFD.readUInt32LE(at: a4.fdOff + 36), expNov11Raw, "Milestone Assn Stop must match Task 17:00")
        XCTAssertEqual(assnVars[a4.aUID]?[50]?.count, 56)
    }

    // MARK: - 16. Pure-Swift MiniXMLParser (WASI / Zero-FoundationXML)

    func testMiniXMLParserEdgeCases() throws {
        // UTF-8 BOM, comments, CDATA, entities, single/double quotes, self-closing tags, CRLF
        let xmlStr = "\u{FEFF}<?xml version=\"1.0\" encoding=\"UTF-8\"?>\r\n" +
            "<!--mppweb:{\"v\":2}-->\r\n" +
            "<Project xmlns='http://schemas.microsoft.com/project'>\r\n" +
            "  <Title>R&amp;D &lt;Phase 1&gt; &#x2013; &quot;Alpha&quot; &apos;Go&apos; &#8212; Live</Title>\r\n" +
            "  <Tasks>\r\n" +
            "    <Task>\r\n" +
            "      <UID>1</UID><ID>1</ID><Name>Task A</Name><OutlineLevel>1</OutlineLevel>\r\n" +
            "      <Notes><![CDATA[Line 1 & <raw> ]] note]]></Notes>\r\n" +
            "      <Duration>PT8H0M0S</Duration><Milestone/>\r\n" +
            "      <Start>2026-06-01T08:00:00</Start><Finish>2026-06-01T17:00:00</Finish>\r\n" +
            "    </Task>\r\n" +
            "  </Tasks>\r\n" +
            "</Project>"
        let proj = try MSPDIParser.parse(string: xmlStr)
        XCTAssertEqual(proj.title, "R&D <Phase 1> – \"Alpha\" 'Go' — Live")
        XCTAssertEqual(proj.tasks.count, 1)
        XCTAssertEqual(proj.tasks[0].notes, "Line 1 & <raw> ]] note")

        // Mismatched tags, unclosed tags, unclosed comment, unclosed CDATA must all throw .invalidXML
        for bad in [
            "<Project><Title>Oops</Name></Project>",
            "<Project><Unclosed>",
            "<Project><!-- unclosed comment</Project>",
            "<Project><![CDATA[unclosed</Project>"
        ] {
            XCTAssertThrowsError(try MSPDIParser.parse(string: bad), "Expected error for: \(bad)") { err in
                guard case .invalidXML = err as? MPPWriterError else {
                    return XCTFail("Expected .invalidXML for \(bad), got \(err)")
                }
            }
        }
    }

    // MARK: - 17. Props14 16-bit Header Count & 32-bit WebAssembly Safety

    func testPropsMapReads16BitItemCountIgnoringHighHeaderFlags() throws {
        // Real MS Project CV_iew view Props blobs place non-zero flags (e.g. 0xB101) in header bytes 14..15.
        // Reading bytes 12..15 as UInt32 yields 0xB1010002 (2.97 billion), which traps on 32-bit wasm32.
        var w = BinaryWriter(capacity: 64)
        w.appendUInt32LE(36)            // 0..3: payload+12 size
        w.appendUInt16LE(0)             // 4..5
        w.appendUInt16LE(0)             // 6..7
        w.appendUInt16LE(0)             // 8..9
        w.appendUInt16LE(1)             // 10..11
        w.appendUInt16LE(2)             // 12..13: actual itemCount = 2
        w.appendUInt16LE(0xB101)        // 14..15: high 16-bit view flags (sets bit 31!)
        // Item 1: key 0x2240000C, 4 bytes
        w.appendUInt32LE(4)
        w.appendUInt32LE(0x2240_000C)
        w.appendUInt32LE(1)
        w.appendUInt32LE(0x1122_3344)
        // Item 2: key 0x2240000D, 2 bytes
        w.appendUInt32LE(2)
        w.appendUInt32LE(0x2240_000D)
        w.appendUInt32LE(1)
        w.appendUInt16LE(0x5566)

        let map = MPP14Reader.parsePropsMap(w.data)
        XCTAssertEqual(map.count, 2)
        XCTAssertEqual(map[0x2240_000C]?.count, 4)
        XCTAssertEqual(map[0x2240_000D]?.count, 2)

        // Verify 32-bit safe UInt32/Double helpers never trap on sentinel or non-finite values
        let sentinel = BinaryReader(Data([0xFF, 0xFF, 0xFF, 0xFF]))
        XCTAssertNil(sentinel.readSafeUInt32AsInt(at: 0))
        XCTAssertEqual(BinaryReader.clampDoubleToInt32(.nan), 0)
        XCTAssertEqual(BinaryReader.clampDoubleToInt32(.infinity), 0)
        XCTAssertEqual(BinaryReader.clampDoubleToInt32(1e20), Int32.max)
        XCTAssertEqual(BinaryReader.clampDoubleToInt32(-1e20), Int32.min)
    }
}
