import Foundation
import Testing

@testable import AtelierCore

/// Made-up rooms with closets for the solver's, repair's, improve's and profile fit's closet tests (decision 1316).
enum ClosetSolving {
    /// A reach-in, `reach-in-1`, behind `bedroom-rect`'s sliding closet door `closet-1` on wall-3 (x = 3.66): 0.6 m
    /// deep, 2 m along the wall, 0.12 m behind it.
    static func bedroomCloset() -> Closet {
        Closet(
            id: "reach-in-1",
            outline: [Vec2(x: 3.78, z: 1.9), Vec2(x: 4.38, z: 1.9), Vec2(x: 4.38, z: 3.9), Vec2(x: 3.78, z: 3.9)],
            ceilingHeight: 2.44, openingIDs: ["closet-1"])
    }

    /// `bedroom-rect` with that closet, validated.
    static func bedroomWithCloset() throws -> Room {
        var room = try fixtureCatalog.room("bedroom-rect")
        room.closets = [bedroomCloset()]
        return try room.validated()
    }

    /// A dresser standing in the bedroom's closet, its back to the closet's far wall, facing the room.
    static func bedroomClosetDresser() -> PlacedItem {
        ClosetSamples.dresser(at: Vec2(x: 4.08, z: 2.9))
    }

    /// `bedroom-rect--calm-guest-room`'s intent solved in `room`, seed 1, small options.
    static func input(in room: Room, kept: [PlacedItem]) throws -> SolverInput {
        SolverInput(
            room: try PreparedRoom(room), intent: try fixtureCatalog.intent("bedroom-rect--calm-guest-room"),
            keptItems: kept, seed: 1, createdAt: SolverFixtures.date, model: "hand-written",
            options: SolverFixtures.small)
    }

    /// A layout of `items` in `room`.
    static func layout(_ room: Room, _ items: [PlacedItem]) -> Layout {
        Layout(
            id: "closet-test", roomID: room.id, name: "Closet test", items: items, zones: [],
            provenance: LayoutProvenance(path: .direct, model: nil, createdAt: Samples.date))
    }
}

/// The solver proposes no pose in a closet and returns every closet item at its pose (decision 1316).
struct ClosetSolverTests {
    @Test func everySolvedLayoutKeepsTheClosetItems() async throws {
        let room = try ClosetSolving.bedroomWithCloset()
        let dresser = ClosetSolving.bedroomClosetDresser()
        #expect(ClosetRegions.closetID(of: dresser, in: room) == "reach-in-1")
        let input = try ClosetSolving.input(in: room, kept: [dresser])
        let output = await LayoutSolver.solve(input)
        #expect(!output.layouts.isEmpty, "\(output.notes) \(output.unplaced) \(output.intentProblems)")
        for scored in output.layouts {
            let kept = scored.layout.item("dresser-9")
            #expect(kept?.position == dresser.position)
            #expect(kept?.yawDegrees == dresser.yawDegrees)
            #expect(kept?.size == dresser.size)
            for item in scored.layout.items where item.id != "dresser-9" {
                #expect(ClosetRegions.closetID(of: item, in: room) == nil, "\(item.id) stands in a closet")
            }
            // The validity and scores reported are the rejoined layout's.
            let report = RuleCatalog.standard.evaluate(prepared: input.room, layout: scored.layout, mode: .full)
            #expect(report == scored.report)
        }
    }

    @Test func theSolverIsUnchangedWithoutClosetItems() async throws {
        let plain = try fixtureCatalog.room("bedroom-rect").validated()
        let withCloset = try ClosetSolving.bedroomWithCloset()
        let alone = await LayoutSolver.solve(try ClosetSolving.input(in: plain, kept: []))
        let beside = await LayoutSolver.solve(try ClosetSolving.input(in: withCloset, kept: []))
        #expect(!alone.layouts.isEmpty)
        #expect(alone == beside)
    }
}
