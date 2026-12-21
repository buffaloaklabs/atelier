import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `EditResolver`'s direct edits (decision 1206), in `living-rect/good` (4.27 m by 4.88 m, the TV wall at z = 0,
/// `wall-3` at x = 4.27, the sofa against z = 4.88 facing −z).
struct DirectEditsTests {
    private func room() throws -> PreparedRoom {
        try PreparedRoom(fixtureCatalog.room("living-rect"))
    }

    private func good() throws -> Layout {
        try fixtureCatalog.layout(room: "living-rect", variant: "good")
    }

    private func context(_ layout: Layout? = nil) throws -> EditResolverContext {
        let room = try room()
        let layout = try layout ?? good()
        return EditResolverContext(
            room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
            roomSlug: "living-rect", variant: "good", profile: nil, profiles: [],
            pieces: try fixtureCatalog.pieces().pieces, suggestions: nil, alternativeSeed: 1,
            now: Date(timeIntervalSince1970: 1_800_000_000))
    }

    /// `good` with `change` made to the item `id`.
    private func good(changing id: String, _ change: (inout PlacedItem) -> Void) throws -> Layout {
        var layout = try good()
        let index = try #require(layout.items.firstIndex { $0.id == id })
        change(&layout.items[index])
        return layout
    }

    /// The one proposal `edits` resolve to, or a recorded issue.
    private func onlyProposal(_ edits: [RequestedEdit], in context: EditResolverContext) async throws -> EditProposal {
        let resolution = await EditResolver.resolve(edits, in: context)
        guard case .proposals(let proposals) = resolution, proposals.count == 1 else {
            Issue.record("Expected one proposal, got \(resolution)")
            throw ResolutionMismatch()
        }
        return proposals[0]
    }

    private struct ResolutionMismatch: Error {}

    private func item(_ id: String, in layout: Layout) throws -> PlacedItem {
        try #require(layout.item(id))
    }

    @Test func moveRightIsTheItemsOwnRight() async throws {
        let context = try context()
        let proposal = try await onlyProposal(
            [.move(itemID: "sofa-1", direction: .right, distance: 0.3)], in: context)
        let before = try item("sofa-1", in: context.layout)
        let after = try item("sofa-1", in: proposal.layout)
        // The sofa faces −z (yaw 180), so its own right, local +x, points along −x.
        let expected = before.position + before.footprint.right * 0.3
        #expect(abs(after.position.x - expected.x) < 1e-9 && abs(after.position.z - expected.z) < 1e-9)
        #expect(abs(after.position.x - 1.5) < 1e-9)
        #expect(proposal.title == "Move sofa-1 1′ 0″ right")
        #expect(proposal.stepName == "Move sofa-1")
    }

    @Test func aMoveWithNoLengthTakesTheDefaultStep() async throws {
        let context = try context()
        let proposal = try await onlyProposal(
            [.move(itemID: "coffee-table-1", direction: .forward, distance: nil)], in: context)
        let after = try item("coffee-table-1", in: proposal.layout)
        // Yaw 180 faces −z.
        #expect(abs(after.position.z - (3.2 - ConversationConstants.defaultMoveStep)) < 1e-9)
        #expect(abs(after.position.x - 1.8) < 1e-9)
        #expect(proposal.title == "Move coffee-table-1 6″ forward")
        #expect(proposal.notes.isEmpty)
    }

    @Test func aMoveTowardAWallStopsAtTheWall() async throws {
        let context = try context()
        // armchair-1's footprint reaches x = 3.75, 0.52 m short of wall-3 at x = 4.27; three feet is asked.
        let proposal = try await onlyProposal(
            [.move(itemID: "armchair-1", direction: .towardWall(wallID: "wall-3"), distance: 0.9144)], in: context)
        let after = try item("armchair-1", in: proposal.layout)
        let reach = after.footprint.corners.map(\.x).max() ?? 0
        #expect(abs(reach - 4.27) < 1e-9)
        #expect(abs(after.position.z - 3.425) < 1e-9)
        #expect(proposal.notes == ["Stopped at wall-3, 1′ 3½″ short of what was asked."])
        #expect(proposal.title == "Move armchair-1 1′ 8½″ toward wall-3")
        guard case .apply(let operations) = proposal.action else {
            Issue.record("\(proposal.action)")
            return
        }
        #expect(operations.count == 1)
    }

