import Foundation
import Testing

@testable import AtelierCore

/// A pair of doors in one opening (decision 860): its contract, validation, sweep, rule, entry and plan.
struct DoorPairTests {
    private let square = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)]

    /// A room whose `door-1` is 1.6 m wide, from 0.5 m to 2.1 m along `wall-1`, the wall at x = 0.
    private func room(swing: DoorSwing?) -> Room {
        makeRoom(
            outline: square,
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-1", offset: 0.5, width: 1.6, sillHeight: 0,
                    height: 2.03, swing: swing)
            ])
    }

    private let frenchDoors = DoorSwing(style: .hinged, direction: .inward, leaves: .pair)

    private func issues(_ room: Room) -> [ValidationIssue] {
        do {
            _ = try room.validated()
            return []
        } catch {
            return error.issues
        }
    }

    private func schemaIssues(_ room: Room) throws -> [ValidationIssue] {
        JSONSchemaValidator.validate(
            try ContractCoding.encoder.encode(room), against: Room.jsonSchema, definitions: ContractSchemas.definitions)
    }

    // MARK: Contract

    @Test func aSingleDoorEncodesWithoutLeaves() throws {
        let swing = DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward)
        let text = String(decoding: try ContractCoding.encoder.encode(swing), as: UTF8.self)
        #expect(!text.contains("leaves"), "\(text)")
        let old = Data(#"{"direction": "inward", "hinge": "nearStart", "style": "hinged"}"#.utf8)
        let decoded = try ContractCoding.decoder.decode(DoorSwing.self, from: old)
        #expect(decoded == swing && decoded.leaves == nil && !decoded.isPair)
    }

    @Test func aPairRoundTrips() throws {
        let data = try ContractCoding.encoder.encode(frenchDoors)
        #expect(String(decoding: data, as: UTF8.self).contains(#""leaves" : "pair""#))
        let decoded = try ContractCoding.decoder.decode(DoorSwing.self, from: data)
        #expect(decoded == frenchDoors && decoded.isPair)
        let valid = try room(swing: frenchDoors).validated()
        #expect(try ContractCoding.decoder.decode(Room.self, from: ContractCoding.encoder.encode(valid)) == valid)
    }

    @Test func aRoomWithAPairIsVersionFiveAndItsAnswerLineVersionEight() throws {
        #expect(
            try room(swing: DoorSwing(style: .hinged, hinge: .nearEnd, direction: .inward)).validated()
                .schemaVersion == 1)
        #expect(try room(swing: frenchDoors).validated().schemaVersion == 5)
        let answered = try room(swing: nil).validated().answering(
            .door(openingID: "door-1", kind: .door, swing: frenchDoors))
        #expect(answered.schemaVersion == 5)
        let single = try answered.answering(
            .door(openingID: "door-1", kind: .door, swing: DoorSwing(style: .pocket)))
        #expect(single.schemaVersion == 1)

        #expect(
            HistoryEntry.schemaVersion(for: .door(openingID: "door-1", kind: .door, swing: frenchDoors))
                == HistoryEntry.doorLeavesSchemaVersion)
        #expect(
            HistoryEntry.schemaVersion(for: .door(openingID: "door-1", kind: .door, swing: DoorSwing(style: .pocket)))
                == HistoryEntry.roomAnswerSchemaVersion)
    }

    // MARK: Validation

    @Test func aHingedPairNeedsADirectionAndNoHinge() throws {
        #expect(issues(room(swing: frenchDoors)) == [])
        #expect(try schemaIssues(room(swing: frenchDoors)) == [])
        var hinged = frenchDoors
        hinged.hinge = .nearEnd
        #expect(issues(room(swing: hinged)) == [])
        #expect(try schemaIssues(room(swing: hinged)) == [])

        let undirected = DoorSwing(style: .hinged, leaves: .pair)
        #expect(issues(room(swing: undirected)).map(\.path) == ["/openings/0/swing/direction"])
        let schema = try schemaIssues(room(swing: undirected))
        #expect(schema.map(\.path) == ["/openings/0/swing/direction"], "\(schema)")
    }

    @Test func aSingleHingedDoorStillNeedsItsHinge() throws {
        let single = DoorSwing(style: .hinged, direction: .inward, leaves: .single)
        #expect(issues(room(swing: single)).map(\.path) == ["/openings/0/swing/hinge"])
        #expect(try schemaIssues(room(swing: single)).map(\.path) == ["/openings/0/swing/hinge"])
    }

    @Test(arguments: [DoorSwing.Style.sliding, .pocket, .bifold])
    func otherPairsValidate(_ style: DoorSwing.Style) throws {
        let pair = DoorSwing(style: style, leaves: .pair)
        let valid = try room(swing: pair).validated()
        #expect(try schemaIssues(valid) == [])
        #expect(valid.openings[0].swingSectors(in: valid) == [])
    }

    @Test func anAnswerGivesAPairWithoutAHinge() throws {
        let answered = try room(swing: nil).answering(
            .door(openingID: "door-1", kind: .closetDoor, swing: frenchDoors))
        #expect(answered.openings[0].swing == frenchDoors && answered.openings[0].kind == .closetDoor)
        #expect(!answered.annotationGaps.contains(.doorWithoutSwing(openingID: "door-1")))
        #expect(throws: RoomAnswerError.self) {
            try room(swing: nil).answering(
                .door(openingID: "door-1", kind: .door, swing: DoorSwing(style: .hinged, leaves: .pair)))
        }
    }

    // MARK: Sweep and rules

    @Test func aHingedPairSweepsTwoHalfWidthSectorsOneFromEachEnd() throws {
        let valid = try room(swing: frenchDoors).validated()
        let door = valid.openings[0]
        let span = try #require(door.segment(in: valid))
        let sectors = try #require(door.swingSectors(in: valid))
        #expect(sectors.count == 2)
        #expect(sectors.allSatisfy { abs($0.radius - 0.8) < 1e-9 })
        #expect(Set(sectors.map { [$0.center.x, $0.center.z] }) == [[span.a.x, span.a.z], [span.b.x, span.b.z]])

        let outward = try room(swing: DoorSwing(style: .hinged, direction: .outward, leaves: .pair)).validated()
        #expect(outward.openings[0].swingSectors(in: outward) == [])
    }

    private func swingFindings(_ swing: DoorSwing, item: PlacedItem) throws -> [RuleFinding] {
        let valid = try room(swing: swing).validated()
        let report = RuleCatalog.standard.evaluate(room: valid, layout: makeLayout(items: [item]))
        return report.findings.filter { $0.ruleID == "doorSwingClear" }
    }

    @Test func anItemInOneLeafsSweepFails() throws {
        let chair = makeItem(id: "stool-1", kind: .ottoman, width: 0.3, depth: 0.3, position: Vec2(x: 0.4, z: 0.8))
        let findings = try swingFindings(frenchDoors, item: chair)
        #expect(findings.count == 1)
        #expect(findings.first?.status == .fail && findings.first?.itemIDs == ["stool-1"])
        #expect(findings.first?.openingIDs == ["door-1"])
    }

    @Test func anItemBeyondBothLeavesPassesWhereASingleLeafWouldFail() throws {
        // Centered on the doorway, more than half its width from both hinges.
        let stool = makeItem(id: "stool-1", kind: .ottoman, width: 0.3, depth: 0.3, position: Vec2(x: 1.0, z: 1.3))
        let pair = try swingFindings(frenchDoors, item: stool)
        #expect(pair.count == 1 && pair.first?.status == .pass)
        let single = try swingFindings(DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward), item: stool)
        #expect(single.count == 1 && single.first?.status == .fail)
    }

    @Test func aPairIsOneEntry() throws {
        let valid = try room(swing: frenchDoors).validated()
        let context = RuleContext(room: valid, layout: makeLayout())
        #expect(context.prepared.entries.map(\.id) == ["door-1"])
        #expect(context.prepared.swingSectors["door-1"]?.count == 2)
    }

    // MARK: Plan

    @Test func aHingedPairIsDrawnAsTwoLeavesAndTwoArcsUnderOneLabel() throws {
        let valid = try room(swing: frenchDoors).validated()
        for look in [PlanOptions.Look.classic, .blueprint] {
            var options = PlanOptions()
            options.look = look
            let scene = PlanSceneBuilder.build(room: valid, layout: nil, report: nil, options: options)
            let door = scene.elements.filter { $0.subject == "door-1" }
            let arcs = door.compactMap { element -> Double? in
                guard element.style == .doorSwing, case .arc(_, let radius, _, _) = element.shape else { return nil }
                return radius
            }
            #expect(arcs.count == 2, "\(look)")
            #expect(arcs.allSatisfy { abs($0 - 0.8 * options.pixelsPerMeter) < 1e-9 }, "\(look)")
            let texts = scene.elements.compactMap { element -> String? in
                let lines: [String]
                switch element.shape {
                case .text(let text, _, _, _, _), .verticalText(let text, _, _, _, _): lines = text
                default: return nil
                }
                let text = lines.joined(separator: " ")
                return text.contains("door-1") ? text : nil
            }
            #expect(texts.count == 1, "\(look): \(texts)")
        }
    }
}
