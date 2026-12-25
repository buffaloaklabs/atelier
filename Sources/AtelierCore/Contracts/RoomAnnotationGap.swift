import Foundation

/// Something a person still has to supply before a room is ready to design in. Capture cannot tell a closet door from a
/// door, how a door moves, the room's type or which way in is the main one, and some of what it reports is inferred
/// rather than observed; these are asked of a person, never guessed.
///
/// A gap is not a validation problem: a room with gaps is valid and can be evaluated, and the rules treat a door
/// without a swing as they always have.
public enum RoomAnnotationGap: Equatable, Sendable, CustomStringConvertible {
    /// The room's type is `unspecified`.
    case roomTypeUnspecified
    /// The room has no door or passage a person walks through, so there is no way in.
    case noDoorOrPassage
    /// The room has more than one door or passage a person walks through and no `mainEntryID`; `candidateIDs` lists
    /// them in file order.
    case mainEntryUnchosen(candidateIDs: [String])
    /// A wall whose origin is `inferred`.
    case inferredWall(wallID: String)
    /// An opening whose origin is `inferred`.
    case inferredOpening(openingID: String)
    /// A door or closet door without a `swing`. This is also where a person says whether it is a closet door.
    case doorWithoutSwing(openingID: String)
    /// A fixed feature whose origin is `inferred`.
    case inferredFixedFeature(featureID: String)

    /// What to do, in plain language, for a person.
    public var description: String {
        switch self {
        case .roomTypeUnspecified:
            "Choose the room's type: living room, bedroom, home office, dining room or other."
        case .noDoorOrPassage:
            "The room has no door or passage. Add the way in."
        case .mainEntryUnchosen(let candidateIDs):
            "Choose the main entry, the way people mostly come in: \(Self.list(candidateIDs))."
        case .inferredWall(let wallID):
            "\(wallID) was inferred, not observed: nothing was seen along it. Check it against the room, then confirm "
                + "or correct it."
        case .inferredOpening(let openingID):
            "\(openingID) was inferred, not observed. Check its position and width with the tape, then confirm or "
                + "correct it."
        case .doorWithoutSwing(let openingID):
            "\(openingID): say whether it is a door or a closet door, and how it moves: hinged, sliding, pocket or "
                + "bifold, and for a hinged door which end its hinge is at and whether it opens into or out of the "
                + "room."
        case .inferredFixedFeature(let featureID):
            "\(featureID) was inferred, not observed. Check it against the room, then confirm or correct it."
        }
    }

    /// "a", "a or b", "a, b or c".
    private static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        let rest = items.dropLast()
        return rest.isEmpty ? last : "\(rest.joined(separator: ", ")) or \(last)"
    }
}

extension Room {
    /// What a person still has to supply before this room is ready to design in; a captured room is ready when the
    /// list is empty.
    ///
    /// The order is stable: the room's type, a missing way in, an unchosen main entry, then each inferred wall, then
    /// each opening in file order (inferred, then without a swing), then each inferred fixed feature, the
    /// room's before its closets'. Entries are
    /// the doors and passages a person walks through (`Opening.isWayIn`); closet doors, windows and pass-throughs are
    /// not (decision 631), and neither is a passage into a closet (`waysIn`, decision 1313).
    public var annotationGaps: [RoomAnnotationGap] {
        var gaps: [RoomAnnotationGap] = []
        if roomType == .unspecified {
            gaps.append(.roomTypeUnspecified)
        }
        let entries = waysIn()
        if entries.isEmpty {
            gaps.append(.noDoorOrPassage)
        } else if entries.count > 1 && mainEntryID == nil {
            gaps.append(.mainEntryUnchosen(candidateIDs: entries.map(\.id)))
        }
        for wall in walls where wall.origin == .inferred {
            gaps.append(.inferredWall(wallID: wall.id))
        }
        for opening in openings {
            if opening.origin == .inferred {
                gaps.append(.inferredOpening(openingID: opening.id))
            }
            if opening.isDoor && opening.swing == nil {
                gaps.append(.doorWithoutSwing(openingID: opening.id))
            }
        }
        for feature in allFixedFeatures where feature.origin == .inferred {
            gaps.append(.inferredFixedFeature(featureID: feature.id))
        }
        return gaps
    }
}
