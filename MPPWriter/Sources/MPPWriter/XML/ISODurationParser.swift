#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Parses XSD / ISO-8601 duration strings (e.g. `"PT40H0M0S"`, `"P5D"`, `"-PT8H30M"`) into total minutes.
public enum ISODurationParser {
    public static func parseMinutes(_ raw: String) -> Double? {
        let trimmed = raw.mppTrimmed
        guard !trimmed.isEmpty else { return nil }

        var idx = trimmed.startIndex
        var sign = 1.0
        if trimmed[idx] == "-" {
            sign = -1.0
            idx = trimmed.index(after: idx)
        } else if trimmed[idx] == "+" {
            idx = trimmed.index(after: idx)
        }

        guard idx < trimmed.endIndex, trimmed[idx] == "P" || trimmed[idx] == "p" else {
            return nil
        }
        idx = trimmed.index(after: idx)

        var inTime = false
        var years = 0.0, months = 0.0, weeks = 0.0, days = 0.0
        var hours = 0.0, minutes = 0.0, seconds = 0.0
        var matchedAny = false

        while idx < trimmed.endIndex {
            let ch = trimmed[idx]
            if ch == "T" || ch == "t" {
                inTime = true
                idx = trimmed.index(after: idx)
                continue
            }

            let numStart = idx
            while idx < trimmed.endIndex && (trimmed[idx].isNumber || trimmed[idx] == "." || trimmed[idx] == ",") {
                idx = trimmed.index(after: idx)
            }
            guard numStart < idx, idx < trimmed.endIndex else {
                return nil
            }
            let numStr = String(trimmed[numStart..<idx]).mppReplacing(",", with: ".")
            guard let val = Double(numStr) else {
                return nil
            }
            let unit = trimmed[idx]
            idx = trimmed.index(after: idx)
            matchedAny = true

            if !inTime {
                switch unit {
                case "Y", "y": years += val
                case "M", "m": months += val
                case "W", "w": weeks += val
                case "D", "d": days += val
                default: return nil
                }
            } else {
                switch unit {
                case "H", "h": hours += val
                case "M", "m": minutes += val
                case "S", "s": seconds += val
                default: return nil
                }
            }
        }

        guard matchedAny else { return nil }
        let totalHours = (((years * 365.0) + (months * 30.0) + (weeks * 7.0) + days) * 24.0) + hours
        let totalMinutes = (totalHours * 60.0) + minutes + (seconds / 60.0)
        return sign * totalMinutes
    }
}
