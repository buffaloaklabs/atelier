import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The furniture import against the owner's own MagicPlan plan (decision 578). Runs only when the owner names a plan in
/// `ATELIER_MAGICPLAN_ORACLE_PLAN`, as `OwnersPlanTests` does, and writes nothing. It prints only counts and MagicPlan's
/// furniture types: how many pieces of furniture each reading path took (the type on the element or on its instance;
/// the ID from the instance's `uid`, the element's, or the floor's and the instance's), how many would be added, the
/// types with no matching kind and those that are not furniture with their counts, and how many were left out by kind
/// of reason. A type is named only when the type table lists it or it is a MagicPlan library symbol; any other is a
/// name the owner gave, counted as an unmapped custom type (decision 583). Never a room's label, a floor's name, a
/// project, a path or any other text from the file.
struct OwnersPlanFurnitureTests {
    @Test(.enabled(if: OwnersPlanTests.isAvailable)) func theNamedPlansFurnitureReads() throws {
        let url = try #require(OwnersPlanTests.plan)
        let data = try MagicPlanImporter.planData(at: url)
        let file = try MagicPlanPlanFile(data: data)
        let raw = file.floors.map { $0.furniture.count + $0.rooms.map(\.furniture.count).reduce(0, +) }.reduce(0, +)
        let furniture = MagicPlanFurniture.read(file)
        let plan = FurnitureImportPlan(furniture: furniture, catalog: [])
        print("furniture elements read: \(raw); with a type and an ID: \(furniture.items.count)")
        for source in MagicPlanFurniture.TypeSource.allCases {
            print("  type from \(source.rawValue): \(furniture.items.filter { $0.typeSource == source }.count)")
        }
        for source in MagicPlanFurniture.IDSource.allCases {
            print("  ID from \(source.rawValue): \(furniture.items.filter { $0.idSource == source }.count)")
        }
        print("  with a height in the file: \(furniture.items.filter { $0.height != nil }.count)")
        print("would add: \(plan.additions.count)")
        var kinds: [FurnitureKind: Int] = [:]
        for piece in plan.additions { kinds[piece.kind, default: 0] += 1 }
        for (kind, count) in kinds.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            print("  \(kind.rawValue) × \(count)")
        }
        print("no matching kind: \(plan.unmapped.map(\.count).reduce(0, +))")
        for type in plan.unmapped where type.isLibrarySymbol {
            print("  \(type.type) × \(type.count) (library symbol)")
        }
        let custom = plan.unmapped.filter { !$0.isLibrarySymbol }
        if !custom.isEmpty {
            print("  unmapped custom type × \(custom.map(\.count).reduce(0, +)) (\(custom.count) types)")
        }
        print("not furniture: \(plan.notFurniture.map(\.count).reduce(0, +))")
        for type in plan.notFurniture { print("  \(type.type) × \(type.count)") }
        // A problem names its floor and room and can quote the file, so only its kind of reason is printed.
        print("left out: \(plan.problems.count)")
        for reason in MagicPlanFurniture.Reason.allCases {
            let count = furniture.reasons.filter { $0 == reason }.count
            if count > 0 { print("  \(reason.rawValue) × \(count)") }
        }
        #expect(plan.furnitureCount == raw)
        #expect(furniture.reasons.count == plan.problems.count)
    }

    /// Decision 1045 reads a fixed object's `x` and `y` room-relative and its `angle` as radians, unconfirmed: this
    /// counts how many features land inside their room's outline under that reading and under a floor-relative one,
    /// and how many have a position at all. Counts only.
    @Test(.enabled(if: OwnersPlanTests.isAvailable)) func theNamedPlansFeaturesLandInTheirRooms() throws {
        let url = try #require(OwnersPlanTests.plan)
        let data = try MagicPlanImporter.planData(at: url)
        let file = try MagicPlanPlanFile(data: data)
        var features = 0
        var positioned = 0
        var roomRelative = 0
        var floorRelative = 0
        for floor in file.floors {
            for room in floor.rooms {
                let outline = Polygon(vertices: room.points.map { room.origin + $0 })
                for furniture in room.furniture {
                    let symbol = furniture.symbolID ?? furniture.instanceID.flatMap { floor.instances[$0]?.symbol }
                    guard let symbol, case .feature = MagicPlanFurnitureKinds.entry(for: symbol) else { continue }
                    features += 1
                    guard let position = furniture.position else { continue }
                    positioned += 1
                    if outline.contains(room.origin + position) { roomRelative += 1 }
                    if outline.contains(position) { floorRelative += 1 }
                }
            }
        }
        print("features: \(features); with a position: \(positioned)")
        print("  inside their room read room-relative: \(roomRelative); read floor-relative: \(floorRelative)")
    }

    /// Which way a room's `rotation` turns its furniture's positions and how their angles are read
    /// (`CabinetPlanCounts.SignedFrame`), and what else decision 1372 left to a real plan: `CabinetPlanCounts`, printed. Counts,
    /// MagicPlan's symbol names, and attribute names and value keys.
    @Test(.enabled(if: OwnersPlanTests.isAvailable)) func theNamedPlansCabinetsAreCounted() throws {
        let url = try #require(OwnersPlanTests.plan)
        let counts = try CabinetPlanCounts(planXML: MagicPlanImporter.planData(at: url))
        for line in counts.lines { print(line) }
        #expect(counts.turned.positioned + counts.unturned.positioned + counts.withoutPosition == counts.cabinets)
    }
}
