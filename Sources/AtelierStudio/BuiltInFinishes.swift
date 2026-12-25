import AtelierCore
import Foundation

/// A row of the inspector's Built-ins group (decision 1377): the cabinets of one kind in one run, or one other
/// feature.
public struct BuiltInRow: Sendable, Equatable, Identifiable {
    /// The run's ID and the kind, "run:baseCabinet-1/baseCabinet", or the feature's ID.
    public var id: String
    /// "Base cabinets · wall-2 · 4", "Island · island-1", "Fireplace · fireplace-1".
    public var title: String
    /// In run order.
    public var featureIDs: [String]
    /// What their bodies are finished in.
    public var body: Finish

    /// What several features are finished in together.
    public enum Finish: Sendable, Equatable {
        case notSet
        case one(SurfaceFinish)
        /// Not all alike; one with a finish beside one without counts too.
        case mixed

        /// What the bodies of `features` are finished in.
        init(_ features: [FixedFeature]) {
            let first = features.first?.bodyFinish
            guard features.allSatisfy({ $0.bodyFinish == first }) else {
                self = .mixed
                return
            }
            self = first.map(Finish.one) ?? .notSet
        }
    }

    public init(id: String, title: String, featureIDs: [String], body: Finish) {
        self.id = id
        self.title = title
        self.featureIDs = featureIDs
        self.body = body
    }
}

/// The features one save of the finish sheet reaches (decision 1377).
public struct FeatureFinishScope: Sendable, Equatable, Identifiable {
    /// Narrow to wide.
    public enum Reach: String, Sendable, CaseIterable { case feature, kindInRun, run, kindInRoom, allCabinetry }
    public var reach: Reach
    public var featureIDs: [String]
    /// "This cabinet", "The base cabinets of this run (4)", "This run (7)", "Every base cabinet in the room (6)", "All
    /// cabinetry in the room (9)".
    public var label: String
    public var id: String { reach.rawValue }

    public init(reach: Reach, featureIDs: [String], label: String) {
        self.reach = reach
        self.featureIDs = featureIDs
        self.label = label
    }
}

/// The finishes of a room's built-in cabinets, by run and kind (decision 1377). Only the body's: nothing here reads or
/// changes a counter's.
public enum BuiltInFinishes {
    /// Where cabinets can stand together: the room, or a closet of it. No run goes through a closet's wall, and no
    /// scope reaches from one into the other (decision 1814).
    private struct Space {
        var closet: Closet?
        var features: [FixedFeature]
        var walls: [Wall]

        init(_ room: Room, closet: Closet?) {
            self.closet = closet
            features = closet.map { $0.fixedFeatures ?? [] } ?? room.fixedFeatures
            // An empty closet's walls are read by nothing.
            walls = features.isEmpty ? [] : room.space(inCloset: closet?.id)?.walls ?? []
        }

        /// "room" or "closet", as a scope's label ends.
        var word: String { closet == nil ? "room" : "closet" }
    }

    /// The room's own rows, then each closet's, whose titles name the closet (decision 1814). In each, one row per run and
    /// kind, in run order, then one per feature outside every run, with or without a `bodyFinish`, so one that was
    /// cleared can be set again (decision 1472). A vent or an outlet has a row only with one.
    public static func rows(in room: Room) -> [BuiltInRow] {
        rows(of: Space(room, closet: nil)) + (room.closets ?? []).flatMap { rows(of: Space(room, closet: $0)) }
    }

