#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Pure-Swift streaming SAX XML parser with zero `FoundationXML` / `libxml2` dependency.
///
/// Designed for cross-platform parity across macOS, Windows, Linux, and WebAssembly (`wasm32-unknown-wasip1`).
/// Scans UTF-8 bytes directly in O(n) time, decoding entities, CDATA, comments, attributes,
/// and enforcing strict tag-nesting validation.
internal enum MiniXMLParser {
    struct ParseError: Error {
        let line: Int
        let column: Int
        let message: String
    }

    static func parse(
        data: Data,
        onStartElement: (_ name: String, _ attributes: [String: String]) throws -> Void,
        onCharacters: (_ text: String) throws -> Void,
        onEndElement: (_ name: String) throws -> Void
    ) throws {
        let bytes = [UInt8](data)
        var i = 0
        let n = bytes.count

        // Strip UTF-8 BOM if present
        if n >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
            i = 3
        }

        var line = 1
        var col = 1
        var stack: [String] = []
        var sawRoot = false

        @inline(__always)
        func advance() -> UInt8 {
            let b = bytes[i]
            i += 1
            if b == 0x0A { line += 1; col = 1 } else { col += 1 }
            return b
        }

        @inline(__always)
        func isSpace(_ b: UInt8) -> Bool {
            b == 0x20 || b == 0x09 || b == 0x0D || b == 0x0A
        }

        @inline(__always)
        func isNameStop(_ b: UInt8) -> Bool {
            isSpace(b) || b == 0x3E /* > */ || b == 0x2F /* / */ || b == 0x3D /* = */
        }

        func skipSpaces() {
            while i < n && isSpace(bytes[i]) { _ = advance() }
        }

        func readName() -> String {
            let start = i
            while i < n && !isNameStop(bytes[i]) { _ = advance() }
            return String(decoding: bytes[start..<i], as: UTF8.self)
        }

        func decodeEntities(_ slice: ArraySlice<UInt8>) -> String {
            // Fast path: no '&' and no '\r'
            var needsWork = false
            for b in slice {
                if b == 0x26 /* & */ || b == 0x0D /* \r */ {
                    needsWork = true
                    break
                }
            }
            if !needsWork {
                return String(decoding: slice, as: UTF8.self)
            }

            var out: [UInt8] = []
            out.reserveCapacity(slice.count)
            var idx = slice.startIndex
            let end = slice.endIndex
            while idx < end {
                let b = slice[idx]
                if b == 0x0D {
                    // XML 1.0 line-ending normalization: \r\n or standalone \r -> \n
                    out.append(0x0A)
                    idx += 1
                    if idx < end && slice[idx] == 0x0A { idx += 1 }
                    continue
                }
                if b == 0x26 /* & */ {
                    var semi = idx + 1
                    let limit = min(end, idx + 16)
                    while semi < limit && slice[semi] != 0x3B /* ; */ { semi += 1 }
                    if semi < limit && slice[semi] == 0x3B {
                        let entity = String(decoding: slice[(idx + 1)..<semi], as: UTF8.self)
                        if let decoded = resolveEntity(entity) {
                            out.append(contentsOf: decoded.utf8)
                            idx = semi + 1
                            continue
                        }
                    }
                }
                out.append(b)
                idx += 1
            }
            return String(decoding: out, as: UTF8.self)
        }

        func resolveEntity(_ e: String) -> String? {
            switch e {
            case "amp": return "&"
            case "lt": return "<"
            case "gt": return ">"
            case "quot": return "\""
            case "apos": return "'"
            default:
                if e.hasPrefix("#x") || e.hasPrefix("#X") {
                    if let cp = UInt32(e.dropFirst(2), radix: 16), let scalar = UnicodeScalar(cp) {
                        return String(scalar)
                    }
                } else if e.hasPrefix("#") {
                    if let cp = UInt32(e.dropFirst(1), radix: 10), let scalar = UnicodeScalar(cp) {
                        return String(scalar)
                    }
                }
                return nil
            }
        }

        func startsWithASCII(_ lit: [UInt8]) -> Bool {
            guard i + lit.count <= n else { return false }
            for k in 0..<lit.count {
                if bytes[i + k] != lit[k] { return false }
            }
            return true
        }

