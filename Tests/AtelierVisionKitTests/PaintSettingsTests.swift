import Foundation
import Testing

@testable import AtelierVisionKit

/// The Finishes switch and the paint depth, remembered in `paint.json` (decision 845).
struct PaintSettingsTests {
    @Test func settingsRoundTrip() throws {
        let folder = try visionFolder()
        #expect(PaintSettings.load(from: folder) == PaintSettings())
        let settings = PaintSettings(showsFinishes: false, paintDepth: 0.09)
        try settings.save(to: folder)
        #expect(PaintSettings.load(from: folder) == settings)
    }

    @Test func aCorruptFileIsTheDefaults() throws {
        let folder = try visionFolder()
        try Data("{not json".utf8).write(to: folder.appending(path: "paint.json"))
        let settings = PaintSettings.load(from: folder)
        #expect(settings.showsFinishes)
        #expect(settings.paintDepth == ScenePaint.defaultPaintDepth)
    }

    @Test func aDepthOutsideTheRangeLoadsClamped() throws {
        let folder = try visionFolder()
        try Data(#"{"paintDepth":0.5,"showsFinishes":true}"#.utf8).write(to: folder.appending(path: "paint.json"))
        #expect(PaintSettings.load(from: folder).paintDepth == 0.15)
        try Data(#"{"paintDepth":0.001,"showsFinishes":false}"#.utf8).write(to: folder.appending(path: "paint.json"))
        let low = PaintSettings.load(from: folder)
        #expect(low.paintDepth == 0.02)
        #expect(!low.showsFinishes)
    }
}
