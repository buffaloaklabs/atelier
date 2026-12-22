import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// How the closets of the owner's own MagicPlan plan are typed and sit (decision 1321). Runs only when the owner names a
/// plan in `ATELIER_MAGICPLAN_ORACLE_PLAN`, as `OwnersPlanTests` does, and writes nothing. It prints only MagicPlan's
/// room types with counts, counts of rooms, and wall gaps: never a room's label, an ID, a floor's name, a project or a
/// path.
struct OwnersPlanClosetTests {
    @Test(.enabled(if: OwnersPlanTests.isAvailable)) func theOwnersPlansClosetsAreCounted() throws {
        let url = try #require(OwnersPlanTests.plan)
        let data = try MagicPlanImporter.planData(at: url)
        let result = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: data)
        var types: [String: Int] = [:]
        for found in result.rooms { types[found.sourceType, default: 0] += 1 }
        print("Owner's plan: \(result.rooms.count) rooms, by MagicPlan type:")
        for (type, count) in types.sorted(by: { $0.key < $1.key }) { print("  \(type) × \(count)") }

        var parents = [Int](repeating: 0, count: result.rooms.count)
        for proposal in result.rooms.flatMap(\.adjoining) { parents[proposal.foundIndex] += 1 }
        let closets = result.rooms.indices.filter { result.rooms[$0].isCloset }
        print("recognized as closets: \(closets.count)")
        print("  adjoining no room: \(closets.filter { parents[$0] == 0 }.count)")
        print("  adjoining one room: \(closets.filter { parents[$0] == 1 }.count)")
        print("  adjoining several rooms: \(closets.filter { parents[$0] > 1 }.count)")
        let small = result.rooms.indices.filter { index in
            !result.rooms[index].isCloset && parents[index] == 1
                && Polygon(vertices: result.rooms[index].extracted.room.outline).area < 3
        }
        print("not recognized, under 3 square meters and adjoining one room: \(small.count)")

        let gaps = result.rooms.flatMap(\.adjoining).filter(\.recognized).map(\.gap).sorted()
        if let least = gaps.first, let most = gaps.last {
            let middle = (gaps[(gaps.count - 1) / 2] + gaps[gaps.count / 2]) / 2
            print(String(format: "wall gap: minimum %.3f m, median %.3f m, maximum %.3f m", least, middle, most))
        }
    }
}
