import Foundation
import Testing

@testable import AtelierCore

/// A drapery hung over a covering (decision 902): the contract, its validation and the versions that hold it.
struct LayeredCoveringTests {
    static let roman = WindowCovering(type: .roman, mount: .inside, material: "linen", source: .lab)
    static let drapery = WindowCovering(
        type: .drapery, mount: .outside, material: "linen", description: "warm white linen drapery, floor length",
        length: .floor, source: .designer)
    static let layered = OpeningCovering(openingID: "window-1", covering: roman, over: drapery)

    private func paths(_ room: Room) -> [String] { room.normalized().issues.map(\.path) }

    @Test func aLayerRoundTripsAndWithoutOneTheBytesAreUnchanged() throws {
        let data = try ContractCoding.encoder.encode(Self.layered)
        #expect(try ContractCoding.decoder.decode(OpeningCovering.self, from: data) == Self.layered)
        let single = OpeningCovering(openingID: "window-1", covering: Self.roman)
        let text = String(decoding: try ContractCoding.encoder.encode(single), as: UTF8.self)
        #expect(!text.contains("\"over\""))
        #expect(single.over == nil)
        let decoded = try ContractCoding.decoder.decode(OpeningCovering.self, from: Data(text.utf8))
        #expect(decoded == single)
    }

    @Test func aRoomWithALayerIsVersionSevenAndOtherwiseSix() throws {
        var room = Samples.room
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.roman)]
        #expect(try room.validated().schemaVersion == 6)
        room.coverings = [Self.layered]
        let validated = try room.validated()
        #expect(validated.schemaVersion == 7)
        let data = try ContractCoding.encoder.encode(validated)
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == validated)
    }

    @Test func aLayoutWithALayerIsVersionSixAndOtherwiseFive() throws {
        var layout = Samples.layout
        layout.proposedCoverings = [OpeningCovering(openingID: "window-1", covering: Self.roman)]
        #expect(try layout.validated(in: Samples.room).schemaVersion == 5)
        layout.proposedCoverings = [Self.layered]
        let validated = try layout.validated(in: Samples.room)
        #expect(validated.schemaVersion == 6)
        #expect(validated.withoutProposals().schemaVersion == 1)
    }

    @Test func aLineHoldingALayerIsVersionEleven() throws {
        #expect(HistoryEntry.currentSchemaVersion == HistoryEntry.fixedFeatureEditsSchemaVersion)
        #expect(HistoryEntry.layeredCoveringsSchemaVersion <= HistoryEntry.currentSchemaVersion)
        let plain = OpeningCovering(openingID: "window-1", covering: Self.roman)
        let withAnswer = HistoryEntry(
            timestamp: Date(), variant: "main", roomAnswer: .coverings([Self.layered]), actor: .user)
        let plainAnswer = HistoryEntry(
            timestamp: Date(), variant: "main", roomAnswer: .coverings([plain]), actor: .user)
        let withEdit = HistoryEntry(
            timestamp: Date(), variant: "main", operation: .setCoverings([Self.layered]), actor: .user)
        let plainEdit = HistoryEntry(
            timestamp: Date(), variant: "main", operation: .setCoverings([plain]), actor: .user)
        #expect(withAnswer.schemaVersion == 11 && withEdit.schemaVersion == 11)
        #expect(plainAnswer.schemaVersion == 10 && plainEdit.schemaVersion == 10)
        let data = try ContractCoding.encoder.encode(withEdit)
        #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: data).change == withEdit.change)
    }

    @Test func aLayerMustBeADraperyOverARealCovering() {
        var room = Samples.room
        room.coverings = [
            OpeningCovering(
                openingID: "window-1", covering: Self.roman,
                over: WindowCovering(type: .roller, source: .lab))
        ]
        #expect(paths(room) == ["/coverings/0/over/type"])
        room.coverings = [
            OpeningCovering(
                openingID: "window-1", covering: WindowCovering(type: .none, source: .lab), over: Self.drapery)
        ]
        #expect(paths(room) == ["/coverings/0/over"])
    }

    @Test func aLayerIsCheckedLikeACoveringAtItsOwnPath() {
        var bad = Self.drapery
        bad.material = " "
        bad.color = LabColor(l: 400, a: 0, b: 0)
        bad.description = String(repeating: "x", count: 301)
        var room = Samples.room
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.roman, over: bad)]
        let found = paths(room)
        #expect(found.contains("/coverings/0/over/material"))
        #expect(found.contains { $0.hasPrefix("/coverings/0/over/color") })
        #expect(found.contains("/coverings/0/over/description"))
        #expect(!found.contains { $0.hasPrefix("/coverings/0/covering") })
    }

    @Test func aDraperyMayLieUnderADrapery() {
        var room = Samples.room
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.drapery, over: Self.drapery)]
        #expect(paths(room).isEmpty)
    }

    @Test func effectiveReturnsBothLayers() {
        var room = Samples.room
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.roman)]
        var layout = Samples.layout
        layout.proposedCoverings = [Self.layered]
        #expect(OpeningCovering.effective(room: room, layout: layout).first == Self.layered)
        #expect(OpeningCovering.effective(room: room, layout: nil).first?.over == nil)
    }
}
