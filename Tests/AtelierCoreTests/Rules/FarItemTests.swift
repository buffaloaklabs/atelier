import Foundation
import Testing

@testable import AtelierCore

/// A layout may name any finite position, as one edited by hand can; it is evaluated in bounded memory and time and
/// fails (decision 1770).
struct FarItemTests {
    static let distances = [1e4, 1e6, 1e9, 1e16, 1e20, 1e155, 1e300, Double.greatestFiniteMagnitude]

    /// `variant` with its first item of `mount` far out, and enough small plants that the obstacles are looked up in
    /// the index's grid and not one by one.
    private func layout(_ room: Room, moving mount: Mount, to position: Vec2) throws -> (layout: Layout, id: String) {
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.mount == mount })
        layout.items[index].position = position
        for number in 0..<30 {
            layout.items.append(
                makeItem(
                    id: "small-\(number)", kind: .plant, size: ItemSize(width: 0.1, depth: 0.1, height: 0.3),
                    position: Vec2(x: 0.2 + 0.12 * Double(number), z: 0.1)))
        }
        return (try layout.validated(in: room), layout.items[index].id)
    }

    @Test(arguments: distances)
    func anItemFarOutsideTheRoomIsEvaluatedAndFails(distance: Double) throws {
        let room = try fixtureCatalog.room("living-rect")
        for direction in [Vec2(x: 1, z: 0), Vec2(x: 0, z: -1), Vec2(x: -1, z: 1)] {
            for mount in [Mount.floor, .surface] {
                let (layout, id) = try layout(room, moving: mount, to: direction * distance)
                let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
                #expect(!report.isValid)
                #expect(
                    report.failures("containment").contains { $0.itemIDs == [id] }
                        || report.failures("surfaceSupported").contains { $0.itemIDs == [id] })
                #expect(!report.failures("doorApproachClear").contains { $0.itemIDs.contains(id) })
                // What is printed of it, and what a caller stores.
                _ = try ContractCoding.encoder.encode(report)
            }
        }
    }

    @Test(arguments: [2e4, 1e9, 1e300])
    func anItemOfAnySizeIsEvaluatedAndFails(side: Double) throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.kind == .armchair })
        layout.items[index].size = ItemSize(width: side, depth: 0.8, height: side)
        layout = try layout.validated(in: room)
        let id = layout.items[index].id
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        #expect(report.failures("containment").contains { $0.itemIDs == [id] })
        #expect(layout.items[index].size.width == side)
    }

    /// Every fixture is measured as it is.
    @Test func anOrdinaryLayoutIsMeasuredAsItIs() throws {
        for room in fixtureCatalog.rooms() {
            let layout = try fixtureCatalog.layout(room: room, variant: "good")
            #expect(layout.measurable == layout)
        }
    }

    /// One item far out changes nothing about how the others are measured.
    @Test func theFieldIsTheSameWithAnObstacleFarOutside() throws {
        let room = try fixtureCatalog.room("living-rect")
        let near = try layout(room, moving: .floor, to: Vec2(x: 1e4, z: 1e4)).layout.items
            .filter { $0.occupiesFloor && $0.position.x < 100 }.map(\.footprint.shape)
        #expect(near.count > 24)
        let layer = PreparedRoom(validated: room, constants: .standard).clearanceLayer
        let plain = ClearanceField(layer: layer, adding: near)
        for distance in Self.distances where distance <= Layout.farthestMeasured {
            let far = OrientedBox(center: Vec2(x: -distance, z: distance), width: 1, depth: 1, yawDegrees: 30).shape
            let field = ClearanceField(layer: layer, adding: near + [far])
            for index in 0..<(plain.columns * plain.rows) {
                let center = plain.center(of: index)
                #expect(field.clearance(at: center) == plain.clearance(at: center))
            }
        }
    }

    @Test(arguments: distances)
    func repairTakesALayoutWithAnItemFarOutside(distance: Double) throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.kind == .armchair })
        layout.items[index].position = Vec2(x: distance, z: -distance)
        let repaired = LayoutRepairer.repair(layout, in: PreparedRoom(validated: room, constants: .standard))
        #expect(repaired.layout == nil)
        let improved = LayoutImprover.improve(
            prepared: PreparedRoom(validated: room, constants: .standard), layout: layout, profile: nil)
        #expect(improved == nil)
    }

    @Test(arguments: distances)
    func aPlanIsDrawnWithAnItemFarOutside(distance: Double) throws {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try layout(room, moving: .floor, to: Vec2(x: distance, z: distance)).layout
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        for look in [PlanOptions.Look.classic, .blueprint] {
            var options = PlanOptions()
            options.look = look
            let scene = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: options)
            #expect(scene.bounds.width < 5000 && scene.bounds.height < 5000)
            #expect(!SVGPlanWriter.svg(scene).isEmpty)
        }
    }
}
