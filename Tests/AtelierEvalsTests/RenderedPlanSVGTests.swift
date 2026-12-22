import AtelierCore
import Foundation
import Testing

@testable import AtelierEvals

struct RenderedPlanSVGTests {
    @Test func drawsTheLayoutAndItsFailuresInTheLightTheme() throws {
        let room = try fixtures.room("living-rect")
        let layout = try fixtures.layout(room: "living-rect", variant: "chair-in-door-swing")
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let svg = RenderedPlanSVG().svg(room: room, layout: layout, report: report)
        #expect(svg.hasPrefix("<svg") || svg.hasPrefix("<?xml"))
        #expect(svg.contains(SVGPlanWriter.rootClass))
        // Light only: the report page is read in either appearance and the plan must not switch with it.
        #expect(!svg.contains("prefers-color-scheme"))
        for item in layout.items where item.mount == .floor {
            #expect(svg.contains(item.id), "\(item.id)")
        }
        #expect(svg.contains("Door swing clear"))
    }

    /// The plan an eval report shows stays in the classic look (decision 405).
    @Test func evalPlansUseTheClassicLook() {
        #expect(RenderedPlanSVG().options.look == .classic)
    }

    /// A closet and what stands in it are left off the plan (decision 1317); the verdict and score under the title stay
    /// the whole layout's.
    @Test(arguments: [7.895, 8.0])
    func theEvalPlanLeavesOutClosetAndItem(closetDresserX: Double) throws {
        let outline = [Vec2(x: 0, z: 3), Vec2(x: 6, z: 3), Vec2(x: 6, z: 0), Vec2(x: 0, z: 0)]
        var bare = Room(
            id: "hall", name: "Made-up Hall", roomType: .other, outline: outline, ceilingHeight: 2.44,
            walls: outline.indices.map { index in
                Wall(
                    id: "wall-\(index + 1)", start: outline[index], end: outline[(index + 1) % outline.count],
                    height: 2.44)
            },
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 1.0, width: 0.9, sillHeight: 0, height: 2.03),
                Opening(
                    id: "door-6", kind: .closetDoor, wallID: "wall-2", offset: 0.9, width: 1.2, sillHeight: 0,
                    height: 2.03, swing: DoorSwing(style: .sliding)),
            ],
            fixedFeatures: [],
            provenance: CaptureProvenance(
                source: .handAuthored, capturedAt: Date(timeIntervalSince1970: 0), notes: "Made up for tests."))
        bare = try bare.validated()
        var room = bare
        room.closets = [
            Closet(
                id: "closet-1",
                outline: [Vec2(x: 6.12, z: 0), Vec2(x: 8.12, z: 0), Vec2(x: 8.12, z: 3), Vec2(x: 6.12, z: 3)],
                ceilingHeight: 2.44, openingIDs: ["door-6"])
        ]
        room = try room.validated()
        func dresser(_ id: String, _ x: Double, _ z: Double, _ yaw: Double) -> PlacedItem {
            PlacedItem(
                id: id, kind: .dresser, name: id, size: ItemSize(width: 0.9, depth: 0.45, height: 0.8),
                position: Vec2(x: x, z: z), yawDegrees: yaw, placedBy: .designer)
        }
        // At 7.895 the closet's dresser fits; at 8.0 it runs through the closet's wall, a hard failure.
        let shownLayout = Layout(
            id: "hall-layout", roomID: "hall", name: "Hall layout", items: [dresser("dresser-1", 3, 2.775, 180)],
            zones: [],
            provenance: LayoutProvenance(path: .handAuthored, createdAt: Date(timeIntervalSince1970: 0)))
        var layout = shownLayout
        layout.items.append(dresser("dresser-9", closetDresserX, 1.5, 270))
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        #expect(report.isValid == (closetDresserX < 7.9))

        // Everything drawn but the verdict line; an INVALID verdict also brings its own style rules.
        func drawing(_ svg: String) -> [String] {
            svg.components(separatedBy: "\n").filter {
                !$0.contains("soft score") && !$0.hasPrefix(".\(SVGPlanWriter.rootClass) ")
            }
        }
        let svg = RenderedPlanSVG().svg(room: room, layout: layout, report: report)
        let expected = RenderedPlanSVG().svg(
            room: bare, layout: shownLayout, report: RuleCatalog.standard.evaluate(room: bare, layout: shownLayout))
        #expect(drawing(svg) == drawing(expected))
        #expect(svg.contains(String(format: "soft score %.2f", report.softScore)))
        #expect(!svg.contains("dresser-9") && !svg.contains("closet-1"))
        // The classic look leaves the same things out by itself (decision 1318).
        #expect(
            SVGPlanWriter.svg(
                PlanSceneBuilder.build(room: room, layout: layout, report: report, options: RenderedPlanSVG().options))
                == svg)
    }
}
