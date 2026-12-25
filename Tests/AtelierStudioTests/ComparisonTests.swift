import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The table of every rule against `living-rect`'s `good`, `walkway-20-inches` and `no-lamps`.
struct ComparisonTests {
    private let variants = ["good", "walkway-20-inches", "no-lamps"]

    private func table() throws -> ComparisonTable {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let inputs = try variants.map { variant in
            ComparisonInput(
                variant: variant, layout: try fixtureCatalog.layout(room: "living-rect", variant: variant),
                profile: nil)
        }
        return Comparison.build(room: room, inputs: inputs)
    }

    private func cell(_ table: ComparisonTable, _ rule: RuleID, _ variant: String) throws -> ComparisonTable.Cell {
        let row = try #require(table.rows.first { $0.id == rule })
        let column = try #require(table.columns.firstIndex { $0.id == variant })
        return row.cells[column]
    }

    @Test func oneColumnPerLayoutAndOneRowPerRule() throws {
        let table = try table()
        #expect(table.columns.map(\.id) == variants)
        #expect(table.rows.map(\.id) == RuleCatalog.standard.rules.map(\.id))
        #expect(table.rows.map(\.name) == RuleCatalog.standard.rules.map(\.name))
        #expect(table.rows.allSatisfy { $0.cells.count == variants.count })
        #expect(table.columns.map(\.isValid) == [true, false, true])
        #expect(table.columns.allSatisfy { $0.plainScore == $0.softScore })
    }

    @Test func aFailingWalkwayShowsItsWidth() throws {
        let cell = try cell(try table(), "passageConnectivity", "walkway-20-inches")
        #expect(cell.status == .fail)
        #expect(cell.failureCount > 0)
        #expect(cell.value?.contains("′") == true)
        #expect(cell.finding?.status == .fail)
    }

    @Test func lampsScoreTheLightingHigher() throws {
        let table = try table()
        let good = try #require(try cell(table, "lightingLayers", "good").score)
        let noLamps = try #require(try cell(table, "lightingLayers", "no-lamps").score)
        #expect(good > noLamps)
    }

    @Test func aNotApplicableCellHasNoValue() throws {
        let table = try table()
        for row in table.rows {
            for cell in row.cells where cell.status == .notApplicable {
                #expect(cell.value == nil)
            }
        }
    }

