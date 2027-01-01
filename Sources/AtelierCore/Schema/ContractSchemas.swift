import Foundation

/// The JSON Schemas of every contract, generated into `schemas/`.
public enum ContractSchemas {
    /// The top-level contracts, one schema file each.
    public static let all: [(name: String, schema: JSONSchema)] = [
        (Room.schemaName, Room.jsonSchema),
        (Layout.schemaName, Layout.jsonSchema),
        (DesignIntent.schemaName, DesignIntent.jsonSchema),
        (EditOperation.schemaName, EditOperation.jsonSchema),
        (ProjectManifest.schemaName, ProjectManifest.jsonSchema),
        (HouseManifest.schemaName, HouseManifest.jsonSchema),
        (GroundTruth.schemaName, GroundTruth.jsonSchema),
        (HistoryEntry.schemaName, HistoryEntry.jsonSchema),
        (DesignBrief.schemaName, DesignBrief.jsonSchema),
        (DesignProfile.schemaName, DesignProfile.jsonSchema),
        (LearnedTargets.schemaName, LearnedTargets.jsonSchema),
        (PieceList.schemaName, PieceList.jsonSchema),
        (CatalogEntry.schemaName, CatalogEntry.jsonSchema),
        (CatalogLine.schemaName, CatalogLine.jsonSchema),
        (PluginManifest.schemaName, PluginManifest.jsonSchema),
    ]

    /// Every schema-described type by name, for resolving `ref`s.
    public static let definitions: [String: JSONSchema] = {
        let types: [any SchemaDescribed.Type] = [
            Vec2.self, OrientedBox.self, Wall.self, DoorSwing.self, Opening.self, FixedFeature.self,
            CaptureProvenance.self, Closet.self, Room.self, ItemSize.self, PlacedItem.self, FocalPoint.self, Zone.self,
            CritiqueNote.self, LayoutProvenance.self, NamedColor.self, Palette.self, LightingLayers.self,
            StyleDirection.self, FindingIdentity.self, IgnoredFinding.self, Layout.self,
            LengthRange.self, ZoneIntent.self, ItemIntent.self, Relationship.self, DesignIntent.self,
            AlternativeScope.self, EditOperation.self, VariantInfo.self, ProjectManifest.self, HouseManifest.self,
            HistoryEntry.self, EditRequestRecord.self, RoomTypeChange.self, RoomUpdateRecord.self, RoomAnswer.self,
            DesignBrief.self, ProfileSource.self, Tendency.self, GuidanceEntry.self, ProfileSelection.self,
            DesignProfile.self, LearnedTargets.self, Piece.self, PieceList.self, PieceAssignment.self,
            Money.self, PriceSighting.self, OutlineBounds.self, CatalogProvenance.self, CatalogEntry.self,
            GenerationInput.self, GenerationInput.Edit.self,
            SelectedOption.self, ProductSelection.self, LabColor.self, AppliedFinish.self, RetextureRecord.self,
            SuggestionOrigin.self, PieceStyle.self, StyleJudgment.self,
            SurfaceFinish.self, WallFinish.self, RoomSurfaces.self, SurfaceImage.self, SurfaceTile.self,
            WindowCovering.self, CoveringProduct.self, CoveringTexture.self, CoveringConstruction.self,
            OpeningCovering.self, OpeningSourceUID.self, NewClosetDoor.self,
            FinishChange.self,
            CatalogTerms.self, CatalogHeader.self, CatalogFetchGroup.self, CatalogOffer.self, CatalogMedia.self,
            CatalogOption.self,
            CatalogIdentifier.self, FeedDimensionsText.self, CatalogVariant.self, CatalogProduct.self,
            PluginManifest.self, PluginTerms.self, PluginNetwork.self, PluginSetting.self, PluginFeed.self,
            PluginPagination.self, PluginPages.self, PluginProgram.self,
            FieldSpec.self,
        ]
        let captureTypes: [any SchemaDescribed.Type] = [
            GroundTruth.WallTruth.self, GroundTruth.OpeningTruth.self, GroundTruth.self,
        ]
        return (types + captureTypes).reduce(into: [:]) { $0[$1.schemaName] = $1.jsonSchema }
    }()

    /// Each top-level contract's schema file: `<Name>.schema.json` and its bytes.
    public static func files() -> [(name: String, data: Data)] {
        all.map { ("\($0.name).schema.json", $0.schema.encoded(definitions: definitions)) }
    }
}

// MARK: - Building blocks

extension SchemaDescribed {
    static var reference: JSONSchema {
        .ref(schemaName)
    }
}

extension JSONSchema {
    /// An object whose every property is required except those in `optional`, with no other properties allowed.
    static func record(
        _ properties: [String: JSONSchema],
        optional: Set<String> = [],
        description: String? = nil
    ) -> JSONSchema {
        .object(
            properties: properties,
            required: properties.keys.filter { !optional.contains($0) }.sorted(),
            additionalProperties: false,
            description: description)
    }

    /// One alternative of a tagged union: `{"type": tag, …properties}`.
    static func tagged(_ tag: String, _ properties: [String: JSONSchema] = [:], optional: Set<String> = [])
        -> JSONSchema
    {
        var properties = properties
        properties["type"] = .const(tag)
        return record(properties, optional: optional)
    }

    static func cases<Value: CaseIterable & RawRepresentable>(
        of type: Value.Type,
        description: String? = nil
    ) -> JSONSchema where Value.RawValue == String {
        .string(enum: type.allCases.map(\.rawValue), pattern: nil, description: description)
    }

    static let identifier = JSONSchema.string(enum: nil, pattern: "^\\S+$", description: nil)
    static let text = JSONSchema.string(enum: nil, pattern: nil, description: nil)
    /// One line of 1 to `maximum` characters with no control character (a plugin manifest's words for a person).
    static func plainText(maximum: Int) -> JSONSchema {
        .string(
            enum: nil, pattern: "^[^\\u0000-\\u001f\\u007f]{1,\(maximum)}$",
            description: "One line, at most \(maximum) characters, with no control character.")
    }
    static let date = JSONSchema.string(
        enum: nil, pattern: "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}(\\.\\d+)?(Z|[+-]\\d{2}:\\d{2})$",
        description: "ISO 8601 date and time.")
    static let meters = JSONSchema.number(minimum: nil, maximum: nil, description: "Meters.")
    static let positiveMeters = JSONSchema.number(
        minimum: nil, maximum: nil, exclusiveMinimum: 0, description: "Meters, greater than zero.")
    static let nonNegativeMeters = JSONSchema.number(minimum: 0, maximum: nil, description: "Meters, zero or more.")
    static let yaw = JSONSchema.number(
        minimum: 0, maximum: nil, exclusiveMaximum: 360,
        description: "Degrees counterclockwise as seen from above, in [0, 360).")
    static let schemaVersion = JSONSchema.integer
    static let origin = JSONSchema.cases(
        of: ElementOrigin.self,
        description: "Where the element came from: detected by the capture, inferred by the extractor, or annotated "
            + "(entered or confirmed) by a person. Absent when unknown. Nothing that measures reads it.")
}

// MARK: - Geometry

extension Vec2: SchemaDescribed {
    public static let schemaName = "Vec2"
    public static var jsonSchema: JSONSchema {
        .record(
            ["x": .meters, "z": .meters],
            description: "A point on the floor plane in meters: +x points right and +z points down the page.")
    }
}

extension OrientedBox: SchemaDescribed {
    public static let schemaName = "OrientedBox"
    public static var jsonSchema: JSONSchema {
        .record(
            ["center": Vec2.reference, "width": .positiveMeters, "depth": .positiveMeters, "yawDegrees": .yaw],
            description: "A footprint: width along local x, depth along local z, front facing local +z.")
    }
}

// MARK: - Room

extension Wall: SchemaDescribed {
    public static let schemaName = "Wall"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "id": .identifier, "start": Vec2.reference, "end": Vec2.reference, "height": .positiveMeters,
                "origin": .origin,
            ],
            optional: ["origin"])
    }
}

extension DoorSwing: SchemaDescribed {
    public static let schemaName = "DoorSwing"
    public static var jsonSchema: JSONSchema {
        let hinge = JSONSchema.cases(of: Hinge.self, description: "Which end of the opening the hinge is on.")
        let direction = JSONSchema.cases(of: Direction.self)
        let leaves = JSONSchema.cases(
            of: Leaves.self, description: "One door in the opening, or a pair meeting in the middle; absent, one.")
        let unhinged = Style.allCases.filter { $0 != .hinged }.map(\.rawValue)
        return .oneOf([
            .record(
                [
                    "style": .const(Style.hinged.rawValue), "hinge": hinge, "direction": direction,
                    "leaves": .const(Leaves.single.rawValue),
                ],
                optional: ["leaves"],
                description: "A hinged door: hinge and direction are required."),
            .record(
                [
                    "style": .const(Style.hinged.rawValue), "hinge": hinge, "direction": direction,
                    "leaves": .const(Leaves.pair.rawValue),
                ],
                optional: ["hinge"],
                description: "A hinged pair of doors, one hinged at each end: direction is required, and hinge may be "
                    + "absent and is ignored when present."),
            .record(
                [
                    "style": .string(enum: unhinged, pattern: nil, description: nil), "hinge": hinge,
                    "direction": direction, "leaves": leaves,
                ],
                optional: ["hinge", "direction", "leaves"],
                description: "A sliding, pocket or bifold door: hinge and direction may be absent, and are ignored "
                    + "when present (a bifold door folds out of the room when direction is outward)."),
        ])
    }
}

