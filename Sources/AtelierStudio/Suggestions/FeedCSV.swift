import Foundation

/// Comma-separated values as RFC 4180 writes them: fields quoted with `"`, a quote inside doubled, commas and line
/// breaks allowed inside quotes, rows ended by LF or CRLF.
public enum FeedCSV {
    public struct Row: Sendable, Equatable {
        /// The line the row starts on, from 1.
        public var line: Int
        public var fields: [String]
    }

    public enum Problem: Error, Equatable {
        /// A quote opened on `line` is never closed; the rows before it are kept.
        case unterminatedQuote(line: Int)
    }

    /// The rows of `text`, a blank line skipped; an unclosed quote ends the reading with the rows before it. Fields are
    /// separated by `delimiter`, a comma by default and a tab for a TSV feed; it may not be a quote or a line break.
    public static func rows(_ text: String, delimiter: Unicode.Scalar = ",") -> (rows: [Row], problem: Problem?) {
        var rows: [Row] = []
        var fields: [String] = []
        var field = ""
        var quoted = false
        var line = 1
        var rowLine = 1
        var fieldStarted = false
        var iterator = Array(text.unicodeScalars)[...]
        func endRow() {
            fields.append(field)
            if !(fields.count == 1 && fields[0].isEmpty && !fieldStarted) {
                rows.append(Row(line: rowLine, fields: fields))
            }
            fields = []
            field = ""
            fieldStarted = false
        }
        while let scalar = iterator.popFirst() {
            if quoted {
                if scalar == "\"" {
                    if iterator.first == "\"" {
                        iterator.removeFirst()
                        field.unicodeScalars.append("\"")
                    } else {
                        quoted = false
                    }
                } else {
                    if scalar == "\n" { line += 1 }
                    field.unicodeScalars.append(scalar)
                }
                continue
            }
            switch scalar {
            case "\"":
                quoted = true
                fieldStarted = true
            case delimiter:
                fields.append(field)
                field = ""
                fieldStarted = true
            case "\r":
                if iterator.first == "\n" { continue }
                endRow()
                line += 1
                rowLine = line
            case "\n":
                endRow()
                line += 1
                rowLine = line
            default:
                field.unicodeScalars.append(scalar)
                fieldStarted = true
            }
        }
        if quoted { return (rows, .unterminatedQuote(line: rowLine)) }
        if fieldStarted || !field.isEmpty || !fields.isEmpty { endRow() }
        return (rows, nil)
    }
}
