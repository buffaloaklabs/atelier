import Foundation

// MARK: - What is built into a closet (decision 1810)

/// A closet's built-ins are in `Closet.fixedFeatures`, never in `Room.fixedFeatures`, so a reader of the room's own list
/// (a rule, a prompt, the headset's copy) sees the room as it would be without them. What has to know them all asks here.
extension Room {
    /// The room's own fixed features, then each closet's, in the room's closet order.
    public var allFixedFeatures: [FixedFeature] {
        fixedFeatures + (closets ?? []).flatMap { $0.fixedFeatures ?? [] }
    }

    /// The fixed feature with this ID, in the room or in one of its closets.
    public func placedFeature(_ id: String) -> FixedFeature? {
        fixedFeature(id) ?? closet(holding: id)?.fixedFeature(id)
    }

    /// The closet the fixed feature `featureID` is built into; `nil` for one of the room's own and for none.
    public func closet(holding featureID: String) -> Closet? {
        closets?.first { $0.fixedFeature(featureID) != nil }
    }

    /// Changes the fixed feature `id` where it is; nothing when the room and its closets have none.
    mutating func changeFeature(_ id: String, _ change: (inout FixedFeature) -> Void) {
        if let index = fixedFeatures.firstIndex(where: { $0.id == id }) {
            change(&fixedFeatures[index])
            return
        }
        for position in (closets ?? []).indices {
            guard let index = closets?[position].fixedFeatures?.firstIndex(where: { $0.id == id }) else { continue }
            if var feature = closets?[position].fixedFeatures?[index] {
                change(&feature)
                closets?[position].fixedFeatures?[index] = feature
            }
            return
        }
    }

    /// Adds `feature` to the closet `closetID`, or to the room itself for `nil`.
    mutating func addFeature(_ feature: FixedFeature, toCloset closetID: String?) {
        guard let closetID else {
            fixedFeatures.append(feature)
            return
        }
        guard let position = closets?.firstIndex(where: { $0.id == closetID }) else { return }
        let earlier = closets?[position].fixedFeatures ?? []
        closets?[position].fixedFeatures = earlier + [feature]
    }

    /// Takes the fixed features `ids` out of the room and its closets.
    mutating func removeFeatures(_ ids: [String]) {
        fixedFeatures.removeAll { ids.contains($0.id) }
        for position in (closets ?? []).indices {
            let left = (closets?[position].fixedFeatures ?? []).filter { !ids.contains($0.id) }
            closets?[position].fixedFeatures = left.isEmpty ? nil : left
        }
    }
}

extension Closet {
    /// The fixed feature with this ID built into the closet, if any.
    public func fixedFeature(_ id: String) -> FixedFeature? {
        fixedFeatures?.first { $0.id == id }
    }

    /// The closet as a `setCloset` answer carries it: without its built-ins, which that answer keeps as they are.
    public var withoutFixedFeatures: Closet {
        var copy = self
        copy.fixedFeatures = nil
        return copy
    }
}
