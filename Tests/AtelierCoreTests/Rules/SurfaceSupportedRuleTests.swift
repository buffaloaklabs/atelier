import Foundation
import Testing

@testable import AtelierCore

/// Task 9: `surfaceSupported`, a hard rule that every surface item rests on something.
struct SurfaceSupportedRuleTests {
    /// `surfaceSupported`'s finding about `itemID` in `layout` in the fixture room `room`.
    static func finding(_ itemID: String, in layout: Layout, room name: String) throws -> RuleFinding? {
        let room = try fixtureCatalog.room(name)
        return RuleCatalog.standard.evaluate(room: room, layout: layout).findings.first {
            $0.ruleID == "surfaceSupported" && $0.itemIDs == [itemID]
        }
    }

    static func livingRect(_ change: (inout Layout) throws -> Void = { _ in }) throws -> Layout {
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        try change(&layout)
        return layout
    }

    static func index(_ id: String, in layout: Layout) throws -> Int {
        try #require(layout.items.firstIndex { $0.id == id })
    }

    @Test func aLampWithinTheToleranceOfItsTablePassesAndBeyondFails() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let lamp = try #require(layout.items.firstIndex { $0.id == "table-lamp-1" })  // on side-table-1, top 0.60 m
        for (elevation, expected) in [(0.64, RuleFinding.Status.pass), (0.66, .fail)] {
            layout.items[lamp].elevation = elevation
            let finding = RuleCatalog.standard.evaluate(room: room, layout: layout).findings.first {
                $0.ruleID == "surfaceSupported" && $0.itemIDs == ["table-lamp-1"]
            }
            #expect(finding?.status == expected, "\(elevation)")
        }
    }

    @Test func aLampOnItsTablePasses() throws {
        let finding = try #require(try Self.finding("table-lamp-1", in: Self.livingRect(), room: "living-rect"))
        #expect(finding.status == .pass, "\(finding.message)")
        #expect(finding.message == "Table lamp rests on Side table.", "\(finding.message)")
        let gap = try #require(finding.measurements.first)
        #expect(gap.key == "gapBelow" && isClose(gap.value, 0, within: 1e-9))
    }

    @Test func aLampAboveNothingFails() throws {
        let layout = try Self.livingRect { layout in
            // Moved off its table to open floor by the right wall, clear of every item and the rug, at the table's
            // height.
            layout.items[try Self.index("table-lamp-1", in: layout)].position = Vec2(x: 3.8, z: 1.5)
        }
        let finding = try #require(try Self.finding("table-lamp-1", in: layout, room: "living-rect"))
        #expect(finding.status == .fail, "\(finding.message)")
        #expect(finding.severity == .hard)
        #expect(finding.message.contains("nothing under it"), "\(finding.message)")
        #expect(!RuleCatalog.standard.evaluate(room: try fixtureCatalog.room("living-rect"), layout: layout).isValid)
    }

    @Test func aTVOnItsStandPasses() throws {
        let finding = try #require(try Self.finding("tv-1", in: Self.livingRect(), room: "living-rect"))
        #expect(
            finding.status == .pass && finding.message == "75-inch TV rests on Low media console.", "\(finding.message)"
        )
    }

    @Test func aCeilingLightAtTheCeilingPasses() throws {
        let finding = try #require(try Self.finding("ceiling-light-1", in: Self.livingRect(), room: "living-rect"))
        #expect(finding.status == .pass, "\(finding.message)")
        let gap = try #require(finding.measurements.first)
        #expect(gap.key == "gapToCeiling" && isClose(gap.value, 0, within: 1e-9))
    }

    /// The ruling of 2026-11-27: a pendant on a cord hangs below the ceiling by design, and passes at any drop.
    @Test func aPendantBelowTheCeilingPasses() throws {
        for elevation in [2.0, 1.07] {
            let layout = try Self.livingRect { layout in
                // The room's ceiling is 2.44 m; the light is 0.15 m tall, so its top hangs 0.29 m and 1.22 m below.
                layout.items[try Self.index("ceiling-light-1", in: layout)].elevation = elevation
            }
            let finding = try #require(try Self.finding("ceiling-light-1", in: layout, room: "living-rect"))
            #expect(finding.status == .pass, "\(elevation): \(finding.message)")
            let drop = try #require(finding.measurements.first)
            #expect(drop.key == "gapToCeiling" && isClose(drop.value, 2.44 - 0.15 - elevation, within: 1e-9))
        }
    }

    /// A light whose top rises more than `restingTolerance` above the ceiling passes through it.
    @Test func aCeilingLightThroughTheCeilingFails() throws {
        for (elevation, expected) in [(2.33, RuleFinding.Status.pass), (2.35, .fail)] {
            let layout = try Self.livingRect { layout in
                // Its top at 2.48 m, 0.04 m into the ceiling, and at 2.50 m, 0.06 m into it.
                layout.items[try Self.index("ceiling-light-1", in: layout)].elevation = elevation
            }
            let finding = try #require(try Self.finding("ceiling-light-1", in: layout, room: "living-rect"))
            #expect(finding.status == expected, "\(elevation): \(finding.message)")
            #expect(isClose(try #require(finding.measurements.first).value, 2.44 - 0.15 - elevation, within: 1e-9))
        }
    }

    @Test func aSurfaceItemOnARugFails() throws {
        let room = try fixtureCatalog.room("living-rect")
        let rug = makeItem(
            id: "rug-1", kind: .rug, size: ItemSize(width: 2.4, depth: 1.7, height: 0.01), position: Vec2(x: 2, z: 2))
        let vase = makeItem(
            id: "plant-1", kind: .plant, size: ItemSize(width: 0.3, depth: 0.3, height: 0.4),
            position: Vec2(x: 2, z: 2), elevation: 0.01, mount: .surface)
        let layout = try makeLayout(items: [rug, vase], roomID: room.id).validated(in: room)
        let finding = try #require(
            RuleCatalog.standard.evaluate(room: room, layout: layout).findings.first {
                $0.ruleID == "surfaceSupported"
            })
        #expect(finding.status == .fail && finding.itemIDs == ["plant-1"], "\(finding.message)")
        #expect(finding.message.contains("and a rug"), "\(finding.message)")
    }

    @Test func aLayoutWithNoSurfaceItemIsNotJudged() throws {
        let room = try fixtureCatalog.room("living-rect")
        let chair = makeItem(
            id: "armchair-1", kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.8),
            position: Vec2(x: 2, z: 2))
        let report = RuleCatalog.standard.evaluate(
            room: room, layout: try makeLayout(items: [chair], roomID: room.id).validated(in: room))
        #expect(report.findings.filter { $0.ruleID == "surfaceSupported" }.map(\.status) == [.notApplicable])
    }

    @Test func everyFixtureLayoutPasses() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        var judged = 0
        for room in catalog.rooms() {
            let validated = try fixtureCatalog.room(room)
            for variant in catalog.layouts(forRoom: room) {
                let layout = try fixtureCatalog.layout(room: room, variant: variant)
                let findings = RuleCatalog.standard.evaluate(room: validated, layout: layout).findings.filter {
                    $0.ruleID == "surfaceSupported"
                }
                #expect(!findings.isEmpty, "\(room)/\(variant)")
                for finding in findings {
                    #expect(finding.status != .fail, "\(room)/\(variant): \(finding.message)")
                    if finding.status == .pass { judged += 1 }
                }
            }
        }
        #expect(judged > 0)
    }
}
