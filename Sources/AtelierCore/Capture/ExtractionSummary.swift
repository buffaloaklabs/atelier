import Foundation

/// What an extraction produced, in the words and units the owner checks against a tape: every wall's length, the
/// perimeter, the floor area, the ceiling height and every opening, in feet and inches with meters in parentheses.
///
/// `atelier capture extract` prints these lines, and the capture apps show them in their extraction check.
public enum ExtractionSummary {
    /// A length as `14′ 0½″ (4.280 m)`.
    public static func length(_ meters: Double) -> String {
        "\(Length.feetAndInches(meters)) (\(String(format: "%.3f m", meters)))"
    }

    /// An area as `224.0 sq ft (20.81 m²)`.
    public static func area(_ squareMeters: Double) -> String {
        let squareFeet = squareMeters / (Length.metersPerFoot * Length.metersPerFoot)
        return String(format: "%.1f sq ft (%.2f m²)", squareFeet, squareMeters)
    }

    /// The room's walls, perimeter, floor area, ceiling and openings, and where the floor height came from.
    public static func lines(_ extracted: ExtractedRoom) -> [String] {
        let room = extracted.room
        var lines = ["Walls, in order counterclockwise as seen from above:"]
        lines += room.walls.map { "  \($0.id): \(length($0.length))" }
        let perimeter = room.walls.map(\.length).reduce(0, +)
        lines.append(
            "Perimeter \(length(perimeter)), floor area \(area(room.outlinePolygon.area)), ceiling "
                + "\(length(room.ceilingHeight)).")
        if room.openings.isEmpty {
            lines.append("Openings: none.")
        } else {
            lines.append("Openings (offset from the wall's start to the opening's near edge):")
            lines += room.openings.map { opening in
                "  \(opening.id): \(kindName(opening.kind)) on \(opening.wallID), offset \(length(opening.offset)), "
                    + "width \(length(opening.width))"
            }
        }
        if let floorSource = extracted.log.floorSource {
            lines.append("Floor height from \(floorSource).")
        }
        return lines
    }

    private static func kindName(_ kind: Opening.Kind) -> String {
        switch kind {
        case .door: "door"
        case .window: "window"
        case .passage: "passage"
        case .closetDoor: "closet door"
        }
    }
}
