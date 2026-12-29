import AtelierCore
import Foundation

/// Built-ins added to, changed in or taken out of a room by one answer, as an undo step holds it (decision 1911): each as
/// it was before and after, whole, so an undo gives back its MagicPlan uid, its finishes and where it came from, which a
/// `setFixedFeatures` answer alone would not.
public struct BuiltInStep: Sendable, Equatable {
    struct Item: Sendable, Equatable {
        /// `nil` for one that was added.
        var before: FixedFeature?
        /// `nil` for one that was taken out.
        var after: FixedFeature?
        /// The closet it is built into; `nil` for the room.
        var closetID: String?
        /// Its place in the room's or the closet's list.
        var index: Int
        /// The outline of the room or the closet it stands in.
        var outline: [Vec2]
    }

    var items: [Item]

    /// What `answer` changed between `before` and `after`; `nil` when that is no built-in.
    public init?(_ answer: RoomAnswer, from before: Room, to after: Room) {
        let ids: [String]
        switch answer {
        case .setFixedFeatures(let features, _): ids = features.map(\.id)
        case .removeFixedFeatures(let featureIDs, _): ids = featureIDs
        default: return nil
        }
        items = ids.compactMap { id in
            let (old, new) = (before.placedFeature(id), after.placedFeature(id))
            guard old != new else { return nil }
            let room = old == nil ? after : before
            let closet = room.closet(holding: id)
            let features = closet.map { $0.fixedFeatures ?? [] } ?? room.fixedFeatures
            return Item(
                before: old, after: new, closetID: closet?.id, index: features.firstIndex { $0.id == id } ?? 0,
                outline: closet?.outline ?? room.outline)
        }
        guard !items.isEmpty else { return nil }
    }

    /// "Add island-2", "Change baseCabinet-2", "Remove 12 Built-Ins".
    var name: String {
        let verb =
            items.allSatisfy { $0.before == nil } ? "Add" : items.allSatisfy { $0.after == nil } ? "Remove" : "Change"
        let id = items.count == 1 ? (items[0].after ?? items[0].before)?.id : nil
        return "\(verb) \(id ?? "\(items.count) Built-Ins")"
    }

    /// `room` with each built-in as it was before the change, or with `undoing` false as it was after it. `nil` when that
    /// would undo more than the change: one is no longer as the change left it, another now has its ID or MagicPlan uid, or
    /// the room or closet it stands in is gone or has another shape. A finish given to one since a change of its place or
    /// size stays, since no undo step holds a finish; one added and finished since is not taken out.
    func applied(to room: Room, undoing: Bool) -> Room? {
        var result = room
        for item in items.sorted(by: { $0.index < $1.index }) {
            let (from, to) = undoing ? (item.after, item.before) : (item.before, item.after)
            guard Self.outline(of: item.closetID, in: room) == item.outline else { return nil }
            switch (from, to) {
            case (nil, let feature?):
                let isTaken = room.allFixedFeatures.contains {
                    $0.id == feature.id || ($0.sourceUID != nil && $0.sourceUID == feature.sourceUID)
                }
                guard !isTaken else { return nil }
                Self.edit(item.closetID, of: &result) { $0.insert(feature, at: min(item.index, $0.count)) }
            case (let feature?, nil):
                guard room.placedFeature(feature.id) == feature, room.closet(holding: feature.id)?.id == item.closetID
                else { return nil }
                Self.edit(item.closetID, of: &result) { $0.removeAll { $0.id == feature.id } }
            case (let feature?, var changed?):
                guard let stored = room.placedFeature(feature.id), Self.shape(of: stored) == Self.shape(of: feature),
                    stored.sourceUID == feature.sourceUID, room.closet(holding: feature.id)?.id == item.closetID
                else { return nil }
                changed.bodyFinish = stored.bodyFinish
                if feature.kind.takesCounter {
                    changed.counterFinish = changed.kind.takesCounter ? stored.counterFinish : nil
                }
                Self.edit(item.closetID, of: &result) { features in
                    features = features.map { $0.id == changed.id ? changed : $0 }
                }
            case (nil, nil): return nil
            }
        }
        result.schemaVersion = result.lowestSchemaVersion
        return result
    }

    /// What the undo, or the redo, records: one line for what it takes out, or one for what it sets in the room and one for
    /// each closet it adds to.
    func answers(undoing: Bool) -> [RoomAnswer] {
        let pairs = items.map { undoing ? ($0.after, $0.before, $0.closetID) : ($0.before, $0.after, $0.closetID) }
        var answers: [RoomAnswer] = []
        let removed = pairs.filter { $0.1 == nil }.compactMap(\.0)
        if !removed.isEmpty {
            let uids = removed.compactMap { feature in feature.sourceUID.map { (feature.id, $0) } }
            answers.append(
                .removeFixedFeatures(
                    featureIDs: removed.map(\.id), sourceUIDs: Dictionary(uids, uniquingKeysWith: { first, _ in first })
                ))
        }
        // An answer names a closet only for what it adds there (decision 1811).
        var closets: [String?] = []
        for pair in pairs where pair.1 != nil {
            let closetID = pair.0 == nil ? pair.2 : nil
            if !closets.contains(closetID) { closets.append(closetID) }
        }
        for closetID in closets {
            let features = pairs.filter { ($0.0 == nil ? $0.2 : nil) == closetID }.compactMap(\.1)
            answers.append(.setFixedFeatures(features, closetID: closetID))
        }
        return answers
    }

    private static func outline(of closetID: String?, in room: Room) -> [Vec2]? {
        guard let closetID else { return room.outline }
        return room.closet(closetID)?.outline
    }

    /// Its kind, place and size, which a change sets, without what it keeps.
    private static func shape(of feature: FixedFeature) -> FixedFeature {
        var shape = feature
        shape.bodyFinish = nil
        shape.counterFinish = nil
        shape.sourceUID = nil
        shape.origin = .annotated
        return shape
    }

    private static func edit(_ closetID: String?, of room: inout Room, _ change: (inout [FixedFeature]) -> Void) {
        guard let closetID else { return change(&room.fixedFeatures) }
        guard let position = room.closets?.firstIndex(where: { $0.id == closetID }) else { return }
        var features = room.closets?[position].fixedFeatures ?? []
        change(&features)
        room.closets?[position].fixedFeatures = features.isEmpty ? nil : features
    }
}
