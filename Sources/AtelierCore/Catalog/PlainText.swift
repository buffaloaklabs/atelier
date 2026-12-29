/// Text from outside, such as a feed's product name, made safe to print (decision 1980). A terminal obeys control
/// characters: one line can erase or rewrite another.
public enum PlainText {
    /// `text` on one line: each run of control characters and line breaks, with the spaces around it, becomes one space,
    /// and none stays at either end. Text that holds none is returned as it is.
    public static func oneLine(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isControl) else { return text }
        var kept = String.UnicodeScalarView()
        var afterControl = false
        for scalar in text.unicodeScalars {
            if isControl(scalar) {
                while let last = kept.last, last.properties.isWhitespace { kept.removeLast() }
                afterControl = true
            } else if !(afterControl && scalar.properties.isWhitespace) {
                if afterControl, !kept.isEmpty { kept.append(" ") }
                afterControl = false
                kept.append(scalar)
            }
        }
        return String(kept)
    }

    /// `text` as a terminal may be given it: every control character but a line feed and a tab becomes a space.
    public static func forTerminal(_ text: String) -> String {
        func isObeyed(_ scalar: Unicode.Scalar) -> Bool {
            scalar.properties.generalCategory == .control && scalar != "\n" && scalar != "\t"
        }
        guard text.unicodeScalars.contains(where: isObeyed) else { return text }
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars { kept.append(isObeyed(scalar) ? " " : scalar) }
        return String(kept)
    }

    /// A C0 or C1 control character or DEL, or Unicode's line or paragraph separator.
    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: true
        default: false
        }
    }
}
