import AtelierCore
import Foundation

/// Words for VoiceOver, which reads the signs for feet and inches as "prime" (decisions 1513 and 1703).
public enum SpokenText {
    /// A room's size and how much stands in it: "12 feet by 15 feet 6 inches, 9 pieces of furniture". The size is the
    /// outline's from end to end each way.
    public static func summary(room: Room, layout: Layout) -> String {
        let box = room.outlinePolygon.boundingBox
        let size = "\(length(box.max.x - box.min.x)) by \(length(box.max.z - box.min.z))"
        let furniture =
            switch layout.items.count {
            case 0: "no furniture"
            case 1: "1 piece of furniture"
            case let count: "\(count) pieces of furniture"
            }
        return "\(size), \(furniture)"
    }

    /// `meters` to the nearest inch in words: "6 feet 1 inch".
    public static func length(_ meters: Double) -> String {
        let inches = Int((meters / Length.metersPerInch).rounded())
        return words(feet: inches / 12, inches: inches % 12, half: false)
    }

    /// `text` with each length written in signs, as `Length.feetAndInches` and `Length.inches` write it, put in words,
    /// and `×` as "by": "2′ 4″ × 0′ 5½″" becomes "2 feet 4 inches by 5 and a half inches".
    public static func lengths(in text: String) -> String {
        // Not `\d`, which takes "½" for a digit and left "5½" unread.
        text.replacing(#/(−?)(?:([0-9]+)′ )?([0-9]*)(½?)″/#) { match in
            let feet = match.output.2.flatMap { Int($0) } ?? 0
            let sign = match.output.1.isEmpty ? "" : "minus "
            return sign + words(feet: feet, inches: Int(match.output.3) ?? 0, half: !match.output.4.isEmpty)
        }
        .replacing(#/([0-9]+)′/#) { words(feet: Int($0.output.1) ?? 0, inches: 0, half: false) }
        .replacing(" × ", with: " by ")
    }

    private static func words(feet: Int, inches: Int, half: Bool) -> String {
        var parts: [String] = []
        if feet > 0 { parts.append("\(feet) \(feet == 1 ? "foot" : "feet")") }
        switch (inches, half) {
        case (0, true): parts.append("half an inch")
        case (_, true): parts.append("\(inches) and a half inches")
        case (0, false): if feet == 0 { parts.append("0 inches") }
        case (_, false): parts.append("\(inches) \(inches == 1 ? "inch" : "inches")")
        }
        return parts.joined(separator: " ")
    }
}
