import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `HouseBoard`: the house project's window board read and mapped to coverings (decision 897). Made-up files with
/// made-up uids, "Example" names and board numbers only; nothing here reads the owner's files.
struct HouseBoardTests {
    private func fixture(_ name: String) throws -> Room {
        try fixtureCatalog.room(name).validated()
    }

    /// `living-rect`'s openings, each with a made-up uid `example-uid-<id>`.
    private func room() throws -> Room {
        var room = try fixture("living-rect")
        for index in room.openings.indices { room.openings[index].sourceUID = "example-uid-\(room.openings[index].id)" }
        room.schemaVersion = room.lowestSchemaVersion
        return room
    }

    private func windows(of room: Room) -> [Opening] { room.openings.filter { $0.kind == .window } }

    /// A board with one window per window of `room`, numbered 1…, and `choices` keyed by that number.
    private func board(
        for room: Room, choices: [Int: String], groups: String = "[]", dropUID: Int? = nil
    ) throws -> HouseBoard {
        let entries = windows(of: room).enumerated().map { index, opening in
            let uid = dropUID == index + 1 ? "" : "\"uid\": \"example-uid-\(opening.id)\","
            return
                "{\"n\": \(index + 1), \"key\": \"EX-\(index + 1)\", \(uid) \"name\": \"Example Window \(index + 1)\", "
                + "\"type\": \"casement\", \"w\": 36, \"h\": 48, \"mount\": \"inside\"}"
        }
        let windowsJSON = "{\"windows\": [\(entries.joined(separator: ","))], \"groups\": \(groups), \"extras\": []}"
        let choiceEntries = choices.sorted { $0.key < $1.key }.map { "\"\($0.key)\": \($0.value)" }
        let choicesJSON =
            "{\"read\": \"2026-12-14\", \"status\": \"made up\", \"choices\": {\(choiceEntries.joined(separator: ","))}}"
        return try HouseBoard.read(windows: Data(windowsJSON.utf8), choices: Data(choicesJSON.utf8))
    }

