#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
#if canImport(WASILibc)
import WASILibc
#elseif canImport(ucrt)
import ucrt
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import MPPWriter

private func writeStderr(_ message: String) {
    fputs(message, stderr)
    fflush(stderr)
}

private func readFileBytes(atPath path: String) throws -> Data {
    guard let fp = fopen(path, "rb") else {
        throw MPPWriterError.ioError("Unable to open file for reading: \(path)")
    }
    defer { fclose(fp) }
    var out = Data()
    var buf = [UInt8](repeating: 0, count: 65536)
    while true {
        let n = fread(&buf, 1, buf.count, fp)
        if n > 0 {
            out.append(contentsOf: buf[0..<n])
        }
        if n < buf.count {
            if ferror(fp) != 0 {
                throw MPPWriterError.ioError("Read error while reading \(path)")
            }
            break
        }
    }
    return out
}

private func writeFileBytes(_ data: Data, toPath path: String) throws {
    guard let fp = fopen(path, "wb") else {
        throw MPPWriterError.ioError("Unable to open file for writing: \(path)")
    }
    defer { fclose(fp) }
    if !data.isEmpty {
        let written: Int = data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return 0 }
            return fwrite(base, 1, data.count, fp)
        }
        if written != data.count {
            throw MPPWriterError.ioError("Short write while writing \(path)")
        }
    }
}

private func formatError(_ error: Error) -> String {
    if let err = error as? MPPWriterError, let desc = err.errorDescription {
        return desc
    }
    return String(describing: error)
}

private func printUsage() {
    let usage = """
    xml2mpp — Standalone Microsoft Project XML (MSPDI) to native binary .mpp converter

    USAGE:
      xml2mpp <input.xml> <output.mpp> [--template <template.mpp>] [--styles <formatting.json>] [--deterministic]
      xml2mpp --read <input.mpp> <output.xml>

    OPTIONS:
      -t, --template <path>   Preserve custom views, tables, bar styles, and macros from an existing .mpp (MPP14) file
      -s, --styles <path>     Apply native Microsoft Project formatting & Timeline settings from a JSON sidecar file
      --deterministic         Emit deterministic GUIDs for reproducible binary builds
      -h, --help              Show this help message
    """
    print(usage)
}

private func runCLI() -> Int32 {
    let args = Array(CommandLine.arguments.dropFirst())
    if args.isEmpty || args.contains("-h") || args.contains("--help") {
        printUsage()
        return args.isEmpty ? 1 : 0
    }

    if args.first == "--read", args.count == 3 {
        do {
            let mppData = try readFileBytes(atPath: args[1])
            let xml = try MPPWriter.readToMSPDIXML(mppData: mppData)
            try writeFileBytes(Data(xml.utf8), toPath: args[2])
            return 0
        } catch {
            writeStderr("Error: \(formatError(error))\n")
            return 1
        }
    }

    var positional: [String] = []
    var templatePath: String?
    var stylesPath: String?
    var deterministic = false

    var i = 0
    while i < args.count {
        let arg = args[i]
        switch arg {
        case "-t", "--template":
            guard i + 1 < args.count else {
                writeStderr("Error: Missing path after \(arg)\n")
                return 1
            }
            templatePath = args[i + 1]
            i += 2
        case "-s", "--styles":
            guard i + 1 < args.count else {
                writeStderr("Error: Missing path after \(arg)\n")
                return 1
            }
            stylesPath = args[i + 1]
            i += 2
        case "--deterministic":
            deterministic = true
            i += 1
        default:
            if arg.hasPrefix("-") {
                writeStderr("Error: Unknown option '\(arg)'\n")
                return 1
            }
            positional.append(arg)
            i += 1
        }
    }

    guard positional.count == 2 else {
        writeStderr("Error: Expected <input.xml> and <output.mpp> paths.\n\n")
        printUsage()
        return 1
    }

    let inputPath = positional[0]
    let outputPath = positional[1]

    do {
        var options = MPPOptions(deterministicGUIDs: deterministic)
        if let tPath = templatePath {
            options.templateMPPData = try readFileBytes(atPath: tPath)
        }
        if let sPath = stylesPath {
            let sData = try readFileBytes(atPath: sPath)
            options.formatting = try MPPFormatting.decodeJSON(sData)
        }

        let xmlData = try readFileBytes(atPath: inputPath)
        let project = try MSPDIParser.parse(data: xmlData)
        let mppData = try MPPWriter.write(project: project, options: options)
        try writeFileBytes(mppData, toPath: outputPath)

        let taskCount = project.tasks.filter { ($0.uid ?? 1) != 0 }.count
        let rscCount = project.resources.filter { ($0.uid ?? 1) != 0 }.count
        print("Wrote \(mppData.count) bytes to \(outputPath) (\(taskCount) tasks, \(rscCount) resources, \(project.assignments.count) assignments).")
        return 0
    } catch {
        writeStderr("Error: \(formatError(error))\n")
        return 1
    }
}

exit(runCLI())
