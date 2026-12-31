import AtelierTestSupport
import Foundation
import Testing

@testable import AtelierCore

/// A covering's texture and construction (decision 2130).
struct CoveringMakeTests {
    static let image = SurfaceImage(digest: String(repeating: "a", count: 64), fileExtension: .jpg)
    static let texture = CoveringTexture(image: image, width: 0.1, height: 0.08)
    static let construction = CoveringConstruction(
        cellHeight: 0.014, slatDepth: 0.05, top: .metalFascia, topHeight: 0.09, openness: 0.03)

    private func problems(_ covering: WindowCovering) -> [String] {
        var issues = IssueList()
        covering.check(at: "", into: &issues)
        return issues.items.map(\.path)
    }

    @Test func aMadeCoveringReadsBackAsWritten() throws {
        let covering = WindowCovering(
            type: .roller, texture: Self.texture, construction: Self.construction, source: .hex)
        #expect(problems(covering).isEmpty)
        let data = try ContractCoding.encoder.encode(covering)
        #expect(try ContractCoding.decoder.decode(WindowCovering.self, from: data) == covering)
        // One without either is written as before.
        let plain = try ContractCoding.encoder.encode(WindowCovering(type: .roller, source: .hex))
        let text = String(decoding: plain, as: UTF8.self)
        #expect(!text.contains("texture") && !text.contains("construction"))
    }

    @Test func aTextureOrAConstructionRaisesEachVersionInEitherLayer() {
        let plain = WindowCovering(type: .roller, source: .hex)
        var textured = plain
        textured.texture = Self.texture
        var made = plain
        made.construction = Self.construction
        let drapery = WindowCovering(type: .drapery, texture: Self.texture, source: .hex)
        for entry in [
            OpeningCovering(openingID: "window-1", covering: textured),
            OpeningCovering(openingID: "window-1", covering: made),
            OpeningCovering(openingID: "window-1", covering: plain, over: drapery),
        ] {
            #expect(
                Room.schemaVersion(forPeak: nil, surfaces: nil, openings: [], coverings: [entry])
                    == Room.coveringMakeSchemaVersion)
            #expect(
                Layout.schemaVersion(forProposedSurfaces: nil, items: [], proposedCoverings: [entry])
                    == Layout.coveringMakeSchemaVersion)
            #expect(HistoryEntry.schemaVersion(for: .coverings([entry])) == HistoryEntry.coveringMakeSchemaVersion)
            #expect(HistoryEntry.schemaVersion(for: .setCoverings([entry])) == HistoryEntry.coveringMakeSchemaVersion)
        }
        let bare = [OpeningCovering(openingID: "window-1", covering: plain)]
        #expect(Room.schemaVersion(forPeak: nil, surfaces: nil, openings: [], coverings: bare) == 6)
        #expect(Layout.schemaVersion(forProposedSurfaces: nil, items: [], proposedCoverings: bare) == 5)
    }

    /// A build older than zebra shades refuses what holds one, and one older than vertical blinds and
    /// sliding panels those (decisions 2135 and 2138).
    @Test func aLaterTypeRaisesEachVersion() {
        let zebra = WindowCovering(type: .zebra, source: .hex)
        let banded = WindowCovering(
            type: .roller, construction: CoveringConstruction(bandHeight: 0.095), source: .hex)
        let vertical = WindowCovering(type: .vertical, source: .hex)
        let panel = WindowCovering(type: .panel, source: .hex)
        let wide = WindowCovering(
            type: .roller, construction: CoveringConstruction(panelWidth: 0.6), source: .hex)
        for covering in [zebra, banded, vertical, panel, wide] {
            #expect(problems(covering).isEmpty)
            let entries = [OpeningCovering(openingID: "window-1", covering: covering)]
            #expect(
                Room.schemaVersion(forPeak: nil, surfaces: nil, openings: [], coverings: entries)
                    == Room.zebraSchemaVersion)
            #expect(
                Layout.schemaVersion(forProposedSurfaces: nil, items: [], proposedCoverings: entries)
                    == Layout.zebraSchemaVersion)
            #expect(HistoryEntry.schemaVersion(for: .coverings(entries)) == HistoryEntry.zebraSchemaVersion)
            #expect(HistoryEntry.schemaVersion(for: .setCoverings(entries)) == HistoryEntry.zebraSchemaVersion)
        }
    }

    @Test func whatCannotBeDrawnIsRefused() {
        var covering = WindowCovering(type: .none, texture: Self.texture, construction: Self.construction, source: .lab)
        #expect(problems(covering) == ["/texture", "/construction"])
        covering.type = .honeycomb
        covering.construction = CoveringConstruction()
        covering.texture = CoveringTexture(image: Self.image.turned(), width: 0, height: .nan)
        #expect(
            problems(covering) == ["/texture/image/quarterTurns", "/texture/width", "/texture/height", "/construction"])
        covering.texture = nil
        covering.construction = CoveringConstruction(
            cellHeight: 1, slatDepth: 0, topHeight: -1, openness: 2, bandHeight: 1, panelWidth: 2)
        #expect(
            problems(covering) == [
                "/construction/cellHeight", "/construction/slatDepth", "/construction/topHeight",
                "/construction/openness", "/construction/bandHeight", "/construction/panelWidth",
            ])
        #expect(covering.construction?.problem?.hasPrefix("/cellHeight' is 1.0") == true)
        #expect(Self.construction.problem == nil)
    }
}
