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
