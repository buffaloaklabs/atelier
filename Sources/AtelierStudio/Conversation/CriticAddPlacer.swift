import AtelierCore

/// Places an item the critic asks for by kind and zone (decision 1217) as the conversation's `add` does (decision
/// 1209): at the middle of the kind's `typicalSize`, where `PiecePlacing.findRoom` finds room, near the zone's floor
/// items, a rug under them. It has the requirement of `AtelierDesigner`'s `CriticAddPlacing`, which this module cannot import, so
/// `AtelierStudioModels` and `AtelierCLIKit` wrap it in a `ClosureCriticAddPlacer`.
public struct CriticAddPlacer: Sendable {
    public init() {}

    /// The new item, or `nil` when nowhere takes one without failing another hard rule, or the task was canceled.
    public func place(
        kind: FurnitureKind, zoneID: String, in layout: Layout, room: PreparedRoom, profile: DesignProfile?
    ) -> PlacedItem? {
        let place = AddResolution.near(kind, inZone: zoneID, in: layout)
        let found = PiecePlacing.findRoom(
            kind: kind, size: AddResolution.typicalSize(of: kind, in: layout), pieceID: nil, zoneID: zoneID,
            nearAny: place.near, under: place.under, in: layout, room: room, profile: profile,
            shouldStop: { Task.isCancelled })
        guard case .placed(let item, _) = found else { return nil }
        return item
    }
}
