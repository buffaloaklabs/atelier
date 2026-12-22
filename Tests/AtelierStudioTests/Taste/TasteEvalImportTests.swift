import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// An eval run's ratings as events (decision 1248), over fixture layouts.
struct TasteEvalImportTests {
    private static let start = Date(timeIntervalSince1970: 1_790_000_000)
    private static let run = "20260921-120000-made-up"

    private func rated(_ stars: Int, of variant: String = "good", hour: Double = 0, note: String = "") throws
        -> EvalRatedLayout
    {
        EvalRatedLayout(
            key: "case|\(variant)", stars: stars, note: note, ratedAt: Self.start.addingTimeInterval(hour * 3600),
            room: try fixtureCatalog.room("living-rect"),
            layout: try fixtureCatalog.layout(room: "living-rect", variant: variant))
    }

    /// Each event as its variant and stars.
    private func stars(_ events: [TasteEvent]) -> [String] {
        events.map { event in
            guard case .rated(let rating) = event.kind else { return "" }
            return "\(event.variant ?? "none") \(rating.stars ?? 0)"
        }
    }

    @Test func anEventHoldsTheRatingAndThisBuildsSnapshot() throws {
        let long = "  Made up,\non two lines " + String(repeating: "a", count: 600)
        let layouts = [
            try rated(2, of: "no-lamps", hour: 1), try rated(4, note: long), try rated(0, of: "chair-in-door-swing"),
        ]
        let events = TasteEvalImport.events(layouts, run: Self.run, existing: [])
        #expect(stars(events) == ["case|good 4", "case|no-lamps 2"])
        let event = try #require(events.first)
        #expect(event.house == TasteHouseKey.evalRuns && event.room == "living-rect" && event.roomType == .livingRoom)
        #expect(event.date == Self.start)
        guard case .rated(let rating) = event.kind else { return }
        #expect(rating.evalRun == Self.run)
        #expect(rating.note == TasteRatings.Entry.note(from: long) && rating.note.count == 500)
        #expect(rating.snapshot == (try TasteSnapshot.make(room: layouts[1].room, layout: layouts[1].layout)))
    }

    /// A rating the log has is skipped, and one changed in the run since is another event, also when it goes back to
    /// stars given before.
    @Test func aChangedRatingIsImportedAgain() throws {
        var log: [TasteEvent] = []
        for (hour, count) in [(0.0, 5), (0, 5), (1, 3), (1, 3), (2, 5), (3, 5), (0, 3)] {
            log += TasteEvalImport.events([try rated(count, hour: hour)], run: Self.run, existing: log)
        }
        #expect(stars(log) == ["case|good 5", "case|good 3", "case|good 5"])
        // Another run's rating of the same outcome is another rating.
        #expect(TasteEvalImport.events([try rated(5)], run: "another", existing: log).count == 1)
    }

    @Test func aLayoutThatDoesNotValidateIsSkipped() throws {
        var broken = try rated(4)
        broken.layout.roomID = "another-room"
        #expect(TasteEvalImport.events([broken], run: Self.run, existing: []).isEmpty)
    }

    @Test func aRunNameIsOneFolder() {
        #expect(TasteEvalImport.isRunName(Self.run) && TasteEvalImport.isRunName("..made-up"))
        for name in ["", ".", "..", "/", "../made-up", "made-up/..", "/made-up", "made\0up"] {
            #expect(!TasteEvalImport.isRunName(name), "\(name)")
        }
    }
}
