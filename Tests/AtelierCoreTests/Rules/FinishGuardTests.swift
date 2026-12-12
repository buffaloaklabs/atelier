import Foundation
import Testing

@testable import AtelierCore

/// No rule, plan, solver, repair, improve or prompt reads a finish; designer and solver results start "as the room",
/// and repair and improve keep a layout's proposals (decision 765). No such reader names an image either (decision 821).
struct FinishGuardTests {
    static let white = SurfaceFinish(
        kind: .paint, color: LabColor(l: 95, a: 0, b: 2), name: "Made-up White", source: .lab)
    static let green = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex)
    static let oak = SurfaceFinish(kind: .wood, source: .imported(from: .magicPlan, value: "Hardwood"))
    static let carpet = SurfaceFinish(kind: .carpet, color: LabColor(l: 70, a: 3, b: 12), source: .photo)

    static let cases: [String] = {
        let catalog = FixtureCatalog(root: fixturesRoot)
        return catalog.rooms().flatMap { room in catalog.layouts(forRoom: room).map { "\(room)/\($0)" } }
    }()

    /// The room given a floor, walls and one wall of its own; the layout a proposal for another wall and the floor.
    static func dressed(_ room: Room, _ layout: Layout) -> (Room, Layout) {
        var room = room
        var layout = layout
        room.surfaces = RoomSurfaces(
            floor: oak, walls: white, wallFinishes: [WallFinish(wallID: room.walls[0].id, finish: green)])
        layout.proposedSurfaces = RoomSurfaces(
            floor: carpet, wallFinishes: [WallFinish(wallID: room.walls[1].id, finish: green)])
        return (room, layout)
    }

    @Test(arguments: cases)
    func noRuleReadsFinishes(name: String) throws {
        let parts = name.split(separator: "/").map(String.init)
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try catalog.room(parts[0]).validated()
        let layout = try catalog.layout(room: parts[0], variant: parts[1])
        let (finishedRoom, finishedLayout) = Self.dressed(room, layout)
        let plain = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let finished = RuleCatalog.standard.evaluate(
            room: try finishedRoom.validated(), layout: try finishedLayout.validated(in: finishedRoom.validated()))
        #expect(try ContractCoding.encoder.encode(plain) == ContractCoding.encoder.encode(finished))
        for options in [PlanOptions(), PlanOptions(look: .blueprint)] {
            #expect(
                PlanSceneBuilder.build(room: room, layout: layout, report: plain, options: options)
                    == PlanSceneBuilder.build(
                        room: finishedRoom, layout: finishedLayout, report: finished, options: options))
        }
    }

    /// The folders whose code must not name a finish, and the names it must not use.
    static let guardedFolders = [
        "Sources/AtelierCore/Rules", "Sources/AtelierCore/Solver", "Sources/AtelierCore/Repair",
        "Sources/AtelierCore/Improve", "Sources/AtelierCore/Placement", "Sources/AtelierCore/Render",
        "Sources/AtelierDesigner", "Sources/AtelierCore/Critique", "Sources/AtelierCore/Profiles",
        "Sources/AtelierEvals",
        "Sources/AtelierStudio/Designer",
    ]
    static let forbidden = [
        "RoomSurfaces", "SurfaceFinish", "proposedSurfaces", ".surfaces", "SurfaceImage", "surfaceImage",
    ]

    @Test func noReaderNamesFinishes() throws {
        let repo = fixturesRoot.deletingLastPathComponent()
        var found: [String] = []
        for folder in Self.guardedFolders {
            let enumerator = FileManager.default.enumerator(
                at: repo.appending(path: folder), includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                // `AtelierDesigner` may strip proposals for a prompt, and nothing else.
                let text = try String(contentsOf: url, encoding: .utf8)
                    .replacingOccurrences(of: "withoutProposedSurfaces", with: "")
                for name in Self.forbidden where text.contains(name) {
                    found.append("\(folder)/\(url.lastPathComponent): \(name)")
                }
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func repairKeepsProposedSurfaces() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        layout.proposedSurfaces = RoomSurfaces(floor: Self.carpet)
        let result = LayoutRepairer.repair(layout, in: try PreparedRoom(room))
        let repaired = try #require(result.layout)
        #expect(repaired.items != layout.items)
        #expect(repaired.proposedSurfaces == layout.proposedSurfaces)
    }

    @Test func improveKeepsProposedSurfaces() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "no-lamps").validated(in: room)
        layout.proposedSurfaces = RoomSurfaces(walls: Self.green)
        let improvement = try #require(
            LayoutImprover.improve(
                prepared: try PreparedRoom(room), layout: layout, profile: nil,
                options: ImproveOptions(seed: 7, evaluationBudget: 150, workers: 1)))
        #expect(improvement.layout.proposedSurfaces == layout.proposedSurfaces)
    }

    @Test func solverResultsHaveNoProposedSurfaces() throws {
        let output = SolverRun(
            input: try SolverFixtures.input("office-small--video-calls", options: SolverFixtures.small)
        ).run()
        #expect(!output.layouts.isEmpty)
        for scored in output.layouts {
            #expect(scored.layout.proposedSurfaces == nil)
            #expect(scored.layout.schemaVersion == 1)
        }
    }
}
