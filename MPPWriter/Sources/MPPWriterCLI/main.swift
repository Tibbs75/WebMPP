import Foundation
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

private func printUsage() {
    let usage = """
    xml2mpp — Standalone Microsoft Project XML (MSPDI) to native binary .mpp converter

    USAGE:
      xml2mpp <input.xml> <output.mpp> [--template <template.mpp>] [--styles <formatting.json>] [--deterministic]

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
            let mppData = try Data(contentsOf: URL(fileURLWithPath: args[1]))
            let xml = try MPPWriter.readToMSPDIXML(mppData: mppData)
            try Data(xml.utf8).write(to: URL(fileURLWithPath: args[2]))
            return 0
        } catch {
            writeStderr("Error: \(error.localizedDescription)\n")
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

    let inputURL = URL(fileURLWithPath: positional[0])
    let outputURL = URL(fileURLWithPath: positional[1])

    do {
        var options = MPPOptions(deterministicGUIDs: deterministic)
        if let tPath = templatePath {
            let tURL = URL(fileURLWithPath: tPath)
            options.templateMPPData = try Data(contentsOf: tURL)
        }
        if let sPath = stylesPath {
            let sURL = URL(fileURLWithPath: sPath)
            let sData = try Data(contentsOf: sURL)
            options.formatting = try MPPFormatting.decodeJSON(sData)
        }

        let xmlData = try Data(contentsOf: inputURL)
        let project = try MSPDIParser.parse(data: xmlData)
        let mppData = try MPPWriter.write(project: project, options: options)
        try mppData.write(to: outputURL)

        let taskCount = project.tasks.filter { ($0.uid ?? 1) != 0 }.count
        let rscCount = project.resources.filter { ($0.uid ?? 1) != 0 }.count
        print("Wrote \(mppData.count) bytes to \(outputURL.path) (\(taskCount) tasks, \(rscCount) resources, \(project.assignments.count) assignments).")
        return 0
    } catch {
        let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        writeStderr("Error: \(msg)\n")
        return 1
    }
}

exit(runCLI())