    @Test func typeWordsMapToCoveringTypes() {
        let words: [(String, CoveringType?)] = [
            ("honeycomb", .honeycomb), ("wood", .woodBlind), ("sheerblind", .sheerBlind), ("drapery", .drapery),
            ("select", .roller), ("full", .roller), ("roman", .roman), ("none", CoveringType.none),
            ("Wood", .woodBlind), ("roller", .roller), ("solar", .roller), ("outdoor", .roller), ("dual", .roller),
            ("woven", .roman), ("metal", .woodBlind), ("zebra", .zebra), ("vertical", .vertical), ("panel", .panel),
            ("shutters", nil),
            ("", nil),
        ]
        for (word, type) in words { #expect(HouseBoard.coveringType(of: word) == type, "\(word)") }
    }

    @Test func choicesBecomeCoveringsOnTheJoinedOpenings() throws {
        let room = try room()
        let windows = windows(of: room)
        try #require(windows.count >= 2)
        let board = try board(
            for: room,
            choices: [
                1:
                    "{\"type\": \"wood\", \"fabric\": \"Example Basswood\", \"color\": \"walnut\", \"mount\": \"outside\"}",
                2: "{\"type\": \"honeycomb\", \"fabric\": \"Example Cell\", \"color\": \"white\"}",
            ])
        let proposal = board.proposal(for: room)
        #expect(proposal.entries.map(\.openingID) == [windows[0].id, windows[1].id])
        let first = proposal.entries[0].covering
        #expect(first.type == .woodBlind && first.mount == .outside && first.material == "Example Basswood")
        #expect(first.description == "Wood blind, walnut, Example Basswood")
        #expect(first.source == .imported(from: .houseProject, value: "wood"))
        #expect(first.product == nil)
        // The mount a choice leaves out comes from the window's own.
        #expect(proposal.entries[1].covering.mount == .inside)
        #expect(proposal.entries[0].windowName == "Example Window 1")
        #expect(proposal.title == "Coverings from the house project: 2 windows")
        // Applied, the room validates and holds the coverings in opening order.
        let applied = try room.answering(.coverings(proposal.applied(to: room)))
        #expect(applied.coverings?.map(\.openingID) == [windows[0].id, windows[1].id])
        // No board number reaches the room.
        let encoded = String(decoding: try ContractCoding.encoder.encode(applied), as: UTF8.self)
        #expect(!encoded.contains("EX-1") && !encoded.contains("Example Window"))
    }

    /// A choice that names one catalog product is that product (decision 2133).
    @Test func aChoiceInTheCatalogIsItsProduct() throws {
        let room = try room()
        let windows = windows(of: room)
        let board = try board(
            for: room,
            choices: [
                1: "{\"type\": \"wood\", \"fabric\": \"example ash\", \"color\": \"Sand\"}",
                2: "{\"type\": \"full\", \"fabric\": \"Example Linen\", \"color\": \"Not There\"}",
            ])
        var catalogs = CoveringBrowseTests.catalogs
        catalogs[0].entries[3].construction = CoveringConstruction(slatDepth: 0.05)
        let proposal = board.proposal(for: room, products: CoveringProductIndex(catalogs))
        let found = proposal.entries[0]
        #expect(found.openingID == windows[0].id && found.product?.entry.id == "d")
        #expect(found.covering.product?.entryID == "d" && found.covering.construction?.slatDepth == 0.05)
        #expect(found.covering.color == catalogs[0].entries[3].color && found.covering.texture == nil)
        #expect(found.covering.source == .imported(from: .houseProject, value: "wood"))
        // The same product in two catalogs, or a cloth in two weaves, is not guessed at.
        let several = board.proposal(for: room, products: CoveringProductIndex(catalogs + catalogs)).entries[0]
        #expect(several.product == nil && several.note?.contains("2 products") == true)
        #expect(found.note == nil)
        #expect(proposal.entries[1].product == nil && proposal.entries[1].covering.product == nil)
        #expect(throws: Never.self) { try room.answering(.coverings(proposal.applied(to: room))) }
    }

    /// Two makers may share a cloth's name, and one maker's choices name its fabrics by ID (decision 2136).
    @Test func aChoiceIsReadInItsMakersCatalog() throws {
        let room = try room()
        var other = CoveringBrowseTests.catalogs[0]
        other.id = "other"
        other.maker = "Example Other Blinds"
        let products = CoveringProductIndex(CoveringBrowseTests.catalogs + [other])
        func read(_ choice: String) throws -> HouseCoveringsProposal.Entry {
            try #require(
                try board(for: room, choices: [1: choice]).proposal(for: room, products: products).entries.first)
        }
        let cloth = #""type": "wood", "fabric": "Example Ash", "color": "Sand""#
        #expect(try read("{\(cloth)}").product == nil)
        #expect(try read(#"{\#(cloth), "brand": "example other blinds"}"#).product?.catalogID == "other")
        #expect(try read(#"{\#(cloth), "brand": "Example Unknown"}"#).product == nil)
        let layered = try read(#"{"type": "dual", "brand": "Example Other Blinds", "fabrics": ["a", "c"]}"#)
        #expect(layered.product?.catalogID == "other" && layered.product?.entry.id == "a")
        #expect(layered.covering.type == .roller && layered.note?.contains("2 layers") == true)
        #expect(try read(#"{"type": "dual", "brand": "Example Other Blinds", "fabrics": ["gone"]}"#).product == nil)
        // An ID the catalog lacks leaves the cloth and color to find the product, and a blank first layer is no other's.
        let brand = #""brand": "Example Other Blinds""#
        #expect(try read("{\(cloth), \(brand), \"fabrics\": [\"gone\"]}").product?.entry.id == "d")
        let blank = try read(#"{"type": "dual", \#(brand), "fabrics": [null, "a"]}"#)
        #expect(blank.product == nil && blank.note?.contains("2 layers, drawn as one") == true)
        // A bare window has no product, and neither has a choice of another type than the fabric's.
        for type in ["none", "zebra"] {
            let found = try read("{\"type\": \"\(type)\", \(brand), \"fabrics\": [\"a\"]}")
            #expect(found.product == nil && found.covering.product == nil && found.covering.color == nil)
        }
    }

    @Test func anUnmappedTypeWordIsSkippedAndNamed() throws {
        let room = try room()
        let board = try board(for: room, choices: [1: "{\"type\": \"shutters\"}", 2: "{\"type\": \"roman\"}"])
        let proposal = board.proposal(for: room)
        #expect(proposal.entries.count == 1 && proposal.entries[0].covering.type == .roman)
        #expect(proposal.skipped.count == 1 && proposal.skipped[0].reason.contains("shutters"))
    }

    @Test func aWindowWithNoUIDCannotBeReached() throws {
        let room = try room()
        let board = try board(
            for: room, choices: [1: "{\"type\": \"roman\"}", 2: "{\"type\": \"roman\"}"], dropUID: 1)
        let proposal = board.proposal(for: room)
        #expect(proposal.entries.count == 1)
        #expect(proposal.boardWindowsWithoutUID == 1)
    }

    @Test func anOlderRoomWithoutIDsProposesNothingAndCountsThem() throws {
        let older = try fixture("living-rect")
        let board = try board(for: try room(), choices: [1: "{\"type\": \"roman\"}"])
        let proposal = board.proposal(for: older)
        #expect(proposal.isEmpty)
        #expect(proposal.openingsWithoutUID == older.openings.filter(\.canTakeCovering).count)
    }

    @Test func aGroupsChoiceReachesEveryMemberWithANote() throws {
        let room = try room()
        let board = try board(
            for: room, choices: [90: "{\"type\": \"drapery\", \"fabric\": \"Example Linen\"}"],
            groups: "[{\"n\": 90, \"members\": [1, \"2\"]}]")
        let proposal = board.proposal(for: room)
        #expect(proposal.entries.count == 2)
        #expect(proposal.entries.allSatisfy { $0.note == "One choice across 2 windows." })
        #expect(proposal.entries.allSatisfy { $0.covering.type == .drapery })
    }

    @Test func aDoorWithoutGlassIsSkippedWithAReason() throws {
        var room = try room()
        let door = try #require(room.openings.first { $0.kind == .door })
        let board = try HouseBoard.read(
            windows: Data(
                "{\"windows\": [{\"n\": 1, \"uid\": \"example-uid-\(door.id)\", \"name\": \"Example door\"}]}".utf8),
            choices: Data("{\"choices\": {\"1\": {\"type\": \"drapery\"}}}".utf8))
        #expect(board.proposal(for: room).entries.isEmpty)
        #expect(board.proposal(for: room).skipped.first?.openingID == door.id)
        room = try room.answering(.glazed(openingID: door.id, glazed: true))
        #expect(board.proposal(for: room).entries.map(\.openingID) == [door.id])
    }

    @Test func applyingKeepsOtherCoveringsAndReplacesTheSameWindows() throws {
        var room = try room()
        let windows = windows(of: room)
        let existing = WindowCovering(type: .roller, source: .lab)
        room = try room.answering(
            .coverings(windows.map { OpeningCovering(openingID: $0.id, covering: existing) }))
        let board = try board(for: room, choices: [1: "{\"type\": \"honeycomb\"}"])
        let proposal = board.proposal(for: room)
        #expect(proposal.replacements(in: room) == 1)
        let applied = proposal.applied(to: room)
        #expect(applied.count == windows.count)
        #expect(applied[0].covering.type == .honeycomb && applied[1].covering == existing)
    }

    @Test func aBadBoardIsRefusedWithAMessage() throws {
        #expect(throws: HouseBoardError.self) {
            try HouseBoard.read(windows: Data("[]".utf8), choices: Data("{}".utf8))
        }
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(throws: HouseBoardError.self) { try HouseBoard.read(folder: directory) }
        try Data("{\"windows\": []}".utf8).write(to: directory.appending(path: "windows.json"))
        try Data("{\"choices\": {}}".utf8).write(to: directory.appending(path: "choices.json"))
        #expect(try HouseBoard.read(folder: directory).windows.isEmpty)
    }

    @Test func theChosenFolderIsKeptPerMacInDefaults() throws {
        let suite = UserDefaults(suiteName: "house-board-test-\(UUID().uuidString)")!
        let location = HouseBoardLocation(defaults: suite)
        #expect(!location.hasChoice && location.chosenURL == nil)
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try location.choose(directory)
        #expect(location.hasChoice)
        #expect(location.chosenURL?.resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path)
        location.clear()
        #expect(!location.hasChoice)
    }

    /// The checked-in made-up board joins the made-up plan the screenshots add its first room from, so neither can
    /// drift from the other.
    @Test func theShippedFixtureBoardJoinsTheSyntheticPlan() throws {
        let export = SyntheticMagicPlanExport.withTraps([try fixture("living-rect"), try fixture("bedroom-rect")])
        let found = try MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))
            .importPlan(planXML: Data(export.planXML().utf8)).rooms[0].extracted.room
        let folder = try FixtureCatalog().root.appending(path: "studio/house-board")
        let board = try HouseBoard.read(folder: folder)
        let proposal = board.proposal(for: found)
        #expect(proposal.entries.map(\.covering.type) == [.woodBlind, .honeycomb])
        #expect(proposal.boardWindowsWithoutUID == 1)
        #expect(proposal.openingsWithoutUID == 0)
    }
}