extension Opening: SchemaDescribed {
    public static let schemaName = "Opening"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "id": .identifier,
                "kind": .cases(of: Kind.self),
                "wallID": .identifier,
                "offset": .number(
                    minimum: 0, maximum: nil, description: "Meters from the wall's start to the opening's near edge."),
                "width": .positiveMeters,
                "sillHeight": .nonNegativeMeters,
                "height": .positiveMeters,
                "swing": DoorSwing.reference,
                "origin": .origin,
                "glazed": .boolean,
                "sourceUID": .string(
                    enum: nil, pattern: "\\S",
                    description: "The source's own ID for the opening: a MagicPlan floor-level symbolInstance's uid."),
            ],
            optional: ["swing", "origin", "glazed", "sourceUID"])
    }
}

extension FixedFeature: SchemaDescribed {
    public static let schemaName = "FixedFeature"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "id": .identifier,
                "kind": .cases(of: Kind.self),
                "footprint": OrientedBox.reference,
                "height": .positiveMeters,
                "blocksFloor": .boolean,
                "origin": .origin,
                "elevation": .nonNegativeMeters,
                "bodyFinish": SurfaceFinish.reference,
                "counterFinish": SurfaceFinish.reference,
                "sourceUID": .string(enum: nil, pattern: "\\S", description: "The source's own ID for the feature."),
            ],
            optional: ["origin", "elevation", "bodyFinish", "counterFinish", "sourceUID"])
    }
}

extension CaptureProvenance: SchemaDescribed {
    public static let schemaName = "CaptureProvenance"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "source": .cases(of: Source.self),
                "capturedAt": .date,
                "notes": .text,
                "worldFromRoom": .array(
                    items: .number(
                        minimum: nil, maximum: nil,
                        description: "One of 16 values, column-major, of the room-to-world 4 × 4 matrix."),
                    minItems: 16, maxItems: 16),
            ],
            optional: ["notes", "worldFromRoom"])
    }
}

extension Closet: SchemaDescribed {
    public static let schemaName = "Closet"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "id": .identifier,
                "name": .text,
                "outline": .array(items: Vec2.reference, minItems: 3),
                "ceilingHeight": .positiveMeters,
                // No `minItems`: an `addCloset` answer adding the closet's only door names none (decision 1312); `Room`
                // validation still reports an empty list.
                "openingIDs": .array(items: .identifier, minItems: nil),
                "origin": .origin,
                "sourceUID": .string(enum: nil, pattern: "\\S", description: "The source's own ID for the closet."),
                "fixedFeatures": .array(items: FixedFeature.reference, minItems: 1),
            ],
            optional: ["name", "origin", "sourceUID", "fixedFeatures"],
            description: "A closet behind one of its room's walls, in the room's frame, reached through the room's "
                + "openings it names (decision 1310).")
    }
}

extension Room: SchemaDescribed {
    public static let schemaName = "Room"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "schemaVersion": .schemaVersion,
                "id": .identifier,
                "name": .text,
                "roomType": .cases(of: RoomType.self),
                "outline": .array(items: Vec2.reference, minItems: 3),
                "ceilingHeight": .positiveMeters,
                "ceilingPeakHeight": .number(
                    minimum: nil, maximum: nil, exclusiveMinimum: 0,
                    description: "The room's highest point under a vault, in meters; at least ceilingHeight. Absent "
                        + "for a flat ceiling."),
                "walls": .array(items: Wall.reference, minItems: 3),
                "openings": .array(items: Opening.reference, minItems: nil),
                "fixedFeatures": .array(items: FixedFeature.reference, minItems: nil),
                "provenance": CaptureProvenance.reference,
                "mainEntryID": .identifier,
                "surfaces": RoomSurfaces.reference,
                "coverings": .array(items: OpeningCovering.reference, minItems: 1),
                "sourceUID": .string(enum: nil, pattern: "\\S", description: "The source's own ID for the room."),
                "closets": .array(items: Closet.reference, minItems: 1),
                "about": .string(
                    enum: nil, pattern: "\\S",
                    description: "What the owner wrote about the room, at most \(RoomAbout.maximumLength) characters."),
            ],
            optional: ["mainEntryID", "ceilingPeakHeight", "surfaces", "coverings", "sourceUID", "closets", "about"],
            description: "A room: a simple polygon outline counterclockwise as seen from above, one wall per edge.")
    }
}

// MARK: - Layout

extension ItemSize: SchemaDescribed {
    public static let schemaName = "ItemSize"
    public static var jsonSchema: JSONSchema {
        .record(["width": .positiveMeters, "depth": .positiveMeters, "height": .positiveMeters])
    }
}

extension PlacedItem: SchemaDescribed {
    public static let schemaName = "PlacedItem"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "id": .identifier,
                "kind": .cases(of: FurnitureKind.self),
                "name": .text,
                "size": ItemSize.reference,
                "position": Vec2.reference,
                "yawDegrees": .yaw,
                "elevation": .nonNegativeMeters,
                "mount": .cases(of: Mount.self),
                "locked": .boolean,
                "placedBy": .cases(of: PlacedBy.self),
                "zoneID": .identifier,
                "rationale": .text,
                "pieceID": .string(
                    enum: nil, pattern: Piece.idPattern,
                    description: "The catalog piece the item stands for, whose size it takes; absent for none."),
                "seatHeight": .positiveMeters,
            ],
            optional: ["zoneID", "rationale", "pieceID", "seatHeight"])
    }
}

extension FocalPoint: SchemaDescribed {
    public static let schemaName = "FocalPoint"
    public static var jsonSchema: JSONSchema {
        .oneOf([
            .tagged(Tag.item.rawValue, ["id": .identifier]),
            .tagged(Tag.opening.rawValue, ["id": .identifier]),
            .tagged(Tag.feature.rawValue, ["id": .identifier]),
            .tagged(Tag.wallPoint.rawValue, ["wallID": .identifier, "offset": .nonNegativeMeters]),
        ])
    }
}

extension Zone: SchemaDescribed {
    public static let schemaName = "Zone"
    public static var jsonSchema: JSONSchema {
        .record(
            ["id": .identifier, "purpose": .cases(of: ZonePurpose.self), "focalPoint": FocalPoint.reference],
            optional: ["focalPoint"])
    }
}

extension LayoutProvenance: SchemaDescribed {
    public static let schemaName = "LayoutProvenance"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "path": .cases(of: Path.self), "model": .text, "createdAt": .date,
                "profileID": .string(
                    enum: nil, pattern: DesignProfile.idPattern,
                    description: "The design profile the layout was made under, when there was one."),
                "critique": CritiqueNote.reference,
            ],
            optional: ["model", "profileID", "critique"])
    }
}

extension CritiqueNote: SchemaDescribed {
    public static let schemaName = "CritiqueNote"
    public static var jsonSchema: JSONSchema {
        .record(
            ["model": .text, "rounds": .integer, "rationale": .text, "revised": .boolean],
            description: "How a critic chose the layout among candidates, when one did.")
    }
}

extension NamedColor: SchemaDescribed {
    public static let schemaName = "NamedColor"
    public static var jsonSchema: JSONSchema {
        .record(["name": .text, "hex": .string(enum: nil, pattern: hexPattern, description: "#RRGGBB")])
    }
}

extension Palette: SchemaDescribed {
    public static let schemaName = "Palette"
    public static var jsonSchema: JSONSchema {
        .record(
            ["dominant": NamedColor.reference, "secondary": NamedColor.reference, "accent": NamedColor.reference],
            description: "A 60/30/10 palette.")
    }
}

extension LightingLayers: SchemaDescribed {
    public static let schemaName = "LightingLayers"
    public static var jsonSchema: JSONSchema {
        .record(["ambient": .text, "task": .text, "accent": .text])
    }
}

extension StyleDirection: SchemaDescribed {
    public static let schemaName = "StyleDirection"
    public static var jsonSchema: JSONSchema {
        .record([
            "name": .text,
            "palette": Palette.reference,
            "materials": .array(items: .text, minItems: nil),
            "lightingLayers": LightingLayers.reference,
        ])
    }
}

extension Layout: SchemaDescribed {
    public static let schemaName = "Layout"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "schemaVersion": .schemaVersion,
                "id": .identifier,
                "roomID": .identifier,
                "name": .text,
                "items": .array(items: PlacedItem.reference, minItems: nil),
                "zones": .array(items: Zone.reference, minItems: nil),
                "style": StyleDirection.reference,
                "rationale": .text,
                "provenance": LayoutProvenance.reference,
                "proposedSurfaces": RoomSurfaces.reference,
                "proposedCoverings": .array(items: OpeningCovering.reference, minItems: 1),
                "ignoredFindings": .array(items: IgnoredFinding.reference, minItems: 1),
            ],
            optional: ["style", "rationale", "proposedSurfaces", "proposedCoverings", "ignoredFindings"],
            description: "One design for a room: the items placed in it and the zones they serve, any floor and "
                + "wall finishes and window coverings it proposes instead of the room's, and the rule findings the "
                + "owner chose to ignore in it.")
    }
}

