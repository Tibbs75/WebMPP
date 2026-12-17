# MPPWriter

**MPPWriter** is a pure, zero-dependency Swift library and CLI tool that converts standard Microsoft Project XML (**MSPDI**, `http://schemas.microsoft.com/project`) or programmatic Swift models into native binary Microsoft Project **`.mpp`** files (`MPP14` format — Project 2010, 2013, 2016, 2019, 2021, 2024, and Project 365).

Unlike COM/AppleScript automation wrappers, **MPPWriter** requires **no Microsoft Project installation** at runtime and runs natively on macOS, iOS, iPadOS, and visionOS using only `Foundation`. Generated `.mpp` files are verified directly in real **Microsoft Project Desktop (Project 365 / `WINPROJ.EXE` Build 16.0.20625)** — including 1,400+ task schedules, resource assignments, custom calendars, baselines, and multi-part split tasks — as well as third-party `.mpp` readers (MPXJ, ProjectLibre, Smartsheet, Primavera, etc.).

---

## Features

- **Zero External Dependencies**: 100% native Swift 5.9+ (`Foundation` only, `Sendable`-safe for Swift 6 strict concurrency).
- **Standalone `[MS-CFB]` & `MPP14` Binary Engine**:
  - Complete `[MS-CFB]` v3 Compound File Binary writer/reader (512-byte sectors, 64-byte MiniStream `< 4096B`, Red-Black directory BST sorted per Section 2.6.4, automatic DIFAT chaining for large schedules `> 7 MB`).
  - `[MS-OLEPS]` `\u{0005}SummaryInformation` & `\u{0005}DocumentSummaryInformation` streams (automatic Codepage 1252 / UTF-16LE `1200` selection).
  - Self-describing `FieldMap14` protocol schemas in `   114/Props` & `   214/Props`.
  - Synthesized default Gantt Chart view (`CV_iew`), Entry table (`CTable`), All Tasks filter (`CFilter`), No Group (`CGrouping`), and view state (`CEdl`).
- **Rich MSPDI Schedule Support**:
  - **Project Properties**: Title, Author, Manager, Company, Subject, Category, Keywords, Comments, Start/Finish/Status dates, `ScheduleFromStart`, `MinutesPerDay`, `MinutesPerWeek`, `DaysPerMonth`, Currency symbol/code/digits/placement, `HonorConstraints`, `MultipleCriticalPaths`, `ShowProjectSummaryTask`.
  - **Calendars (`TBkndCal`)**: Base calendars, resource-derived calendars, weekday working shifts (up to 5 shifts/day), and date-range holiday/working exceptions.
  - **Tasks (`TBkndTask`)**: Summary tasks, outline hierarchy (`OutlineLevel` -> `ParentTaskUID`), Auto & Manually Scheduled modes, Milestones, blank/null rows, WBS, Priority, `% Complete`, `% Work Complete`, Fixed Units/Duration/Work, Constraints (`ASAP`, `ALAP`, `MSO`, `MFO`, `SNET`, `SNLT`, `FNET`, `FNLT`), Deadlines, Costs (`Cost`, `FixedCost`, `ActualCost`, `RemainingCost`), Baselines `0..10`, Hyperlinks, RTF-encoded Notes (with Unicode `\uN?` escaping), and Extended Attributes (`Text1..30`, `Number1..20`, `Cost1..10`, `Date1..10`, `Start1..10`, `Finish1..10`, `Duration1..10`, `Flag1..20`).
  - **Predecessor Dependencies (`TBkndCons`)**: `FS`, `SS`, `FF`, `SF` links with positive or negative lead/lag durations and display units.
  - **Resources (`TBkndRsc`) & Assignments (`TBkndAssn`)**: Work, Material, and Cost resources, `MaxUnits`, `StandardRate`, `OvertimeRate`, `CostPerUse`, unassigned (`-65535`) & resource assignments, `CostRateTable`, Baselines, Split Tasks & Timephased Work (`TimephasedData` / `MPPTimephasedSegment`), Hyperlinks, RTF Notes, and Extended Attributes.
- **Native Visual Formatting & Timeline Export**: Full `MPPFormatting` API and JSON `--styles` sidecar for fonts (with automatic macOS -> Windows font normalization), row/cell RGB colours (with automatic alpha pre-blending), 15 global category text styles, global & per-task Gantt bar styles, native Microsoft Project **Timeline** view (`Time&line`, bars/callouts/milestones/labels/colours), and custom Entry table columns — working in **both standalone and `--template` overlay modes**.
- **Optional Template `.mpp` View Preservation**: Supply an existing `.mpp` file via `MPPOptions(templateMPPData:)` to preserve custom Gantt bar styles, split views, custom tables/filters, and VBA macros (`   214`) while replacing schedule data (`   114`) — and optionally overlaying new formatting via `MPPOptions(templateMPPData:formatting:)`.

---

