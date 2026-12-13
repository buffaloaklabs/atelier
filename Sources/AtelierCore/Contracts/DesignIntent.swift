import Foundation

/// What a design should contain and how its items relate, without coordinates. The solver turns it into placements.
///
/// Version 2 adds an item of a later kind (`FurnitureKind.laterKinds`, decisions 836 and 837). An intent is written at
/// the lowest version that holds it (`schemaVersion(for:)`, which `init` applies), so an intent without one stays
/// version 1.
public struct DesignIntent: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    /// The lowest version that holds `items`: 2 when any is of a later kind, else 1.
    public static func schemaVersion(for items: [ItemIntent]) -> Int {
        items.contains { $0.kind.isLaterKind } ? 2 : 1
    }

    public var schemaVersion: Int
    public var zones: [ZoneIntent]
    public var items: [ItemIntent]
    public var relationships: [Relationship]
    public var style: StyleDirection?
    public var rationale: String

    public init(
        schemaVersion: Int? = nil,
        zones: [ZoneIntent],
        items: [ItemIntent],
        relationships: [Relationship],
        style: StyleDirection? = nil,
        rationale: String
    ) {
        self.schemaVersion = schemaVersion ?? DesignIntent.schemaVersion(for: items)
        self.zones = zones
        self.items = items
        self.relationships = relationships
        self.style = style
        self.rationale = rationale
    }
}

/// A zone the design should have.
public struct ZoneIntent: Codable, Sendable, Equatable {
    public var id: String
    public var purpose: ZonePurpose
    public var focalPoint: FocalPoint?

    public init(id: String, purpose: ZonePurpose, focalPoint: FocalPoint? = nil) {
        self.id = id
        self.purpose = purpose
        self.focalPoint = focalPoint
    }
}

/// An item the design should have, with the sizes it may take.
public struct ItemIntent: Codable, Sendable, Equatable {
    public var id: String
    public var kind: FurnitureKind
    public var zoneID: String
    public var widthRange: LengthRange
    public var depthRange: LengthRange
    public var heightRange: LengthRange
    public var required: Bool
    /// Anchors are placed first; everything else is placed relative to them.
    public var isAnchor: Bool
    public var mount: Mount

    public init(
        id: String,
        kind: FurnitureKind,
        zoneID: String,
        widthRange: LengthRange,
        depthRange: LengthRange,
        heightRange: LengthRange,
        required: Bool,
        isAnchor: Bool,
        mount: Mount
    ) {
        self.id = id
        self.kind = kind
        self.zoneID = zoneID
        self.widthRange = widthRange
        self.depthRange = depthRange
        self.heightRange = heightRange
        self.required = required
        self.isAnchor = isAnchor
        self.mount = mount
    }
}

/// An inclusive range of lengths in meters.
public struct LengthRange: Codable, Sendable, Equatable, Hashable {
    public var min: Double
    public var max: Double

    public init(min: Double, max: Double) {
        self.min = min
        self.max = max
    }

    public func contains(_ value: Double) -> Bool {
        value >= min && value <= max
    }
}