extension FindingIdentity: SchemaDescribed {
    public static let schemaName = "FindingIdentity"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "ruleID": .identifier,
                "key": .string(
                    enum: nil, pattern: nil,
                    description: "The telling measurement's key; empty for a finding with no measurement."),
                "itemIDs": .array(items: .identifier, minItems: nil),
                "openingIDs": .array(items: .identifier, minItems: nil),
                "featureIDs": .array(items: .identifier, minItems: nil),
                "closetID": .identifier,
                "occurrence": .integer,
            ],
            optional: ["closetID", "occurrence"],
            description: "Which finding: its rule, its telling key, its subject's IDs, sorted, the closet it is about, "
                + "absent for the room's own, and its place among findings of the rule about the same subject, absent "
                + "when 0.")
    }
}

extension IgnoredFinding: SchemaDescribed {
    public static let schemaName = "IgnoredFinding"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "identity": FindingIdentity.reference,
                "acceptedItemIDs": .array(items: .identifier, minItems: 1),
                "acceptedOpeningIDs": .array(items: .identifier, minItems: 1),
                "problems": .array(items: .text, minItems: 1),
                "value": .number(
                    minimum: nil, maximum: nil, description: "The keyed measurement's value when ignored."),
                "unit": .string(
                    enum: [RuleMeasurement.Unit.meters, .degrees, .ratio].map(\.rawValue), pattern: nil,
                    description: nil),
                "score": .number(
                    minimum: nil, maximum: nil, description: "A soft finding's score when ignored."),
                "ignoredAt": .date,
                "note": .string(
                    enum: nil, pattern: nil,
                    description: "The owner's words, at most \(IgnoredFinding.maximumNoteLength) characters."),
            ],
            optional: ["acceptedItemIDs", "acceptedOpeningIDs", "problems", "value", "unit", "score", "note"],
            description: "A finding the owner chose to ignore in this layout, and what it was when they did.")
    }
}

// MARK: - Design intent

extension LengthRange: SchemaDescribed {
    public static let schemaName = "LengthRange"
    public static var jsonSchema: JSONSchema {
        .record(["min": .nonNegativeMeters, "max": .nonNegativeMeters])
    }
}

extension ZoneIntent: SchemaDescribed {
    public static let schemaName = "ZoneIntent"
    public static var jsonSchema: JSONSchema {
        .record(
            ["id": .identifier, "purpose": .cases(of: ZonePurpose.self), "focalPoint": FocalPoint.reference],
            optional: ["focalPoint"])
    }
}

extension ItemIntent: SchemaDescribed {
    public static let schemaName = "ItemIntent"
    public static var jsonSchema: JSONSchema {
        .record([
            "id": .identifier,
            "kind": .cases(of: FurnitureKind.self),
            "zoneID": .identifier,
            "widthRange": LengthRange.reference,
            "depthRange": LengthRange.reference,
            "heightRange": LengthRange.reference,
            "required": .boolean,
            "isAnchor": .boolean,
            "mount": .cases(of: Mount.self),
        ])
    }
}

extension Relationship: SchemaDescribed {
    public static let schemaName = "Relationship"
    public static var jsonSchema: JSONSchema {
        let items = JSONSchema.array(items: .identifier, minItems: 1)
        let target = FocalPoint.reference
        let range = LengthRange.reference
        return .oneOf([
            .tagged(
                Tag.faces.rawValue, ["item": .identifier, "target": target, "distanceRange": range],
                optional: ["distanceRange"]),
            .tagged(Tag.againstWall.rawValue, ["item": .identifier, "wallID": .identifier], optional: ["wallID"]),
            .tagged(Tag.centeredOn.rawValue, ["item": .identifier, "target": target]),
            .tagged(
                Tag.inFrontOf.rawValue, ["item": .identifier, "target": target, "gapRange": range],
                optional: ["gapRange"]),
            .tagged(
                Tag.beside.rawValue,
                ["item": .identifier, "target": target, "side": .cases(of: Side.self), "gapRange": range],
                optional: ["gapRange"]),
            .tagged(Tag.flanking.rawValue, ["items": items, "target": target]),
            .tagged(Tag.onRug.rawValue, ["items": items, "rug": .identifier, "legs": .cases(of: RugLegs.self)]),
            .tagged(Tag.near.rawValue, ["item": .identifier, "target": target, "maxDistance": .nonNegativeMeters]),
            .tagged(Tag.awayFrom.rawValue, ["item": .identifier, "target": target, "minDistance": .nonNegativeMeters]),
            .tagged(Tag.around.rawValue, ["items": items, "target": target]),
            .tagged(Tag.inRoom.rawValue, ["item": .identifier]),
            .tagged(
                Tag.inCorner.rawValue,
                ["item": .identifier, "wallIDs": .array(items: .identifier, minItems: 2, maxItems: 2)],
                optional: ["wallIDs"]),
            .tagged(
                Tag.facesFocalPoint.rawValue, ["item": .identifier, "distanceRange": range],
                optional: ["distanceRange"]),
            .tagged(Tag.seatedAt.rawValue, ["item": .identifier, "desk": .identifier]),
        ])
    }
}

extension DesignIntent: SchemaDescribed {
    public static let schemaName = "DesignIntent"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "schemaVersion": .schemaVersion,
                "zones": .array(items: ZoneIntent.reference, minItems: nil),
                "items": .array(items: ItemIntent.reference, minItems: nil),
                "relationships": .array(items: Relationship.reference, minItems: nil),
                "style": StyleDirection.reference,
                "rationale": .text,
            ],
            optional: ["style"],
            description: "What a design should contain and how its items relate, without coordinates.")
    }
}

// MARK: - Edits

extension AlternativeScope: SchemaDescribed {
    public static let schemaName = "AlternativeScope"
    public static var jsonSchema: JSONSchema {
        .oneOf([
            .tagged(Tag.item.rawValue, ["id": .identifier]),
            .tagged(Tag.zone.rawValue, ["id": .identifier]),
            .tagged(Tag.room.rawValue),
        ])
    }
}

extension EditOperation: SchemaDescribed {
    public static let schemaName = "EditOperation"
    public static var jsonSchema: JSONSchema {
        .oneOf([
            .tagged(Tag.move.rawValue, ["itemID": .identifier, "position": Vec2.reference]),
            .tagged(Tag.rotate.rawValue, ["itemID": .identifier, "yawDegrees": .yaw]),
            .tagged(Tag.swap.rawValue, ["itemID": .identifier, "constraint": .text]),
            .tagged(Tag.add.rawValue, ["item": ItemIntent.reference]),
            .tagged(Tag.remove.rawValue, ["itemID": .identifier]),
            .tagged(Tag.restyle.rawValue, ["instruction": .text]),
            .tagged(Tag.changeZoneIntent.rawValue, ["zoneID": .identifier, "purpose": .cases(of: ZonePurpose.self)]),
            .tagged(Tag.lock.rawValue, ["itemID": .identifier]),
            .tagged(Tag.unlock.rawValue, ["itemID": .identifier]),
            .tagged(Tag.tryAlternative.rawValue, ["scope": AlternativeScope.reference]),
            .tagged(Tag.resize.rawValue, ["itemID": .identifier, "size": ItemSize.reference]),
            .tagged(Tag.place.rawValue, ["item": PlacedItem.reference]),
            .tagged(
                Tag.setProfile.rawValue,
                [
                    "profileID": .string(
                        enum: nil, pattern: DesignProfile.idPattern,
                        description: "The design profile the layout takes as its style; absent for none.")
                ], optional: ["profileID"]),
            .tagged(
                Tag.setPiece.rawValue, ["itemID": .identifier, "piece": PieceAssignment.reference],
                optional: ["piece"]),
            .tagged(Tag.setSurfaces.rawValue, ["surfaces": RoomSurfaces.reference], optional: ["surfaces"]),
            .tagged(
                Tag.setCoverings.rawValue,
                ["coverings": .array(items: OpeningCovering.reference, minItems: nil)], optional: ["coverings"]),
            .tagged(Tag.ignoreFinding.rawValue, ["ignore": IgnoredFinding.reference]),
            .tagged(Tag.restoreFinding.rawValue, ["finding": FindingIdentity.reference]),
            .tagged(Tag.setZonePurpose.rawValue, ["zoneID": .identifier, "purpose": .cases(of: ZonePurpose.self)]),
            .tagged(
                Tag.stand.rawValue,
                ["itemID": .identifier, "supportID": .identifier, "position": Vec2.reference],
                optional: ["supportID", "position"]),
            .tagged(
                Tag.setSeatHeight.rawValue, ["itemID": .identifier, "seatHeight": .positiveMeters],
                optional: ["seatHeight"]),
        ])
    }
}

// MARK: - Design brief

extension DesignBrief: SchemaDescribed {
    public static let schemaName = "DesignBrief"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "schemaVersion": .schemaVersion,
                "text": .text,
                "roomType": .cases(of: RoomType.self),
                "requiredZones": .array(items: .cases(of: ZonePurpose.self), minItems: nil),
                "requiredKinds": .array(items: .cases(of: FurnitureKind.self), minItems: nil),
                "keptItems": .array(items: PlacedItem.reference, minItems: nil),
                "profileID": .string(
                    enum: nil, pattern: DesignProfile.idPattern,
                    description: "The design profile the design should follow, when the user named one."),
            ],
            optional: ["profileID"],
            description: "What the user asked for: the brief a designer works from and an eval case checks against.")
    }
}

// MARK: - Project

extension VariantInfo: SchemaDescribed {
    public static let schemaName = "VariantInfo"
    public static var jsonSchema: JSONSchema {
        .record(
            ["name": .text, "title": .text, "file": .text, "createdAt": .date, "note": .text],
            optional: ["title", "note"])
    }
}