## Adding to Xcode / Swift Package Manager

### Xcode
1. In Xcode, select **File -> Add Package Dependencies...** -> **Add Local...** (or point to your Git repository URL) and select the `MPPWriter` directory.
2. Add the **`MPPWriter`** library product to your macOS or iOS target.

### `Package.swift`
```swift
dependencies: [
    .package(path: "../MPPWriter")
],
targets: [
    .target(
        name: "YourMacApp",
        dependencies: ["MPPWriter"]
    )
]
```

---

## Usage

### 1. Convert MSPDI XML Directly to `.mpp`

```swift
import Foundation
import MPPWriter

// File-to-file conversion
let xmlURL = URL(fileURLWithPath: "/path/to/schedule.xml")
let mppURL = URL(fileURLWithPath: "/path/to/schedule.mpp")
try MPPWriter.convert(xmlURL: xmlURL, to: mppURL)

// In-memory Data / String conversion
let mppData = try MPPWriter.convert(xmlString: mspdiXMLString)
```

### 2. Build an `.mpp` Schedule Programmatically in Swift

```swift
import Foundation
import MPPWriter

let project = MPPProject(
    name: "ProductLaunch.mpp",
    title: "macOS 15 App Launch",
    author: "Product Engineering",
    company: "Acme Corp",
    startDate: MPPLocalDateTime(year: 2026, month: 6, day: 1, hour: 8, minute: 0),
    showProjectSummaryTask: true,
    calendars: [.standard()],
    tasks: [
        MPPTask(
            uid: 1,
            name: "Architecture & Design",
            outlineLevel: 1,
            start: MPPLocalDateTime(year: 2026, month: 6, day: 1, hour: 8, minute: 0),
            finish: MPPLocalDateTime(year: 2026, month: 6, day: 5, hour: 17, minute: 0),
            durationMinutes: 5 * 480,
            workMinutes: 5 * 480,
            notes: "Complete API review before implementation."
        ),
        MPPTask(
            uid: 2,
            name: "Design Sign-off",
            outlineLevel: 1,
            start: MPPLocalDateTime(year: 2026, month: 6, day: 5, hour: 17, minute: 0),
            finish: MPPLocalDateTime(year: 2026, month: 6, day: 5, hour: 17, minute: 0),
            durationMinutes: 0,
            isMilestone: true,
            predecessors: [
                MPPPredecessorLink(predecessorUID: 1, type: .finishToStart)
            ]
        )
    ],
    resources: [
        MPPResource(uid: 1, name: "Jane Doe", type: .work, maxUnits: 1.0, standardRate: 125.0)
    ],
    assignments: [
        MPPAssignment(uid: 1, taskUID: 1, resourceUID: 1, units: 1.0, workMinutes: 5 * 480, cost: 5000.0)
    ]
)

try MPPWriter.write(project: project, to: URL(fileURLWithPath: "/tmp/ProductLaunch.mpp"))
```

### 3. Preserve Custom Views / Bar Styles from a Template `.mpp` & Apply Native Formatting

```swift
let templateBytes = try Data(contentsOf: URL(fileURLWithPath: "/path/to/CorporateTemplate.mpp"))
let formatting = MPPFormatting(
    nonWorkingTimeColor: MPPColor(hex: "#F2F4F8"),
    textStyles: [.summaryTasks: MPPTextStyle(isBold: true, textColor: MPPColor(hex: "#114488"))],
    cellStyles: [MPPCellStyle(taskUID: 2, field: .name, style: MPPTextStyle(isBold: true, backgroundColor: MPPColor(hex: "#DDEEFF")))],
    taskBarStyles: [MPPTaskBarStyle(taskUID: 2, middleColor: MPPColor(hex: "#FF5500"))],
    timeline: MPPTimelineFormatting(
        barLabels: ["Executive Milestones"],
        items: [MPPTimelineItem(taskUID: 2, fillColor: MPPColor(hex: "#FF5500"), textColor: .white, isBold: true)]
    )
)
let options = MPPOptions(templateMPPData: templateBytes, formatting: formatting)

let mppData = try MPPWriter.convert(xmlData: xmlBytes, options: options)
```

See [HANDOVER.md](HANDOVER.md) for the full `MPPFormatting` reference, SwiftUI/AppKit colour conversion, and JSON `--styles` schema.

### 4. Command-Line Tool (`xml2mpp`)

```bash
swift run xml2mpp input.xml output.mpp
swift run xml2mpp input.xml output.mpp --styles styles.json
swift run xml2mpp input.xml output.mpp --template CorporateTemplate.mpp --styles styles.json
swift test
```

---

## Clean-Room License & Attribution

`MPPWriter` is an original, clean-room implementation of the `[MS-CFB]`, `[MS-OLEPS]`, MSPDI XML, and `MPP14` binary container specifications using only Apple's `Foundation` framework. No third-party code or proprietary binary template files are embedded.