    private static func rows(of space: Space) -> [BuiltInRow] {
        let runs = CabinetRuns.find(among: space.features, walls: space.walls)
        let features = Dictionary(space.features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var rows: [BuiltInRow] = []
        for run in runs {
            let members = run.memberIDs.compactMap { features[$0] }
            for kind in FixedFeature.Kind.allCases {
                let alike = members.filter { $0.kind == kind }
                guard !alike.isEmpty else { continue }
                rows.append(
                    BuiltInRow(
                        id: "\(run.id)/\(kind.rawValue)", title: title(of: alike, in: space),
                        featureIDs: alike.map(\.id), body: BuiltInRow.Finish(alike)))
            }
        }
        // Two runs along one wall, or in one closet, would read alike.
        for title in Set(rows.map(\.title)) where rows.filter({ $0.title == title }).count > 1 {
            for index in rows.indices where rows[index].title == title {
                rows[index].title += " from \(rows[index].featureIDs[0])"
            }
        }
        let inRuns = Set(runs.flatMap(\.memberIDs))
        let others = space.features.filter { feature in
            !inRuns.contains(feature.id) && (feature.bodyFinish != nil || ![.vent, .outlet].contains(feature.kind))
        }
        rows += others.map {
            BuiltInRow(id: $0.id, title: title(of: [$0], in: space), featureIDs: [$0.id], body: BuiltInRow.Finish([$0]))
        }
        return rows
    }

    /// Narrow to wide, leaving out a reach whose set equals a narrower one's. A feature that is not cabinetry has
    /// `feature` alone, and one the room does not have has none. A closet's reaches no further than its closet.
    public static func scopes(for featureID: String, in room: Room) -> [FeatureFinishScope] {
        guard let feature = room.placedFeature(featureID) else { return [] }
        let isCabinet = [.baseCabinet, .wallCabinet, .tallCabinet].contains(feature.kind)
        var scopes = [
            FeatureFinishScope(
                reach: .feature, featureIDs: [featureID],
                label: "This \(isCabinet ? "cabinet" : words(feature.kind, count: 1))")
        ]
        guard feature.kind.isCabinetry else { return scopes }
        let space = Space(room, closet: room.closet(holding: featureID))
        let run =
            CabinetRuns.find(among: space.features, walls: space.walls).first { $0.memberIDs.contains(featureID) }?
            .memberIDs.compactMap(room.placedFeature) ?? [feature]
        let cabinetry = space.features.filter(\.kind.isCabinetry)
        let isKind = { (other: FixedFeature) in other.kind == feature.kind }
        let kinds = words(feature.kind, count: 2)
        let everyKind = feature.kind == .shelving ? "All \(kinds)" : "Every \(words(feature.kind, count: 1))"
        let wider: [(FeatureFinishScope.Reach, [FixedFeature], String)] = [
            (.kindInRun, run.filter(isKind), "The \(kinds) of this run"), (.run, run, "This run"),
            (.kindInRoom, cabinetry.filter(isKind), "\(everyKind) in the \(space.word)"),
            (.allCabinetry, cabinetry, "All cabinetry in the \(space.word)"),
        ]
        for (reach, features, label) in wider {
            let ids = features.map(\.id)
            guard !scopes.contains(where: { Set($0.featureIDs) == Set(ids) }) else { continue }
            scopes.append(FeatureFinishScope(reach: reach, featureIDs: ids, label: "\(label) (\(ids.count))"))
        }
        return scopes
    }

    /// What the scope's features are finished in now.
    public static func finish(of scope: FeatureFinishScope, in room: Room) -> BuiltInRow.Finish {
        BuiltInRow.Finish(scope.featureIDs.compactMap(room.placedFeature))
    }

    /// The answer a save writes, with the counters kept: `finish` for every body of the scope, or `nil` to clear them;
    /// `nil` when `finish` equals what every feature of the scope already has.
    public static func answer(_ finish: SurfaceFinish?, for scope: FeatureFinishScope, in room: Room) -> RoomAnswer? {
        let features = scope.featureIDs.map(room.placedFeature)
        guard features.contains(where: { $0 == nil || $0?.bodyFinish != finish }) else { return nil }
        return .featureFinishes(
            featureIDs: scope.featureIDs, body: finish.map(FinishChange.set) ?? .clear, counter: .keep)
    }

    /// "The island island-1 is no longer in this room, so the finish was not saved." for features gone from it.
    public static func gone(_ features: [FixedFeature]) -> String {
        let kinds = Set(features.map(\.kind))
        let what = kinds.count == 1 ? words(features[0].kind, count: features.count) : "built-ins"
        return
            "The \(what) \(RoomUpdateText.list(features.map(\.id))) \(features.count == 1 ? "is" : "are") no longer in "
            + "this room, so the finish was not saved."
    }

    /// "Base cabinets · wall-2 · 4" for several, "Island · island-1" for one; in a closet "Built-in shelving · Walk-in · 2" and
    /// "Base cabinet · baseCabinet-1 · Walk-in", since its walls have no names a person knows.
    private static func title(of features: [FixedFeature], in space: Space) -> String {
        let what = words(features[0].kind, count: features.count)
        let name = what.prefix(1).uppercased() + what.dropFirst()
        if let closet = space.closet.map(ClosetText.title) {
            return "\(name) · "
                + (features.count > 1 ? "\(closet) · \(features.count)" : "\(features[0].id) · \(closet)")
        }
        guard features.count > 1 else { return "\(name) · \(features[0].id)" }
        let found = Set(CabinetRuns.find(among: features, walls: space.walls).flatMap(\.wallIDs))
        let walls = space.walls.map(\.id).filter(found.contains)
        return ([name] + (walls.isEmpty ? [] : [RoomUpdateText.list(walls)]) + ["\(features.count)"])
            .joined(separator: " · ")
    }

    private static func words(_ kind: FixedFeature.Kind, count: Int) -> String {
        FeatureProposalGroups.words(for: kind, count: count)
    }
}
