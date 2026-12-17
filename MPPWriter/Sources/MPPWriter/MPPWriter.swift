#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Errors thrown during MSPDI XML parsing, template `.mpp` inspection, or `.mpp` serialization.
public enum MPPWriterError: Error, CustomStringConvertible, Sendable, Equatable {
    case emptyXMLInput
    case invalidXML(String)
    case missingProjectRootElement
    case invalidTemplateMPP(String)
    case invalidFormattingJSON(String)
    case ioError(String)

    public var errorDescription: String? {
        switch self {
        case .emptyXMLInput:
            return "The input MSPDI XML document is empty."
        case .invalidXML(let details):
            return "Invalid MSPDI XML: \(details)"
        case .missingProjectRootElement:
            return "The XML document does not contain a root <Project> element."
        case .invalidTemplateMPP(let details):
            return "Invalid template MPP file: \(details)"
        case .invalidFormattingJSON(let details):
            return "Invalid formatting JSON: \(details)"
        case .ioError(let details):
            return "File I/O error: \(details)"
        }
    }

    public var description: String {
        errorDescription ?? "MPPWriterError"
    }
}

#if !canImport(FoundationEssentials)
extension MPPWriterError: LocalizedError {}
#endif

/// Configuration options controlling `.mpp` binary generation.
public struct MPPOptions: Sendable, Equatable {
    /// Optional binary data of an existing Project 2010+ (`.mpp` MPP14) file whose presentation storage (`   214`:
    /// custom Gantt bar styles, tables, filters, groupings, reports, and VBA macros) should be preserved in the output.
    /// When `nil` (default), `MPPWriter` synthesizes a clean standalone Gantt Chart view, Entry table, and All Tasks filter.
    public var templateMPPData: Data?

    /// When `true`, generates reproducible deterministic GUIDs instead of random v4 UUIDs (useful for snapshot tests).
    public var deterministicGUIDs: Bool

    /// Optional native Microsoft Project visual formatting & Timeline overlay (fonts, row/cell colours, category styles,
    /// global & per-task Gantt bar styles, native Timeline view, and custom Entry table columns).
    /// When set, takes precedence over `project.formatting`. Works in both standalone and `--template` modes.
    public var formatting: MPPFormatting?

    public init(
        templateMPPData: Data? = nil,
        deterministicGUIDs: Bool = false,
        formatting: MPPFormatting? = nil
    ) {
        self.templateMPPData = templateMPPData
        self.deterministicGUIDs = deterministicGUIDs
        self.formatting = formatting
    }
}

/// Standalone native binary Microsoft Project (`.mpp` MPP14 / Project 2010–2024+) writer.
///
/// `MPPWriter` converts standard Microsoft Project MSPDI XML (`http://schemas.microsoft.com/project`)
/// or programmatic `MPPProject` models into native `[MS-CFB]` `.mpp` files readable by Microsoft Project
/// desktop and third-party `.mpp` readers (MPXJ, ProjectLibre, Smartsheet, Primavera, etc.) without
/// requiring Microsoft Project to be installed.
public enum MPPWriter {
    /// Converts MSPDI XML `Data` into native binary `.mpp` `Data`.
    public static func convert(xmlData: Data, options: MPPOptions = MPPOptions()) throws -> Data {
        let project = try MSPDIParser.parse(data: xmlData)
        return try MPP14Serializer.serialize(project: project, options: options)
    }

    /// Converts an MSPDI XML `String` into native binary `.mpp` `Data`.
    public static func convert(xmlString: String, options: MPPOptions = MPPOptions()) throws -> Data {
        let project = try MSPDIParser.parse(string: xmlString)
        return try MPP14Serializer.serialize(project: project, options: options)
    }

    #if !os(WASI)
    /// Reads an MSPDI `.xml` file from `xmlURL` and writes a native binary `.mpp` file to `outputURL`.
    public static func convert(xmlURL: URL, to outputURL: URL, options: MPPOptions = MPPOptions()) throws {
        let xmlData: Data
        do {
            xmlData = try Data(contentsOf: xmlURL)
        } catch {
            throw MPPWriterError.ioError("Failed to read XML from \(xmlURL.path): \(error)")
        }
        let mppData = try convert(xmlData: xmlData, options: options)
        do {
            try mppData.write(to: outputURL, options: .atomic)
        } catch {
            throw MPPWriterError.ioError("Failed to write MPP to \(outputURL.path): \(error)")
        }
    }
    #endif

    /// Serializes an in-memory `MPPProject` model into native binary `.mpp` `Data`.
    public static func write(project: MPPProject, options: MPPOptions = MPPOptions()) throws -> Data {
        try MPP14Serializer.serialize(project: project, options: options)
    }

    #if !os(WASI)
    /// Serializes an in-memory `MPPProject` model and writes it to `outputURL`.
    public static func write(project: MPPProject, to outputURL: URL, options: MPPOptions = MPPOptions()) throws {
        let mppData = try MPP14Serializer.serialize(project: project, options: options)
        do {
            try mppData.write(to: outputURL, options: .atomic)
        } catch {
            throw MPPWriterError.ioError("Failed to write MPP to \(outputURL.path): \(error)")
        }
    }
    #endif

    /// Reads a native binary `.mpp` (MPP14 / Project 2010–2024+) file directly in Swift and emits MSPDI XML
    /// (including `<!--mppweb-src:...-->` formatting, column widths, and native Timeline metadata).
    public static func readToMSPDIXML(mppData: Data) throws -> String {
        try MPP14Reader.convertToMSPDIXML(mppData: mppData)
    }
}
