import Foundation
import Testing

@testable import AtelierCore

/// In the blueprint look an item naming a piece with a plan outline is drawn as the outline under its pose; every
/// other look, and every plan without outlines, is unchanged (decision 426).
struct PieceOutlineDrawingTests {
    /// An L inside a made-up 2.134 by 0.94 sofa box, counterclockwise from above.
    static let outline = PieceOutline(
        vertices: [
            Vec2(x: -1.067, z: -0.47), Vec2(x: -1.067, z: 0.47), Vec2(x: 0, z: 0.47), Vec2(x: 0, z: 0),
            Vec2(x: 1.067, z: 0), Vec2(x: 1.067, z: -0.47),
        ],
        size: ItemSize(width: 2.134, depth: 0.94, height: 0.838))

    private func fixture() throws -> (Room, Layout, RuleReport) {
        let catalog = try FixtureCatalog()
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[index].pieceID = "made-up-sectional"
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        return (room, layout, report)
    }

    private func itemPolygon(_ scene: PlanScene, _ id: String) -> [PlanScene.Point]? {
        for element in scene.elements where element.subject == id {
            if case .polygon(let points) = element.shape, element.style == .item { return points }
        }
        return nil
    }

    @Test func theBlueprintDrawsTheOutlineUnderTheItemsPose() throws {
        let (room, layout, report) = try fixture()
        var options = PlanOptions(look: .blueprint)
        options.pieceOutlines = ["made-up-sectional": Self.outline]
        let scene = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: options)
        let drawn = try #require(itemPolygon(scene, "sofa-1"))
        #expect(drawn.count == 6)
        let sofa = try #require(layout.items.first { $0.id == "sofa-1" })
        let frame = try #require(scene.frame)
        let expected = PlanOutline.placed(Self.outline.vertices, pieceSize: Self.outline.size, on: sofa)
            .map { frame.scenePoint($0) }
        for (point, want) in zip(drawn, expected) {
            #expect(abs(point.x - want.x) < 1e-6 && abs(point.y - want.y) < 1e-6)
        }
        // The other items keep their rectangles.
        #expect(itemPolygon(scene, "armchair-1")?.count == 4)
    }

    @Test func theClassicLookIgnoresOutlines() throws {
        let (room, layout, report) = try fixture()
        var with = PlanOptions(look: .classic)
        with.pieceOutlines = ["made-up-sectional": Self.outline]
        let first = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: with)
        let second = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: PlanOptions())
        #expect(SVGPlanWriter.svg(first) == SVGPlanWriter.svg(second))
    }

    @Test func anOutlineOfAnotherPieceIsNotDrawn() throws {
        let (room, layout, report) = try fixture()
        var options = PlanOptions(look: .blueprint)
        options.pieceOutlines = ["another-piece": Self.outline]
        let scene = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: options)
        #expect(itemPolygon(scene, "sofa-1")?.count == 4)
    }
}
