import AtelierCore
import Foundation

/// A length several features may share, as a person types it: empty while they differ, and each then keeps its own.
public struct SharedLengthEntry: Sendable, Equatable {
    /// What the features have when they are alike to the millimeter, else `nil`.
    public let original: Double?
    public var text: String

    init(_ lengths: [Double]) {
        let first = lengths.first
        original = lengths.allSatisfy { abs($0 - (first ?? 0)) < 0.001 } ? first : nil
        text = Self.shown(original)
    }

    private static func shown(_ length: Double?) -> String {
        length.map(Length.feetAndInches) ?? ""
    }

    public var isEdited: Bool {
        text.trimmingCharacters(in: .whitespaces) != Self.shown(original)
    }
}

/// The built-in sheet's fields for several fixed features at once (decision 1731): the height, the depth and the height
/// above the floor they share, and a move along the wall. Widths are changed one at a time.
public struct BuiltInSetForm: Sendable, Equatable {
    public let features: [FixedFeature]
    public var height: SharedLengthEntry
    public var depth: SharedLengthEntry
    public var bottom: SharedLengthEntry
    /// How far to move them along `wallID`, and whether to the left as seen facing it.
    public var move = LengthEntry(0)
    public var movesLeft = true
    /// The one wall they all stand on; `nil` when they do not, and they are then not moved together.
    public let wallID: String?
    /// The closet they stand in; `nil` for the room.
    public let closetID: String?

    init(_ features: [FixedFeature], in room: Room) {
        self.features = features
        height = SharedLengthEntry(features.map(\.height))
        depth = SharedLengthEntry(features.map(\.footprint.depth))
        bottom = SharedLengthEntry(features.map(\.bottom))
        closetID = features.first.flatMap { room.closet(holding: $0.id)?.id }
        let within = room.space(inCloset: closetID)?.walls ?? []
        let walls = features.map { CabinetRuns.wall(behind: $0.footprint, in: within)?.id }
        wallID = Set(walls).count == 1 ? walls.first ?? nil : nil
    }

    /// Each feature as the fields describe it; `nil` while a field holds no usable length.
    func changed(in room: Room) -> [FixedFeature]? {
        guard let distance = BuiltInForm.length(move, mayBeZero: true) else { return nil }
        var changed: [FixedFeature] = []
        for feature in features {
            var form = BuiltInForm.changing(feature, in: room)
            if height.isEdited { form.height.text = height.text }
            if depth.isEdited { form.depth.text = depth.text }
            if bottom.isEdited { form.bottom.text = bottom.text }
            if distance != 0, case .wall(let id, let offset) = form.place {
                form.place = .wall(
                    wallID: id, offset: LengthEntry(offset.original + (movesLeft ? distance : -distance)))
            }
            guard let feature = form.feature(in: room) else { return nil }
            changed.append(feature)
        }
        return changed
    }

    /// The first reason Save is off, in words; `nil` when it may be saved.
    func problem(in room: Room) -> String? {
        for (name, entry, mayBeZero) in [
            ("depth", depth, false), ("height", height, false), ("height above the floor", bottom, true),
        ] where entry.isEdited {
            var typed = LengthEntry(-1)
            typed.text = entry.text
            if BuiltInForm.length(typed, mayBeZero: mayBeZero) == nil { return BuiltInText.enterLength(name) }
        }
        guard let changed = changed(in: room) else { return BuiltInText.enterLength("move along the wall") }
        return BuiltInForm.problem(with: changed, inCloset: closetID, of: room)
    }
}

/// What the built-in sheet is editing: one feature, or several at once.
public enum BuiltInDraft: Sendable, Equatable {
    case one(BuiltInForm)
    case several(BuiltInSetForm)

    /// The features `ids` of `room` or of one of its closets, or a new one for none. `nil` when the room has none of
    /// them, when they do not all stand in one place, and for those of a closet whose doors have no place on it.
    public init?(_ ids: [String], in room: Room) {
        let features = ids.compactMap(room.placedFeature)
        if !features.isEmpty {
            guard let closetID = room.sharedCloset(of: features.map(\.id)), room.space(inCloset: closetID) != nil
            else { return nil }
        }
        if ids.isEmpty {
            self = .one(.adding(to: room))
        } else if features.count == 1 {
            self = .one(.changing(features[0], in: room))
        } else if features.count > 1 {
            self = .several(BuiltInSetForm(features, in: room))
        } else {
            return nil
        }
    }

    /// The closet the fields measure in; `nil` for the room.
    public var closetID: String? {
        switch self {
        case .one(let form): form.closetID
        case .several(let form): form.closetID
        }
    }

    /// The features as the fields describe them, for the preview; `nil` while a field holds no usable length.
    public func features(in room: Room) -> [FixedFeature]? {
        switch self {
        case .one(let form): form.feature(in: room).map { [$0] }
        case .several(let form): form.changed(in: room)
        }
    }

    public func problem(in room: Room) -> String? {
        switch self {
        case .one(let form): form.problem(in: room)
        case .several(let form): form.problem(in: room)
        }
    }

    /// One `setFixedFeatures` answer with the features that changed, or with all of them when none did; `nil` with a
    /// problem.
    public func answer(in room: Room) -> RoomAnswer? {
        guard problem(in: room) == nil, let features = features(in: room) else { return nil }
        let changed = features.filter { feature in
            guard var stored = room.placedFeature(feature.id) else { return true }
            stored.origin = feature.origin
            return stored != feature
        }
        // Only a new one is told its closet: a stored one stays where it is.
        let isNew = features.contains { room.placedFeature($0.id) == nil }
        return .setFixedFeatures(changed.isEmpty ? features : changed, closetID: isNew ? closetID : nil)
    }

    /// What Save would do besides, in words: another built-in it would stand in, and a top's finish that goes with it.
    public func notes(in room: Room) -> [String] {
        guard let features = features(in: room) else { return [] }
        let ids = Set(features.map(\.id))
        var notes: [String] = []
        let inTheWay = (room.space(inCloset: closetID)?.fixedFeatures ?? []).filter { other in
            !ids.contains(other.id)
                && features.contains { feature in
                    BuiltInChanges.overlap(feature, other)
                        && !(room.placedFeature(feature.id).map { BuiltInChanges.overlap($0, other) } ?? false)
                }
        }
        if !inTheWay.isEmpty { notes.append(BuiltInText.overlaps(inTheWay.map(\.id))) }
        for feature in features where feature.counterFinish == nil {
            if let finish = room.placedFeature(feature.id)?.counterFinish {
                notes.append(BuiltInText.losesTop(feature.kind, finish))
            }
        }
        return notes
    }
}

/// The features one opening of the built-in sheet can change: each alone, then its kind in its run, then the run.
public struct BuiltInChoice: Sendable, Equatable, Identifiable {
    public var label: String
    public var featureIDs: [String]
    public var id: String { featureIDs.joined(separator: "/") }

    /// The choices of a row of the Built-ins group, whose features are `featureIDs`.
    public static func choices(for featureIDs: [String], in room: Room) -> [BuiltInChoice] {
        let features = featureIDs.compactMap(room.placedFeature)
        let singles = features.map {
            BuiltInChoice(label: BuiltInText.choice($0, among: features.count), featureIDs: [$0.id])
        }
        guard let first = features.first else { return [] }
        let wider = BuiltInFinishes.scopes(for: first.id, in: room)
            .filter { [.kindInRun, .run].contains($0.reach) && $0.featureIDs.count > 1 }
            .map { BuiltInChoice(label: $0.label, featureIDs: $0.featureIDs) }
        return singles + wider
    }
}
