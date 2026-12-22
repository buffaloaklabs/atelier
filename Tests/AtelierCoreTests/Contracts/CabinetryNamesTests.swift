import AtelierCore
import Testing

/// `Room.cabinetry(named:)`, how a request names a built-in cabinet (decision 1368), in `dining-cabinets`.
struct CabinetryNamesTests {
    private static let base = ["baseCabinet-1", "baseCabinet-2", "baseCabinet-3", "baseCabinet-4"]
    private static let wall = ["wallCabinet-1", "wallCabinet-2", "wallCabinet-3"]

    @Test(arguments: [
        ("island-1", ["island-1"]), ("Island 1", ["island-1"]), ("the island", ["island-1"]),
        ("kitchen island", ["island-1"]), ("baseCabinet-2", ["baseCabinet-2"]), ("base-cabinet-2", ["baseCabinet-2"]),
        ("the base cabinets", base), ("baseCabinet", base), ("all the lower cabinets", base), ("upper cabinets", wall),
        ("pantry", ["tallCabinet-1"]), ("cabinets", base + wall + ["tallCabinet-1"]),
        ("island-2", []), ("shelves", []), ("dining-table-1", []), ("the table", []), ("the", []), ("", []),
    ])
    func aNameStandsForTheRoomsCabinets(text: String, ids: [String]) throws {
        #expect(try fixtureCatalog.room("dining-cabinets").cabinetry(named: text).map(\.id) == ids)
    }

    @Test func aRoomWithNoCabinetsNamesNone() throws {
        let room = try fixtureCatalog.room("living-rect")
        for text in ["the island", "cabinets", "fireplace-1"] { #expect(room.cabinetry(named: text).isEmpty) }
    }
}
