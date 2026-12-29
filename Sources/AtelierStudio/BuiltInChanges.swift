import AtelierCore
import Foundation

/// What a change to a room's built-ins does to its layouts, and the ID a new one takes (decisions 1725 and 1732).
public enum BuiltInChanges {
    public struct NamedLayout: Sendable, Equatable {
        public var name: String
        public var layout: Layout

        public init(name: String, layout: Layout) {
            self.name = name
            self.layout = layout
        }
    }

    /// The room's layouts that can be read, in its order. `ProjectStore.replaceRoom` checks the others itself.
    public static func layouts(in store: ProjectStore) -> [NamedLayout] {
        ((try? store.manifest().variants) ?? []).compactMap { info in
            (try? store.layout(variant: info.name)).map { NamedLayout(name: info.name, layout: $0) }
        }
    }

    /// The layouts that would fail a hard rule after `answer` that they do not fail now. None is changed; Repair can
    /// move their furniture. Empty when the room refuses the answer.
    public static func newlyFailing(_ answer: RoomAnswer, in room: Room, layouts: [NamedLayout]) -> [String] {
        guard !layouts.isEmpty, let answered = try? room.answering(answer) else { return [] }
        return newlyFailing(from: room, to: answered, layouts: layouts)
    }

    /// The layouts that would fail a hard rule in `answered` that they do not fail in `room`.
    static func newlyFailing(from room: Room, to answered: Room, layouts: [NamedLayout]) -> [String] {
        guard !layouts.isEmpty, answered != room, let before = try? PreparedRoom(room),
            let after = try? PreparedRoom(answered)
        else { return [] }
        return layouts.filter { !failures($0.layout, in: after).subtracting(failures($0.layout, in: before)).isEmpty }
            .map(\.name)
    }

    /// Which hard rules `layout` fails in `room`, and about what.
    private static func failures(_ layout: Layout, in room: PreparedRoom) -> Set<[String]> {
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly)
        return Set(
            report.findings.filter { $0.status == .fail && $0.severity == .hard }.map { finding in
                ["\(finding.ruleID)", finding.closetID ?? ""] + finding.itemIDs + finding.openingIDs
                    + finding.featureIDs
            })
    }

    /// The layouts with a focal point on one of `featureIDs`, which then cannot be removed.
    public static func facing(_ featureIDs: [String], layouts: [NamedLayout]) -> [String] {
        let facing = RoomUpdater.variantsFacingFeatures(layouts.map { (variant: $0.name, layout: $0.layout) })
        let names = Set(featureIDs.flatMap { facing[$0] ?? [] })
        return layouts.map(\.name).filter(names.contains)
    }

    /// What Remove All… takes out of `room` (decision 1888): every built-in the Built-ins group lists, its closets' too, but
    /// those a layout has its focal point on, which cannot go. `kept` holds those, in the same order.
    public static func removingAll(in room: Room, layouts: [NamedLayout]) -> (removed: [String], kept: [String]) {
        let faced = RoomUpdater.variantsFacingFeatures(layouts.map { (variant: $0.name, layout: $0.layout) })
        let ids = BuiltInFinishes.rows(in: room).flatMap(\.featureIDs)
        return (ids.filter { faced[$0]?.isEmpty ?? true }, ids.filter { !(faced[$0]?.isEmpty ?? true) })
    }

    /// The items that stand on one of `featureIDs` in each layout, in the layouts' order, those without one left out
    /// (decision 1845).
    public static func standing(
        on featureIDs: [String], in room: Room, layouts: [NamedLayout]
    ) -> [(layout: String, itemIDs: [String])] {
        layouts.compactMap { named in
            let builtIns = Resting.builtIns(
                under: named.layout.items, in: room, tolerance: RuleConstants.standard.restingTolerance)
            let ids = named.layout.items.map(\.id).filter { builtIns[$0].map(featureIDs.contains) ?? false }
            return ids.isEmpty ? nil : (named.name, ids)
        }
    }

    /// `answer` with a new feature given its ID: the next of its kind above every one the room, its layouts, its earlier
    /// rooms and its history name (decision 1725).
    public static func named(_ answer: RoomAnswer, in room: Room, store: ProjectStore) -> RoomAnswer {
        guard case .setFixedFeatures(let features, let closetID) = answer,
            features.contains(where: { $0.id == BuiltInForm.newID })
        else { return answer }
        var numbers = FeatureNumbers(room: room, usedIDs: RoomUpdater.usedIDs(store))
        return .setFixedFeatures(
            features.map { $0.id == BuiltInForm.newID ? numbers.named($0) : $0 }, closetID: closetID)
    }

    /// The answer that takes `featureIDs` out of `room`, with the MagicPlan uid of each that has one, so an update knows
    /// what was taken out (decision 1725).
    public static func removal(of featureIDs: [String], in room: Room) -> RoomAnswer {
        let uids = featureIDs.compactMap { id in room.placedFeature(id)?.sourceUID.map { (id, $0) } }
        return .removeFixedFeatures(
            featureIDs: featureIDs, sourceUIDs: Dictionary(uids, uniquingKeysWith: { first, _ in first }))
    }

    /// Whether two features would be in the same place: more than 1 cm into each other on the plan and in height.
    static func overlap(_ first: FixedFeature, _ second: FixedFeature) -> Bool {
        min(first.top, second.top) - max(first.bottom, second.bottom) > 0.01
            && first.footprint.shape.overlaps(second.footprint.shape, tolerance: 0.01)
    }
}