extension ProjectManifest: SchemaDescribed {
    public static let schemaName = "ProjectManifest"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "schemaVersion": .schemaVersion,
                "id": .identifier,
                "name": .text,
                "createdAt": .date,
                "modifiedAt": .date,
                "activeVariant": .text,
                "variants": .array(items: VariantInfo.reference, minItems: nil),
                "removed": .array(items: VariantInfo.reference, minItems: nil),
            ],
            optional: ["removed"],
            description: "project.json in a <Name>.atelier project package.")
    }
}

extension HouseManifest: SchemaDescribed {
    public static let schemaName = "HouseManifest"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "schemaVersion": .schemaVersion,
                "name": .text,
                "rooms": .array(
                    items: .string(enum: nil, pattern: HouseManifest.slugPattern, description: nil), minItems: nil),
            ],
            description: "house.json: the house's name and its rooms in order.")
    }
}

// MARK: - Pieces

extension Piece: SchemaDescribed {
    public static let schemaName = "Piece"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "id": .string(
                    enum: nil, pattern: Piece.idPattern, description: "Lowercase letters, digits and hyphens."),
                "name": .text,
                "maker": .text,
                "productURL": .string(enum: nil, pattern: "^[Hh][Tt][Tt][Pp][Ss]?://[^/?#\\s]+", description: nil),
                "kind": .cases(of: FurnitureKind.self),
                "size": ItemSize.reference,
                "modelFile": .string(
                    enum: nil, pattern: "^[a-z0-9-]{1,80}\\.usdz$",
                    description: "`<id>.usdz` under `pieces/models/`, when a model is attached."),
                "fullModelFile": .string(
                    enum: nil, pattern: "^[a-z0-9-]{1,80}\\.full\\.usdz$",
                    description: "`<id>.full.usdz` under `pieces/models/`, when a full-detail model is kept."),
                "planOutline": .array(items: Vec2.reference, minItems: 3, maxItems: Piece.maximumOutlineVertices),
                "notes": .text,
                "status": .cases(of: Status.self),
                "catalogEntryID": .string(enum: nil, pattern: CatalogEntry.idPattern, description: nil),
                "price": Money.reference,
                "selection": ProductSelection.reference,
                "finishes": .array(items: AppliedFinish.reference, minItems: nil),
                "mirrored": .boolean,
                "retexture": RetextureRecord.reference,
                "magicPlan": .record(
                    [
                        "furnitureID": .text,
                        "type": .text,
                        "floor": .text,
                        "room": .text,
                    ],
                    optional: ["room"],
                    description: "The MagicPlan furniture the piece was imported from, as the plan read then."),
                "heightUnconfirmed": .boolean,
                "surfaceImage": SurfaceImage.reference,
                "suggestedFrom": SuggestionOrigin.reference,
                "style": PieceStyle.reference,
            ],
            optional: [
                "maker", "productURL", "modelFile", "fullModelFile", "planOutline", "notes", "catalogEntryID", "price",
                "selection", "finishes", "mirrored", "retexture",
                "magicPlan", "heightUnconfirmed", "surfaceImage", "suggestedFrom", "style",
            ],
            description: "A real product the owner may put in the house.")
    }
}

extension SuggestionOrigin: SchemaDescribed {
    public static let schemaName = "SuggestionOrigin"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "source": .string(enum: nil, pattern: "^[a-z0-9-]{1,40}$", description: "The catalog source's ID."),
                "termsVersion": .text,
                "fetchedAt": .date,
                "expiresAt": .date,
                "itemID": .text,
                "width": .positiveMeters,
                "depth": .positiveMeters,
                "height": .positiveMeters,
            ],
            optional: ["termsVersion", "fetchedAt", "expiresAt", "itemID", "width", "depth", "height"],
            description: "The catalog source and terms of the suggestion a piece was imported from.")
    }
}

extension PieceStyle: SchemaDescribed {
    public static let schemaName = "PieceStyle"
    public static var jsonSchema: JSONSchema {
        let profileID = JSONSchema.string(enum: nil, pattern: DesignProfile.idPattern, description: nil)
        return .record(
            [
                "choice": .record(
                    [
                        "typical": .array(items: profileID, minItems: nil),
                        "compatible": .array(items: profileID, minItems: nil),
                        "date": .date,
                    ],
                    description: "The owner's choice: every profile not marked reads off."),
                "judged": .record(
                    [
                        "origin": .string(
                            enum: [Origin.photo.rawValue, Origin.modelRender.rawValue], pattern: nil,
                            description: nil),
                        "judgment": StyleJudgment.reference,
                        "model": .text,
                        "promptVersion": .integer,
                        "profileVersions": .object(
                            properties: [:], required: [], additionalProperties: true,
                            description: "Each profile's version when judged, by profile ID."),
                        "sourceSHA256": .string(enum: nil, pattern: "^[0-9a-f]{64}$", description: nil),
                        "date": .date,
                    ],
                    description: "The style judge's reading of the piece's main photo or its model's render."),
            ],
            optional: ["choice", "judged"],
            description: "A piece's style reading: the owner's choice wins over the judge's.")
    }
}

extension StyleJudgment: SchemaDescribed {
    public static let schemaName = "StyleJudgment"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "verdicts": .object(
                    properties: [:], required: [], additionalProperties: true,
                    description: "Per profile ID, typical, compatible or off."),
                "kind": .cases(of: FurnitureKind.self),
                "notFurniture": .boolean,
                "materials": .array(items: .text, minItems: nil),
                "visualWeight": .cases(of: VisualWeight.self),
                "legs": .cases(of: Legs.self),
                "ornament": .cases(of: Ornament.self),
                "droppedMaterials": .integer,
            ],
            optional: ["kind"],
            description: "A product judged against the design profiles, in Drawing Room's words.")
    }
}

extension PieceAssignment: SchemaDescribed {
    public static let schemaName = "PieceAssignment"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "pieceID": .string(enum: nil, pattern: Piece.idPattern, description: nil),
                "kind": .cases(of: FurnitureKind.self),
                "size": ItemSize.reference,
            ],
            description: "A catalog piece put on an item: its ID, and its kind and size when it was chosen.")
    }
}

extension PieceList: SchemaDescribed {
    public static let schemaName = "PieceList"
    public static var jsonSchema: JSONSchema {
        .record(
            ["schemaVersion": .schemaVersion, "pieces": .array(items: Piece.reference, minItems: nil)],
            description: "pieces/catalog.json in the house directory: the house's catalog of pieces.")
    }
}

extension HistoryEntry: SchemaDescribed {
    public static let schemaName = "HistoryEntry"
    public static var jsonSchema: JSONSchema {
        .oneOf([
            .record(
                [
                    "schemaVersion": .schemaVersion,
                    "timestamp": .date,
                    "variant": .text,
                    "operation": EditOperation.reference,
                    "actor": .cases(of: Actor.self),
                    "request": EditRequestRecord.reference,
                    "reversal": .cases(of: Reversal.self),
                ],
                optional: ["request", "reversal"],
                description: "One line of history.jsonl in a <Name>.atelier project package: one applied edit."),
            .record(
                [
                    "schemaVersion": .schemaVersion,
                    "timestamp": .date,
                    "variant": .text,
                    "roomType": RoomTypeChange.reference,
                    "actor": .cases(of: Actor.self),
                    "reversal": .cases(of: Reversal.self),
                ],
                optional: ["reversal"],
                description: "One line of history.jsonl in a <Name>.atelier project package: a change of the room's "
                    + "type, made while editing the variant named."),
            .record(
                [
                    "schemaVersion": .schemaVersion,
                    "timestamp": .date,
                    "variant": .text,
                    "roomAnswer": RoomAnswer.reference,
                    "actor": .cases(of: Actor.self),
                    "reversal": .cases(of: Reversal.self),
                ],
                optional: ["reversal"],
                description: "One line of history.jsonl in a <Name>.atelier project package: a person's answer to one "
                    + "of the room's annotation gaps, or a corrected ceiling, made while the variant named was active."),
            .record(
                [
                    "schemaVersion": .schemaVersion,
                    "timestamp": .date,
                    "variant": .text,
                    "roomUpdate": RoomUpdateRecord.reference,
                    "actor": .cases(of: Actor.self),
                ],
                description: "One line of history.jsonl in a <Name>.atelier project package: the room updated from a "
                    + "newer MagicPlan plan, while the variant named was active."),
        ])
    }
}

extension EditRequestRecord: SchemaDescribed {
    public static let schemaName = "EditRequestRecord"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "words": .string(
                    enum: nil, pattern: nil,
                    description:
                        "The owner's words, whitespace folded to single spaces, at most \(maximumWords) characters."),
                "requested": EditOperation.reference,
            ],
            description: "The owner's request a step from the designer conversation came from (decision 1202).")
    }
}

