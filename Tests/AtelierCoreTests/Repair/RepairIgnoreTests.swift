import Foundation
import Testing

@testable import AtelierCore

/// Repair of a layout with ignored findings: it leaves them alone, never makes one worse and keeps the ignores
/// (decision 1409).
struct RepairIgnoreTests {
    /// `layout` with its side table, and the lamp on it, moved 0.15 m into the sofa's end, which they overlap by 0.10 m.
    static func overlappingTheSofa(_ layout: Layout) throws -> Layout {
        var layout = layout
        for id in ["side-table-1", "table-lamp-1"] {
            let index = try #require(layout.items.firstIndex { $0.id == id })
            layout.items[index].position.x -= 0.15
        }
        return layout
    }

    @Test func repairLeavesAnIgnoredFailureAlone() throws {
        let (room, layout, _) = try IgnoredReportTests.ignoredSwing()
        let result = LayoutRepairer.repair(layout, in: room)
        let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
        #expect(repaired.items == layout.items)
        #expect(result.totalDisplacement == 0)
        #expect(LayoutRepairerTests.moved(result).isEmpty)
        // Without the ignore, the same repair moves the chair.
        let plain = LayoutRepairer.repair(layout.withoutIgnoredFindings(), in: room)
        #expect(LayoutRepairerTests.moved(plain) == ["armchair-1"])
    }

    @Test func repairFixesTheOtherFailureAndNotTheIgnoredOne() throws {
        let (room, ignored, ignore) = try IgnoredReportTests.ignoredSwing()
        let layout = try Self.overlappingTheSofa(ignored)
        let before = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        #expect(before.failingHardRules == ["noOverlap"])
        let result = LayoutRepairer.repair(layout, in: room)
        let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
        #expect(repaired.item("armchair-1") == layout.item("armchair-1"))
        #expect(result.totalDisplacement > 0)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: repaired)
        #expect(report.isValid)
        #expect(report.finding(ignore.identity)?.status == .ignored)
    }

    @Test func repairKeepsTheIgnores() throws {
        let (room, ignored, _) = try IgnoredReportTests.ignoredSwing()
        for layout in [ignored, try Self.overlappingTheSofa(ignored)] {
            let repaired = try #require(LayoutRepairer.repair(layout, in: room).layout)
            #expect(repaired.ignoredFindings == layout.ignoredFindings)
        }
    }

