import AtelierCore
import Foundation

/// What a model is shown when items stand in a room's closets (decision 1317): the room's items alone, and one line of
/// words naming the rest. A model does not see closets, so a closet item is left off its plan and out of every list of
/// items, and the line keeps it from adding a second dresser.
///
/// This is the one file of the designer that reads closets; every prompt, picture and conversion goes through it
/// (`ClosetGuardTests.noPromptReadsACloset`).
public enum ClosetItemsNote {
    /// What a model is shown of `layout`: its room items, and the note naming the rest, nil when there are none.
    /// With no closet item, `layout` is the layout itself.
    public static func shown(
        _ layout: Layout, in room: Room
    ) -> (layout: Layout, closetItems: [PlacedItem], note: String?) {
        let closetItems = ClosetRegions.closetItems(of: layout, in: room)
        guard !closetItems.isEmpty else { return (layout, [], nil) }
        return (ClosetRegions.split(layout, in: room).room, closetItems, note(for: closetItems))
    }

    /// "Also in this room's closets, not shown: dresser-2 (dresser), shoe-rack-1 (shelving unit)."; nil for no items.
    /// The kinds are `FurnitureTable`'s, written as words.
    public static func note(for items: [PlacedItem]) -> String? {
        guard !items.isEmpty else { return nil }
        let names = items.map { "\(QuotedName.id($0.id)) (\(words($0.kind)))" }
        return "Also in this room's closets, not shown: \(names.joined(separator: ", "))."
    }

    /// What a model is shown of a brief's kept `items`: those in the room, in order, and the note naming the rest.
    static func shown(
        _ items: [PlacedItem], in room: Room
    ) -> (items: [PlacedItem], closetItems: [PlacedItem], note: String?) {
        let closetItems = items.filter { isSetApart($0, in: room) }
        return (items.filter { !isSetApart($0, in: room) }, closetItems, note(for: closetItems))
    }

    /// `layout` with the closet items a model was not shown as given, or with `locked` locked for a repair
    /// (`ClosetRegions.keeping`).
    static func keeping(_ closetItems: [PlacedItem], in layout: Layout, locked: Bool) -> Layout {
        ClosetRegions.keeping(closetItems, in: layout, locked: locked)
    }

    /// `layout`, a critic's revision of the one `report` is on, repaired with `closetItems`, which it was not shown, left
    /// as they are (decision 1317): the repair, and its layout with them in it, `nil` when it is rejected. They are held as
    /// if locked. When a closet already fails a hard rule that would reject every revision, so the room's items are then
    /// repaired alone and the closets' put back beside them (decision 1502).
    static func repaired(
        _ layout: Layout, keeping closetItems: [PlacedItem], from report: RuleReport, in room: PreparedRoom,
        options: RepairOptions, profile: DesignProfile?
    ) -> (result: RepairResult, layout: Layout?) {
        guard !ClosetRegions.failingClosets(in: report, of: room.room).isEmpty else {
            let held = keeping(closetItems, in: layout, locked: true)
            let result = LayoutRepairer.repair(held, in: room, options: options, profile: profile)
            return (result, result.layout.map { keeping(closetItems, in: $0, locked: false) })
        }
        let whole = keeping(closetItems, in: layout, locked: false)
        let closetIDs = Set(closetItems.map(\.id))
        var alone = whole
        alone.items.removeAll { closetIDs.contains($0.id) }
        let own = alone.ignoredFindings?.filter { isShown($0.identity) } ?? []
        alone.ignoredFindings = own.isEmpty ? nil : own
        let result = LayoutRepairer.repair(alone, in: room, options: options, profile: profile)
        return (
            result,
            result.layout.map { fixed in
                let items = Dictionary(fixed.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                var joined = whole
                joined.items = whole.items.map { items[$0.id] ?? $0 }
                return joined
            }
        )
    }

    /// Whether `report`, on a revision of the layout `earlier` is on, has no hard failure but those of closets that
    /// failed before it, which the critic was not shown and its revision did not touch (decision 1502).
    static func isValidAsShown(_ report: RuleReport, revisedFrom earlier: RuleReport, in room: Room) -> Bool {
        let failing = Set(ClosetRegions.failingClosets(in: earlier, of: room).map(\.id))
        return report.findings.allSatisfy { finding in
            finding.severity != .hard || finding.status != .fail
                || finding.closetID.map { failing.contains($0) } == true
        }
    }

    /// Whether `item` stands in a closet of `room`, so a model is told of it only by the note.
    static func isSetApart(_ item: PlacedItem, in room: Room) -> Bool {
        ClosetRegions.closetID(of: item, in: room) != nil
    }

    /// `report` on `layout` for a plan drawn without its closet items: each closet finding, known by the items it names
    /// or, when it names none, by its message (`namesCloset`), keeps its rule, status and
    /// score and loses the items, openings and overlays that would be drawn. The report's verdict and scores stay the
    /// whole layout's.
    public static func drawn(_ report: RuleReport, of layout: Layout, in room: Room) -> RuleReport {
        guard room.closets?.isEmpty == false else { return report }
        let closetIDs = Set(ClosetRegions.closetItems(of: layout, in: room).map(\.id))
        var report = report
        for index in report.findings.indices {
            let finding = report.findings[index]
            let isAboutCloset =
                finding.itemIDs.isEmpty
                ? namesCloset(finding.message, in: room) : !closetIDs.isDisjoint(with: finding.itemIDs)
            guard isAboutCloset else { continue }
            report.findings[index].itemIDs = []
            report.findings[index].openingIDs = []
            report.findings[index].overlays = []
        }
        return report
    }

    /// Whether a model may be told of the finding `identity` names: it is about the room's own items.
    static func isShown(_ identity: FindingIdentity) -> Bool {
        identity.closetID == nil
    }

    /// Whether `text`, a finding's message or repair's reason, is about a closet, by the words Core writes
    /// (`ClosetRegions.messagePrefix(_:)`, `jointRepairOpening` and `regionChange`).
    static func namesCloset(_ text: String, in room: Room) -> Bool {
        guard let closets = room.closets, !closets.isEmpty else { return false }
        return text.contains(ClosetRegions.jointRepairOpening) || text.contains(ClosetRegions.regionChange)
            || closets.contains { text.contains(ClosetRegions.messagePrefix($0.id)) }
    }

    /// `shelvingUnit` → "shelving unit", `tvStand` → "TV stand".
    private static func words(_ kind: FurnitureKind) -> String {
        var words = [""]
        for character in kind.rawValue {
            if character.isUppercase { words.append("") }
            words[words.count - 1] += character.lowercased()
        }
        return words.map { $0 == "tv" ? "TV" : $0 }.joined(separator: " ")
    }
}
