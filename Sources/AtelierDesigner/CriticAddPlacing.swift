import AtelierCore

/// Where an item a critic asks for goes (decision 1217): the critic names a kind and a zone, and Core finds the size
/// and the place. `CriticAddPlacer` in `AtelierStudio`, which cannot import this module, does the work behind a
/// `ClosureCriticAddPlacer`.
public protocol CriticAddPlacing: Sendable {
    /// A new item of `kind` in the zone `zoneID` of `layout`, with an ID the layout does not hold; `nil` when nowhere
    /// takes one without failing a hard rule the layout did not already fail.
    func place(
        kind: FurnitureKind, zoneID: String, in layout: Layout, room: PreparedRoom, profile: DesignProfile?
    ) -> PlacedItem?
}

/// A `CriticAddPlacing` over a closure with the protocol's arguments, in its order.
public struct ClosureCriticAddPlacer: CriticAddPlacing {
    public typealias Place =
        @Sendable (FurnitureKind, _ zoneID: String, Layout, PreparedRoom, DesignProfile?) -> PlacedItem?

    private let body: Place

    public init(_ body: @escaping Place) {
        self.body = body
    }

    public func place(
        kind: FurnitureKind, zoneID: String, in layout: Layout, room: PreparedRoom, profile: DesignProfile?
    ) -> PlacedItem? {
        body(kind, zoneID, layout, room, profile)
    }
}
