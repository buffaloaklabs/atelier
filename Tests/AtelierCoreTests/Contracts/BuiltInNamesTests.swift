import AtelierCore
import Testing

/// `Room.builtIns(named:)`, how a request names what is built in (decision 1368), in `dining-cabinets`.
struct BuiltInNamesTests {
    private static let base = ["baseCabinet-1", "baseCabinet-2", "baseCabinet-3", "baseCabinet-4"]
    private static let wall = ["wallCabinet-1", "wallCabinet-2", "wallCabinet-3"]

    private static let cabinetNames: [(String, [String])] = [
        ("island-1", ["island-1"]), ("Island 1", ["island-1"]), ("the island", ["island-1"]),
        ("kitchen island", ["island-1"]), ("baseCabinet-2", ["baseCabinet-2"]), ("base-cabinet-2", ["baseCabinet-2"]),
        ("the base cabinets", base), ("baseCabinet", base), ("all the lower cabinets", base), ("upper cabinets", wall),
        ("pantry", ["tallCabinet-1"]), ("cabinets", base + wall + ["tallCabinet-1"]),
        ("pantries", ["tallCabinet-1"]), ("cupboards", base + wall + ["tallCabinet-1"]), ("Upper Cupboard", wall),
        ("kitchen counters", base + ["island-1"]), ("the counter", base + ["island-1"]),
        ("the built-in cabinets", base + wall + ["tallCabinet-1"]),
        ("built-ins", base + wall + ["tallCabinet-1", "island-1"]),
        ("baseCabinet-1 to baseCabinet-4", base),
        ("baseCabinet-2 to baseCabinet-3", ["baseCabinet-2", "baseCabinet-3"]),
        ("wallCabinet-1 and baseCabinet-1", ["baseCabinet-1", "wallCabinet-1"]),
        ("baseCabinet-1, baseCabinet-2 and island-1", ["baseCabinet-1", "baseCabinet-2", "island-1"]),
        ("the island and the pantry", ["tallCabinet-1", "island-1"]),
        ("baseCabinet-1 to baseCabinet-9", []), ("baseCabinet-1 to wallCabinet-3", []),
        ("island-1 and dining-table-1", []), ("china cabinet", []), ("TV stand", []), ("kitchen island cart", []),
        ("bookshelf", []), ("shelving unit", []), ("counter stool", []), ("fireplace", []),
        ("island-2", []), ("shelves", []), ("dining-table-1", []), ("the table", []), ("the", []), ("", []),
    ]

    @Test(arguments: cabinetNames)
    func aNameStandsForTheRoomsCabinets(text: String, ids: [String]) throws {
        #expect(try fixtureCatalog.room("dining-cabinets").builtIns(named: text).map(\.id) == ids)
    }

    @Test func aRoomWithNoneNamesNone() throws {
        var room = try fixtureCatalog.room("living-rect")
        for text in ["the island", "cabinets", "radiators"] { #expect(room.builtIns(named: text).isEmpty) }
        room.fixedFeatures = []
        #expect(room.builtIns(named: "fireplace-1").isEmpty)
    }

    private static func feature(_ id: String, _ kind: FixedFeature.Kind) -> FixedFeature {
        FixedFeature(
            id: id, kind: kind, footprint: OrientedBox(center: .zero, width: 1, depth: 0.4, yawDegrees: 0), height: 1,
            blocksFloor: true)
    }

    /// An earlier kind is built in too; a closet and an `other` feature are never named.
    private static let earlierNames: [(String, [String])] = [
        ("the fireplace", ["fireplace-1"]), ("fireplace-1", ["fireplace-1"]), ("radiators", ["radiator-1"]),
        ("column", ["column-1"]), ("outlets", ["outlet-1"]), ("the built-in", ["builtIn-1", "shelving-1"]),
        ("builtIn-1", ["builtIn-1"]), ("built-in shelves", ["shelving-1"]), ("built-in shelf", ["shelving-1"]),
        ("the built-in bookcase", ["shelving-1"]), ("shelves", ["shelving-1"]), ("closet-1", []), ("other-1", []),
    ]

    @Test(arguments: earlierNames)
    func anEarlierKindIsNamedToo(text: String, ids: [String]) throws {
        var room = try fixtureCatalog.room("dining-cabinets")
        room.fixedFeatures = [
            Self.feature("fireplace-1", .fireplace), Self.feature("radiator-1", .radiator),
            Self.feature("column-1", .column), Self.feature("outlet-1", .outlet),
            Self.feature("builtIn-1", .builtIn), Self.feature("shelving-1", .shelving),
            Self.feature("closet-1", .closet), Self.feature("other-1", .other),
        ]
        #expect(room.builtIns(named: text).map(\.id) == ids)
    }

    /// Which of a layout's items a built-in's name may mean, `plant-1` made the item named.
    private static let lookAlikes: [(String, FurnitureKind, String, Bool)] = [
        ("Kitchen island", FurnitureKind.sideboard, "the island", true),
        ("Kitchen island", .sideboard, "island-1", false),
        ("Kitchen island", .sideboard, "the built-in island", false),
        ("Kitchen island cart", .other, "the island", true),
        ("Kitchen island cart", .other, "the kitchen island", true), ("Islander chair", .armchair, "the island", false),
        ("China cabinet", .sideboard, "the cabinet", true), ("China cabinet", .sideboard, "base cabinets", false),
        ("TV stand", .tvStand, "cabinets", false), ("Billy", .bookshelf, "the shelves", true),
        ("Metal rack", .shelvingUnit, "shelving", true), ("Metal rack", .shelvingUnit, "built-in shelves", false),
        ("Billy", .bookshelf, "cabinets", false), ("Counter stool", .diningChair, "the counter", true),
        ("China cabinet", .sideboard, "the pantry and the cabinet", true),
        ("China cabinet", .sideboard, "tallCabinet-1, the island and the cabinet", true),
        ("China cabinet", .sideboard, "the pantry and the island", false),
        ("China cabinet", .sideboard, "baseCabinet-1 and tallCabinet-1", false),
        ("China cabinet", .sideboard, "baseCabinet-1 to baseCabinet-4", false),
        ("Billy", .bookshelf, "the island and the built-in shelves", false),
        ("China cabinet", .sideboard, "the cabinet and the fireplace", false),
    ]

    @Test(arguments: lookAlikes)
    func anItemMayBeMeantInstead(name: String, kind: FurnitureKind, text: String, isMeant: Bool) throws {
        var room = try fixtureCatalog.room("dining-cabinets")
        room.fixedFeatures.append(Self.feature("shelving-1", .shelving))
        var layout = try fixtureCatalog.layout(room: "dining-cabinets", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "plant-1" })
        layout.items[index].name = name
        layout.items[index].kind = kind
        #expect(layout.items(alsoNamed: text, in: room).map(\.id) == (isMeant ? ["plant-1"] : []))
    }
}