extension RoomAnswer: SchemaDescribed {
    public static let schemaName = "RoomAnswer"
    public static var jsonSchema: JSONSchema {
        let doorKinds = JSONSchema.string(enum: ["door", "closetDoor"], pattern: nil, description: nil)
        let wayInKinds = JSONSchema.string(enum: ["door", "passage"], pattern: nil, description: nil)
        return .oneOf([
            .tagged(Tag.mainEntry.rawValue, ["openingID": .identifier]),
            .tagged(Tag.door.rawValue, ["openingID": .identifier, "kind": doorKinds, "swing": DoorSwing.reference]),
            // A door, closet door or passage made a passage has no swing (decision 862).
            .tagged(Tag.door.rawValue, ["openingID": .identifier, "kind": .const("passage")]),
            .tagged(
                Tag.addWayIn.rawValue,
                [
                    "kind": wayInKinds, "wallID": .identifier, "offset": .nonNegativeMeters, "width": .positiveMeters,
                    "height": .positiveMeters,
                ]),
            .tagged(Tag.confirmWall.rawValue, ["wallID": .identifier]),
            .tagged(
                Tag.confirmOpening.rawValue,
                ["openingID": .identifier, "offset": .nonNegativeMeters, "width": .positiveMeters],
                optional: ["offset", "width"]),
            .tagged(Tag.confirmFixedFeature.rawValue, ["featureID": .identifier]),
            .tagged(
                Tag.measurement.rawValue,
                ["openingID": .identifier, "sillHeight": .nonNegativeMeters, "height": .positiveMeters],
                optional: ["sillHeight", "height"]),
            .tagged(Tag.ceilingHeight.rawValue, ["height": .positiveMeters]),
            .tagged(Tag.ceilingPeak.rawValue, ["height": .positiveMeters], optional: ["height"]),
            .tagged(Tag.about.rawValue, ["about": .text], optional: ["about"]),
            .tagged(Tag.surfaces.rawValue, ["surfaces": RoomSurfaces.reference], optional: ["surfaces"]),
            .tagged(
                Tag.coverings.rawValue,
                ["coverings": .array(items: OpeningCovering.reference, minItems: nil)], optional: ["coverings"]),
            .tagged(Tag.glazed.rawValue, ["openingID": .identifier, "glazed": .boolean]),
            .tagged(Tag.sourceUIDs.rawValue, ["sourceUIDs": .array(items: OpeningSourceUID.reference, minItems: 1)]),
            // A closet's answers (decision 1312).
            .tagged(
                Tag.addCloset.rawValue, ["closet": Closet.reference, "door": NewClosetDoor.reference],
                optional: ["door"]),
            .tagged(Tag.setCloset.rawValue, ["closet": Closet.reference]),
            .tagged(Tag.removeCloset.rawValue, ["closetID": .identifier]),
            // A set of fixed features finished at once (decision 1364).
            .tagged(
                Tag.featureFinishes.rawValue,
                [
                    "featureIDs": .array(items: .identifier, minItems: 1), "body": FinishChange.reference,
                    "counter": FinishChange.reference,
                ]),
            // Fixed features added, changed or taken out by hand (decision 1725), new ones into a closet (decision 1811).
            .tagged(
                Tag.setFixedFeatures.rawValue,
                ["features": .array(items: FixedFeature.reference, minItems: 1), "closetID": .identifier],
                optional: ["closetID"]),
            .tagged(
                Tag.removeFixedFeatures.rawValue,
                [
                    "featureIDs": .array(items: .identifier, minItems: 1),
                    "sourceUIDs": .object(
                        properties: [:], required: [], additionalProperties: true,
                        description: "A feature's ID to the source's own ID for it, a string."),
                ]),
        ])
    }
}

extension RoomUpdateRecord: SchemaDescribed {
    public static let schemaName = "RoomUpdateRecord"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "importID": .text,
                "foundRoom": .text,
                "floor": .text,
                "sourceUID": .text,
                "beforeFile": .text,
                "addedVariants": .array(items: .text, minItems: nil),
            ],
            optional: ["floor", "sourceUID"],
            description:
                "A room update from a newer MagicPlan plan: the import, the found room, the earlier room's file "
                + "and the variants added.")
    }
}

extension RoomTypeChange: SchemaDescribed {
    public static let schemaName = "RoomTypeChange"
    public static var jsonSchema: JSONSchema {
        .record(
            ["from": .cases(of: RoomType.self), "to": .cases(of: RoomType.self)],
            description: "The room's type before and after a change.")
    }
}

// MARK: - Design profile

extension ProfileSource: SchemaDescribed {
    public static let schemaName = "ProfileSource"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "id": .identifier,
                "citation": .text,
                "checked": .cases(
                    of: Checked.self,
                    description: "Read in the work itself, read in another work that cites it, or not checked yet."),
            ],
            description: "A work a profile draws on, cited by its ID.")
    }
}

extension Tendency: SchemaDescribed {
    public static let schemaName = "Tendency"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "measure": .cases(of: TendencyMeasure.self),
                "minimum": .number(minimum: nil, maximum: nil, description: "Inclusive, in the measure's unit."),
                "maximum": .number(minimum: nil, maximum: nil, description: "Inclusive, in the measure's unit."),
            ],
            optional: ["minimum", "maximum"],
            description: "A profile's target for one reading of a layout: at least one bound, either open.")
    }
}

extension GuidanceEntry: SchemaDescribed {
    public static let schemaName = "GuidanceEntry"
    public static var jsonSchema: JSONSchema {
        .record(
            ["text": .text, "sourceID": .identifier], optional: ["sourceID"],
            description: "One line of guidance; without a source ID it is unsourced.")
    }
}

extension ProfileSelection: SchemaDescribed {
    public static let schemaName = "ProfileSelection"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "favoredKinds": .array(items: .cases(of: FurnitureKind.self), minItems: nil),
                "avoidedKinds": .array(items: .cases(of: FurnitureKind.self), minItems: nil),
                "heightBias": .cases(of: HeightBias.self),
            ],
            optional: ["heightBias"],
            description: "Which furniture a profile leans toward.")
    }
}

extension LearnedTargets: SchemaDescribed {
    public static let schemaName = "LearnedTargets"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "schemaVersion": .schemaVersion,
                "targets": .array(
                    items: .record(
                        [
                            "tendency": Tendency.reference,
                            "acceptedAt": .date,
                            "liked": .integer,
                            "disliked": .integer,
                            "roomTypes": .array(items: .cases(of: RoomType.self), minItems: nil),
                        ],
                        description: "An accepted target, with the liked and disliked layouts it was fitted from."),
                    minItems: nil),
                "declined": .array(
                    items: .record(
                        ["proposed": Tendency.reference, "sampleCount": .integer, "declinedAt": .date],
                        description: "A proposal turned down, with the measure's sample count then."),
                    minItems: nil),
                "history": .array(
                    items: .record(
                        ["action": .cases(of: Change.Action.self), "tendency": Tendency.reference, "date": .date]),
                    minItems: nil),
                "historyDeletedAt": .date,
            ],
            optional: ["historyDeletedAt"],
            description: "learned.json: the targets the owner accepted from their ratings and kept layouts.")
    }
}

extension DesignProfile: SchemaDescribed {
    public static let schemaName = "DesignProfile"

    public static var jsonSchema: JSONSchema {
        .record(
            [
                "schemaVersion": .schemaVersion,
                "id": .string(enum: nil, pattern: idPattern, description: "Lowercase letters, digits and hyphens."),
                "title": .text,
                "kind": .cases(of: Kind.self),
                "summary": .text,
                "version": .integer,
                "living": .boolean,
                "sources": .array(items: ProfileSource.reference, minItems: nil),
                "tendencies": .array(items: Tendency.reference, minItems: nil),
                "allowsRugsOffDirections": .boolean,
                "allowsAngledFurniture": .boolean,
                "selection": ProfileSelection.reference,
                "palette": .array(items: NamedColor.reference, minItems: nil),
                "materials": .array(items: .text, minItems: nil),
                "arrangement": .array(items: GuidanceEntry.reference, minItems: nil),
                "avoid": .array(items: GuidanceEntry.reference, minItems: nil),
                "coveringGuidance": .array(items: GuidanceEntry.reference, minItems: nil),
            ],
            optional: ["living", "coveringGuidance"],
            description: "A design direction: targets on how a layout is arranged, and guidance for the model that "
                + "proposes one. A profile file writes every field but arrangement, avoid and coveringGuidance in its "
                + "YAML front matter; those come from the body's ## Arrangement, ## Avoid and ## Window coverings "
                + "sections.")
    }
}

// MARK: - Catalog

extension Money: SchemaDescribed {
    public static let schemaName = "Money"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "amount": .number(minimum: nil, maximum: nil, description: "The amount in the currency's units."),
                "currency": .string(enum: nil, pattern: "^[A-Z]{3}$", description: "An ISO 4217 code."),
            ],
            description: "An amount of money in one currency.")
    }
}

extension PriceSighting: SchemaDescribed {
    public static let schemaName = "PriceSighting"
    public static var jsonSchema: JSONSchema {
        .record(
            ["price": Money.reference, "seenAt": .date, "pageURL": .text],
            description: "A price seen on a product page, and when.")
    }
}

extension OutlineBounds: SchemaDescribed {
    public static let schemaName = "OutlineBounds"
    public static var jsonSchema: JSONSchema {
        .record(
            ["min": Vec2.reference, "max": Vec2.reference],
            description: "The box, seen from above, a catalog entry's outline was traced in.")
    }
}

extension CatalogProvenance: SchemaDescribed {
    public static let schemaName = "CatalogProvenance"
    public static var jsonSchema: JSONSchema {
        .oneOf([
            .tagged(Tag.pageModel.rawValue, ["url": .text]),
            .tagged(
                Tag.libraryModel.rawValue, ["library": .text, "itemID": .text, "license": .text, "url": .text]),
            .tagged(
                Tag.generated.rawValue,
                [
                    "service": .text, "model": .text, "requestID": .text, "cost": Money.reference, "at": .date,
                ]),
            .tagged(Tag.ownerScan.rawValue),
        ])
    }
}

