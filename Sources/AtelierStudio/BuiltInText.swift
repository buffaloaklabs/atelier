import AtelierCore
import Foundation

/// Every word of the built-in sheet and of its rows in the inspector that a person reads (decisions 1730 to 1733).
/// Lengths are in feet and inches.
public enum BuiltInText {
    // MARK: The inspector

    public static let addTitle = "Add a Built-In…"
    public static let addHelp =
        "Add a cabinet, an island, shelves or something else built into the room or a closet."
    public static let changeHelp = "Change its size or place, or remove it."

    /// What VoiceOver calls a row's two buttons: "Change Base cabinets · wall-1 · 4" and "Finish of Island · island-1".
    public static func changeLabel(_ row: String) -> String { "Change \(row)" }
    public static func finishLabel(_ row: String) -> String { "Finish of \(row)" }

    // MARK: The sheet

    /// "Add a Built-In" for none, "Change baseCabinet-2" for one, "Change 4 Built-Ins" for several.
    public static func sheetTitle(changing featureIDs: [String]) -> String {
        switch featureIDs.count {
        case 0: "Add a Built-In"
        case 1: "Change \(featureIDs[0])"
        default: "Change \(featureIDs.count) Built-Ins"
        }
    }

    /// The kind as a menu names it: "Base cabinet".
    public static func kind(_ kind: FixedFeature.Kind) -> String {
        let words = FeatureProposalGroups.words(for: kind, count: 1)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// One of a row's features: "Only baseCabinet-2 (2′ 0″ wide)", or "baseCabinet-2" for a row of one.
    static func choice(_ feature: FixedFeature, among count: Int) -> String {
        count == 1
            ? feature.id : "Only \(feature.id) (\(Length.feetAndInches(feature.footprint.width)) wide)"
    }

    public static let noWall = "Not against a wall"
    /// "wall-2 · 13′ 9½″", or "Wall 2 · 6′ 6½″" for one of a closet's.
    public static func wall(_ wall: Wall, inCloset closetID: String? = nil) -> String {
        "\(wallName(wall.id, inCloset: closetID)) · \(Length.feetAndInches(wall.length))"
    }
    /// The field of how far a built-in on no wall is from `wallID`.
    public static func fromWall(_ wallID: String, inCloset closetID: String? = nil) -> String {
        "From \(wallName(wallID, inCloset: closetID))"
    }
    /// A closet's walls have no IDs in the room's file, and "closet-2-wall-3" names its closet twice in a sheet about it:
    /// "Wall 3", apart from the room's own "wall-3" (decision 1814).
    static func wallName(_ wallID: String, inCloset closetID: String?) -> String {
        guard let closetID, wallID.hasPrefix("\(closetID)-wall-") else { return wallID }
        return "Wall \(wallID.dropFirst("\(closetID)-wall-".count))"
    }

    /// Which end a distance along a wall is from: `DoorText.wallSide`, from inside the closet for one of its walls.
    public static func wallSide(inCloset closetID: String?) -> String {
        closetID == nil ? DoorText.wallSide : "Seen from inside the closet, facing the wall."
    }

    /// The menu of where a new built-in goes: "The room", then each closet by name.
    public static let place = "In"
    public static let theRoom = "The room"
    /// Under the title of a stored one's sheet: "In Walk-in."
    public static func standsIn(_ closet: Closet) -> String { "In \(ClosetText.title(closet))." }
    /// Instead of the fields, for a closet no door of which has a place on it.
    public static let closetUnreadable =
        "This closet's doors don't fit it, so what is built into it can only be removed. Change the closet first."
    public static let nearSideNote = "Measured to its nearest side. The walls are marked on the plan."
    public static let several = "Several"
    public static let severalNote =
        "A field left as Several keeps each one's own. To change a width, choose one built-in above."
    public static let severalWallsNote = "These don't stand along one wall, so move them one at a time."
    /// Why the menu of what to change is off.
    public static let finishFirst = "Save or cancel this change before you choose another."
    public static let checking = "Checking the room's layouts…"

    // MARK: Before saving

    /// "The layout “good” would then fail a hard rule. Nothing in it is moved. Open it and use Repair."
    public static func fails(_ layouts: [String]) -> String? {
        guard !layouts.isEmpty else { return nil }
        let names = RoomUpdateText.list(layouts.map { "“\($0)”" })
        return "\(layouts.count == 1 ? "The layout" : "The layouts") \(names) would then fail a hard rule. Nothing in "
            + "\(layouts.count == 1 ? "it" : "them") is moved. Open \(layouts.count == 1 ? "it" : "each one") and use "
            + "Repair."
    }

    /// Once an undo or a redo changed the built-ins (decision 1911): "The layout “good” now fails a hard rule. Nothing in it
    /// was moved. Open it and use Repair."
    static func nowFails(_ layouts: [String]) -> String? {
        guard !layouts.isEmpty else { return nil }
        let names = RoomUpdateText.list(layouts.map { "“\($0)”" })
        return layouts.count == 1
            ? "The layout \(names) now fails a hard rule. Nothing in it was moved. Open it and use Repair."
            : "The layouts \(names) now fail a hard rule. Nothing in them was moved. Open each one and use Repair."
    }

    /// The Save button once a layout is named.
    public static let saveAnyway = "Save Anyway"

    /// "This overlaps baseCabinet-3 and wallCabinet-3."
    static func overlaps(_ featureIDs: [String]) -> String {
        "This overlaps \(RoomUpdateText.list(featureIDs))."
    }

    /// "A wall cabinet has no top to finish, so the top's White Oak goes when you save."
    static func losesTop(_ kind: FixedFeature.Kind, _ finish: SurfaceFinish) -> String {
        let words = FeatureProposalGroups.aWords(for: kind)
        return "\(words.prefix(1).uppercased() + words.dropFirst()) has no top to finish, so the top's "
            + "\(FinishText.name(finish)) goes when you save."
    }

    // MARK: Removing

    public static func removeTitle(_ count: Int) -> String {
        count == 1 ? "Remove…" : "Remove \(count)…"
    }

    /// "Remove baseCabinet-2 from the room?", "Remove 4 built-ins from Walk-in?"
    public static func removeQuestion(_ featureIDs: [String], closet: Closet? = nil) -> String {
        "Remove \(featureIDs.count == 1 ? featureIDs[0] : "\(featureIDs.count) built-ins") from "
            + "\(closet.map(ClosetText.title) ?? "the room")?"
    }

    /// What goes with them: "It goes from all 3 of the room's layouts, with its finish, Hale Navy. Undo brings it back. After
    /// you quit, Find Built-Ins in Its Plan… can bring back what came from MagicPlan, without its finish."
    public static func removeNote(_ features: [FixedFeature], layoutCount: Int) -> String {
        let isOne = features.count == 1
        var finishes: [String] = []
        for finish in features.compactMap({ FinishText.finish(of: $0) }) where !finishes.contains(finish) {
            finishes.append(finish)
        }
        var note = isOne ? "It goes from " : "They go from "
        note += layouts(layoutCount)
        if !finishes.isEmpty {
            note +=
                ", with \(isOne ? "its" : "their") finish\(finishes.count == 1 ? "" : "es"), "
                + "\(finishes.joined(separator: "; "))"
        }
        note += ". Undo brings \(isOne ? "it" : "them") back."
        if features.contains(where: { $0.sourceUID != nil }) {
            note += " After you quit, Find Built-Ins in Its Plan… can bring back what came from MagicPlan"
            note += finishes.isEmpty ? "." : ", without its finish."
        }
        return note
    }

    /// "the room's layout", "both of the room's layouts", "all 3 of the room's layouts" (decision 1912).
    static func layouts(_ count: Int) -> String {
        switch count {
        case 0: "the room"
        case 1: "the room's layout"
        case 2: "both of the room's layouts"
        default: "all \(count) of the room's layouts"
        }
    }

    /// What a removal leaves with nothing under it, since no layout is changed (decision 1845): "lamp-1 in the layout
    /// “good” stands on it. It stays where it is with nothing underneath until you move it."
    public static func strands(_ standing: [(layout: String, itemIDs: [String])], count: Int) -> String? {
        guard !standing.isEmpty else { return nil }
        let itemCount = standing.map(\.itemIDs.count).reduce(0, +)
        let names = RoomUpdateText.list(
            standing.map { "\(RoomUpdateText.list($0.itemIDs)) in the layout “\($0.layout)”" })
        return "\(names) \(itemCount == 1 ? "stands" : "stand") on \(count == 1 ? "it" : "them"). "
            + "\(itemCount == 1 ? "It stays where it is" : "They stay where they are") with nothing underneath until you "
            + "move \(itemCount == 1 ? "it" : "them")."
    }

    /// Why Remove is off: "The layout “good” has its focal point here, so this can't be removed."
    public static func faced(by layouts: [String]) -> String? {
        guard !layouts.isEmpty else { return nil }
        let names = RoomUpdateText.list(layouts.map { "“\($0)”" })
        return layouts.count == 1
            ? "The layout \(names) has its focal point here, so this can't be removed."
            : "The layouts \(names) have their focal points here, so this can't be removed."
    }

    // MARK: Removing all (decision 1888)

    public static let removeAllTitle = "Remove All…"
    public static let removeAllHelp =
        "Remove the room's built-ins, all at once. You see what goes before anything does."
    public static let removeAllSheetTitle = "Remove All Built-Ins"
    /// "Remove 12 Built-Ins", "Remove 1 Built-In".
    public static func removeAllButton(_ count: Int) -> String { "Remove \(count) Built-In\(count == 1 ? "" : "s")" }

    /// "fireplace-1 stays: the layout “good” has its focal point there."
    public static func keeps(_ featureIDs: [String], facedBy layouts: [String]) -> String? {
        guard !featureIDs.isEmpty, !layouts.isEmpty else { return nil }
        let names = RoomUpdateText.list(layouts.map { "“\($0)”" })
        return "\(RoomUpdateText.list(featureIDs)) \(featureIDs.count == 1 ? "stays" : "stay"): the "
            + "\(layouts.count == 1 ? "layout \(names) has its" : "layouts \(names) have their") focal point there."
    }

    /// When every built-in is one a layout faces.
    public static let nothingToRemove = "Nothing here can be removed."

    // MARK: Why it cannot be saved

    /// "Enter the depth as a length, such as 2′ 0″."
    static func enterLength(_ field: String) -> String { ClosetText.enterLength(field) }

    static let wallIsGone = "The wall it stands on is no longer in this room. Choose another."

    /// "baseCabinet-2 doesn't fit on wall-2, which is 12′ 0″ long."
    static func runsPast(_ wall: Wall, _ id: String?, inCloset closetID: String? = nil) -> String {
        "\(id ?? "It") doesn't fit there on \(wallName(wall.id, inCloset: closetID)), which is \(Length.feetAndInches(wall.length)) long."
    }

    /// "baseCabinet-2 would reach outside the room.", "It would reach outside Walk-in."
    static func outsideRoom(_ id: String?, closet: String? = nil) -> String {
        "\(id ?? "It") would reach outside \(closet ?? "the room")."
    }

    static func aboveCeiling(_ id: String?, limit: Double, closet: String? = nil) -> String {
        "\(id ?? "It") would reach above \(closet.map { "\($0)'s" } ?? "the") ceiling, which is \(Length.feetAndInches(limit)) high."
    }

    static func belowFloor(_ id: String?) -> String { "\(id ?? "It") would reach below the floor." }

    /// Why the room refused it: the answer's own words, unless they are validation's, which name a path in the room's file
    /// and give meters.
    public static func refusal(_ error: RoomAnswerError) -> String {
        guard case .invalid(let issues) = error else { return error.description }
        if issues.contains(where: { $0.path.hasSuffix("/yawDegrees") }) {
            return "A fireplace has to face into the room. Turn it, or stand it against a wall."
        }
        return cannotBeSaved
    }

    public static let cannotBeSaved = "It doesn't fit the room this way. Check its lengths and its place."

    /// "The layout “good” would no longer fit the room, so nothing was saved."
    public static func layoutNoLongerFits(_ variant: String) -> String {
        "The layout “\(variant)” would no longer fit the room, so nothing was saved."
    }

    /// The layouts changed after the sheet had checked them.
    public static let layoutsChanged = "Nothing was saved yet. Look at the layouts named here first."
    public static let changedElsewhere =
        "The room changed while you were editing, so nothing was saved. Look it over and save again."
    public static let cannotReachRoom = ClosetText.cannotReachRoom
    public static let savedWithoutHistory = "The change was saved, but its history line may be missing."
    public static let editBeingSaved = "An edit is still being saved. Try again in a moment."

    /// What the checklist says of a built-in to confirm.
    public static let confirmNote =
        "Confirm keeps its size and place through later updates. If they are wrong, confirm it, then use Change… under "
        + "Built-ins in the room."
}