        while i < n {
            if bytes[i] != 0x3C /* < */ {
                let textStart = i
                while i < n && bytes[i] != 0x3C { _ = advance() }
                if !stack.isEmpty && i > textStart {
                    try onCharacters(decodeEntities(bytes[textStart..<i]))
                }
                continue
            }

            // At '<'
            let tagLine = line
            let tagCol = col

            // Comment: <!-- ... -->
            if startsWithASCII([0x3C, 0x21, 0x2D, 0x2D]) {
                for _ in 0..<4 { _ = advance() }
                var closed = false
                while i + 2 < n {
                    if bytes[i] == 0x2D && bytes[i + 1] == 0x2D && bytes[i + 2] == 0x3E {
                        _ = advance(); _ = advance(); _ = advance()
                        closed = true
                        break
                    }
                    _ = advance()
                }
                if !closed {
                    throw ParseError(line: tagLine, column: tagCol, message: "Unclosed XML comment")
                }
                continue
            }

            // CDATA: <![CDATA[ ... ]]>
            if startsWithASCII([0x3C, 0x21, 0x5B, 0x43, 0x44, 0x41, 0x54, 0x41, 0x5B]) {
                for _ in 0..<9 { _ = advance() }
                let cdataStart = i
                var closed = false
                while i + 2 < n {
                    if bytes[i] == 0x5D && bytes[i + 1] == 0x5D && bytes[i + 2] == 0x3E {
                        let text = String(decoding: bytes[cdataStart..<i], as: UTF8.self)
                        _ = advance(); _ = advance(); _ = advance()
                        if !stack.isEmpty { try onCharacters(text) }
                        closed = true
                        break
                    }
                    _ = advance()
                }
                if !closed {
                    throw ParseError(line: tagLine, column: tagCol, message: "Unclosed CDATA section")
                }
                continue
            }

            // Processing instruction / XML declaration: <? ... ?>
            if i + 1 < n && bytes[i + 1] == 0x3F /* ? */ {
                _ = advance(); _ = advance()
                var closed = false
                while i + 1 < n {
                    if bytes[i] == 0x3F && bytes[i + 1] == 0x3E {
                        _ = advance(); _ = advance()
                        closed = true
                        break
                    }
                    _ = advance()
                }
                if !closed {
                    throw ParseError(line: tagLine, column: tagCol, message: "Unclosed processing instruction")
                }
                continue
            }

            // DOCTYPE / declaration: <! ... >
            if i + 1 < n && bytes[i + 1] == 0x21 /* ! */ {
                _ = advance(); _ = advance()
                var depth = 1
                while i < n && depth > 0 {
                    let b = advance()
                    if b == 0x3C { depth += 1 }
                    else if b == 0x3E { depth -= 1 }
                }
                if depth != 0 {
                    throw ParseError(line: tagLine, column: tagCol, message: "Unclosed declaration")
                }
                continue
            }

            // Closing tag: </Name>
            if i + 1 < n && bytes[i + 1] == 0x2F /* / */ {
                _ = advance(); _ = advance()
                skipSpaces()
                let name = readName()
                skipSpaces()
                guard i < n && bytes[i] == 0x3E /* > */ else {
                    throw ParseError(line: tagLine, column: tagCol, message: "Malformed closing tag </\(name)>")
                }
                _ = advance()
                guard let expected = stack.popLast(), expected == name else {
                    throw ParseError(line: tagLine, column: tagCol, message: "Mismatched closing tag </\(name)>")
                }
                try onEndElement(name)
                continue
            }

            // Start tag: <Name attr="val" ...> or <Name ... />
            _ = advance() // consume '<'
            let name = readName()
            guard !name.isEmpty else {
                throw ParseError(line: tagLine, column: tagCol, message: "Expected element name after '<'")
            }

            var attrs: [String: String] = [:]
            var selfClosing = false
            while true {
                skipSpaces()
                guard i < n else {
                    throw ParseError(line: tagLine, column: tagCol, message: "Unclosed start tag <\(name)>")
                }
                if bytes[i] == 0x3E /* > */ {
                    _ = advance()
                    break
                }
                if bytes[i] == 0x2F /* / */ {
                    _ = advance()
                    guard i < n && bytes[i] == 0x3E else {
                        throw ParseError(line: tagLine, column: tagCol, message: "Expected '>' after '/' in <\(name)/>")
                    }
                    _ = advance()
                    selfClosing = true
                    break
                }
                let attrName = readName()
                guard !attrName.isEmpty else {
                    throw ParseError(line: line, column: col, message: "Invalid attribute in <\(name)>")
                }
                skipSpaces()
                guard i < n && bytes[i] == 0x3D /* = */ else {
                    throw ParseError(line: line, column: col, message: "Expected '=' after attribute '\(attrName)'")
                }
                _ = advance()
                skipSpaces()
                guard i < n && (bytes[i] == 0x22 /* " */ || bytes[i] == 0x27 /* ' */) else {
                    throw ParseError(line: line, column: col, message: "Expected quoted value for attribute '\(attrName)'")
                }
                let quote = advance()
                let valStart = i
                while i < n && bytes[i] != quote { _ = advance() }
                guard i < n && bytes[i] == quote else {
                    throw ParseError(line: line, column: col, message: "Unclosed attribute value for '\(attrName)'")
                }
                let attrVal = decodeEntities(bytes[valStart..<i])
                _ = advance() // consume closing quote
                attrs[attrName] = attrVal
            }

            sawRoot = true
            try onStartElement(name, attrs)
            if selfClosing {
                try onEndElement(name)
            } else {
                stack.append(name)
            }
        }

        if !stack.isEmpty {
            throw ParseError(line: line, column: col, message: "Unclosed XML element(s): \(stack.joined(separator: ", "))")
        }
        if !sawRoot {
            throw ParseError(line: 1, column: 1, message: "No XML root element found")
        }
    }
}
