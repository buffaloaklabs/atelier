import AtelierCore

/// What the anchored viewer is sent of a room's cabinetry: what stands on the floor, as built-ins (decision 1370). The
/// headset draws over the real room and draws no fixed feature, and a headset running an older build refuses a room at
/// `Room.cabinetrySchemaVersion` and cannot read its kinds.
public enum HeadsetCabinetry {
    /// `room` with each cabinet kind a `builtIn`, no feature's elevation, finishes or source ID, and no hung feature but
    /// one a zone of `layout` faces, at the lowest version that then holds it. `layout` stays valid in it. A room with
    /// nothing of `cabinetrySchemaVersion` is returned as given.
    public static func stripped(_ room: Room, for layout: Layout) -> Room {
        guard room.fixedFeatures.contains(where: \.needsCabinetryVersion) else { return room }
        // A zone's focal point is the one place a layout names a fixed feature.
        let faced = Set(
            layout.zones.compactMap { zone -> String? in
                guard case .feature(let id) = zone.focalPoint else { return nil }
                return id
            })
        var copy = room
        copy.fixedFeatures = room.fixedFeatures.compactMap { feature in
            guard !hangs(feature) || faced.contains(feature.id) else { return nil }
            var plain = feature
            if feature.kind.isLaterKind { plain.kind = .builtIn }
            plain.elevation = nil
            plain.bodyFinish = nil
            plain.counterFinish = nil
            plain.sourceUID = nil
            return plain
        }
        copy.schemaVersion = copy.lowestSchemaVersion
        return copy
    }

    /// Whether a feature hangs clear of the floor; a wall cabinet does even while its elevation is not known (decision
    /// 1363).
    private static func hangs(_ feature: FixedFeature) -> Bool {
        feature.isOverhead || (feature.kind == .wallCabinet && !feature.blocksFloor)
    }
}
