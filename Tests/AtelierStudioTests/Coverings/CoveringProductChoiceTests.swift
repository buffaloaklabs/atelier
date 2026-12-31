import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Real products for the coverings a designer proposes (decision 2137).
struct CoveringProductChoiceTests {
    private typealias Match = CoveringMatchTests

    private static let cream = LabColor(l: 90, a: 0, b: 8)
    private static func proposal(
        _ type: CoveringType = .roller, material: String? = nil, opacity: CoveringOpacity? = nil,
        color: LabColor? = cream
    ) -> WindowCovering {
        WindowCovering(
            type: type, mount: .inside, opacity: opacity, material: material, color: color,
            description: "example words", source: .designer)
    }

    private static func room(widths: [Double] = [1.0, 1.0]) throws -> Room {
        var room = try fixtureCatalog.room("living-rect")
        let window = try #require(room.openings.first { $0.kind == .window })
        room.openings = widths.enumerated().map { index, width in
            var opening = window
            opening.id = "window-\(index + 1)"
            opening.width = width
            return opening
        }
        return room
    }

    private func chosen(
        _ covering: WindowCovering, _ entries: [CoveringCatalogEntry], widths: [Double] = [1.0]
    ) throws -> String? {
        CoveringProductChoice.nearest(
            to: covering, at: try Self.room(widths: widths).openings, in: [Match.catalog(entries)])?.entry.id
    }

    @Test func theNearestColorWinsUnlessAnotherIsOfTheMaterial() throws {
        let near = Match.entry("near", name: "Example Plain", type: .roller, color: LabColor(l: 90, a: 0, b: 9))
        var linen = Match.entry("linen", name: "Example Cloth", type: .roller, color: LabColor(l: 86, a: 0, b: 8))
        linen.family = "Example Linen"
        #expect(try chosen(Self.proposal(), [linen, near]) == "near")
        #expect(try chosen(Self.proposal(material: "washed linen"), [near, linen]) == "linen")
        let far = Match.entry("far", type: .roller, material: "linen", color: LabColor(l: 40, a: 0, b: 8))
        #expect(try chosen(Self.proposal(material: "linen"), [far]) == nil)
    }

    @Test func whatIsNotLikeTheProposalIsNotTaken() throws {
        let color = Self.cream
        let good = Match.entry("good", type: .roller, opacity: .lightFiltering, color: color)
        #expect(try chosen(Self.proposal(opacity: .lightFiltering), [good]) == "good")
        #expect(try chosen(Self.proposal(opacity: .blackout), [good]) == nil)
        #expect(try chosen(Self.proposal(.honeycomb), [good]) == nil)
        #expect(try chosen(Self.proposal(.none), [good]) == nil)
        #expect(try chosen(Self.proposal(color: nil), [good]) == nil)
        var outdoor = good
        outdoor.suggested = false
        #expect(try chosen(Self.proposal(), [outdoor]) == nil)
        var outside = good
        outside.mounts = [.outside]
        #expect(try chosen(Self.proposal(), [outside]) == nil)
        var narrow = good
        narrow.maxWidth = 0.9
        #expect(try chosen(Self.proposal(), [narrow]) == nil)
        // A screen says how open it is, and a wood blind may say nothing.
        var screen = good
        screen.opacity = nil
        #expect(try chosen(Self.proposal(opacity: .lightFiltering), [screen]) == nil)
        screen.construction = CoveringConstruction(openness: 0.03)
        #expect(try chosen(Self.proposal(opacity: .lightFiltering), [screen]) == "good")
        #expect(try chosen(Self.proposal(opacity: .sheer), [screen]) == nil)
        let wood = Match.entry("wood", type: .woodBlind, color: color)
        #expect(try chosen(Self.proposal(.woodBlind, opacity: .roomDarkening), [wood]) == "wood")
    }

    @Test func windowsProposedAlikeGetOneProductWhereOneFitsThemAll() async throws {
        let wide = Match.entry("wide", type: .roller, color: LabColor(l: 88, a: 0, b: 8), maxWidth: 3)
        let narrow = Match.entry("narrow", type: .roller, color: Self.cream, maxWidth: 1.2)
        let coverings = ["window-1", "window-2"].map { OpeningCovering(openingID: $0, covering: Self.proposal()) }
        func products(_ entries: [CoveringCatalogEntry]) async throws -> [String?] {
            await CoveringProductChoice.dressed(
                coverings, in: try Self.room(widths: [1, 2]), from: [Match.catalog(entries)]
            ) { _ in nil }.map { $0.covering.product?.entryID }
        }
        #expect(try await products([narrow, wide]) == ["wide", "wide"])
        #expect(try await products([narrow]) == ["narrow", nil])
    }

    @Test func aDressedCoveringIsTheProductAndKeepsTheDesignersWords() async throws {
        let image = SurfaceImage(digest: String(repeating: "a", count: 64), fileExtension: .jpg)
        let texture = CoveringTexture(image: image, width: 0.1, height: 0.1)
        var roller = Match.entry("roller", type: .roller, opacity: .sheer, color: LabColor(l: 89, a: 0, b: 8))
        roller.construction = CoveringConstruction(topHeight: 0.08)
        let drapery = Match.entry("drapery", type: .drapery, material: "linen", color: Self.cream)
        let proposed = OpeningCovering(
            openingID: "window-1", covering: Self.proposal(material: "cotton"), over: Self.proposal(.drapery))
        let kept = OpeningCovering(openingID: "window-2", covering: Self.proposal(.roman))
        var asked: [String] = []
        let room = try Self.room()
        let dressed = await CoveringProductChoice.dressed(
            [proposed, kept], in: room, from: [Match.catalog([roller, drapery])]
        ) { product in
            asked.append(product.entry.id)
            return product.entry.id == "roller" ? texture : nil
        }
        let covering = dressed[0].covering
        #expect(covering.product?.entryID == "roller" && covering.texture == texture)
        #expect(covering.color == roller.color && covering.opacity == .sheer)
        #expect(covering.construction == roller.construction && covering.mount == .inside)
        #expect(covering.material == "cotton" && covering.description == "example words")
        #expect(covering.source == .designer)
        #expect(dressed[0].over?.product?.entryID == "drapery" && dressed[0].over?.material == "linen")
        #expect(dressed[0].over?.texture == nil)
        #expect(dressed[1] == kept)
        #expect(asked == ["roller", "drapery"])
    }

    @Test func aCatalogMayKeepAProductFromBeingSuggested() throws {
        let json = #"""
            {"maker": "Example Shades Co.", "title": "Example", "entries": [
              {"id": "a", "name": "A", "type": "roller", "suggested": false}, {"id": "b", "name": "B", "type": "roller"}]}
            """#
        let catalog = try CoveringCatalogFile.read(Data(json.utf8), id: "example", fileName: "example.json")
        #expect(catalog.entries.map(\.suggested) == [false, nil])
    }
}