    /// A layout judged on its own and added gives the table all of them judged together would (decision 1648).
    @Test func addingAColumnGivesTheWholeTable() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        func built(_ names: [String]) throws -> ComparisonTable {
            let inputs = try names.map { variant in
                ComparisonInput(
                    variant: variant, layout: try fixtureCatalog.layout(room: "living-rect", variant: variant),
                    profile: nil)
            }
            return Comparison.build(room: room, inputs: inputs)
        }
        let whole = try table()
        let added = try built(["good", "walkway-20-inches"]).adding(built(["no-lamps"]))
        #expect(added == whole)
        #expect(added.adding(try built(["good"])) == whole)
    }

    @Test func sortingByDifferencePutsHardRowsFirst() throws {
        let sorted = try table().sortedByDifference()
        let hardCount = sorted.rows.filter { $0.severity == .hard }.count
        #expect(sorted.rows.prefix(hardCount).allSatisfy { $0.severity == .hard })
        let soft = sorted.rows.dropFirst(hardCount)
        #expect(zip(soft, soft.dropFirst()).allSatisfy { $0.spread >= $1.spread })
        let passage = try #require(sorted.rows.prefix(hardCount).first { $0.id == "passageConnectivity" })
        #expect(passage.spread == 1)
        #expect(sorted.rows.first?.id == "passageConnectivity")
        #expect(sorted.columns.map(\.id) == variants)
    }

    @Test func oneRulesReportKeepsOnlyItsFindings() throws {
        let table = try table()
        let report = try #require(table.report(column: "walkway-20-inches", onlyRule: "passageConnectivity"))
        #expect(!report.findings.isEmpty)
        #expect(report.findings.allSatisfy { $0.ruleID == "passageConnectivity" })
        #expect(report.summaries.map(\.ruleID) == ["passageConnectivity"])
        #expect(report.isValid == false)
        let full = try #require(table.columns.first { $0.id == "walkway-20-inches" }).report
        #expect(report.softScore == full.softScore)
        #expect(table.report(column: "absent", onlyRule: "passageConnectivity") == nil)
    }

    @Test func noLayoutsGiveEmptyRows() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let table = Comparison.build(room: room, inputs: [])
        #expect(table.columns.isEmpty)
        #expect(table.rows.count == RuleCatalog.standard.rules.count)
        #expect(table.rows.allSatisfy { $0.cells.isEmpty && $0.spread == 0 })
    }
    /// Under classical symmetry `sofa-floating-awkward-gap`'s worst `wallAnchoring` finding, scoring 0, is deferred;
    /// the cell names the worst finding that still counts.
    @Test func aDeferredFindingIsNotTheCells() throws {
        let playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
        let profile = try #require(playbook.profile(id: "classical-symmetry"))
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "sofa-floating-awkward-gap")
        let table = Comparison.build(
            room: room, inputs: [ComparisonInput(variant: "gap", layout: layout, profile: profile)])
        let column = try #require(table.columns.first)
        #expect(column.profileID == "classical-symmetry")
        #expect(column.plainScore == column.report.softScoreWithoutDeferrals)
        let deferred = column.report.findings.filter { $0.ruleID == "wallAnchoring" && $0.status == .deferred }
        #expect(!deferred.isEmpty)
        let cell = try cell(table, "wallAnchoring", "gap")
        #expect(cell.finding?.status != .deferred)
        #expect(cell.finding?.status == .pass)
    }

    @Test func aRuleWhollyDeferredNamesADeferredFinding() {
        let deferred = RuleFinding(
            ruleID: "balance", status: .deferred, severity: .soft(weight: 1), score: 0.4, message: "deferred")
        #expect(Comparison.worstFinding([deferred])?.status == .deferred)
    }

    // MARK: Ignored findings (decision 1412)

    @Test func aCellCountsItsIgnoredFindings() throws {
        let (room, plain, ignored) = try IgnoredFixture.ignoredSwing()
        let table = Comparison.build(
            room: room,
            inputs: [
                ComparisonInput(variant: "plain", layout: plain, profile: nil),
                ComparisonInput(variant: "ignored", layout: ignored, profile: nil),
            ])
        let before = try cell(table, "doorSwingClear", "plain")
        #expect(before.ignoredCount == 0 && before.status == .fail)
        let after = try cell(table, "doorSwingClear", "ignored")
        #expect(after.ignoredCount == 1 && after.status == .ignored && after.failureCount == 0)
        // Every applicable finding is ignored, so the cell names the ignored one.
        #expect(after.finding?.status == .ignored)
        let other = try #require(table.report(column: "ignored", onlyRule: "passageConnectivity"))
        #expect(other.ignores?.isEmpty == true)
        #expect(table.report(column: "ignored", onlyRule: "doorSwingClear")?.ignores?.count == 1)
    }

    @Test func anIgnoredFindingIsTheCellsOnlyWhenAllAre() {
        func finding(_ status: RuleFinding.Status, _ score: Double) -> RuleFinding {
            RuleFinding(
                ruleID: "frontIsOpen", status: status, severity: .soft(weight: 1), score: score, message: "")
        }
        #expect(Comparison.worstFinding([finding(.ignored, 0), finding(.pass, 0.9)])?.status == .pass)
        #expect(Comparison.worstFinding([finding(.ignored, 0), finding(.deferred, 0.4)])?.status == .deferred)
        #expect(Comparison.worstFinding([finding(.ignored, 0.5), finding(.ignored, 0.2)])?.score == 0.2)
    }
}
