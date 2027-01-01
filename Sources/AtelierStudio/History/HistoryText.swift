import AtelierCore
import Foundation

/// The names a history line holds only the IDs of: the catalog's pieces and the playbook's styles.
public struct HistoryNames: Sendable, Equatable {
    public var pieces: [String: String]
    public var styles: [String: String]

    public init(pieces: [String: String] = [:], styles: [String: String] = [:]) {
        self.pieces = pieces
        self.styles = styles
    }
}

/// Every word of the inspector's History group (decision 1526). Items, walls and openings go by their IDs, as in the
/// rest of the inspector, and lengths are in feet and inches. Where a move went is not said: the line holds a position on
/// the plan, which means nothing in words.
public enum HistoryText {
    public static let title = "History"
    public static let empty = "No changes yet."
    /// In place of `empty` when older lines were not read.
    public static let noneRecent = "No recent changes."
    public static let earlier = "Show Earlier Steps"
    public static let unavailable = "The history can't be read."
    /// Where the list ends with older lines in the file and no more to ask for.
    public static let capped = "Older changes are not shown."

    // Restore to Here (decision 1772).
    public static let restore = "Restore to Here"
    public static let restoreHelp = "Put the layout back as it was after this step. You can undo it."
    /// Under the steps, when some of them have no Restore to Here.
    public static let someNotRestorable = "Steps made before this layout was opened can't be restored."
    /// The layout was read again, from another Mac's change, between the list and the click.
    public static let notRestorable = "That step can't be restored: the layout was read again after it was made."
    public static let restoreNoLongerFits =
        "The room has changed since that step, so the layout can't be put back as it was."

    /// The most lines a step takes before the rest are counted.
    static let maximumLines = 5
    /// The most names a line lists before the rest are counted.
    static let maximumNames = 4

    /// The owner's words, quoted: “Swap the sofa for something narrower”; `nil` for a step they did not ask for.
    public static func request(_ step: HistoryStep) -> String? {
        step.request.map { "“\($0)”" }
    }

    /// When the step was made, and who proposed it when no person did: "Dec 24, 2:05 PM · proposed by the designer". The
    /// year is said when it is not `now`'s.
    public static func detail(_ step: HistoryStep, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        let when = time(step.date, now: now, timeZone: timeZone)
        return switch step.actor {
        case .user: when
        case .designer: "\(when) · proposed by the designer"
        case .solver: "\(when) · proposed by Drawing Room"
        }
    }

    private static func time(_ date: Date, now: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = sameYear ? "MMM d, h:mm a" : "MMM d, yyyy, h:mm a"
        return formatter.string(from: date)
    }

