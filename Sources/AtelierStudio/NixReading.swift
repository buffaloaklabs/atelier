import AtelierCore
import Foundation

/// A Nix Color Sensor's reading as its app shares it (decision 859): an image of the color with two lines at its lower
/// left, the hex and the L*a*b* ("#ece9df", "92.23, -0.10, 4.88"), or the same values as text. The L*a*b* is under
/// D50 with the 2° observer unless the text says D65, as the app's default setting is.
public struct NixReading: Sendable, Equatable {
    public enum Illuminant: Sendable, Equatable {
        case d50, d65
    }

    /// `#RRGGBB` in capitals.
    public var hex: String?
    /// The L*a*b* as read, under `illuminant`.
    public var lab: LabColor?
    public var illuminant: Illuminant

    public init(hex: String? = nil, lab: LabColor? = nil, illuminant: Illuminant = .d50) {
        self.hex = hex
        self.lab = lab
        self.illuminant = illuminant
    }

    /// The reading's L*a*b* under D65, the frame `LabColor` holds: adapted by Bradford when read under D50.
    public var labD65: LabColor? {
        guard let lab else { return nil }
        return illuminant == .d50 ? lab.adaptedFromD50 : lab
    }
}

/// Why a Nix reading gave no color.
public enum NixReadingError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The text holds no hex and no L*a*b*.
    case noColor
    /// The L*a*b* is written with commas as decimal points.
    case commaDecimal
    /// The file or the pasted data is not an image.
    case notAnImage

    public var description: String {
        switch self {
        case .noColor: "No Nix reading was found: no hex like #ECE9DF and no L*a*b* like 92.23, -0.10, 4.88."
        case .commaDecimal:
            "The L*a*b* uses a comma as the decimal point. Write it with periods, like 92.23, -0.10, 4.88."
        case .notAnImage: "That is not an image Drawing Room can read."
        }
    }
}