extension CatalogEntry: SchemaDescribed {
    public static let schemaName = "CatalogEntry"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "schemaVersion": .schemaVersion,
                "id": .string(enum: nil, pattern: CatalogEntry.idPattern, description: nil),
                "identifiers": .array(
                    items: .string(
                        enum: nil, pattern: "^(gtin|mpn|asin|retailer|url):.+$",
                        description: "A product identifier's key."),
                    minItems: 1),
                "name": .text,
                "maker": .text,
                "dimensions": ItemSize.reference,
                "prices": .array(items: PriceSighting.reference, minItems: nil),
                "productURL": .string(
                    enum: nil, pattern: "^$|^[Hh][Tt][Tt][Pp][Ss]?://[^/?#\\s]+",
                    description: "The product's page; empty for a model made from the owner's own photo."),
                "photoURLs": .array(items: .text, minItems: nil),
                "photoFiles": .array(
                    items: .string(enum: nil, pattern: "^photos/[^/\\\\]+$", description: nil), minItems: nil),
                "provenance": CatalogProvenance.reference,
                "modelFile": .const(CatalogEntry.modelFileName),
                "fullModelFile": .const(CatalogEntry.fullModelFileName),
                "frontTurnDegrees": .yaw,
                "planOutline": .array(items: Vec2.reference, minItems: 3, maxItems: Piece.maximumOutlineVertices),
                "outlineBounds": OutlineBounds.reference,
                "selection": ProductSelection.reference,
                "modelHand": .cases(of: Handedness.self),
                "generationInput": GenerationInput.reference,
                "createdAt": .date,
                "updatedAt": .date,
            ],
            optional: [
                "maker", "dimensions", "modelFile", "fullModelFile", "planOutline", "outlineBounds", "selection",
                "modelHand", "generationInput",
            ],
            description: "catalog/<id>/entry.json in the data directory: one product in the local model catalog.")
    }
}

extension GenerationInput: SchemaDescribed {
    public static let schemaName = "GenerationInput"
    public static var jsonSchema: JSONSchema {
        let digest = JSONSchema.string(enum: nil, pattern: "^[0-9a-f]{64}$", description: "A SHA-256 in lowercase hex.")
        return .record(
            [
                "instruction": .string(
                    enum: nil, pattern: nil,
                    description: "The owner's words, at most \(GenerationInput.maximumInstructionLength) characters."),
                "method": .cases(of: Method.self),
                "sourceSHA256": digest,
                "sourceURL": .text,
                "ownPhoto": .boolean,
                "preparedSHA256": digest,
                "preparedFile": .const(GenerationInput.preparedFileName),
                "instructionModel": .text,
                "edit": Edit.reference,
            ],
            optional: ["instruction", "sourceURL", "ownPhoto", "preparedFile", "instructionModel", "edit"],
            description: "How a generation's photo was prepared before it was sent: the owner's instruction, a cut-out "
                + "or an edit, the photo it started from and the image sent.")
    }
}

extension GenerationInput.Edit: SchemaDescribed {
    public static let schemaName = "GenerationEdit"
    public static var jsonSchema: JSONSchema {
        .record(
            ["service": .text, "model": .text, "requestID": .text, "cost": Money.reference],
            description: "A paid edit of a generation's photo: the service, its model, its task and its cost.")
    }
}

// MARK: - Catalog files

extension CatalogTerms: SchemaDescribed {
    public static let schemaName = "CatalogTerms"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "mayStoreProducts": .boolean, "mayKeepPhotos": .boolean, "mayKeepModels": .boolean,
                "mayShowInApp": .boolean,
                "refreshDays": .integer,
                "removalDeadlineDays": .integer,
                "automatedAccess": .cases(of: AutomatedAccess.self),
                "attribution": .text,
            ], optional: ["refreshDays", "removalDeadlineDays", "attribution"],
            description: "What a source's terms allow, as the host wrote them into a catalog file's header.")
    }
}

extension CatalogHeader: SchemaDescribed {
    public static let schemaName = "CatalogHeader"
    public static var jsonSchema: JSONSchema {
        .tagged(
            "header",
            [
                "formatVersion": .integer,
                "source": .string(enum: nil, pattern: CatalogHeader.sourcePattern, description: nil),
                "termsVersion": .text,
                "complete": .boolean,
                "terms": CatalogTerms.reference,
                "fetchedAt": .date,
                "laterFetches": .array(items: CatalogFetchGroup.reference, minItems: 1),
            ], optional: ["fetchedAt", "laterFetches"])
    }
}

extension CatalogFetchGroup: SchemaDescribed {
    public static let schemaName = "CatalogFetchGroup"
    public static var jsonSchema: JSONSchema {
        .record(
            ["fetchedAt": .date, "itemIDs": .array(items: .text, minItems: 1)],
            description: "Products a catalog header says were fetched later than its fetchedAt, at this time.")
    }
}

extension CatalogOffer: SchemaDescribed {
    public static let schemaName = "CatalogOffer"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "amount": .string(enum: nil, pattern: "^[0-9]+(\\.[0-9]+)?$", description: "A plain decimal."),
                "currency": .string(enum: nil, pattern: "^[A-Z]{3}$", description: nil),
                "availability": .text,
                "seenAt": .date,
            ], optional: ["availability", "seenAt"])
    }
}

extension CatalogMedia: SchemaDescribed {
    public static let schemaName = "CatalogMedia"
    public static var jsonSchema: JSONSchema {
        .record(
            ["url": .text, "license": .text, "format": .text, "detail": .text],
            optional: ["license", "format", "detail"])
    }
}

extension CatalogOption: SchemaDescribed {
    public static let schemaName = "CatalogOption"
    public static var jsonSchema: JSONSchema {
        .record(["name": .text, "values": .array(items: .text, minItems: nil)])
    }
}

extension CatalogIdentifier: SchemaDescribed {
    public static let schemaName = "CatalogIdentifier"
    public static var jsonSchema: JSONSchema {
        .record(["kind": .cases(of: Kind.self), "value": .text])
    }
}

extension FeedDimensionsText: SchemaDescribed {
    public static let schemaName = "FeedDimensionsText"
    public static var jsonSchema: JSONSchema {
        .record(
            ["width": .text, "depth": .text, "height": .text], optional: ["width", "depth", "height"],
            description: "Each axis as written with its unit, such as 84 in; a bare number is refused.")
    }
}

extension CatalogVariant: SchemaDescribed {
    public static let schemaName = "CatalogVariant"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "choices": .object(
                    properties: [:], required: [], additionalProperties: true,
                    description: "Option name to the chosen value."),
                "identifiers": .array(items: CatalogIdentifier.reference, minItems: nil),
                "offers": .array(items: CatalogOffer.reference, minItems: nil),
                "photos": .array(items: CatalogMedia.reference, minItems: nil),
                "dimensions": FeedDimensionsText.reference,
            ], optional: ["identifiers", "offers", "photos", "dimensions"])
    }
}

extension CatalogProduct: SchemaDescribed {
    public static let schemaName = "CatalogProduct"
    public static var jsonSchema: JSONSchema {
        let strings = JSONSchema.object(properties: [:], required: [], additionalProperties: true, description: nil)
        return .tagged(
            "product",
            [
                "source": .string(enum: nil, pattern: CatalogHeader.sourcePattern, description: nil),
                "itemID": .text, "name": .text, "pageURL": .text, "affiliateURL": .text,
                "identifiers": .array(items: CatalogIdentifier.reference, minItems: nil),
                "maker": .text, "category": .text, "description": .text,
                "dimensions": FeedDimensionsText.reference,
                "offers": .array(items: CatalogOffer.reference, minItems: nil),
                "photos": .array(items: CatalogMedia.reference, minItems: nil),
                "models": .array(items: CatalogMedia.reference, minItems: nil),
                "options": .array(items: CatalogOption.reference, minItems: nil),
                "variants": .array(items: CatalogVariant.reference, minItems: nil),
                "evidence": strings, "extra": strings,
            ],
            optional: [
                "affiliateURL", "identifiers", "maker", "category", "description", "dimensions", "offers", "photos",
                "models",
                "options", "variants", "evidence", "extra",
            ])
    }
}

extension CatalogLine: SchemaDescribed {
    public static let schemaName = "CatalogLine"
    public static var jsonSchema: JSONSchema {
        .oneOf([
            CatalogHeader.reference,
            CatalogProduct.reference,
            .tagged(Tag.delete.rawValue, ["source": .identifier, "itemID": .text]),
        ])
    }
}

// MARK: - Plugin manifests

extension PluginTerms: SchemaDescribed {
    public static let schemaName = "PluginTerms"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "termsVersion": .plainText(maximum: 80),
                "mayStoreProducts": .boolean, "mayKeepPhotos": .boolean, "mayKeepModels": .boolean,
                "mayShowInApp": .boolean,
                "refreshDays": .integer, "removalDeadlineDays": .integer,
                "automatedAccess": .cases(of: CatalogTerms.AutomatedAccess.self),
                "attribution": .plainText(maximum: 200),
            ], optional: ["refreshDays", "removalDeadlineDays", "attribution"],
            description: "What the source's terms allow; the host writes them into each catalog file's header.")
    }
}