    @Test func faceItemTurnsToTheAllowedYaw() async throws {
        let context = try context()
        let proposal = try await onlyProposal(
            [.rotate(itemID: "reading-chair-1", target: .faceItem(itemID: "tv-1"))], in: context)
        let chair = try item("reading-chair-1", in: context.layout)
        let tv = try item("tv-1", in: context.layout)
        let expected = RoomDirections(context.room.room).facing(from: chair.position, toward: tv.position)
        // The bearing to the TV is about 120°; the nearest yaw the room allows is the 45° step 135°.
        #expect(expected == 135)
        #expect(try item("reading-chair-1", in: proposal.layout).yawDegrees == expected)
        #expect(proposal.title == "Turn reading-chair-1 to face tv-1")
        #expect(proposal.stepName == "Rotate reading-chair-1")
    }

    @Test func quarterLeftIsCounterclockwise() async throws {
        let context = try context()
        let left = try await onlyProposal([.rotate(itemID: "armchair-1", target: .quarterLeft)], in: context)
        #expect(try item("armchair-1", in: left.layout).yawDegrees == 0)
        #expect(left.title == "Turn armchair-1 a quarter left")
        let right = try await onlyProposal([.rotate(itemID: "armchair-1", target: .quarterRight)], in: context)
        #expect(try item("armchair-1", in: right.layout).yawDegrees == 180)
        let half = try await onlyProposal([.rotate(itemID: "armchair-1", target: .half)], in: context)
        #expect(try item("armchair-1", in: half.layout).yawDegrees == 90)
    }

    @Test func resizeSmallerStepsWithinTheTypicalRange() async throws {
        // A sofa's typical width is 1.8 to 2.4 m and depth 0.85 to 1.0 m: a step is a quarter of each span.
        let proposal = try await onlyProposal([.resize(itemID: "sofa-1", request: .smaller)], in: try context())
        let size = try item("sofa-1", in: proposal.layout).size
        #expect(abs(size.width - 2.05) < 1e-9 && abs(size.depth - 0.9125) < 1e-9 && size.height == 0.85)
        #expect(proposal.title == "Make sofa-1 smaller")
        #expect(proposal.stepName == "Resize sofa-1")

        // Near the bound, a step stops at it.
        let narrow = try good(changing: "sofa-1") { $0.size = ItemSize(width: 1.85, depth: 0.86, height: 0.85) }
        let clamped = try await onlyProposal(
            [.resize(itemID: "sofa-1", request: .smaller)], in: try context(narrow))
        let clampedSize = try item("sofa-1", in: clamped.layout).size
        #expect(abs(clampedSize.width - 1.8) < 1e-9 && abs(clampedSize.depth - 0.85) < 1e-9)

        // A size in words replaces only the dimensions it names.
        let named = try await onlyProposal(
            [.resize(itemID: "sofa-1", request: .size(width: 2.0, depth: nil, height: nil))], in: try context())
        #expect(try item("sofa-1", in: named.layout).size == ItemSize(width: 2.0, depth: 0.95, height: 0.85))
    }

    @Test func resizeAtTheBoundIsRefused() async throws {
        let smallest = try good(changing: "sofa-1") { $0.size = ItemSize(width: 1.8, depth: 0.8505, height: 0.85) }
        let resolution = await EditResolver.resolve(
            [.resize(itemID: "sofa-1", request: .smaller)], in: try context(smallest))
        #expect(resolution == .refusal("sofa-1 is already as small as a typical sofa."))

        let largest = try good(changing: "armchair-1") { $0.size = ItemSize(width: 0.95, depth: 0.95, height: 0.85) }
        let larger = await EditResolver.resolve(
            [.resize(itemID: "armchair-1", request: .larger)], in: try context(largest))
        #expect(larger == .refusal("armchair-1 is already as large as a typical armchair."))
    }

