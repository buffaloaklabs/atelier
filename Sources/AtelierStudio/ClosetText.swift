import AtelierCore
import Foundation

/// Every word about a room's closets that a person reads (decision 1322). Sizes are the plan label's own
/// (`Closet.sizeText(in:)`), along the door's wall by across it.
public enum ClosetText {
    /// The closet's name, else its ID: "Linen closet", "closet-1".
    public static func title(_ closet: Closet) -> String {
        closet.name ?? closet.id
    }

    /// "9′ 10″ × 6′ 6½″".
    public static func size(_ closet: Closet, in room: Room) -> String {
        closet.sizeText(in: room) ?? "Size unknown"
    }

    /// "9′ 10″ × 6′ 6½″ · through door-6, door-7".
    public static func detail(_ closet: Closet, in room: Room) -> String {
        "\(size(closet, in: room)) · through \(closet.openingIDs.joined(separator: ", "))"
    }

    /// A proposal under the found room it opens from: "Closet · 9′ 10″ × 6′ 6½″ · through door-6, door-7".
    public static func foundRow(_ proposal: ClosetProposal, in parent: Room) -> String {
        "Closet · \(detail(proposal.closet, in: parent))"
    }

    /// "Closet of Made-up Hall".
    public static func closetOf(_ parentName: String) -> String {
        "Closet of \(parentName)"
    }

    /// "Closet of Made-up Hall and Made-up Den", for a closet between rooms.
    public static func closetOf(_ parentNames: [String]) -> String {
        closetOf(RoomUpdateText.list(parentNames))
    }

    /// How many closets and their floor area together, in whole square feet: "2 · 77 sq ft".
    public static func summary(_ closets: [Closet]) -> String {
        let squareMeters = closets.map(\.area).reduce(0, +)
        let squareFeet = squareMeters / (Length.metersPerFoot * Length.metersPerFoot)
        return "\(closets.count) · \(Int(squareFeet.rounded())) sq ft"
    }

    /// The row of an opening into the closet: "Closet door, into closet-1", or "Passage, into closet-1" for one with no
    /// door.
    public static func doorDetail(_ closet: Closet, through kind: Opening.Kind = .closetDoor) -> String {
        "\(kind == .passage ? "Passage" : "Closet door"), into \(title(closet))"
    }

    /// Where an item stands: "In closet-1".
    public static func itemPlace(_ closet: Closet) -> String {
        "In \(title(closet))"
    }

    /// Why the closet cannot be removed: "closet-1 holds 2 items. Move them into the room before removing it."
    public static func holdsItems(_ closet: Closet, _ count: Int) -> String {
        count == 1
            ? "\(title(closet)) holds 1 item. Move it into the room before removing it."
            : "\(title(closet)) holds \(count) items. Move them into the room before removing it."
    }

    /// "Remove closet-1 from the room?"
    public static func removeQuestion(_ closet: Closet) -> String {
        "Remove \(title(closet)) from the room?"
    }

    public static let removeNote = "Its doors stay in the room. You can't undo this here, but you can attach it again."

    /// How many of a layout's items stand in a closet: "No items", "1 item", "2 items".
    public static func itemCount(_ count: Int) -> String {
        count == 0 ? "No items" : "\(count) item\(count == 1 ? "" : "s")"
    }

    /// Why a room was added or written without a closet of its own: "Closet was not attached: The room has no 'door-9'."
    public static func notAttached(_ name: String, reason: String) -> String {
        "\(name) was not attached: \(reason)"
    }

    /// Why a room update leaves the closet behind (decision 1324): "closet-1 was not carried: door-6 is no longer in the
    /// room.", and with `items` above 0, how many stood in it.
    public static func droppedInUpdate(_ closet: Closet, reason: String, items: Int) -> String {
        "\(title(closet)) was not carried: \(reason)."
            + (items > 0 ? " \(items) item\(items == 1 ? "" : "s") stood in it." : "")
    }

    /// The closets a room update keeps: "closets carried: closet-1 and Linen closet".
    static func carriedInUpdate(_ closets: [Closet]) -> String {
        "closets carried: \(RoomUpdateText.list(closets.map(title)))"
    }

    /// The checklist's row for a ceiling MagicPlan did not have, as the room's own ceiling's row says it.
    static func ceilingToMeasure(_ closet: Closet) -> String {
        "Ceiling \(Length.feetAndInches(closet.ceilingHeight)) is not the closet's own in MagicPlan; measure it"
    }

    public static let noWayInWarning =
        "With these closets attached the room has no door or passage left. Add the way in after adding the room."
    public static let separateRoomNote = "It will be a separate room, not part of another room's plan."
    /// What to do with a closet no room takes.
    static let unattachedAdvice = "Add it as a room."
    public static let unconnectedNote = "No door to another room was found. \(unattachedAdvice)"

