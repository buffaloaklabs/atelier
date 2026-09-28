import Foundation
import Testing

@testable import AtelierCore

/// A room's report does not depend on where the room sits in the frame, only on the room.
struct PositionIndependenceTests {
    /// `room` and `layout` moved by `shift`.
    private func shifted(_ room: Room, _ layout: Layout, by shift: Vec2) -> (Room, Layout) {
        var room = room
        room.outline = room.outline.map { $0 + shift }
        room.walls = room.walls.map { Wall(id: $0.id, start: $0.start + shift, end: $0.end + shift, height: $0.height) }
        room.fixedFeatures = room.fixedFeatures.map { feature in
            var feature = feature
            feature.footprint.center = feature.footprint.center + shift
            return feature
        }
        var layout = layout
        layout.items = layout.items.map { item in
            var item = item
            item.position = item.position + shift
            return item
        }
        return (room, layout)
    }

    @Test(arguments: ["good", "everything-on-one-side", "walkway-20-inches"])
    func aShiftedRoomGetsTheSameReport(variant: String) throws {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: variant)
        let (movedRoom, movedLayout) = shifted(room, layout, by: Vec2(x: 317.3, z: -212.7))
        let validRoom = try movedRoom.validated()
        let validLayout = try movedLayout.validated(in: validRoom)
        let here = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let there = RuleCatalog.standard.evaluate(room: validRoom, layout: validLayout)
        #expect(here.isValid == there.isValid)
        #expect(abs(here.softScore - there.softScore) <= 0.005, "\(here.softScore) vs \(there.softScore)")
        try #require(here.findings.count == there.findings.count)
        for (a, b) in zip(here.findings, there.findings) {
            #expect(a.ruleID == b.ruleID && a.status == b.status, "\(a.message) vs \(b.message)")
            #expect(a.itemIDs == b.itemIDs && a.openingIDs == b.openingIDs)
            switch (a.score, b.score) {
            case (nil, nil): break
            case (let x?, let y?): #expect(abs(x - y) <= 0.005, "\(a.ruleID): \(x) vs \(y)")
            default: Issue.record("\(a.ruleID): score \(String(describing: a.score)) vs \(String(describing: b.score))")
            }
            try #require(a.measurements.count == b.measurements.count, "\(a.ruleID)")
            for (m, n) in zip(a.measurements, b.measurements) {
                #expect(m.name == n.name)
                #expect(abs(m.value - n.value) <= 0.005, "\(a.ruleID) \(m.name): \(m.value) vs \(n.value)")
            }
        }
    }

    @Test func aRoomFarFromTheOriginIsRejected() throws {
        let room = try fixtureCatalog.room("living-rect")
        let (far, _) = shifted(room, makeLayout(roomID: room.id), by: Vec2(x: 1000.5, z: 0))
        #expect {
            try far.validated()
        } throws: { error in
            let issues = (error as? ValidationError)?.issues ?? []
            return issues.contains { $0.path.hasPrefix("/outline") && $0.problem.contains("re-center") }
        }
        let (near, _) = shifted(room, makeLayout(roomID: room.id), by: Vec2(x: 995, z: -995))
        #expect(throws: Never.self) { try near.validated() }
    }
}
