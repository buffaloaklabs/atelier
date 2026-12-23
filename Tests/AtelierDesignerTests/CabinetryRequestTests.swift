import AtelierCore
import Testing

@testable import AtelierDesigner

/// A request about a built-in cabinet, as the parser is shown it and as its answer is read (decision 1368), in
/// `dining-cabinets/good`. Every request here is made up.
struct CabinetryRequestTests {
    private let room: Room
    private let layout: Layout

    init() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        room = try catalog.room("dining-cabinets")
        layout = try catalog.layout(room: "dining-cabinets", variant: "good")
    }

    private func read(_ edits: [EditWire], words: String = "made-up words") -> EditRequestConversion.Reading {
        EditRequestConversion.read(
            EditRequestWire(edits: edits), words: words, layout: layout, room: room, profileTitles: [:], pieceIDs: [])
    }

    @Test func thePromptListsCabinetsAsFixedNeverAsItems() throws {
        let prompt = EditParserPrompt.request(
            EditParserInput(
                room: room, layout: layout, selectedItemID: nil, profiles: [], housePieces: [], turns: [],
                words: "Move the made-up table"))
        let lines = prompt.components(separatedBy: "\n")
        let layoutStart = try #require(lines.firstIndex(of: "## Layout"))
        let fixed = try #require(lines.firstIndex { $0.hasPrefix("Fixed features") })
        #expect(fixed < layoutStart)
        for feature in room.fixedFeatures {
            #expect(!lines[layoutStart...].contains { $0.contains(feature.id) }, "\(feature.id) is listed as an item")
        }
        #expect(lines[fixed..<layoutStart].contains { $0.contains("island-1") })
        #expect(lines[fixed..<layoutStart].contains { $0.contains("baseCabinet-1 to baseCabinet-4") })
        for name in ["Made-up Navy", "Made-up Oak"] { #expect(!prompt.contains(name), "a finish is in the prompt") }
    }

    /// Whatever else the edit says, or leaves out, it reaches the resolver, which refuses it in words.
    @Test func anEditOfACabinetIsReadWithItsName() {
        let cases: [(EditWire, RequestedEdit)] = [
            (
                EditWire(type: "move", itemID: "island-1", direction: "left", distance: "2 feet"),
                .move(itemID: "island-1", direction: .left, distance: nil)
            ),
            (
                EditWire(type: "move", itemID: "the island"),
                .move(itemID: "the island", direction: .forward, distance: nil)
            ),
            (EditWire(type: "rotate", itemID: "island-1"), .rotate(itemID: "island-1", target: .half)),
            (
                EditWire(type: "rotate", itemID: "island-1", targetID: "door-1", turn: "faceOpening"),
                .rotate(itemID: "island-1", target: .faceOpening(openingID: "door-1"))
            ),
            (
                EditWire(type: "resize", itemID: "island-1", resize: "size", width: "6 feet"),
                .resize(itemID: "island-1", request: .smaller)
            ),
            (
                EditWire(type: "resize", itemID: "island-1", resize: "larger"),
                .resize(itemID: "island-1", request: .larger)
            ),
            (EditWire(type: "remove", itemID: "base cabinets"), .remove(itemID: "base cabinets")),
            (EditWire(type: "lock", itemID: "island-1"), .lock(itemID: "island-1")),
            (EditWire(type: "unlock", itemID: "island-1"), .unlock(itemID: "island-1")),
            (
                EditWire(type: "tryAlternative", scope: "item", scopeID: "island-1"),
                .tryAlternative(scope: .item(id: "island-1"))
            ),
        ]
        for (wire, expected) in cases {
            let reading = read([wire], words: "Made-up request, 2 feet")
            #expect(reading.parsed == .edits([expected], dropped: []))
            #expect(!reading.isFallbackQuestion)
        }
        let swap = read(
            [EditWire(type: "swap", itemID: "island-1", sizeWords: ["smaller"], profileID: "made-up-none")],
            words: "Swap the island for one 4 feet wide")
        guard case .edits(let edits, let dropped) = swap.parsed, case .swap("island-1", _)? = edits.first else {
            Issue.record("\(swap)")
            return
        }
        #expect(edits.count == 1 && dropped.isEmpty)
    }

    /// An item the layout has wins over a cabinet's name.
    @Test func anItemKeepsItsID() throws {
        var layout = layout
        layout.items[0].id = "island"
        let parsed = EditRequestConversion.convert(
            EditRequestWire(edits: [EditWire(type: "move", itemID: "island", direction: "left")]), words: "made-up",
            layout: layout, room: room, profileTitles: [:], pieceIDs: [])
        #expect(parsed == .edits([.move(itemID: "island", direction: .left, distance: nil)], dropped: []))
    }

    /// No fixed feature is a landmark (decision 1206), so a cabinet is none either; and an ID nothing has still asks.
    @Test func aCabinetIsNoLandmark() {
        let question = "I could not find 'island-1' in this layout. Which item did you mean?"
        for wire in [
            EditWire(type: "move", itemID: "plant-1", direction: "towardItem", targetID: "island-1"),
            EditWire(type: "rotate", itemID: "plant-1", targetID: "island-1", turn: "faceItem"),
            EditWire(type: "add", targetID: "island-1", kind: "diningChair"),
        ] {
            #expect(read([wire]).parsed == .question(question))
        }
        let unknown = read([EditWire(type: "remove", itemID: "island-9")])
        #expect(unknown.parsed == .question("I could not find 'island-9' in this layout. Which item did you mean?"))
        #expect(unknown.isFallbackQuestion)
    }
}