    /// "Already attached to Made-up Hall as closet-1."
    public static func alreadyAttached(_ closetID: String, _ roomName: String) -> String {
        "Already attached to \(roomName) as \(closetID)."
    }

    // MARK: Built-ins (decision 1380)

    /// "Made-up Closet has 3 base cabinets and 1 built-in shelving in its plan. A closet can't hold built-ins, so they are
    /// not brought in." Counts every fixed object of the plan, placed or not; `nil` for none.
    public static func builtInsLeft(_ name: String, _ reading: FeatureReading) -> String? {
        let counts = FeatureProposalGroups.counts(of: reading.proposals.map(\.feature))
        guard !counts.isEmpty else { return nil }
        let kinds = counts.map { "\($0.count) \(FeatureProposalGroups.words(for: $0.kind, count: $0.count))" }
        let are = reading.proposals.count == 1 ? "it is" : "they are"
        return "\(name) has \(RoomUpdateText.list(kinds)) in its plan. A closet can't hold built-ins, so \(are) not "
            + "brought in."
    }

    /// The same for a closet whose plan cannot be read, as when iCloud has not brought it: "Made-up Closet's plan could
    /// not be read, so its built-ins could not be checked."
    static func builtInsNotChecked(_ name: String) -> String {
        "\(name)'s plan could not be read, so its built-ins could not be checked."
    }

    static func builtInCount(_ count: Int) -> String {
        "\(count) built-in\(count == 1 ? "" : "s")"
    }

    /// Before a house room with built-ins is attached: "A closet can't hold built-ins, so its 2 built-ins do not come
    /// along."
    public static func builtInsStayBehind(_ count: Int) -> String {
        "A closet can't hold built-ins, so its \(builtInCount(count)) \(count == 1 ? "does" : "do") not come along."
    }

    /// After: "Made-up Closet's 2 built-ins were not brought in, since a closet can't hold any. They stay in its package,
    /// in the Trash."
    static func builtInsStayed(_ name: String, _ count: Int, removed: Bool) -> String {
        "\(name)'s \(builtInCount(count)) \(count == 1 ? "was" : "were") not brought in, since a closet can't hold any. "
            + "\(count == 1 ? "It stays" : "They stay") in \(removed ? "its package, in the Trash" : "that room")."
    }

    // MARK: A room already in the house (decision 1323)

    /// "Attach Closet to a room as a closet?"
    public static func attachQuestion(_ name: String) -> String {
        "Attach \(name) to a room as a closet?"
    }

    /// "Also remove the room Closet".
    public static func alsoRemove(_ name: String) -> String {
        "Also remove the room \(name)"
    }

    /// What the room holds: "2 layouts, 5 items", then its built-ins, its own closets and how many of its layouts cannot
    /// be read, when any.
    public static func contents(_ contents: HouseClosetAttach.Contents) -> String {
        var parts = [
            "\(contents.layouts) layout\(contents.layouts == 1 ? "" : "s")",
            "\(contents.items) item\(contents.items == 1 ? "" : "s")",
        ]
        if contents.builtIns > 0 { parts.append(builtInCount(contents.builtIns)) }
        if contents.closets > 0 {
            parts.append("\(contents.closets) closet\(contents.closets == 1 ? "" : "s")")
        }
        if contents.unreadable > 0 { parts.append("\(contents.unreadable) that can't be read") }
        return parts.joined(separator: ", ")
    }

    /// Nothing was written, because the room or what it opens into is not as the sheet showed it.
    public static func attachIsStale(_ name: String) -> String {
        "“\(name)” or the rooms beside it changed while the sheet was open, so nothing was attached. "
            + "Choose Attach to a Room as a Closet… again."
    }

    public static func attachIsBlocked(_ name: String) -> String {
        "“\(name)” was not attached, because something else is open or under way in the window. Finish it, then "
            + "attach the room again."
    }

    public static func attachRoomIsGone(_ name: String) -> String {
        "“\(name)” is no longer in the house, so it was not attached."
    }

    public static let itemsStay = "Its furniture stays in that room's layouts. Place it in the closet by hand."
    public static let noAdjoiningRoom =
        "No room in the house adjoins this one through a door, so it stays a room of its own."

    /// Why Improve proposes nothing (decision 1316): "closet-1 fails a hard rule, and Improve leaves a closet's items
    /// where they stand, so fix it first."
    public static func improveNeeds(_ failing: [Closet]) -> String {
        "\(RoomUpdateText.list(failing.map(title))) \(failing.count == 1 ? "fails" : "fail") a hard rule, and Improve "
            + "leaves a closet's items where they stand, so fix \(failing.count == 1 ? "it" : "them") first."
    }
}
