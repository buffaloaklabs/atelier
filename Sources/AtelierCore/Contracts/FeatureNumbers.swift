/// Names fixed features new to a room `<kind>-<n>`, above every number any feature, reference or earlier room has used
/// (decisions 1054 and 1725).
public struct FeatureNumbers: Sendable, Equatable {
    private var highest: [FixedFeature.Kind: Int] = [:]

    /// `usedIDs` are the IDs used besides those of the room's features, its closets, what is built into them and its openings: a door may be called
    /// `closet-1`, and a feature's kind can be `closet`.
    public init(room: Room, usedIDs: Set<String> = []) {
        let ids = usedIDs.union(room.allFixedFeatures.map(\.id)).union((room.closets ?? []).map(\.id))
            .union(room.openings.map(\.id))
        for kind in FixedFeature.Kind.allCases {
            let prefix = "\(kind.rawValue)-"
            highest[kind] =
                ids.compactMap { $0.hasPrefix(prefix) ? Int($0.dropFirst(prefix.count)) : nil }.max() ?? 0
        }
    }

    /// `feature` with the next ID of its kind.
    public mutating func named(_ feature: FixedFeature) -> FixedFeature {
        let number = highest[feature.kind, default: 0] + 1
        highest[feature.kind] = number
        var feature = feature
        feature.id = "\(feature.kind.rawValue)-\(number)"
        return feature
    }
}
