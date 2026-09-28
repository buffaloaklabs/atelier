import Foundation

/// The one JSON encoding every contract file uses: sorted keys, pretty-printed, ISO 8601 dates.
///
/// Dates are written in UTC with milliseconds (`2026-09-21T14:13:20.123Z`) and read with or without fractional
/// seconds and with any UTC offset, so a date round trips losslessly to the millisecond.
public enum ContractCoding {
    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(ContractCoding.string(from: date))
        }
        return encoder
    }

    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = (try? withMilliseconds.parse(text)) ?? (try? wholeSeconds.parse(text)) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "'\(text)' is not an ISO 8601 date and time.")
        }
        return decoder
    }

    /// `date` in UTC with exactly three fractional digits, rounded to the nearest millisecond. (The format style
    /// truncates, which turns a stored `.123` into `.122`.)
    static func string(from date: Date) -> String {
        let milliseconds = (date.timeIntervalSince1970 * 1000).rounded()
        let seconds = (milliseconds / 1000).rounded(.down)
        let fraction = Int(milliseconds - seconds * 1000)
        let whole = Date(timeIntervalSince1970: seconds).formatted(wholeSeconds)
        return whole.dropLast() + String(format: ".%03dZ", fraction)
    }

    private static let withMilliseconds = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let wholeSeconds = Date.ISO8601FormatStyle()
}
