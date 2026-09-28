import AtelierCore
import Foundation
import ImageIO
import Testing

@testable import AtelierDesigner

struct RenderedPlanImagesTests {
    private let catalog = FixtureCatalog(root: fixturesRoot)

    @Test func drawsTheRoomAsAPNGAtOneHundredPixelsPerMeter() throws {
        let room = try catalog.room("living-rect")
        let data = try #require(RenderedPlanImages().png(room: room, layout: nil))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        // The room is 4.27 m wide, with at least 1.5 m of margin on each side.
        #expect(image.width >= 427 + 300)
        #expect(image.width < 427 + 600)
    }

    @Test func drawsTheLayoutWhenGivenOne() throws {
        let room = try catalog.room("living-rect")
        let layout = try catalog.layout(room: "living-rect", variant: "good")
        let empty = try #require(RenderedPlanImages().png(room: room, layout: nil))
        let furnished = try #require(RenderedPlanImages().png(room: room, layout: layout))
        #expect(empty != furnished)
    }
}
