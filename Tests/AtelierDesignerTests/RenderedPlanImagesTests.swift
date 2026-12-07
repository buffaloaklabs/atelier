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

    /// The picture a model sees stays in the classic look (decision 405).
    @Test func modelImagesUseTheClassicLook() {
        #expect(RenderedPlanImages().options.look == .classic)
    }
}

/// The PNG a model sees, pinned by digest for every fixture room, eval reference layout and golden case, so a change
/// to the renderer for people (the studio's blueprint look) cannot move it (decision 405).
struct ModelImageDigestTests {
    @Test(arguments: ModelImageCases.all)
    func modelPNGsAreUnchanged(_ imageCase: ModelImageCase) throws {
        let (room, layout) = try imageCase.load()
        let data = try #require(RenderedPlanImages().png(room: room, layout: layout))
        let digest = ModelImageCases.digest(data)
        let key = "png/\(imageCase.room)/\(imageCase.variant)"
        if ModelImageCases.updating {
            try ModelImageCases.record(digest, for: key)
            return
        }
        #expect(try ModelImageCases.recorded()[key] == digest, "\(key): \(ModelImageCases.mismatchMessage)")
    }

    @Test func everyCaseHasADigest() throws {
        guard !ModelImageCases.updating else { return }
        let expected = Set(
            ModelImageCases.all.map { "png/\($0.room)/\($0.variant)" }
                + ModelImageCases.withLayouts.map { "svg/\($0.room)/\($0.variant)" })
        #expect(ModelImageCases.all.count == 36)
        #expect(ModelImageCases.withLayouts.count == 28)
        #expect(Set(try ModelImageCases.recorded().keys) == expected)
    }
}