extension PluginNetwork: SchemaDescribed {
    public static let schemaName = "PluginNetwork"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "hosts": .array(items: .text, minItems: 1),
                "requestsPerSecond": .number(minimum: nil, maximum: nil, exclusiveMinimum: 0, description: nil),
                "maxBytes": .integer, "maxRecords": .integer,
                "timeoutSeconds": .number(minimum: nil, maximum: nil, exclusiveMinimum: 0, description: nil),
                "maxDocumentBytes": .integer,
            ], optional: ["requestsPerSecond", "maxBytes", "maxRecords", "timeoutSeconds", "maxDocumentBytes"],
            description: "The hosts a plugin may reach and its limits, under the host's ceilings.")
    }
}

extension PluginSetting: SchemaDescribed {
    public static let schemaName = "PluginSetting"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "key": .string(enum: nil, pattern: "^[A-Za-z][A-Za-z0-9]{0,31}$", description: nil),
                "label": .plainText(maximum: 80), "secret": .boolean, "required": .boolean,
            ], optional: ["secret", "required"],
            description: "A value the owner supplies once, filling a {key} slot in the feed's URL or headers.")
    }
}

extension PluginProgram: SchemaDescribed {
    public static let schemaName = "PluginProgram"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "executable": .text, "interpreter": .text, "allowsPost": .boolean,
                "maxRunSeconds": .integer, "feeds": .array(items: .text, minItems: 1),
            ], optional: ["interpreter", "allowsPost", "maxRunSeconds", "feeds"],
            description: "A tier-2 plugin's program: run as `interpreter executable`, or itself when it is signed.")
    }
}

extension FieldSpec: SchemaDescribed {
    public static let schemaName = "FieldSpec"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "column": .text, "columns": .array(items: .text, minItems: 1), "split": .text, "constant": .text,
                "pattern": .text, "group": .integer, "unit": .cases(of: PluginFeed.LengthUnit.self),
                "join": .string(
                    enum: nil, pattern: "^[^\\s\\u0000-\\u001f\\u007f]{1,\(maximumJoinLength)}$",
                    description: "Joins the one value of each of two or more columns into itemID (itemID only)."),
                "template": .string(
                    enum: nil, pattern: "^https://[^{}/@?#%:\\\\]+/",
                    description:
                        "An address from fixed text and {path} placeholders, each value percent-encoded; {{ and }} are "
                        + "literal braces (pageURL, affiliateURL and photos only)."),
            ], optional: ["column", "columns", "split", "constant", "template", "pattern", "group", "unit", "join"],
            description: "One field's source: exactly one of column, columns, constant or template.")
    }
}

extension PluginFeed: SchemaDescribed {
    public static let schemaName = "PluginFeed"
    public static var jsonSchema: JSONSchema {
        let strings = JSONSchema.object(
            properties: [:], required: [], additionalProperties: true, description: "Name to string.")
        let mappings = JSONSchema.object(
            properties: [:], required: [], additionalProperties: true,
            description: "Catalog field name to a column name (a string) or a field spec.")
        return .record(
            [
                "url": .text, "format": .cases(of: Format.self), "delimiter": .text,
                "defaultUnit": .cases(of: LengthUnit.self), "headers": strings, "fields": mappings,
                "rowPath": .text, "pagination": PluginPagination.reference, "pages": PluginPages.reference,
                "method": .cases(of: Method.self), "errorPath": .text,
                "body": .object(
                    properties: [:], required: [], additionalProperties: true,
                    description: "A JSON value: the body of a POST, with {key} slots filled inside strings."),
            ],
            optional: [
                "delimiter", "defaultUnit", "headers", "fields", "rowPath", "pagination", "pages", "method", "body",
                "errorPath",
            ],
            description: "A feed to fetch and how its columns map to catalog fields.")
    }
}

extension PluginPagination: SchemaDescribed {
    public static let schemaName = "PluginPagination"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "type": .cases(of: Kind.self), "maxPages": .integer, "path": .text, "param": .text,
                "sizeParam": .text, "size": .integer, "start": .integer, "in": .cases(of: Target.self),
                "tokenPath": .text, "totalPath": .text,
            ], optional: ["path", "param", "sizeParam", "size", "start", "in", "tokenPath", "totalPath"],
            description: "How a feed continues past its first response; maxPages is required (decision 941).")
    }
}

extension PluginPages: SchemaDescribed {
    public static let schemaName = "PluginPages"
    public static var jsonSchema: JSONSchema {
        .record(
            ["from": .cases(of: Source.self), "extract": .cases(of: Extract.self), "maxPages": .integer],
            description: "Product pages the feed or a sitemap lists, read for their JSON-LD (decision 943).")
    }
}

extension PluginManifest: SchemaDescribed {
    public static let schemaName = "PluginManifest"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "manifestVersion": .integer,
                "id": .string(enum: nil, pattern: CatalogHeader.sourcePattern, description: nil),
                "name": .plainText(maximum: 80), "version": .plainText(maximum: 40),
                "license": .plainText(maximum: 64), "tier": .integer,
                "terms": PluginTerms.reference, "network": PluginNetwork.reference,
                "settings": .array(items: PluginSetting.reference, minItems: nil),
                "feed": PluginFeed.reference, "program": PluginProgram.reference,
            ], optional: ["settings", "feed", "program"],
            description: "plugins/<id>/plugin.json: a catalog plugin's manifest (decision 915).")
    }
}

// MARK: - Selections and finishes

extension SelectedOption: SchemaDescribed {
    public static let schemaName = "SelectedOption"
    public static var jsonSchema: JSONSchema {
        .record(
            ["name": .text, "value": .text, "role": .cases(of: OptionRole.self)], optional: ["name"],
            description: "One option of the variant chosen on a product page, as the page wrote it.")
    }
}

extension ProductSelection: SchemaDescribed {
    public static let schemaName = "ProductSelection"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "options": .array(items: SelectedOption.reference, minItems: nil),
                "handedness": .cases(of: Handedness.self),
                "variantSKU": .text,
                "variantURL": .text,
                "variantGTIN": .text,
                "variantMPN": .text,
                "sources": .array(items: .cases(of: SelectionSource.self), minItems: nil),
            ],
            optional: ["handedness", "variantSKU", "variantURL", "variantGTIN", "variantMPN"],
            description:
                "The variant chosen on a product page: its options, its hand, and its SKU, GTIN, part number and address."
        )
    }
}

extension LabColor: SchemaDescribed {
    public static let schemaName = "LabColor"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "l": .number(minimum: 0, maximum: 100, description: "Lightness, 0 to 100."),
                "a": .number(minimum: nil, maximum: nil, description: "Green to red."),
                "b": .number(minimum: nil, maximum: nil, description: "Blue to yellow."),
            ],
            description: "A color in CIE L*a*b* under the D65 white.")
    }
}

extension AppliedFinish: SchemaDescribed {
    public static let schemaName = "AppliedFinish"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "part": .cases(of: Part.self),
                "optionValue": .text,
                "color": LabColor.reference,
                "source": .oneOf([
                    .tagged(Source.Tag.swatch.rawValue, ["url": .text]),
                    .tagged(Source.Tag.fabricPhoto.rawValue, ["url": .text]),
                    .tagged(Source.Tag.builtIn.rawValue, ["name": .text]),
                ]),
            ],
            description: "A finish applied to a piece's model on the Mac, and where its color came from.")
    }
}

extension SurfaceFinish: SchemaDescribed {
    public static let schemaName = "SurfaceFinish"
    public static var jsonSchema: JSONSchema {
        let label = JSONSchema.string(
            enum: nil, pattern: "\\S", description: "1 to 100 characters after trimming; a label only.")
        return .record(
            [
                "kind": .cases(of: SurfaceKind.self),
                "color": LabColor.reference,
                "lrv": .number(minimum: 0, maximum: 100, description: "Light reflectance value, 0 to 100."),
                "name": label,
                "source": .oneOf([
                    .tagged(FinishSource.Tag.lab.rawValue),
                    .tagged(FinishSource.Tag.hex.rawValue),
                    .tagged(FinishSource.Tag.photo.rawValue),
                    .tagged(FinishSource.Tag.image.rawValue),
                    .tagged(FinishSource.Tag.designer.rawValue),
                    .tagged(
                        FinishSource.Tag.imported.rawValue,
                        [
                            "from": .string(enum: [ImportSource.magicPlan.rawValue], pattern: nil, description: nil),
                            "value": label,
                        ]),
                ]),
                "image": SurfaceImage.reference,
            ],
            optional: ["color", "lrv", "name", "image"],
            description:
                "What a floor or wall is finished in: its kind, its color in CIELAB under D65 as given (absent means "
                + "the kind's default), a light reflectance value, a label, where the color came from, and on a wall an "
                + "image stretched over it. The source `designer` is only for a finish a layout proposes, never a "
                + "room's.")
    }
}

extension SurfaceImage: SchemaDescribed {
    public static let schemaName = "SurfaceImage"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "digest": .string(
                    enum: nil, pattern: SurfaceImage.digestPattern,
                    description: "The SHA-256 digest of the stored file's bytes: its name in `images/`."),
                "fileExtension": .cases(of: FileExtension.self),
                "quarterTurns": .number(
                    minimum: 0, maximum: 3, description: "Whole quarter turns clockwise, 0 to 3."),
                "tile": SurfaceTile.reference,
            ],
            optional: ["tile"],
            description:
                "An image in the house's `images/` folder, `<digest>.<fileExtension>`, stretched over a whole wall, "
                + "the floor, a rug's top or wall art's face, or with a `tile` repeated at a real size over a wall or "
                + "the floor.")
    }
}

