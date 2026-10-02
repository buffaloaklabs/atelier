import Foundation
import Testing

@testable import AtelierCore

/// `seatFacesRoom`: a lounge seat looks into the room, not at a near wall or into a corner, unless it faces its zone's
/// focal point.
struct SeatFacesRoomRuleTests {
    static let rule = SeatFacesRoomRule()

    static func value(_ finding: RuleFinding, _ key: String) throws -> Double {
        try #require(finding.measurements.first { $0.key == key }).value
    }

    /// An armchair 0.85 m square in `room` at `position`, turned to `yaw`, judged alone (with `zones`).
    static func chair(
        in room: String, at position: Vec2, yaw: Double, zoneID: String? = nil, zones: [Zone] = []
    ) throws -> RuleFinding {
        let room = try fixtureCatalog.room(room)
        let chair = makeItem(
            id: "armchair-1", kind: .armchair, size: ItemSize(width: 0.85, depth: 0.85, height: 0.85),
            position: position, yawDegrees: yaw, zoneID: zoneID)
        let layout = makeLayout(items: [chair], zones: zones, roomID: room.id)
        return try #require(rule.evaluate(RuleContext(room: room, layout: layout)).first)
    }

    @Test func aReadingChairFacingTheWallFails() throws {
        let report = try fixtureReport("living-rect", "reading-chair-facing-wall")
        #expect(report.isValid, "\(report.failingHardRules)")
        let finding = try #require(report.findings("seatFacesRoom").first { $0.itemIDs == ["reading-chair-1"] })
        #expect(isClose(try Self.value(finding, "wallAhead"), 0.7, within: 1e-4))
        #expect(isClose(try Self.value(finding, "centerBehind"), 2.135 - 1.1, within: 1e-3))
        #expect(finding.score == 0 && finding.status == .fail)
        #expect(finding.overlays.count == 2)
        #expect(
            finding.message
                == "Reading chair has 2′ 3½″ (ideal at least 3′ 11″) to the wall ahead, with the room's center "
                + "3′ 4½″ (ideal at most 0′ 0″) behind it.")
        // `frontIsOpen` still passes it: only this rule sees the wall.
        let front = try #require(report.findings("frontIsOpen").first { $0.itemIDs == ["reading-chair-1"] })
        #expect(front.score == 1)
    }

    /// The center reading: a chair in the middle of `living-rect` (centroid z 2.44) facing -z, with the room's center
    /// `behind` behind its center.
    @Test(arguments: [(0.0, 1.0), (0.5, 0.5), (1.0, 0.0)])
    func theRoomsCenterBehindIsScoredBetweenItsBounds(behind: Double, score: Double) throws {
        let finding = try Self.chair(in: "living-rect", at: Vec2(x: 2.135, z: 2.44 - behind), yaw: 180)
        #expect(isClose(try Self.value(finding, "centerBehind"), behind, within: 1e-3))
        #expect(isClose(try #require(finding.score), score, within: 1e-3), "\(finding.message)")
    }

    /// The wall reading: a chair facing `living-dining-open`'s column, a floor-blocking feature, with the room's center
    /// still ahead of it.
    @Test(arguments: [(1.2, 1.0), (0.9, 0.5), (0.6, 0.0)])
    func theWallAheadIsScoredBetweenItsBounds(gap: Double, score: Double) throws {
        let finding = try Self.chair(in: "living-dining-open", at: Vec2(x: 4.0 - gap - 0.425, z: 1.8), yaw: 90)
        #expect(isClose(try Self.value(finding, "wallAhead"), gap, within: 1e-3))
        #expect(try Self.value(finding, "centerBehind") == 0)
        #expect(isClose(try #require(finding.score), score, within: 1e-3), "\(finding.message)")
    }

    /// A chair 0.7 m from wall-4 facing it scores 0, unless its zone's focal point is on that wall straight ahead; a
    /// focal point 20° off is between.
    @Test func facingTheZonesFocalPointExemptsTheWallThatHoldsIt() throws {
        let position = Vec2(x: 2.135, z: 0.7 + 0.425)
        let alone = try Self.chair(in: "living-rect", at: position, yaw: 180)
        #expect(alone.score == 0)
        // wall-4 runs from (4.27, 0) toward the origin, so the point straight ahead is 4.27 − 2.135 along it.
        let ahead = Zone(id: "media", purpose: .media, focalPoint: .wallPoint(wallID: "wall-4", offset: 4.27 - 2.135))
        let facing = try Self.chair(in: "living-rect", at: position, yaw: 180, zoneID: "media", zones: [ahead])
        #expect(facing.score == 1, "\(facing.message)")
        #expect(facing.message.hasSuffix("which counts instead."), "\(facing.message)")
        let aside = 0.7 * tan(22.5 * .pi / 180)
        let off = Zone(
            id: "media", purpose: .media, focalPoint: .wallPoint(wallID: "wall-4", offset: 4.27 - 2.135 - aside))
        let turned = try Self.chair(in: "living-rect", at: position, yaw: 180, zoneID: "media", zones: [off])
        #expect(isClose(try #require(turned.score), 0.5, within: 1e-3), "\(turned.message)")
    }

    /// Fix round 1 of Task 6b: a seat standing on the room's center reads 0 behind whichever way it turns.
    @Test(arguments: [0.0, 45, 90, 135, 180, 225, 270, 315])
    func aSeatOnTheRoomsCenterIsNotMarkedDown(yaw: Double) throws {
        let finding = try Self.chair(in: "living-rect", at: Vec2(x: 2.135, z: 2.44), yaw: yaw)
        #expect(try Self.value(finding, "centerBehind") < 1e-9)
        #expect(finding.score == 1, "\(finding.message)")
    }

    @Test func benchesAndDiningChairsAreNotJudged() throws {
        let room = try fixtureCatalog.room("living-rect")
        let bench = makeItem(
            id: "bench-1", kind: .bench, size: ItemSize(width: 1.2, depth: 0.4, height: 0.45),
            position: Vec2(x: 2.0, z: 0.5), yawDegrees: 180)
        let findings = Self.rule.evaluate(RuleContext(room: room, layout: makeLayout(items: [bench], roomID: room.id)))
        #expect(findings.map(\.status) == [.notApplicable])
    }

    @Test func everyGoodLayoutsSeatsFaceTheRoom() throws {
        for room in fixtureCatalog.rooms() {
            let report = try fixtureReport(room, "good")
            #expect(report.score("seatFacesRoom") ?? 1 == 1, "\(room)")
        }
    }

    @Test func noOverlaysAreBuiltWithoutDetail() throws {
        let prepared = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "reading-chair-facing-wall")
        let context = RuleContext(prepared: prepared, layout: layout, buildsDetail: false)
        #expect(Self.rule.evaluate(context).allSatisfy { $0.overlays.isEmpty })
    }

    @Test func thresholdsAndConstantsAreDeclared() {
        let c = RuleConstants.standard
        #expect(c.seatWallAheadIdeal == 1.2...Double.infinity && c.seatWallAheadAcceptable == 0.6...Double.infinity)
        #expect(c.seatCenterBehindIdeal == 0...0 && c.seatCenterBehindAcceptable == 0...1.0)
        #expect(Self.rule.thresholds(c).map(\.key) == ["wallAhead", "centerBehind", "focalAngle"])
        #expect(Self.rule.severity == .soft(weight: 1))
        let ids = RuleCatalog.standard.rules.map(\.id)
        #expect(ids.firstIndex(of: "seatFacesRoom") == ids.firstIndex(of: "seatingFacesFocal").map { $0 + 1 })
    }
}