/// Reads a Nix reading from lines of text, recognized in its shared image or pasted (decision 859): the hex with or
/// without `#`, labeled "Hex" or not, and the L*a*b* as three numbers separated by commas or spaces, labeled "Lab",
/// "CIELAB", "L*a*b*" or each "L*", "a*" and "b*", on one line or three. `.` is the decimal point whatever the Mac's
/// region; U+2212 and an en dash are read as minus signs, and Cyrillic letters that look like hex digits as those. Lines of other color spaces (RGB, CMYK, HSL, LCh, XYZ) and
/// of LRV are passed over, as are the logo's words, which hold no number. An illuminant written with the L*a*b*
/// ("D50", "2°") is not a number of it; "D65" anywhere makes the reading D65's.
public enum NixScanReader {
    public static func read(_ lines: [String]) -> Result<NixReading, NixReadingError> {
        var reading = NixReading()
        var split: [Character: Double] = [:]
        var sawCommaDecimal = false
        let cleaned = lines.map { line in
            String(line.map { lookalikes[$0] ?? $0 }).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let text = cleaned.joined(separator: "\n")
        if matches(#"(?i)\bD65\b"#, in: text), !matches(#"(?i)\bD50\b"#, in: text) { reading.illuminant = .d65 }
        for line in cleaned where !line.isEmpty {
            if matches(#"(?i)^(s?rgb|cmyk|hs[lvb]|l\*?c\*?h\*?|xyz|lrv)(?![a-z])"#, in: line) { continue }
            var rest = line
            if let found = hex(in: line) {
                if reading.hex == nil { reading.hex = "#" + found.digits.uppercased() }
                rest = found.remainder
            }
            switch lab(in: rest) {
            case .triple(let color): if reading.lab == nil { reading.lab = color }
            case .single(let channel, let value): if split[channel] == nil { split[channel] = value }
            case .commaDecimal: sawCommaDecimal = true
            case .none: break
            }
        }
        if reading.lab == nil, let l = split["l"], let a = split["a"], let b = split["b"], (0...100).contains(l) {
            reading.lab = LabColor(l: l, a: a, b: b)
        }
        if sawCommaDecimal && reading.lab == nil { return .failure(.commaDecimal) }
        guard reading.hex != nil || reading.lab != nil else { return .failure(.noColor) }
        return .success(reading)
    }

    /// Characters text recognition gives for others that look alike: minus signs, and Cyrillic letters Vision
    /// returns for Latin ones even when asked for English ("#есe9df" for "#ece9df").
    private static let lookalikes: [Character: Character] = [
        "\u{2212}": "-", "\u{2013}": "-", "\u{0430}": "a", "\u{0441}": "c", "\u{0435}": "e", "\u{0410}": "A",
        "\u{0412}": "B", "\u{0421}": "C", "\u{0415}": "E", "\u{0501}": "d",
    ]

    // MARK: Hex

    /// Six hex digits in `line`: after `#` anywhere, after a "Hex" label, or alone on the line with a digit among
    /// them (so a word such as "facade" is not one); with the line left once they and their label are taken out.
    private static func hex(in line: String) -> (digits: String, remainder: String)? {
        let patterns = [
            #"(?i)\bhex(?:\s*code)?\s*[:=]?\s*#?([0-9a-f]{6})(?![0-9a-z])"#,
            #"(?i)(?<![0-9a-z])#([0-9a-f]{6})(?![0-9a-z])"#,
            #"(?i)^([0-9a-f]*[0-9][0-9a-f]*)$"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                let whole = Range(match.range, in: line), let group = Range(match.range(at: 1), in: line),
                line[group].count == 6
            else { continue }
            var remainder = line
            remainder.replaceSubrange(whole, with: " ")
            return (String(line[group]), remainder)
        }
        return nil
    }

    // MARK: L*a*b*

    private enum LabFound {
        case triple(LabColor)
        case single(Character, Double)
        case commaDecimal
    }

    private static let number = #"[-+]?\d+(?:\.\d+)?"#

    /// The L*a*b* on a line: three numbers, labeled or not, the first from 0 to 100; or one channel labeled alone
    /// ("a*: -0.10"); or a line that would be one written with decimal commas. A line with anything but labels,
    /// numbers, an illuminant and separators is none.
    private static func lab(in line: String) -> LabFound? {
        // One channel alone: "L*: 92.23", "a* -0.10", "b = 4.88".
        if let regex = try? NSRegularExpression(pattern: #"(?i)^([lab])\*?\s*[:=]?\s*("# + number + #")$"#),
            let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
            let channel = Range(match.range(at: 1), in: line), let value = Range(match.range(at: 2), in: line),
            let parsed = Double(line[value]), parsed.isFinite
        {
            return .single(Character(line[channel].lowercased()), parsed)
        }
        // Labels and an illuminant out: "CIELAB", "L*a*b*", "Lab", "L*", "a", "D50", "2°", "(D50/2°)".
        var rest = line
        for pattern in [
            #"(?i)\bD(50|65)\b"#, #"\d+(\.\d+)?\s*°"#, #"(?i)\b(cie\s*)?l\*?a\*?b\*?(?![a-z])"#,
            #"(?i)(?<![a-z])[lab]\*?(?![a-z0-9])"#, #"(?i)\b(values?|reading|color)\b"#,
        ] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            rest = regex.stringByReplacingMatches(
                in: rest, range: NSRange(rest.startIndex..., in: rest), withTemplate: " ")
        }
        guard rest.allSatisfy({ $0.isNumber || " \t,;:=/()+-.".contains($0) }), rest.contains(where: \.isNumber),
            let regex = try? NSRegularExpression(pattern: number)
        else { return nil }
        let values = regex.matches(in: rest, range: NSRange(rest.startIndex..., in: rest))
            .compactMap { Range($0.range, in: rest).flatMap { Double(rest[$0]) } }
        // A date or a time is not one: a* and b* stay within ±200.
        if values.count == 3, values.allSatisfy(\.isFinite), (0...100).contains(values[0]),
            abs(values[1]) <= 200, abs(values[2]) <= 200
        {
            return .triple(LabColor(l: values[0], a: values[1], b: values[2]))
        }
        // "92,23, -0,10, 4,88" reads as six numbers: a decimal comma, a digit on each side.
        if values.count > 3, matches(#"\d,\d"#, in: rest) { return .commaDecimal }
        return nil
    }

    private static func matches(_ pattern: String, in text: String) -> Bool {
        (try? NSRegularExpression(pattern: pattern))?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
            != nil
    }
}

/// What a Nix reading's image gave (decision 859): the reading its text holds, else its swatch's color as `RRGGBB`,
/// else why neither.
public enum NixScan: Sendable, Equatable {
    case reading(NixReading)
    case swatch(hex: String)
    case failure(NixReadingError)
}

/// Reads the lines of text in an image: Vision's text recognition in the app (`AtelierListing`'s
/// `VisionScanTextReader`), a stand-in in tests and scripted launches (decision 859).
public protocol ScanTextReading: Sendable {
    /// The lines recognized, top to bottom; `nil` when the source is not an image.
    func lines(in source: SurfaceImageSource) async -> [String]?
}

/// A reader that returns the lines it was given, whatever the image: for tests and `--nix-reading`.
public struct StandInScanTextReader: ScanTextReading {
    public let recognized: [String]?

    public init(lines: [String]?) {
        recognized = lines
    }

    public func lines(in source: SurfaceImageSource) async -> [String]? { recognized }
}

extension FinishForm {
    /// The form filled from a Nix reading (decision 859). With an L*a*b*, the color is entered as L*a*b*, carried
    /// from D50 to D65 when the reading is D50's and kept to a hundredth, with the reading's hex beside it; the
    /// measured L*a*b* is truer than the hex, a rounded rendering of it. With a hex alone, the color is entered as hex,
    /// and the L*a*b* fields hold its conversion. The kind and the name are kept, and the LRV is computed from the
    /// color as a paint page's is (decision 838).
    public func importing(_ reading: NixReading) -> PaintImport {
        var form = self
        var notes: [String] = []
        let color: LabColor
        if let lab = reading.labD65 {
            color = Self.hundredths(lab)
            form.entry = .lab
            if let hex = reading.hex { form.hex = hex }
            if reading.illuminant == .d50 { notes.append(NixReadingText.adapted) }
        } else if let hex = reading.hex, let parsed = LabColor(srgbHex: hex) {
            color = Self.hundredths(parsed)
            form.entry = .hex
            form.hex = hex
            notes.append(NixReadingText.hexOnly)
        } else {
            return PaintImport(form: self, notes: [], offeredLRV: nil)
        }
        form.l = Self.text(color.l)
        form.a = Self.text(color.a)
        form.b = Self.text(color.b)
        let offered = form.takeLRV(from: color, notes: &notes)
        return PaintImport(form: form, notes: notes, offeredLRV: offered)
    }

    /// The form filled from what a Nix reading's image gave; `nil` for a failure.
    public func importing(_ scan: NixScan) -> PaintImport? {
        switch scan {
        case .reading(let reading): importing(reading)
        case .swatch(let hex): importingSwatch(hex: hex)
        case .failure: nil
        }
    }

    /// The form filled from a Nix image's swatch when its text could not be read (decision 859): `hex`, the swatch's
    /// median color, entered as hex, approximate.
    public func importingSwatch(hex: String) -> PaintImport? {
        guard let parsed = LabColor(srgbHex: hex) else { return nil }
        var form = self
        let color = Self.hundredths(parsed)
        form.entry = .hex
        form.hex = hex.hasPrefix("#") ? hex.uppercased() : "#" + hex.uppercased()
        form.l = Self.text(color.l)
        form.a = Self.text(color.a)
        form.b = Self.text(color.b)
        var notes = [NixReadingText.swatchSampled]
        let offered = form.takeLRV(from: color, notes: &notes)
        return PaintImport(form: form, notes: notes, offeredLRV: offered)
    }

    static func hundredths(_ color: LabColor) -> LabColor {
        func round(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        return LabColor(l: round(color.l), a: round(color.a), b: round(color.b))
    }

    /// Sets the LRV computed from `color`, `100 × Y` rounded, unless one typed differs, which is kept and the
    /// computed one given back to offer (decision 838); the note says which.
    mutating func takeLRV(from color: LabColor, notes: inout [String]) -> String? {
        let exact = color.relativeLuminance * 100
        let computed = Self.text(exact.rounded())
        let typed = lrv.trimmingCharacters(in: .whitespaces)
        // Compared as numbers: "16.0" or "16" typed is the computed 16.
        if typed.isEmpty || Double(typed) == exact.rounded() {
            lrv = computed
            notes.append("LRV \(computed) is computed from the color.")
            return nil
        }
        notes.append("Your LRV \(typed) is kept; the color gives \(computed).")
        return computed
    }
}

/// The words a Nix reading's import shows (decision 859).
public enum NixReadingText {
    public static let adapted = "Nix's L*a*b* is under D50; adapted to D65."
    public static let hexOnly = "No L*a*b* was found, so the color is the reading's hex, a rounded rendering of it."
    public static let swatchSampled =
        "The reading's text could not be read, so the color is sampled from the image's swatch: approximate."
}
