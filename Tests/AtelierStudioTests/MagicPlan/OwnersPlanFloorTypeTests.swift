import Foundation
import Testing

@testable import AtelierStudio

/// The floor types of the owner's own MagicPlan plan, counted (decision 1386). Runs only when the owner names a plan in
/// `ATELIER_MAGICPLAN_ORACLE_PLAN`, as `OwnersPlanTests` does, and writes nothing. It prints how many rooms have each of
/// MagicPlan's five words, how many another option and how many none: never an option's own words, a room's name, an ID
/// or a path, and so nothing of the error when the plan cannot be read.
struct OwnersPlanFloorTypeTests {
    @Test(.enabled(if: OwnersPlanTests.isAvailable)) func theOwnersFloorTypesAreCounted() throws {
        guard let counts = Self.counts(planAt: try #require(OwnersPlanTests.plan)) else { return }
        for line in counts.lines { print(line) }
        #expect(counts.none + counts.byOption.values.reduce(0, +) == counts.rooms)
    }

    @Test func anUnreadablePlanIsNotNamed() {
        let missing = FileManager.default.temporaryDirectory.appending(path: "made-up-private-\(UUID().uuidString)")
        withKnownIssue {
            #expect(Self.counts(planAt: missing) == nil)
        } matching: { issue in
            issue.error == nil && issue.comments.map(\.rawValue) == ["the plan could not be read"]
        }
    }

    /// The plan's counts, or `nil` with a fixed message recorded: the error itself could name a folder or a file.
    private static func counts(planAt url: URL) -> FloorTypePlanCounts? {
        guard let counts = try? FloorTypePlanCounts(planXML: MagicPlanImporter.planData(at: url)) else {
            Issue.record("the plan could not be read")
            return nil
        }
        return counts
    }

    @Test func theMadeUpPlansFloorTypesAreCounted() throws {
        let rooms = try ["living-rect", "bedroom-rect"].map { try fixtureCatalog.room($0).validated() }
        let traps = try FloorTypePlanCounts(
            planXML: Data(SyntheticMagicPlanExport.withTraps(rooms).planXML().utf8))
        #expect(
            traps.lines == [
                "rooms: 7; the floor type's list: named Floor Type", "  another option × 1", "  carpet × 1",
                "  concrete × 1", "  decking × 1", "  hardwood × 1", "  tile × 1", "  no floor type × 1",
            ])
        let row = try FloorTypePlanCounts(planXML: Data(SyntheticMagicPlanExport.row(of: rooms).planXML().utf8))
        #expect(row.lines == ["rooms: 2; the floor type's list: not found", "  no floor type × 2"])
    }
}
