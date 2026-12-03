import Foundation
import Testing

@testable import AtelierCore

struct PlanFrameTests {
    @Test func theOutlinesCornerSitsAtTheMargin() throws {
        let room = try fixtureCatalog.room("living-rect")
        let frame = PlanFrame(room: room, options: PlanOptions())
        let corner = frame.scenePoint(frame.origin)
        #expect(abs(corner.x - frame.margin * 100) < 1e-9)
        #expect(abs(corner.y - frame.margin * 100) < 1e-9)
        #expect(frame.pixelsPerMeter == 100)
        #expect(frame.origin == room.outlinePolygon.boundingBox.min)
    }

    @Test func roomPointUndoesScenePoint() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        let frame = PlanFrame(room: room, options: PlanOptions(pixelsPerMeter: 37))
        for vertex in room.outline {
            let back = frame.roomPoint(frame.scenePoint(vertex))
            #expect(abs(back.x - vertex.x) < 1e-9 && abs(back.z - vertex.z) < 1e-9, "\(vertex) came back as \(back)")
        }
    }

    @Test func theBuilderCarriesItsFrame() throws {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let options = PlanOptions()
        let scene = PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: options)
        #expect(scene.frame == PlanFrame(room: room, options: options))
    }

    @Test(arguments: [true, false])
    func theMarginIsWhatTheBoundsImply(ticks: Bool) throws {
        let room = try fixtureCatalog.room("living-narrow")
        let options = PlanOptions(showCoordinateTicks: ticks, margin: 0.75)
        let scene = PlanSceneBuilder.build(room: room, layout: nil, report: nil, options: options)
        let frame = try #require(scene.frame)
        let box = room.outlinePolygon.boundingBox
        #expect(abs(frame.margin - (scene.bounds.width / frame.pixelsPerMeter - box.width) / 2) < 1e-9)
        #expect(abs(frame.margin - (scene.bounds.height / frame.pixelsPerMeter - box.depth) / 2) < 1e-9)
        if !ticks { #expect(frame.margin == 0.75) }
    }

    @Test func theThemesArePublic() {
        #expect(PlanTheme.light.style(.violation).stroke != nil)
        #expect(PlanTheme.dark.background != PlanTheme.light.background)
        #expect(PlanTheme.haloWidth > 0)
    }
}
