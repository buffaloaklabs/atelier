import Foundation
import Testing

@testable import AtelierCore

/// `groupOpensToEntry`: a seating group opens toward its entry rather than turning seat backs to it.
struct GroupOpensToEntryRuleTests {
    static let rule = GroupOpensToEntryRule()

    static func share(_ finding: RuleFinding) throws -> Double {
        try #require(finding.measurements.first { $0.key == "closedShare" }).value
    }

    /// A seat 1.0 m wide and 0.6 m deep centered at `center`, turned to `yaw`.
    static func seat(_ id: String, at center: Vec2, yaw: Double) -> PlacedItem {
        makeItem(
            id: id, kind: .armchair, size: ItemSize(width: 1.0, depth: 0.6, height: 0.85), position: center,
            yawDegrees: yaw)
    }

    @Test func aChairWithItsBackToTheDoorClosesTheGroup() throws {
        let report = try fixtureReport("living-rect", "armchair-back-to-door")
        #expect(report.isValid, "\(report.failingHardRules)")
        let finding = try #require(report.findings("groupOpensToEntry").first)
        #expect(finding.openingIDs == ["door-1"] && finding.itemIDs == ["armchair-1", "sofa-1"])
        #expect(isClose(try Self.share(finding), 0.64, within: 0.005))
        #expect(finding.score == 0 && finding.status == .fail)
        #expect(finding.overlays.count == 2)
        #expect(
            finding.message.hasPrefix("Seen from door-1, seat backs close 0.64 (ideal at most 0.00) of zone 'media'"))
    }

    @Test func theGoodLivingRoomIsOpenToItsDoor() throws {
        let finding = try #require(try fixtureReport("living-rect", "good").findings("groupOpensToEntry").first)
        #expect(try Self.share(finding) == 0 && finding.score == 1 && finding.overlays.isEmpty)
        #expect(finding.message == "Zone 'media' is open toward door-1: no seat's back closes it.")
    }

    /// The L-shaped room's main door faces its fireplace across the room, and its sofa faces the hearth with its back to
    /// the door: the back is exempt while the sofa faces the hearth within 15°, counted in part up to 30° and in full
    /// beyond (fix round 1 of Task 6b).
    @Test func aSofaFacingTheHearthIsExemptByARamp() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        let good = try fixtureCatalog.layout(room: "living-l-shaped", variant: "good")
        let finding = try #require(try fixtureReport("living-l-shaped", "good").findings("groupOpensToEntry").first)
        #expect(try Self.share(finding) == 0 && finding.score == 1, "\(finding.message)")
        let seats = try ["sofa-1", "armchair-1", "armchair-2"].map { try #require(good.item($0)) }
        let center = seats.reduce(Vec2(x: 0, z: 0)) { $0 + $1.position } * (1.0 / 3)
        let entry = try #require(room.opening("door-1")?.interiorPoint(in: room))
        let hearth = Vec2(x: 3.0, z: 4.5)
        func shares(sofaYaw: Double) -> (exempt: Double, full: Double, weight: Double) {
            var turned = seats
            turned[0].yawDegrees = sofaYaw
            let weight = GroupOpensToEntryRule.counted(turned[0], facing: hearth, .standard)
            let exempt = GroupOpensToEntryRule.closedShare(of: turned, from: entry, toward: center) { seat in
                seat.id == "sofa-1" ? weight : 1
            }
            let full = GroupOpensToEntryRule.closedShare(of: turned, from: entry, toward: center)
            return (exempt.share, full.share, weight)
        }
        let square = shares(sofaYaw: 0)
        #expect(square.weight == 0 && square.exempt == 0 && square.full == 1)
        // Turned 20° about its center the sofa faces the hearth 26° off: (26 − 15) / 15 of its back counts.
        let twenty = shares(sofaYaw: 20)
        #expect(isClose(twenty.weight, 0.725, within: 0.005), "\(twenty.weight)")
        #expect(isClose(twenty.exempt, twenty.weight * twenty.full, within: 1e-6), "\(twenty)")
        // Turned 35° it is counted in full.
        let thirtyFive = shares(sofaYaw: 35)
        #expect(thirtyFive.weight == 1 && thirtyFive.exempt == thirtyFive.full && thirtyFive.full > 0.5)
    }

    /// An armchair of the same group turned to face the wall behind it, its back to the door, is still counted: it does
    /// not face the hearth.
    @Test func anArmchairWithItsBackToTheDoorStillCounts() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        var layout = try fixtureCatalog.layout(room: "living-l-shaped", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[index].yawDegrees = 0
        let report = RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room))
        let finding = try #require(report.findings("groupOpensToEntry").first)
        let score = try #require(finding.score)
        #expect(try Self.share(finding) > 0 && score < 1, "\(finding.message)")
        #expect(finding.message.contains("Armchair") && !finding.message.contains("Three-seat sofa"))
    }

    /// Two seats side by side, the left one with its back to the point, the right one facing it: by symmetry the back
    /// closes exactly half the group, the acceptable limit.
    @Test func halfTheGroupClosedScoresZero() {
        let left = Self.seat("seat-a", at: Vec2(x: -0.5, z: 2), yaw: 0)
        let right = Self.seat("seat-b", at: Vec2(x: 0.5, z: 2), yaw: 180)
        let reading = GroupOpensToEntryRule.closedShare(
            of: [left, right], from: Vec2(x: 0, z: 0), toward: Vec2(x: 0, z: 2))
        #expect(isClose(reading.share, 0.5, within: 1e-9))
        #expect(reading.backs.map(\.seat.id) == ["seat-a"])
        let both = GroupOpensToEntryRule.closedShare(
            of: [left, Self.seat("seat-b", at: Vec2(x: 0.5, z: 2), yaw: 0)], from: Vec2(x: 0, z: 0),
            toward: Vec2(x: 0, z: 2))
        #expect(isClose(both.share, 1, within: 1e-9))
        #expect(SoftScore.score(0.25, ideal: 0...0, acceptable: 0...0.5) == 0.5)
    }

    /// A back whose line runs through the entry is seen end on and closes nothing, so turning a seat past it makes no
    /// step; the order of the seats does not matter.
    @Test func aBackSeenEndOnClosesNothingAndOrderDoesNotMatter() {
        let point = Vec2(x: 0, z: 0)
        let toward = Vec2(x: 0.4, z: 2.5)
        let facing = Self.seat("seat-b", at: Vec2(x: 0.5, z: 2), yaw: 180)
        // Facing +x with its back edge on the line x = 0, which runs through the entry.
        let endOn = Self.seat("seat-a", at: Vec2(x: 0.3, z: 3.5), yaw: 90)
        #expect(GroupOpensToEntryRule.closedShare(of: [endOn, facing], from: point, toward: toward).share == 0)
        let turned = Self.seat("seat-a", at: Vec2(x: 0.3, z: 3.5), yaw: 89)
        let slightly = GroupOpensToEntryRule.closedShare(of: [turned, facing], from: point, toward: toward)
        #expect(slightly.share > 0 && slightly.share < 0.02, "\(slightly.share)")
        let reversed = GroupOpensToEntryRule.closedShare(of: [facing, turned], from: point, toward: toward)
        #expect(reversed.share == slightly.share)
    }

    /// The finding, not only its share, does not depend on the order of the layout's items.
    @Test func theFindingDoesNotDependOnItemOrder() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "armchair-back-to-door")
        let forward = try #require(
            RuleCatalog.standard.evaluate(room: room, layout: layout).findings("groupOpensToEntry").first)
        layout.items.reverse()
        let reversed = try #require(
            RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room))
                .findings("groupOpensToEntry").first)
        #expect(forward == reversed)
    }

    @Test func theEntryIsTheMainEntryElseTheNearest() throws {
        let room = try fixtureCatalog.room("living-dining-open")
        let entries = room.openings.filter { $0.kind != .window }.compactMap { opening in
            opening.interiorPoint(in: room).map { (opening, $0) }
        }
        let center = Vec2(x: 1.0, z: 2.0)
        #expect(GroupOpensToEntryRule.entry(for: center, among: entries, mainEntryID: "door-1").0.id == "door-1")
        #expect(GroupOpensToEntryRule.entry(for: center, among: entries, mainEntryID: nil).0.id == "passage-1")
        #expect(
            GroupOpensToEntryRule.entry(for: center, among: entries.reversed(), mainEntryID: nil).0.id == "passage-1")
    }

    @Test func aZoneWithOneSeatIsNotJudged() throws {
        let findings = try fixtureReport("office-small", "good").findings("groupOpensToEntry")
        #expect(findings.map(\.status) == [.notApplicable])
    }

    @Test func noOverlaysAreBuiltWithoutDetail() throws {
        let prepared = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "armchair-back-to-door")
        let context = RuleContext(prepared: prepared, layout: layout, buildsDetail: false)
        #expect(Self.rule.evaluate(context).allSatisfy { $0.overlays.isEmpty })
    }

    @Test func thresholdsAndConstantsAreDeclared() {
        let c = RuleConstants.standard
        #expect(c.groupClosedShareIdeal == 0...0 && c.groupClosedShareAcceptable == 0...0.5)
        let thresholds = Self.rule.thresholds(c)
        #expect(thresholds.map(\.key) == ["closedShare"])
        #expect(
            Set(Self.rule.constantsRead) == [
                "groupClosedShareIdeal", "groupClosedShareAcceptable", "seatingFacingAngleIdeal",
                "seatingFacingAngleAcceptable", "walkableSillMaximum",
            ])
        #expect(Self.rule.severity == .soft(weight: 1))
        let ids = RuleCatalog.standard.rules.map(\.id)
        #expect(ids.firstIndex(of: "groupOpensToEntry") == ids.firstIndex(of: "routeAvoidsSeating").map { $0 + 1 })
    }
}
