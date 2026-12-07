import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `VisionExport`: where Send to Vision Pro writes, with what, and what it says first (decision 392).
struct VisionExportTests {
    private let house: House
    private let catalog: PieceCatalog

    init() throws {
        house = try FixtureHouse.build(at: try temporaryDirectory().appending(path: "house"), catalog: fixtureCatalog)
        catalog = PieceCatalog(house: house)
    }

    private func layout(_ variant: String) throws -> (Layout, RuleReport) {
        let store = try house.store(forRoom: "living-rect")
        let room = try store.room()
        let layout = try store.layout(variant: variant)
        return (layout, RuleCatalog.standard.evaluate(room: room, layout: layout))
    }

    private func plan(_ layout: Layout, _ report: RuleReport, variant: String = "good") -> VisionExport {
        VisionExport.plan(
            house: house, roomSlug: "living-rect", variant: variant, layout: layout, report: report, catalog: catalog)
    }

    /// `layout` with sofa-1 naming `pieceID`.
    private func naming(_ pieceID: String, in layout: Layout) -> Layout {
        var layout = layout
        let index = layout.items.firstIndex { $0.id == "sofa-1" }!
        layout.items[index].pieceID = pieceID
        return layout
    }

    /// A made-up model file: the zip signature and 60 more bytes, enough for the catalog's copy.
    private func modelFile() throws -> URL {
        let url = try temporaryDirectory().appending(path: "sofa.usdz")
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: url)
        return url
    }

    @Test func theFileSitsUnderTheHousesExports() throws {
        let (layout, report) = try layout("good")
        let export = plan(layout, report)
        #expect(export.file == house.url.appending(path: "exports/living-rect/good.usdz"))
        #expect(VisionExport.suggestedFileName(roomSlug: "living-rect", variant: "good") == "living-rect-good.usdz")
    }

    @Test func aCeilingByDefault() throws {
        let (layout, report) = try layout("good")
        let export = plan(layout, report)
        #expect(export.includeCeiling)
        #expect(!export.seeThroughWalls)
        #expect(export.wallOpacity == 1)
        let seeThrough = VisionExport.plan(
            house: house, roomSlug: "living-rect", variant: "good", layout: layout, report: report, catalog: catalog,
            includeCeiling: false, seeThroughWalls: true)
        #expect(!seeThrough.includeCeiling)
        #expect(seeThrough.wallOpacity == 0.4)
    }

    @Test func piecesWithModelsAreMapped() throws {
        let attached = try catalog.attachModel(from: try modelFile(), to: "harbor-sofa")
        let (layout, report) = try layout("good")
        let export = plan(naming("harbor-sofa", in: layout), report)
        #expect(export.pieceModels == ["harbor-sofa": catalog.url.appending(path: "models/\(attached.modelFile!)")])
        #expect(export.notes.isEmpty)
    }

    @Test func aPieceWithoutAModelIsLeftOut() throws {
        let (layout, report) = try layout("good")
        let export = plan(naming("harbor-sofa", in: layout), report)
        #expect(export.pieceModels.isEmpty)
        #expect(export.notes.isEmpty)
    }

    @Test func aModelTheCatalogRefusesIsNoted() throws {
        let attached = try catalog.attachModel(from: try modelFile(), to: "harbor-sofa")
        try FileManager.default.removeItem(at: catalog.url.appending(path: "models/\(attached.modelFile!)"))
        let (layout, report) = try layout("good")
        let export = plan(naming("harbor-sofa", in: layout), report)
        #expect(export.pieceModels.isEmpty)
        #expect(export.notes.count == 1)
        #expect(export.notes.first?.contains("is drawn as a box") == true)
    }

    @Test func anUnknownPieceIsNoted() throws {
        let (layout, report) = try layout("good")
        let export = plan(naming("no-such-piece", in: layout), report)
        #expect(export.pieceModels.isEmpty)
        #expect(
            export.notes == [
                "sofa-1 names the piece no-such-piece, which the catalog does not hold; it is drawn as a box."
            ])
    }

    @Test func aValidLayoutHasNoSummary() throws {
        let (layout, report) = try layout("good")
        #expect(plan(layout, report).invalidSummary == nil)
    }

    @Test func anInvalidLayoutHasASummary() throws {
        let (layout, report) = try layout("chair-in-door-swing")
        let export = plan(layout, report, variant: "chair-in-door-swing")
        let name = RuleCatalog.displayName(of: DoorSwingClearRule().id)
        #expect(export.invalidSummary == "fails 1 hard rule (\(name))")
    }
}