    @Test func repairNeverWorsensAnIgnoredFinding() throws {
        let (room, ignored, ignore) = try IgnoredReportTests.ignoredSwing()
        for layout in [ignored, try Self.overlappingTheSofa(ignored)] {
            let repaired = try #require(LayoutRepairer.repair(layout, in: room).layout)
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: repaired)
            #expect(report.ignores?.map(\.identity) == [ignore.identity])
            #expect(report.ignores?.allSatisfy { $0.outcome == .ignored } == true)
        }
    }

    /// `living-rect` with a sofa and an armchair facing it, their centers `distance` apart, and their marked-down
    /// `conversationDistance` finding ignored as it was at `accepted`. Little else scores in so bare a room, so the
    /// finding scores above the layout's average, and a worse one, scored again, raises the soft score. With
    /// `tableOverlap`, a side table, locked unless `tableIsFree`, stands that far into the chair's front corner.
    static func ignoredDistance(
        _ distance: Double, accepted: Double = 2.12, tableOverlap: Double? = nil, tableIsFree: Bool = false,
        constants: RuleConstants = .standard
    ) throws -> (room: PreparedRoom, layout: Layout, ignore: IgnoredFinding) {
        typealias R = RepairFixtures
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"), constants: constants)
        func seats(_ distance: Double) -> Layout {
            R.layout(
                room.room,
                [
                    R.item(
                        "sofa-1", .sofa, width: 2.2, depth: 0.95, height: 0.85, x: 1.8, z: 4.405, yaw: 180,
                        zoneID: "seating"),
                    R.item(
                        "armchair-1", .armchair, width: 0.85, depth: 0.85, height: 0.85, x: 1.8, z: 4.405 - distance,
                        zoneID: "seating"),
                ], zones: [Zone(id: "seating", purpose: .conversation)])
        }
        let ignore = try IgnoredReportTests.ignore("conversationDistance", in: room, seats(accepted))
        var layout = seats(distance)
        layout.ignoredFindings = [ignore]
        if let tableOverlap {
            let front = 4.405 - distance + 0.425
            layout.items.append(
                R.item(
                    "side-table-1", .sideTable, width: 0.45, depth: 0.45, height: 0.55, x: 1.225,
                    z: front - tableOverlap + 0.225, locked: !tableIsFree))
        }
        return (room, layout, ignore)
    }

    /// The nearest move that clears the table backs the chair 0.03 m away from the sofa, which makes the ignored
    /// distance worse and still raises the soft score. It is refused, and with the table locked no other move clears it.
    @Test func aMoveThatMakesAnIgnoredSoftFindingWorseIsRefused() throws {
        let (room, layout, ignore) = try Self.ignoredDistance(2.12, tableOverlap: 0.03)
        let before = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        #expect(before.failingHardRules == ["noOverlap"])
        #expect(before.finding(ignore.identity)?.status == .ignored)

        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        var backed = layout
        backed.items[index].position.z -= 0.03
        let worse = RuleCatalog.standard.evaluate(prepared: room, layout: backed)
        #expect(worse.isValid)
        #expect(worse.ignores?.map(\.outcome) == [.worse])
        #expect(worse.softScore > before.softScore)
        let session = RepairSession(layout: layout, prepared: room, options: .standard, budgets: .standard, probe: nil)
        let failures = RepairFailure.all(in: before)
        let candidate = RepairCandidate(
            items: [(index, backed.items[index])], itemsMoved: 1, displacement: 0.03, rotation: 0, order: [index],
            reasons: [:])
        let outcome = session.judge(for: try #require(failures.first), counts: RepairFailure.counts(failures))(
            candidate, screen: false)
        guard case .worsensIgnored(let finding) = outcome else {
            Issue.record("The chair backed away was not refused for the ignored distance: \(outcome)")
            return
        }
        #expect(
            finding
                == "conversationDistance (armchair-1, sofa-1) worse (it was 6′ 11½″ and is now 7′ ½″)")

        let rejected = LayoutRepairer.repair(layout, in: room)
        #expect(rejected.layout == nil)
        let rejection = try #require(rejected.rejection)
        #expect(rejection.reason == .zeroedSoftFinding)
        #expect(
            rejection.message.contains(
                "makes the ignored \(finding); repair never makes an ignored finding worse, and no other move clears"),
            "\(rejection.message)")
        // A table free to move is moved in the chair's place.
        let (_, free, _) = try Self.ignoredDistance(2.12, tableOverlap: 0.03, tableIsFree: true)
        let result = LayoutRepairer.repair(free, in: room)
        #expect(LayoutRepairerTests.moved(result) == ["side-table-1"], "\(result.rejection?.message ?? "")")
        #expect(result.report.isValid)
        #expect(result.report.finding(ignore.identity)?.status == .ignored)
        // Without the ignore, the nearest move is the one taken.
        let plain = try #require(LayoutRepairer.repair(layout.withoutIgnoredFindings(), in: room).layout)
        let chair = try #require(plain.item("armchair-1"))
        #expect(chair.position.distance(to: backed.items[index].position) < 1e-6)
    }

    /// Backing 0.02 m stays inside the ignore's tolerance, so the move is taken, and the ignored finding, out of the
    /// score, is no loss.
    @Test func anIgnoredFindingIsNoSoftLoss() throws {
        let (room, layout, ignore) = try Self.ignoredDistance(2.12, tableOverlap: 0.015)
        func losses(_ layout: Layout) throws -> [RuleID] {
            let result = LayoutRepairer.repair(layout, in: room)
            let chair = try #require(result.layout?.item("armchair-1"), "\(result.rejection?.message ?? "")")
            #expect(chair.position.distance(to: Vec2(x: 1.8, z: 4.405 - 2.14)) < 1e-6)
            return result.softLosses.map(\.ruleID)
        }
        #expect(try losses(layout.withoutIgnoredFindings()).contains(ignore.identity.ruleID))
        #expect(try !losses(layout).contains(ignore.identity.ruleID))
    }

    /// A coffee table 0.508 m from its sofa scores just above 0 for its gap, which the owner ignores. A 12 mm move
    /// that takes it off the locked table in front of it leaves the gap at 0.520 m: a score of 0, and a finding still
    /// inside the ignore's tolerance, so the move is taken (decision 1661). Without the ignore it is refused. The gap is
    /// at its far limit, since at the near one the sofa cannot be reached, which is a hard failure of its own.
    @Test func anIgnoredFindingMayDriftToZeroWithinItsTolerance() throws {
        typealias R = RepairFixtures
        let room = try R.prepared("living-rect")
        let layout = R.layout(
            room.room,
            [
                R.item(
                    "sofa-1", .sofa, width: 2.2, depth: 0.95, height: 0.85, x: 1.8, z: 4.405, yaw: 180, locked: true,
                    zoneID: "seating"),
                R.item(
                    "coffee-table-1", .coffeeTable, width: 1.1, depth: 0.6, height: 0.42, x: 1.8, z: 3.122,
                    zoneID: "seating"),
                R.item(
                    "side-table-1", .sideTable, width: 0.3, depth: 0.3, height: 0.55, x: 2.25, z: 3.552, locked: true,
                    zoneID: "seating"),
            ], zones: [Zone(id: "seating", purpose: .conversation)])
        let ignore = try IgnoredReportTests.ignore("coffeeTableGap", in: room, layout)
        var ignored = layout
        ignored.ignoredFindings = [ignore]
        let index = try #require(layout.items.firstIndex { $0.id == "coffee-table-1" })

        func judged(_ layout: Layout) throws -> RepairSession.Outcome {
            let session = RepairSession(
                layout: layout, prepared: room, options: RepairOptions(softScoreFloor: 0), budgets: .standard,
                probe: nil)
            let failures = RepairFailure.all(in: RuleCatalog.standard.evaluate(prepared: room, layout: layout))
            #expect(failures.count == 1, "\(failures)")
            var table = layout.items[index]
            table.position.z -= 0.012
            let candidate = RepairCandidate(
                items: [(index, table)], itemsMoved: 1, displacement: 0.012, rotation: 0, order: [index], reasons: [:])
            return session.judge(for: try #require(failures.first), counts: RepairFailure.counts(failures))(
                candidate, screen: false)
        }
        let drifted = try judged(ignored)
        guard case .accepted = drifted else {
            Issue.record("The drift inside the tolerance was refused: \(drifted)")
            return
        }
        let plain = try judged(layout)
        guard case .zeroes = plain else {
            Issue.record("Without the ignore, the move to 0 was not refused: \(plain)")
            return
        }
    }

    /// Squaring a sofa turned 4° toward a television off to its side turns it farther from the screen. With that
    /// finding ignored the sofa keeps its turn. No floor, so nothing else refuses the snap.
    @Test func aSnapThatMakesAnIgnoredSoftFindingWorseIsNotMade() throws {
        typealias R = RepairFixtures
        let room = try R.prepared("living-rect")
        var layout = R.layout(
            room.room,
            [
                R.item(
                    "sofa-1", .sofa, width: 2.2, depth: 0.95, height: 0.85, x: 2.2, z: 3.0, yaw: 184, zoneID: "media"),
                R.item(
                    "tv-stand-1", .tvStand, width: 1.4, depth: 0.45, height: 0.55, x: 1.3, z: 0.225, zoneID: "media"),
                PlacedItem(
                    id: "tv-1", kind: .tv, name: "tv-1", size: ItemSize(width: 1.2, depth: 0.08, height: 0.7),
                    position: Vec2(x: 1.3, z: 0.25), yawDegrees: 0, elevation: 0.55, mount: .surface, locked: false,
                    placedBy: .designer, zoneID: "media"),
            ], zones: [Zone(id: "media", purpose: .media, focalPoint: .item(id: "tv-1"))])
        let options = RepairOptions(softScoreFloor: 0)
        #expect(LayoutRepairer.repair(layout, in: room, options: options).layout?.item("sofa-1")?.yawDegrees == 180)

        let ignore = try IgnoredReportTests.ignore("seatingFacesFocal", in: room, layout)
        layout.ignoredFindings = [ignore]
        let result = LayoutRepairer.repair(layout, in: room, options: options)
        #expect(result.layout?.item("sofa-1")?.yawDegrees == 184, "\(result.rejection?.message ?? "")")
        #expect(result.report.finding(ignore.identity)?.status == .ignored)
    }

    /// An ignored failure that already got worse is a failure like any other, and repair clears it.
    @Test func repairClearsAFailureThatCameBack() throws {
        let (room, ignored, ignore) = try IgnoredReportTests.ignoredSwing()
        var layout = ignored
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[index].position.z -= 0.08
        let result = LayoutRepairer.repair(layout, in: room)
        let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
        #expect(LayoutRepairerTests.moved(result) == ["armchair-1"])
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: repaired)
        #expect(report.isValid)
        #expect(report.finding(ignore.identity)?.status != .fail)
    }
}