extension SurfaceTile: SchemaDescribed {
    public static let schemaName = "SurfaceTile"
    public static var jsonSchema: JSONSchema {
        let size = JSONSchema.number(
            minimum: SurfaceTile.minimumSize, maximum: SurfaceTile.maximumSize,
            description:
                "Meters, from \(String(format: "%g", SurfaceTile.minimumSize)) to "
                + "\(String(format: "%g", SurfaceTile.maximumSize)).")
        let pixels = JSONSchema.integer
        return .record(
            [
                "width": size,
                "height": size,
                "match": .oneOf([
                    .tagged(Match.Tag.straight.rawValue),
                    .tagged(Match.Tag.halfDrop.rawValue),
                    .tagged(Match.Tag.offset.rawValue, ["denominator": .integer]),
                ]),
                "repeatWidth": size,
                "repeatHeight": size,
                "widthSource": .cases(of: SizeSource.self),
                "heightSource": .cases(of: SizeSource.self),
                "original": .record(
                    [
                        "digest": .string(
                            enum: nil, pattern: SurfaceImage.digestPattern,
                            description: "The SHA-256 digest of the original swatch's bytes: its name in `images/`."),
                        "fileExtension": .cases(of: SurfaceImage.FileExtension.self),
                        "pixelWidth": pixels,
                        "pixelHeight": pixels,
                    ],
                    description: "The original swatch the repeat was cut from, kept so it can be marked again."),
                "crop": .record(
                    ["x": pixels, "y": pixels, "width": pixels, "height": pixels],
                    description: "The rectangle in the original's pixels one repeat came from, +y down."),
                "page": .string(
                    enum: nil, pattern: "^[Hh][Tt][Tt][Pp][Ss]?://[^/?#\\s]+",
                    description: "The product page's address, at most \(SurfaceTile.maximumPageLength) characters."),
                "plank": .record(
                    [
                        "faceWidth": size,
                        "count": .integer,
                        "seams": .array(items: .number(minimum: nil, maximum: nil, description: nil), minItems: nil),
                        "grainVertical": .boolean,
                        "slope": .number(
                            minimum: -SurfaceTile.Plank.maximumSlope, maximum: SurfaceTile.Plank.maximumSlope,
                            description:
                                "Across the grain per pixel along it, in the original turned so its grain runs "
                                + "along x; the crop lies in the frame sheared straight by it. Absent when straight."),
                    ],
                    optional: ["slope"],
                    description:
                        "A plank floor's reading: the face width read from the page, the planks counted across the "
                        + "repeat, the seams found, in the original's pixels across the grain, and their slope."),
                "directionDegrees": .number(
                    minimum: 0, maximum: nil, exclusiveMaximum: 180,
                    description:
                        "A floor's direction, degrees counterclockwise from +x as seen from above, in [0, 180); "
                        + "absent for the longest wall's."),
            ],
            optional: ["page", "plank", "directionDegrees"],
            description:
                "How a surface image repeats: the stored straight unit's real size (`width` × `height`), the match, "
                + "the repeat as read, where each size came from, and the swatch it was cut from.")
    }
}

extension WallFinish: SchemaDescribed {
    public static let schemaName = "WallFinish"
    public static var jsonSchema: JSONSchema {
        .record(
            ["wallID": .identifier, "finish": SurfaceFinish.reference],
            description: "One wall's own finish, where it differs from the walls as a whole.")
    }
}

extension RoomSurfaces: SchemaDescribed {
    public static let schemaName = "RoomSurfaces"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "floor": SurfaceFinish.reference,
                "walls": SurfaceFinish.reference,
                "wallFinishes": .array(items: WallFinish.reference, minItems: nil),
            ],
            optional: ["floor", "walls", "wallFinishes"],
            description:
                "A room's floor and wall finishes: on a room what is there, on a layout what it proposes instead. "
                + "`walls` covers every wall without its own entry in `wallFinishes`, which lists walls in wall order.")
    }
}

extension RetextureRecord: SchemaDescribed {
    public static let schemaName = "RetextureRecord"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "service": .text, "requestID": .text, "cost": Money.reference, "at": .date, "prompt": .text,
                "imageURL": .text, "imageRole": JSONSchema.cases(of: RetextureRecord.ImageRole.self),
            ],
            optional: ["imageURL", "imageRole"],
            description: "A piece's model retextured by a paid service, kept in place of the Mac's own finish.")
    }
}

extension CoveringProduct: SchemaDescribed {
    public static let schemaName = "CoveringProduct"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "catalogID": .identifier, "entryID": .identifier,
                "name": .string(enum: nil, pattern: "\\S", description: "The entry's name as the catalog writes it."),
            ],
            description: "An entry of the owner's covering catalog taken onto a covering: a label.")
    }
}

extension WindowCovering: SchemaDescribed {
    public static let schemaName = "WindowCovering"
    public static var jsonSchema: JSONSchema {
        let label = JSONSchema.string(
            enum: nil, pattern: "\\S", description: "1 to 100 characters after trimming; a label only.")
        return .record(
            [
                "type": .cases(of: CoveringType.self),
                "mount": .cases(of: CoveringMount.self),
                "opacity": .cases(of: CoveringOpacity.self),
                "material": label,
                "color": LabColor.reference,
                "description": .string(
                    enum: nil, pattern: "\\S", description: "1 to 300 characters after trimming: plain words."),
                "length": .cases(of: DraperyLength.self, description: "A drapery's length; only on a drapery."),
                "product": CoveringProduct.reference,
                "texture": CoveringTexture.reference,
                "construction": CoveringConstruction.reference,
                "source": .oneOf([
                    .tagged(FinishSource.Tag.lab.rawValue),
                    .tagged(FinishSource.Tag.hex.rawValue),
                    .tagged(FinishSource.Tag.photo.rawValue),
                    .tagged(FinishSource.Tag.designer.rawValue),
                    .tagged(
                        FinishSource.Tag.imported.rawValue,
                        ["from": .cases(of: ImportSource.self), "value": label]),
                ]),
            ],
            optional: [
                "mount", "opacity", "material", "color", "description", "length", "product", "texture", "construction",
            ],
            description:
                "What covers a window or a glazed door: its type, mount, opacity, material, color in CIELAB under D65 "
                + "(absent means the type's default), a plain description, a drapery's length, a product taken from "
                + "the owner's catalog, the image and construction it is drawn with, and where it came from.")
    }
}

extension CoveringTexture: SchemaDescribed {
    public static let schemaName = "CoveringTexture"
    public static var jsonSchema: JSONSchema {
        let size = JSONSchema.number(minimum: sizes.lowerBound, maximum: sizes.upperBound, description: "Meters.")
        return .record(
            ["image": SurfaceImage.reference, "width": size, "height": size],
            description: "An image of a covering's cloth or wood, repeated at the size it covers.")
    }
}

extension CoveringConstruction: SchemaDescribed {
    public static let schemaName = "CoveringConstruction"
    public static var jsonSchema: JSONSchema {
        func meters(_ range: ClosedRange<Double>, _ what: String) -> JSONSchema {
            .number(minimum: range.lowerBound, maximum: range.upperBound, description: "\(what), in meters.")
        }
        return .record(
            [
                "cellHeight": meters(cellHeights, "A honeycomb's cell, top to bottom"),
                "slatDepth": meters(slatDepths, "A slat or vane, from edge to edge"),
                "top": .cases(of: CoveringTop.self),
                "topHeight": meters(topHeights, "The height of the fascia or valance"),
                "openness": .number(minimum: 0, maximum: 1, description: "The share of a screen that is open."),
                "bandHeight": meters(bandHeights, "A zebra shade's solid band, top to bottom"),
                "panelWidth": meters(panelWidths, "One sliding panel, side to side"),
            ],
            optional: ["cellHeight", "slatDepth", "top", "topHeight", "openness", "bandHeight", "panelWidth"],
            description: "How a covering is made; a value left out is drawn at a common size.")
    }
}

extension NewClosetDoor: SchemaDescribed {
    public static let schemaName = "NewClosetDoor"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "wallID": .identifier, "offset": .nonNegativeMeters, "width": .positiveMeters,
                "height": .positiveMeters,
            ],
            description: "A closet door added with a closet, from the floor, where nobody has recorded one.")
    }
}

extension FinishChange: SchemaDescribed {
    public static let schemaName = "FinishChange"
    public static var jsonSchema: JSONSchema {
        .oneOf([
            .tagged(Tag.keep.rawValue),
            .tagged(Tag.set.rawValue, ["finish": SurfaceFinish.reference]),
            .tagged(Tag.clear.rawValue),
        ])
    }
}

extension OpeningSourceUID: SchemaDescribed {
    public static let schemaName = "OpeningSourceUID"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "openingID": .identifier,
                "sourceUID": .string(enum: nil, pattern: "\\S", description: "The source's own ID for the opening."),
            ],
            description: "An opening and the source's own ID for it, as the one-time match of an older room gives.")
    }
}

extension OpeningCovering: SchemaDescribed {
    public static let schemaName = "OpeningCovering"
    public static var jsonSchema: JSONSchema {
        .record(
            ["openingID": .identifier, "covering": WindowCovering.reference, "over": WindowCovering.reference],
            optional: ["over"],
            description:
                "A window's or glazed door's covering, and optionally a drapery hung over it on the room side.")
    }
}
