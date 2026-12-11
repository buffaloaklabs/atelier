import Foundation
import Testing

@testable import AtelierCore

/// A door or passage set above `walkableSillMaximum` is a pass-through: no entry, no approach to keep clear, no main
/// entry, and drawn over a low wall (decision 631). The room is made up: `living-rect` with a passage added on its
/// bare wall-2 (z = 4.88, x from 0 to 4.27), 0.4 to 1.88 m along it.
struct PassThroughTests {
    private func room(passageSill sill: Double) throws -> Room {
        var room = try fixtureCatalog.room("living-rect")
        room.openings.append(
            Opening(
                id: "passage-1", kind: .passage, wallID: "wall-2", offset: 0.4, width: 1.48, sillHeight: sill,
                height: sill > 0 ? 1.281 : 2.03))
        room.mainEntryID = nil
        return try room.validated()
    }

    /// An armchair standing 0.4 m in front of passage-1.
    private var armchair: PlacedItem {
        makeItem(
            id: "armchair-1", kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.85),
            position: Vec2(x: 1.1, z: 4.4), yawDegrees: 180)
    }

    @Test func theCutoffIsOneStairStep() {
        let opening = Opening(
            id: "passage-1", kind: .passage, wallID: "wall-1", offset: 0, width: 1, sillHeight: 0.197, height: 2)
        #expect(opening.isWayIn() && opening.isWalkable())
        var raised = opening
        raised.sillHeight = 0.871
        #expect(!raised.isWayIn() && !raised.isWalkable())
        var door = raised
        door.kind = .door
        #expect(!door.isWayIn())
        var closet = opening
        closet.kind = .closetDoor
        #expect(closet.isWalkable() && !closet.isWayIn())
        var window = opening
        window.kind = .window
        window.sillHeight = 0
        #expect(!window.isWalkable() && !window.isWayIn())
        #expect(RuleConstants.standard.walkableSillMaximum == 0.197)
    }

    @Test func aPassThroughIsNoEntry() throws {
        let raised = RuleContext(room: try room(passageSill: 0.871), layout: makeLayout(roomID: "living-rect"))
        #expect(raised.entries.map(\.id) == ["door-1"])
        #expect(raised.prepared.approachAreas["passage-1"] == nil)
        let floor = RuleContext(room: try room(passageSill: 0), layout: makeLayout(roomID: "living-rect"))
        #expect(floor.entries.map(\.id) == ["door-1", "passage-1"])
        #expect(floor.prepared.approachAreas["passage-1"] != nil)
    }

    @Test func noDoorwayRuleReadsAPassThrough() throws {
        let layout = makeLayout(items: [armchair], roomID: "living-rect")
        let raised = RuleCatalog.standard.evaluate(room: try room(passageSill: 0.871), layout: layout)
        for rule: RuleID in ["doorApproachClear", "doorClearDepth", "doorwayUncrowded"] {
            #expect(!raised.findings(rule).contains { $0.openingIDs.contains("passage-1") }, "\(rule)")
        }
        let floor = RuleCatalog.standard.evaluate(room: try room(passageSill: 0), layout: layout)
        #expect(floor.failures("doorApproachClear").map(\.openingIDs) == [["passage-1"]])
    }

    @Test func aPassThroughIsNoMainEntryCandidate() throws {
        let raised = try room(passageSill: 0.871)
        #expect(!raised.annotationGaps.contains { if case .mainEntryUnchosen = $0 { true } else { false } })
        #expect(throws: RoomAnswerError.wrongKind(id: "passage-1", kind: "pass-through")) {
            try raised.answering(.mainEntry(openingID: "passage-1"))
        }
        let floor = try room(passageSill: 0)
        #expect(floor.annotationGaps.contains(.mainEntryUnchosen(candidateIDs: ["door-1", "passage-1"])))
        #expect(try floor.answering(.mainEntry(openingID: "passage-1")).mainEntryID == "passage-1")
    }

    @Test func aRoomWhoseOnlyOpeningIsAPassThroughHasNoWayIn() throws {
        var raised = try room(passageSill: 0.871)
        raised.openings.removeAll { $0.id == "door-1" }
        #expect(raised.annotationGaps.contains(.noDoorOrPassage))
    }

    @Test func aPassThroughIsDrawnOverALowWall() throws {
        for look in [PlanOptions.Look.classic, .blueprint] {
            var options = PlanOptions()
            options.look = look
            let raised = PlanSceneBuilder.build(
                room: try room(passageSill: 0.871), layout: nil, report: nil, options: options)
            let floor = PlanSceneBuilder.build(
                room: try room(passageSill: 0), layout: nil, report: nil, options: options)
            func lines(_ scene: PlanScene) -> Int {
                scene.elements.filter { $0.subject == "passage-1" && $0.style == .opening }.count
            }
            // Two jambs, and for the pass-through the low wall's two faces.
            #expect(lines(floor) == 2, "\(look)")
            #expect(lines(raised) == 4, "\(look)")
            let text = raised.elements.compactMap { element -> String? in
                guard element.subject == "passage-1", case .text(let lines, _, _, _, _) = element.shape else {
                    return nil
                }
                return lines.joined(separator: " ")
            }
            #expect(text.contains { $0.contains("PASS-THROUGH passage-1") }, "\(look): \(text)")
        }
    }
}