    @Test func aLockedItemsMoveIsRefusedInWords() async throws {
        let locked = try good(changing: "sofa-1") { $0.locked = true }
        let resolution = await EditResolver.resolve(
            [.move(itemID: "sofa-1", direction: .left, distance: nil)], in: try context(locked))
        #expect(resolution == .refusal("sofa-1 is locked. Unlock it first, or ask to unlock it."))

        // A support carrying a locked rider names the rider.
        let lampLocked = try good(changing: "table-lamp-1") { $0.locked = true }
        let carrying = await EditResolver.resolve(
            [.move(itemID: "side-table-1", direction: .left, distance: nil)], in: try context(lampLocked))
        #expect(
            carrying
                == .refusal(
                    "side-table-1 carries the locked table-lamp-1. Unlock table-lamp-1 first, or ask to unlock it."))
    }

    @Test func aRefusedEditAmongOthersIsANote() async throws {
        let locked = try good(changing: "sofa-1") { $0.locked = true }
        let proposal = try await onlyProposal(
            [
                .move(itemID: "sofa-1", direction: .left, distance: nil),
                .rotate(itemID: "armchair-1", target: .quarterLeft),
            ], in: try context(locked))
        #expect(proposal.notes == ["sofa-1 is locked. Unlock it first, or ask to unlock it."])
        #expect(proposal.action == .apply([.rotate(itemID: "armchair-1", yawDegrees: 0)]))
        #expect(try item("sofa-1", in: proposal.layout).position == item("sofa-1", in: locked).position)
    }

    @Test func directEditsMakeOneProposal() async throws {
        let context = try context()
        let proposal = try await onlyProposal(
            [
                .move(itemID: "sofa-1", direction: .forward, distance: 0.1),
                .lock(itemID: "armchair-1"),
                .remove(itemID: "plant-1"),
            ], in: context)
        guard case .apply(let operations) = proposal.action else {
            Issue.record("\(proposal.action)")
            return
        }
        #expect(operations.count == 3)
        guard case .move(let movedID, _) = operations[0] else {
            Issue.record("\(operations[0])")
            return
        }
        #expect(movedID == "sofa-1")
        #expect(operations[1] == .lock(itemID: "armchair-1"))
        #expect(operations[2] == .remove(itemID: "plant-1"))
        #expect(proposal.title == "Move sofa-1 4″ forward; Lock armchair-1; Remove plant-1")
        #expect(proposal.layout.item("plant-1") == nil)
        #expect(proposal.layout.item("armchair-1")?.locked == true)
    }

    @Test func aProposalsLayoutIsWhatEditApplierMakes() async throws {
        let context = try context()
        let proposal = try await onlyProposal(
            [
                .move(itemID: "armchair-1", direction: .towardItem(itemID: "coffee-table-1"), distance: 0.2),
                .rotate(itemID: "reading-chair-1", target: .faceWall(wallID: "wall-2")),
            ], in: context)
        guard case .apply(let operations) = proposal.action else {
            Issue.record("\(proposal.action)")
            return
        }
        let applied = EditApplier.apply(operations, to: context.layout, in: context.room)
        #expect(applied.refused.isEmpty)
        let layout = try #require(applied.layout)
        #expect(proposal.layout == layout)
        #expect(proposal.baseLayout == context.layout)
        let report = RuleCatalog.standard.evaluate(prepared: context.room, layout: layout)
        #expect(proposal.report == report)
        #expect(proposal.delta == ReportDelta(before: context.report, after: report))
        #expect(proposal.isValid == report.isValid)
        #expect(proposal.requested == operations[0])
    }

    @Test func aSecondSearchEditIsDroppedWithANote() async throws {
        let context = try context()
        let swap = SwapConstraint(
            sizeWords: [.smaller], priceCeiling: nil, profileID: nil, otherWords: [], words: "something smaller")
        let resolution = await EditResolver.resolve(
            [
                .move(itemID: "sofa-1", direction: .forward, distance: nil),
                .tryAlternative(scope: .zone(id: "reading")),
                .swap(itemID: "armchair-1", constraint: swap),
            ], in: context)
        guard case .proposals(let proposals) = resolution, !proposals.isEmpty else {
            Issue.record("\(resolution)")
            return
        }
        for proposal in proposals {
            #expect(
                proposal.notes.contains("One request at a time: ask for the swap of armchair-1 after keeping this."))
            guard case .apply(let operations) = proposal.action, case .move(let id, _) = operations.first else {
                Issue.record("\(proposal.action)")
                continue
            }
            #expect(id == "sofa-1")
        }
    }
}
