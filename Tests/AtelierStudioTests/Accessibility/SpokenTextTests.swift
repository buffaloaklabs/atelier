import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// What VoiceOver says of lengths, the plan's items and news (decisions 1701 and 1709).
struct SpokenTextTests {
    @Test(arguments: [
        ("2′ 4″", "2 feet 4 inches"), ("1′ 0″ × 1′ 1″", "1 foot by 1 foot 1 inch"),
        ("0′ 5½″ outside", "5 and a half inches outside"), ("0′ ½″", "half an inch"), ("0′ 0″", "0 inches"),
        ("−6′ 6½″", "minus 6 feet 6 and a half inches"),
        ("Move sofa-1 6″ toward wall-2", "Move sofa-1 6 inches toward wall-2"),
        ("a 1′ tile", "a 1 foot tile"), ("0.62", "0.62"),
    ])
    func signsBecomeWords(_ signs: String, _ words: String) {
        #expect(SpokenText.lengths(in: signs) == words)
    }

    private func good() throws -> (room: Room, layout: Layout) {
        (try fixtureCatalog.room("living-rect"), try fixtureCatalog.layout(room: "living-rect", variant: "good"))
    }

    @Test func anItemIsNamedWithItsPlace() throws {
        var (room, layout) = try good()
        let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        #expect(PlanItemText.name(layout.items[index]) == "Sofa, sofa-1")
        var linked = layout
        linked.items[index].pieceID = "harbor-sofa"
        let names = PlanItemNames(layout: linked, pieceNames: ["harbor-sofa": "Harbor Sofa"])
        #expect(PlanItemText.name(linked.items[index], names: names) == "Sofa, Harbor Sofa")
        let box = room.outlinePolygon.boundingBox
        layout.items[index].position = Vec2(x: box.min.x + 0.1, z: box.min.z + 0.1)
        layout.items[index].yawDegrees = 90
        layout.items[index].locked = true
        func place(_ id: String) -> String? {
            PlanItemText.places(of: layout, in: room, tolerance: RuleConstants.standard.restingTolerance)[id]
        }
        #expect(place("sofa-1") == "At the top left, facing right, locked")
        layout.items[index].position = box.min + (box.max - box.min) * 0.5
        layout.items[index].locked = false
        #expect(place("sofa-1") == "In the middle, facing right")
        // A lamp has no front, and says what it stands on.
        #expect(place("table-lamp-1")?.hasPrefix("On side-table-1, ") == true)
        #expect(place("table-lamp-1")?.contains("facing") == false)
        #expect(PlanItemText.places(of: layout, in: room, tolerance: 0.02).count == layout.items.count)
    }

    @Test func anItemInAClosetSaysSo() throws {
        let room = try fixtureCatalog.room("bedroom-closets")
        let layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
        let places = PlanItemText.places(of: layout, in: room, tolerance: RuleConstants.standard.restingTolerance)
        #expect(places["dresser-2"]?.hasPrefix("In Walk-in, facing ") == true)
    }

    @Test(arguments: [(0.0, "down"), (90, "right"), (180, "up"), (270, "left"), (44, "down and right"), (350, "down")])
    func aFrontFacesAWayOnThePlan(_ yaw: Double, _ words: String) {
        #expect(PlanItemText.direction(yawDegrees: yaw) == words)
    }

    @Test func aStepGoesAroundTheItems() throws {
        let layout = try good().layout
        let ids = layout.items.map(\.id)
        let last = try #require(ids.last)
        #expect(PlanItemText.step(from: ItemSelection(), by: 1, in: layout) == ids[0])
        #expect(PlanItemText.step(from: ItemSelection(), by: -1, in: layout) == last)
        #expect(PlanItemText.step(from: ItemSelection([last]), by: 1, in: layout) == ids[0])
        #expect(PlanItemText.step(from: ItemSelection([ids[0]]), by: -1, in: layout) == last)
        // From several, the one selected last.
        #expect(PlanItemText.step(from: ItemSelection([ids[3], ids[1]]), by: 1, in: layout) == ids[2])
        var empty = layout
        empty.items = []
        #expect(PlanItemText.step(from: ItemSelection(), by: 1, in: empty) == nil)
    }

    @Test func newsIsSaidInWords() {
        #expect(SpokenNews.designerRun(saved: 2, notMade: 1) == "The designer run ended: 2 layouts saved, 1 not made.")
        #expect(SpokenNews.designerRun(saved: 1, notMade: 0) == "The designer run ended: 1 layout saved.")
        #expect(SpokenNews.designerRun(saved: 0, notMade: 2) == "The designer run ended: no layout saved, 2 not made.")
        #expect(SpokenNews.answer(.refusal("sofa-1 is 7′ 0″ wide.")) == "sofa-1 is 7 feet wide.")
        #expect(
            SpokenNews.importRow(name: "Made-up Chair", status: .needsYou(.readyToPlace))
                == "Made-up Chair, Needs you, Ready to place")
        #expect(SpokenNews.importRow(name: "Made-up Chair", status: .waiting) == nil)
    }
}