    /// Under the steps, for the lines that are not shown: "2 lines written by a newer version of Drawing Room are not
    /// shown."; `nil` with none.
    public static func skipped(_ history: LayoutHistory) -> String? {
        func lines(_ count: Int) -> String { "\(count) line\(count == 1 ? "" : "s")" }
        var sentences: [String] = []
        if history.newerLines > 0 {
            sentences.append(
                "\(lines(history.newerLines)) written by a newer version of Drawing Room "
                    + "\(history.newerLines == 1 ? "is" : "are") not shown.")
        }
        if history.unreadableLines > 0 {
            sentences.append("\(lines(history.unreadableLines)) of the room's history can't be read.")
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    // MARK: What a step changed

    /// The step in words. An undo or a redo names the step it reversed, "Undid: Moved armchair-1", and one whose step
    /// cannot be told says "Undid an edit" over what it changed; a restore is "Restored an earlier layout" (decision
    /// 1773). Any other step is what it changed.
    public static func lines(_ step: HistoryStep, names: HistoryNames = HistoryNames()) -> [String] {
        guard let reversal = step.reversal else { return lines(step.changes, names: names) }
        let verb: String
        switch reversal {
        case .restore: return [restored]
        case .undo: verb = "Undid"
        case .redo: verb = "Redid"
        }
        return switch step.reversed {
        case .restore: ["\(verb): \(restored)"]
        case .edit(let changes): lines(changes, names: names).map { "\(verb): \($0)" }
        case nil: ["\(verb) an edit"] + lines(step.changes, names: names)
        }
    }

    private static let restored = "Restored an earlier layout"

    /// What `changes` made, a line for each kind of change: "Moved armchair-1 and side-table-1", "Turned armchair-1 to
    /// 90°". An item removed and placed again in one step, which is how `LayoutDiff` writes a change to anything but its
    /// place, size, piece or lock, is "Changed lamp-1".
    private static func lines(_ changes: [HistoryEntry.Change], names: HistoryNames) -> [String] {
        var removed: Set<String> = []
        var placed: Set<String> = []
        for case .edit(let operation) in changes {
            if case .remove(let id) = operation { removed.insert(id) }
            if case .place(let item) = operation { placed.insert(item.id) }
        }
        let changed = removed.intersection(placed)

        var groups: [Group] = []
        for change in changes {
            var said = phrase(change, names: names)
            if case .edit(.remove(let id)) = change, changed.contains(id) { continue }
            if case .edit(.place(let item)) = change, changed.contains(item.id) {
                said = .folding("Changed", item.id)
            }
            if let verb = said.verb, let index = groups.firstIndex(where: { $0.verb == verb }) {
                groups[index].phrases.append(said)
            } else {
                groups.append(Group(verb: said.verb, phrases: [said]))
            }
        }
        let lines = groups.map(\.text)
        guard lines.count > maximumLines else { return lines }
        let shown = lines.prefix(maximumLines - 1)
        return shown + ["\(lines.count - shown.count) more changes"]
    }

    /// One change in words. Those with the same `verb` are said together, as "Moved a, b and c".
    private struct Phrase {
        var text: String
        var verb: String?
        var subject = ""

        /// "Turned armchair-1 to 90°" alone, and "Turned armchair-1 and sofa-1" with others.
        static func folding(_ verb: String, _ subject: String, _ ending: String = "") -> Phrase {
            Phrase(text: "\(verb) \(subject)\(ending)", verb: verb, subject: subject)
        }

        static func alone(_ text: String) -> Phrase { Phrase(text: text) }
    }

    private struct Group {
        var verb: String?
        var phrases: [Phrase]

        var text: String {
            guard let verb, phrases.count > 1 else { return phrases[0].text }
            return "\(verb) \(HistoryText.list(phrases.map(\.subject)))"
        }
    }

    /// "a, b and c", and "a, b, c and 3 more" past `maximumNames`.
    private static func list(_ names: [String]) -> String {
        guard names.count > maximumNames else { return RoomUpdateText.list(names) }
        let shown = Array(names.prefix(maximumNames - 1))
        return RoomUpdateText.list(shown + ["\(names.count - shown.count) more"])
    }

    private static func phrase(_ change: HistoryEntry.Change, names: HistoryNames) -> Phrase {
        switch change {
        case .edit(let operation): phrase(operation, names: names)
        case .roomType(let type):
            .alone("Changed the room type from \(RoomTypeText.name(type.from)) to \(RoomTypeText.name(type.to))")
        case .roomAnswer(let answer): phrase(answer)
        case .roomUpdate(let update):
            .alone(
                "Updated the room from a newer plan"
                    + (update.addedVariants.isEmpty ? "" : ", adding \(list(update.addedVariants))"))
        }
    }

    private static func phrase(_ operation: EditOperation, names: HistoryNames) -> Phrase {
        switch operation {
        case .move(let id, _): .folding("Moved", id)
        case .rotate(let id, let yaw): .folding("Turned", id, " to \(degrees(yaw))")
        case .remove(let id): .folding("Removed", id)
        case .lock(let id): .folding("Locked", id)
        case .unlock(let id): .folding("Unlocked", id)
        case .resize(let id, let size): .folding("Resized", id, " to \(SuggestionText.size(size))")
        case .place(let item): .folding("Added", item.id)
        case .add(let item): .folding("Added", item.id)
        case .swap(let id, _): .folding("Swapped", id)
        case .restyle: .alone("Restyled the layout")
        case .tryAlternative: .alone("Tried another arrangement")
        case .changeZoneIntent(let id, let purpose), .setZonePurpose(let id, let purpose):
            .alone("Set \(id) to \(EditSession.purposeName(purpose))")
        case .setProfile(let id?): .alone("Set the style to \(names.styles[id] ?? id)")
        case .setProfile(nil): .alone("Cleared the style")
        case .setPiece(let id, let piece?):
            .alone("Used \(names.pieces[piece.pieceID] ?? piece.pieceID) for \(id)")
        case .setPiece(let id, nil): .folding("Cleared the piece from", id)
        case .setSurfaces(let surfaces):
            .alone(surfaces == nil ? "Cleared the proposed finishes" : "Changed the proposed finishes")
        case .setCoverings(let coverings):
            .alone(coverings == nil ? "Cleared the proposed coverings" : "Changed the proposed coverings")
        case .stand(let id, let supportID, _): .folding("Stood", id, " on \(supportID ?? "the floor")")
        case .setSeatHeight(let id, let height?):
            .folding("Set the seat height of", id, " to \(Length.feetAndInches(height))")
        case .setSeatHeight(let id, nil): .folding("Cleared the seat height of", id)
        case .ignoreFinding(let ignore): .alone("Ignored \(finding(ignore.identity))")
        case .restoreFinding(let identity): .alone("Stopped ignoring \(finding(identity))")
        }
    }

    /// "Door swing clear for door-1".
    private static func finding(_ identity: FindingIdentity) -> String {
        "\(RuleCatalog.displayName(of: identity.ruleID)) for \(identity.subjectText ?? "the whole layout")"
    }

    private static func phrase(_ answer: RoomAnswer) -> Phrase {
        switch answer {
        case .mainEntry(let id): .alone("Set \(id) as the main entry")
        case .door(let id, let kind, _): .alone("Set \(id) as \(opening(kind))")
        case .addWayIn(let kind, let wallID, _, _, _): .alone("Added \(opening(kind)) on \(wallID)")
        case .confirmWall(let id), .confirmFixedFeature(let id), .confirmOpening(let id, _, _):
            .folding("Confirmed", id)
        case .measurement(let id, _, _): .folding("Confirmed the measurements of", id)
        case .ceilingHeight(let height): .alone("Set the ceiling to \(Length.feetAndInches(height))")
        case .ceilingPeak(let height?): .alone("Set the ceiling's peak to \(Length.feetAndInches(height))")
        case .ceilingPeak(nil): .alone("Cleared the ceiling's peak")
        case .about(let about):
            .alone(about == nil ? "Cleared what was written about the room" : "Changed what is written about the room")
        case .surfaces(let surfaces):
            .alone(surfaces == nil ? "Cleared the room's finishes" : "Changed the room's finishes")
        case .coverings(let coverings):
            .alone(coverings == nil ? "Cleared the room's window coverings" : "Changed the room's window coverings")
        case .glazed(let id, let glazed): .alone("Marked \(id) as \(glazed ? "having" : "having no") glass")
        case .sourceUIDs(let openings): .alone("Matched \(list(openings.map(\.openingID))) to the plan")
        // The answer's own ID is not the one the room gave the closet (`Room.nextClosetID(reserving:)`).
        case .addCloset(let closet, _): .alone("Added \(closet.name.map { "the closet \($0)" } ?? "a closet")")
        case .setCloset(let closet): .folding("Changed", ClosetText.title(closet))
        case .removeCloset(let id): .folding("Removed", id)
        case .featureFinishes(let ids, _, _): .alone("Changed the finishes of \(list(ids))")
        // Whether each was there before is not in the line.
        case .setFixedFeatures(let features, let closetID):
            .alone("Set the place and size of \(list(features.map(\.id)))\(closetID.map { " in \($0)" } ?? "")")
        case .removeFixedFeatures(let ids, _): .alone("Removed \(list(ids))")
        }
    }

    private static func opening(_ kind: Opening.Kind) -> String {
        switch kind {
        case .door: "a door"
        case .closetDoor: "a closet door"
        case .window: "a window"
        case .passage: "a passage"
        }
    }

    /// "90°", "22.5°": at most one decimal.
    private static func degrees(_ yaw: Double) -> String {
        let tenths = (yaw * 10).rounded() / 10
        return tenths == tenths.rounded() ? "\(Int(tenths))°" : "\(tenths)°"
    }
}
