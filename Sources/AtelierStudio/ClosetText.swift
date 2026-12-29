import AtelierCore
import Foundation

/// Every word about a room's closets that a person reads (decision 1322). Sizes are the plan label's own
/// (`Closet.sizeText(in:)`), along the door's wall by across it.
public enum ClosetText {
    /// The found room's menu whose rooms it can be a closet of. The room it is opened on is the closet.
    public static let attachMenu = "Attach as a Closet to…"

    /// Over the Add sheet's boxes, one per room a door opens into (decision 1855).
    public static let attachHeading = "Attach as closets of this room"
    public static let attachNote = "Leave a room unchecked to keep it a room of its own."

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

    /// A proposal under the found room it opens from: "Linen Closet · 9′ 10″ × 6′ 6½″ · through door-6, door-7", or
    /// "Closet: Walk-in · …" for a name that does not say it is one.
    public static func foundRow(_ proposal: ClosetProposal, in parent: Room) -> String {
        let name = proposal.closet.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title =
            name.isEmpty ? "Closet" : name.localizedCaseInsensitiveContains("closet") ? name : "Closet: \(name)"
        return "\(title) · \(detail(proposal.closet, in: parent))"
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

    /// Why the closet cannot be removed: "closet-1 holds 2 items, in good and winter. Move them into the room before
    /// removing it." The layouts are named, since the one shown may have nothing in it (decision 2077).
    public static func holdsItems(_ closet: Closet, _ held: ClosetHoldings) -> String {
        let layouts = held.layouts.count > 3 ? "\(held.layouts.count) layouts" : RoomUpdateText.list(held.layouts)
        return "\(title(closet)) holds \(itemCount(held.count)), in \(layouts). "
            + "Move \(held.count == 1 ? "it" : "them") into the room before removing it."
    }

    public static let removeButton = "Remove…"

    /// "Remove closet-1 from the room?"
    public static func removeQuestion(_ closet: Closet) -> String {
        "Remove \(title(closet)) from the room?"
    }

    /// What goes with a closet, its built-ins named (decision 1814): "Its doors stay in the room. Its 2 built-ins go with
    /// it: shelving-1 and shelving-2. You can't undo this here. …"
    public static func removeNote(_ closet: Closet) -> String {
        let builtIns = (closet.fixedFeatures ?? []).map(\.id)
        let going =
            builtIns.isEmpty
            ? ""
            : "Its \(builtInCount(builtIns.count)) \(builtIns.count == 1 ? "goes" : "go") with it: "
                + "\(RoomUpdateText.list(builtIns)). "
        return
            "Its doors stay in the room. \(going)You can't undo this here. You can add the closet again, or attach it "
            + "again if it came from an imported room\(builtIns.isEmpty ? "" : ", with the built-ins its plan has")."
    }

    /// What stands in a closet: "No items", "1 item · 3 built-ins".
    public static func holds(_ closet: Closet, items: Int) -> String {
        let builtIns = closet.fixedFeatures?.count ?? 0
        return itemCount(items) + (builtIns == 0 ? "" : " · \(builtInCount(builtIns))")
    }

    /// Why a closet cannot take the shape or the ceiling typed: "shelving-1 would no longer fit the closet. Change or
    /// remove it under Built-ins first."
    static func leavesOut(_ builtInIDs: [String]) -> String {
        "\(RoomUpdateText.list(builtInIDs)) would no longer fit the closet. Change or remove "
            + "\(builtInIDs.count == 1 ? "it" : "them") under Built-ins first."
    }

    /// How many of a layout's items stand in a closet: "No items", "1 item", "2 items".
    public static func itemCount(_ count: Int) -> String {
        count == 0 ? "No items" : "\(count) item\(count == 1 ? "" : "s")"
    }

    /// Why a room was added or written without a closet of its own: "Closet was not attached: The room has no 'door-9'."
    public static func notAttached(_ name: String, reason: String) -> String {
        "\(name) was not attached: \(reason)"
    }

    /// The checklist's row for a ceiling MagicPlan did not have, as the room's own ceiling's row says it.
    static func ceilingToMeasure(_ closet: Closet) -> String {
        "Ceiling \(Length.feetAndInches(closet.ceilingHeight)) is not the closet's own in MagicPlan; measure it"
    }

    public static let noWayInWarning =
        "With these closets attached the room has no door or passage left. Add the way in after adding the room."
    /// The same for a room update.
    public static let noWayInAfterUpdate = "The room would have no way in: every door leads into a closet."
    public static let separateRoomNote = "It will be a separate room, not part of another room's plan."
    /// What to do with a closet no room takes.
    static let unattachedAdvice = "Add it as a room."
    public static let unconnectedNote = "No door to another room was found. \(unattachedAdvice)"

    /// "Already attached to Made-up Hall as closet-1."
    public static func alreadyAttached(_ closetID: String, _ roomName: String) -> String {
        "Already attached to \(roomName) as \(closetID)."
    }

    // MARK: Built-ins (decisions 1380 and 1815)

    /// Over a closet's boxes, and before a line about one: "In Made-up Closet".
    public static func inside(_ title: String) -> String { "In \(title)" }

    /// Of a new closet an update offers and does not add: "Made-up Closet has 3 base cabinets and 1 set of built-in
    /// shelves in its plan. Add it to choose them." Counts every fixed object of the plan, placed or not; `nil` for none.
    static func builtInsToChoose(_ name: String, _ reading: FeatureReading) -> String? {
        let counts = FeatureProposalGroups.counts(of: reading.proposals.map(\.feature))
        guard !counts.isEmpty else { return nil }
        let kinds = counts.map { FeatureProposalGroups.number($0.count, of: $0.kind) }
        return "\(name) has \(RoomUpdateText.list(kinds)) in its plan. Add the closet to choose "
            + "\(reading.proposals.count == 1 ? "it" : "them")."
    }

    /// Of a closet that was not attached though built-ins of it were chosen: "Made-up Closet's 2 built-ins were not
    /// brought in with it."
    static func builtInsNotBrought(_ name: String, _ count: Int) -> String {
        "\(name)'s \(builtInCount(count)) \(count == 1 ? "was" : "were") not brought in with it."
    }

    /// Of a closet its room took only without its built-ins: "Made-up Closet's built-ins were not brought in: …"
    public static func builtInsNotTaken(_ name: String, reason: String) -> String {
        "\(name)'s built-ins were not brought in: \(reason)"
    }

    /// Of one its room had already when built-ins of it were chosen: "Made-up Closet was in the room already, so the
    /// built-ins you checked were not added. Find Built-Ins offers them."
    static func builtInsNotAdded(_ name: String) -> String {
        "\(name) was in the room already, so the built-ins you checked were not added. Find Built-Ins offers them."
    }

    /// Of a closet whose plan cannot be read, as when iCloud has not brought it: "Made-up Closet's plan could
    /// not be read, so its built-ins could not be checked."
    static func builtInsNotChecked(_ name: String) -> String {
        "\(name)'s plan could not be read, so its built-ins could not be checked."
    }

    static func builtInCount(_ count: Int) -> String {
        "\(count) built-in\(count == 1 ? "" : "s")"
    }

    /// Over the objects its plan has besides a house room's own, when the room is attached.
    public static let alsoInItsPlan = "Also in its plan"

    /// What becomes of a house room's built-ins when it is attached, a line each: those that come, those that stay, and
    /// that its plan cannot be read.
    public static func builtIns(_ builtIns: HouseClosetAttach.BuiltIns) -> [String] {
        [
            builtIns.carried.isEmpty ? nil : builtInsCome(builtIns.carried.count), builtInsStay(builtIns.left),
            builtIns.unread,
        ].compactMap(\.self)
    }

    /// Before a house room with built-ins is attached: "Its 2 built-ins come with it."
    public static func builtInsCome(_ count: Int) -> String {
        "Its \(builtInCount(count)) \(count == 1 ? "comes" : "come") with it."
    }

    /// The same of those the closet cannot take: "fireplace-1 does not come with it: a closet can't hold a fireplace."
    public static func builtInsStay(_ left: [HouseClosetAttach.LeftBehind]) -> String? {
        guard !left.isEmpty else { return nil }
        return left.map { "\($0.featureID) does not come with it: \($0.why)." }.joined(separator: " ")
    }

    /// Before a house room whose finishes a person set is attached: "The closet does not take its finishes: floor (wood,
    /// White oak) and walls (paint, Made-up White)."; `nil` with none.
    public static func finishesNotKept(_ finishes: RoomSurfaces) -> String? {
        guard !finishes.isEmpty else { return nil }
        let each =
            [("floor", finishes.floor), ("walls", finishes.walls)].compactMap { name, finish in
                finish.map { (name, $0) }
            } + finishes.wallFinishes.map { ($0.wallID, $0.finish) }
        let parts = each.map { "\($0.0) (\(FinishText.inWords($0.1)))" }
        return "The closet does not take its finishes: \(RoomUpdateText.list(parts))."
    }

    /// After: "fireplace-1 was not brought in: a closet can't hold a fireplace. It stays in Made-up Closet's package, in
    /// the Trash."; `nil` when everything came.
    static func builtInsStayed(
        _ name: String, _ left: [HouseClosetAttach.LeftBehind], removed: Bool
    ) -> String? {
        guard !left.isEmpty else { return nil }
        let each = left.map { "\($0.featureID) was not brought in: \($0.why)." }.joined(separator: " ")
        return each + " \(left.count == 1 ? "It stays" : "They stay") in "
            + (removed ? "\(name)'s package, in the Trash." : "the room \(name).")
    }

    // MARK: A room already in the house (decision 1323)

    /// "Attach Made-up Closet to Made-up Hall?"
    public static func attachQuestion(_ name: String, to parentName: String) -> String {
        "Attach \(name) to \(parentName)?"
    }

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

    // MARK: The closet sheet (decision 1439)

    /// "Add a Closet" for none, "Change closet-1" for the closet being changed.
    public static func sheetTitle(changing closet: Closet?) -> String {
        closet.map { "Change \(title($0))" } ?? "Add a Closet"
    }

    /// A door the sheet offers: "closetDoor-1 · 5′ 0″ on wall-3".
    public static func doorChoice(_ opening: Opening) -> String {
        "\(opening.id) · \(Length.feetAndInches(opening.width)) on \(opening.wallID)"
    }

    public static let addHelp =
        "Draw a closet behind one of the room's walls. This can't be undone, but "
        + "Change… can remove the closet."
    public static let leftNote = "Seen from inside the room, facing the closet."
    /// Under a new door's fields: "The new door is 6′ 8″ tall. It stays in the room if the closet is removed later. …"
    static func newDoorNote(height: Double) -> String {
        "The new door is \(Length.feetAndInches(height)) tall. It stays in the room if the closet is removed later. Say "
            + "how it opens with Fill In… in the inspector."
    }

    /// Under a new door's fields: "baseCabinet-3 and wallCabinet-3 would stand in front of the new door."
    static func blockedDoorNote(_ builtInIDs: [String]) -> String {
        "\(RoomUpdateText.list(builtInIDs)) would stand in front of the new door."
    }

    public static let notARectangle =
        "This closet isn't a rectangle square to its wall, so its shape can't be changed here. You can rename it and set "
        + "its ceiling."

    /// What a sentence calls a door that has no ID yet.
    static let theNewDoor = "the new door"

    /// "Enter the depth as a length, such as 2′ 0″."
    static func enterLength(_ field: String) -> String {
        "Enter the \(field) as a length, such as 2′ 0″."
    }

    /// "The door doesn't fit on wall-2, which is 12′ 0″ long." The length is rounded down to the half inch, so it is never
    /// the length just typed, a hair too long for the wall.
    static func newDoorRunsPast(_ wall: Wall) -> String {
        let halfInch = Length.metersPerInch / 2
        // A length on the half inch, but for rounding, is not taken down to the one before.
        let longest = Length.feetAndInches((wall.length / halfInch + 1e-5).rounded(.down) * halfInch)
        return "The door doesn't fit on \(wall.id), which is \(longest) long."
    }

    static func newDoorOverlaps(_ openingID: String) -> String {
        "The door would overlap \(openingID)."
    }

    static func doesNotSpan(_ door: String) -> String {
        "The closet has to reach across \(door). Make it wider or change Left of the door."
    }

    /// "The ceiling has to be at least as high as the top of closetDoor-1 (6′ 8″)." The length is rounded up to the half
    /// inch, so typing it is always enough. It is left out when it reads the same as `typed`, the ceiling field's own
    /// text, a few millimeters short of the top.
    static func ceilingBelow(_ door: String, top: Double, typed: String) -> String {
        let halfInch = Length.metersPerInch / 2
        // A top on the half inch, but for rounding, is not taken up to the next one.
        let lowest = Length.feetAndInches((top / halfInch - 1e-5).rounded(.up) * halfInch)
        let shown = lowest == typed.trimmingCharacters(in: .whitespaces) ? "" : " (\(lowest))"
        return "The ceiling has to be at least as high as the top of \(door)\(shown)."
    }

    static let ceilingTooHigh =
        "The ceiling can't be higher than \(Length.feetAndInches(RoomAnswer.highestCeiling))."
    static let wallTooThick =
        "The wall between the room and the closet can't be thicker than "
        + "\(Length.feetAndInches(Closet.maximumWallGap))."
    static let reachesTooFar =
        "The closet can't reach that far from the room. Enter a smaller width, depth or distance left of the door."
    static let reachesIntoRoom = "The closet would reach into the room."

    /// "The closet would overlap Walk-in."
    static func overlaps(_ title: String) -> String {
        "The closet would overlap \(title)."
    }

    /// "closetDoor-2 swings into the closet and is wider (2′ 6″) than the closet is deep (2′ 0″)."; for a pair of doors,
    /// "closetDoor-2's doors swing into the closet, and each is wider (2′ 6″) than the closet is deep (2′ 0″)."
    static func depthNote(_ openingID: String, leaf: Double, isPair: Bool, depth: Double) -> String {
        let subject =
            isPair ? "\(openingID)'s doors swing into the closet, and each" : "\(openingID) swings into the closet and"
        return "\(subject) is wider (\(Length.feetAndInches(leaf))) than the closet is deep "
            + "(\(Length.feetAndInches(depth)))."
    }

    /// "The layout “good” has 1 item in this closet that would no longer be inside it. Move it first."
    public static func strands(variant: String, count: Int) -> String {
        "The layout “\(variant)” has \(count) item\(count == 1 ? "" : "s") in this closet that would no longer be inside "
            + "it. Move \(count == 1 ? "it" : "them") first."
    }

    /// Why the room refused `closet` outside the sheet, on the checklist or while attaching it: the ceiling's sentence when
    /// that is a reason, then `otherwise` when validation has another, else the answer's own words (decisions 1430 and
    /// 1473). The door may be the wrong number there, not the ceiling.
    public static func refusal(
        _ error: RoomAnswerError, of closet: Closet, in room: Room, otherwise: String = cannotBeSaved
    ) -> String {
        guard case .invalid(let issues) = error else { return error.description }
        var sentences: [String] = []
        if let opening = closet.openingAboveCeiling(in: room) {
            let sentence = ceilingBelow(
                opening.id, top: opening.sillHeight + opening.height,
                typed: Length.feetAndInches(closet.ceilingHeight))
            sentences.append("\(sentence) If the door's height is wrong, correct that instead.")
        } else if closet.ceilingHeight > RoomAnswer.highestCeiling {
            sentences.append(ceilingTooHigh)
        }
        if sentences.isEmpty || issues.contains(where: { !$0.path.hasSuffix("/ceilingHeight") }) {
            sentences.append(otherwise)
        }
        return sentences.joined(separator: " ")
    }

    /// Why a closet was not attached when validation refuses it for more than its ceiling.
    static let cannotBeAttached = "The closet doesn't fit behind the room's door as they are drawn."

    /// Why the room refused a closet: the answer's own words, unless they are validation's, which name a path in the room's
    /// file and give meters.
    public static func refusal(_ error: RoomAnswerError) -> String {
        if case .invalid = error { cannotBeSaved } else { error.description }
    }

    public static let cannotBeSaved =
        "The closet doesn't fit the room this way, so it was not saved. Check its lengths and its door."

    /// "The layout “good” would no longer fit the room, so the closet was not saved."
    public static func layoutNoLongerFits(_ variant: String) -> String {
        "The layout “\(variant)” would no longer fit the room, so the closet was not saved."
    }

    public static let changedElsewhere =
        "The room changed while you were editing, so the closet was not saved."

    /// The room's files could not be read or written, with no path.
    public static let cannotReachRoom =
        "The room couldn't be saved. Check that the house's folder is there and can be written to, then try again."

    /// The room holds the closet, and neither its history line nor the earlier room could be written.
    public static let savedWithoutHistory = "The closet was saved, but its history line may be missing."

    /// Why the sheet does not open now.
    public static let editBeingSaved = "An edit is still being saved. Open the closet again in a moment."
}

/// What stands in a closet over all its room's layouts (decision 1324).
public struct ClosetHoldings: Sendable, Equatable {
    /// How many items: one in several layouts, by its ID, is one.
    public var count: Int
    /// What the layouts that have any are called, in the room's order.
    public var layouts: [String]

    public init(count: Int, layouts: [String]) {
        self.count = count
        self.layouts = layouts
    }
}
