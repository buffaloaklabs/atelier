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

    private func context(_ layout: Layout? = nil, room name: String = "living-rect") throws -> EditResolverContext {
        let room = try PreparedRoom(fixtureCatalog.room(name))
        let layout = try layout ?? fixtureCatalog.layout(room: name, variant: "good")
        return EditResolverContext(
            room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
            roomSlug: name, variant: "good", profile: nil, profiles: [],
            pieces: try fixtureCatalog.pieces().pieces, suggestions: nil, alternativeSeed: 1,
            now: Date(timeIntervalSince1970: 1_800_000_000))
    }

    /// `living-l-shaped/good` (the notch is x > 3.5, z < 2: `wall-5` at x = 3.5 for z 0 to 2 is the reentrant wall,
    /// `wall-3` at x = 6 for z 2 to 5) without its sofa, with `armchair-2` moved to `position`.
    private func lShaped(armchairAt position: Vec2) throws -> Layout {
        var layout = try fixtureCatalog.layout(room: "living-l-shaped", variant: "good")
        layout.items.removeAll { $0.id == "sofa-1" }
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-2" })
        layout.items[index].position = position
        return layout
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
        #expect(proposal.notes == ["No length was given for coffee-table-1, so it takes the default step, 6″."])
    }

    /// Nobody asked for the default step, so a wall in its way is not "short of what was asked".
    @Test func aDefaultStepStoppedAtAWallSaysSo() async throws {
        var context = try context()
        let index = try #require(context.layout.items.firstIndex { $0.id == "armchair-1" })
        let reach = context.layout.items[index].footprint.corners.map(\.x).max() ?? 0
        context.layout.items[index].position.x += 4.27 - reach - 3 * Length.metersPerInch
        let proposal = try await onlyProposal(
            [.move(itemID: "armchair-1", direction: .towardWall(wallID: "wall-3"), distance: nil)], in: context)
        #expect(proposal.title == "Move armchair-1 3″ toward wall-3")
        #expect(
            proposal.notes == [
                "No length was given for armchair-1, so it takes the default step, 6″.",
                "Stopped at wall-3, 3″ short of the default step.",
            ])
        #expect(proposal.moveDistance == ConversationConstants.defaultMoveStep)
    }

    /// What "do the same" repeats: the distance asked, not the one a wall left, and none when the moves differ.
    @Test func aProposalKeepsTheDistanceItsMovesAsked() async throws {
        let context = try context()
        let stopped = try await onlyProposal(
            [.move(itemID: "armchair-1", direction: .towardWall(wallID: "wall-3"), distance: 0.9144)], in: context)
        #expect(stopped.moveDistance == 0.9144)
        let differing = try await onlyProposal(
            [
                .move(itemID: "armchair-1", direction: .left, distance: 0.1),
                .move(itemID: "coffee-table-1", direction: .forward, distance: 0.2),
            ], in: context)
        #expect(differing.moveDistance == nil)
        let locked = try await onlyProposal([.lock(itemID: "sofa-1")], in: context)
        #expect(locked.moveDistance == nil)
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

    @Test func whatHangsOnAWallIsNotTurned() async throws {
        let hung = try good(changing: "armchair-1") {
            $0.kind = .wallArt
            $0.mount = .wall
        }
        let resolution = await EditResolver.resolve(
            [.rotate(itemID: "armchair-1", target: .half)], in: try context(hung))
        #expect(
            resolution
                == .refusal(
                    "armchair-1 hangs on the wall, so it stays facing the room. It can be moved along it."))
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

    @Test func aMoveTowardAWallStopsAtTheReentrantWallInTheWay() async throws {
        // armchair-2 spans x 2.375 to 3.225 and z 1.675 to 2.525: moving toward wall-3 it meets wall-5 first.
        let context = try context(lShaped(armchairAt: Vec2(x: 2.8, z: 2.1)), room: "living-l-shaped")
        let proposal = try await onlyProposal(
            [.move(itemID: "armchair-2", direction: .towardWall(wallID: "wall-3"), distance: 2)], in: context)
        let after = try item("armchair-2", in: proposal.layout)
        #expect(abs((after.footprint.corners.map(\.x).max() ?? 0) - 3.5) < 1e-9)
        #expect(proposal.notes == ["Stopped at wall-5, 5′ 8″ short of what was asked."])
        #expect(proposal.title == "Move armchair-2 11″ toward wall-3")
    }

    @Test func aWallTheItemDoesNotFaceIsRefused() async throws {
        // Below the notch, wall-3's segment (z 2 to 5) is not ahead of the chair.
        let below = try context(lShaped(armchairAt: Vec2(x: 2.0, z: 1.0)), room: "living-l-shaped")
        let resolution = await EditResolver.resolve(
            [.move(itemID: "armchair-2", direction: .towardWall(wallID: "wall-3"), distance: nil)], in: below)
        #expect(resolution == .refusal("armchair-2 does not face wall-3."))

        // Past the notch, the chair stands behind wall-5's line.
        let behind = try context(room: "living-l-shaped")
        let behindResolution = await EditResolver.resolve(
            [.move(itemID: "armchair-2", direction: .towardWall(wallID: "wall-5"), distance: nil)], in: behind)
        #expect(behindResolution == .refusal("armchair-2 does not face wall-5."))
    }

    @Test func aSideMoveStopsAtTheWall() async throws {
        // sofa-1 spans x 0.7 to 2.9 and faces −z, so its right is −x: 0.7 m to wall-1, and 1 m is asked.
        let proposal = try await onlyProposal(
            [.move(itemID: "sofa-1", direction: .right, distance: 1)], in: try context())
        let after = try item("sofa-1", in: proposal.layout)
        #expect(abs((after.footprint.corners.map(\.x).min() ?? 1) - 0) < 1e-9)
        #expect(abs(after.position.z - 4.405) < 1e-9)
        #expect(proposal.notes == ["Stopped at wall-1, 1′ 0″ short of what was asked."])
        #expect(proposal.title == "Move sofa-1 2′ 3½″ right")

        // Against the wall already, the move is refused rather than proposed as nothing.
        let against = try good(changing: "sofa-1") { $0.position = Vec2(x: 1.1, z: 4.405) }
        let resolution = await EditResolver.resolve(
            [.move(itemID: "sofa-1", direction: .right, distance: nil)], in: try context(against))
        #expect(resolution == .refusal("sofa-1 already stands against wall-1."))
    }

    @Test func faceOpeningTurnsToTheAllowedYaw() async throws {
        let context = try context()
        let proposal = try await onlyProposal(
            [.rotate(itemID: "armchair-1", target: .faceOpening(openingID: "door-1"))], in: context)
        let chair = try item("armchair-1", in: context.layout)
        let door = try #require(context.room.room.openings.first { $0.id == "door-1" })
        let segment = try #require(door.segment(in: context.room.room))
        let expected = RoomDirections(context.room.room)
            .facing(from: chair.position, toward: (segment.a + segment.b) * 0.5)
        // The door's middle lies almost straight toward −z from the chair.
        #expect(expected == 180)
        #expect(try item("armchair-1", in: proposal.layout).yawDegrees == expected)
        #expect(proposal.title == "Turn armchair-1 to face door-1")
    }

    @Test func aSecondMoveOfOneItemIsANote() async throws {
        let proposal = try await onlyProposal(
            [
                .move(itemID: "coffee-table-1", direction: .left, distance: 0.1),
                .move(itemID: "coffee-table-1", direction: .forward, distance: 0.1),
            ], in: try context())
        #expect(
            proposal.notes == [
                "coffee-table-1 can move, turn and change size once each in one request. Ask for the rest after "
                    + "keeping this."
            ])
        guard case .apply(let operations) = proposal.action else {
            Issue.record("\(proposal.action)")
            return
        }
        #expect(operations.count == 1)
    }

    @Test func aSearchThatFindsNothingLeavesTheDirectEdits() throws {
        let context = try context()
        let swap = RequestedEdit.swap(
            itemID: "armchair-1",
            constraint: SwapConstraint(
                sizeWords: [], priceCeiling: nil, profileID: nil, otherWords: [], words: "a round one"))
        let direct = EditResolver.directPart([.lock(itemID: "sofa-1")], in: context)
        let resolution = EditResolver.finish(.proposals([]), of: swap, direct: direct, dropped: [], in: context)
        guard case .proposals(let proposals) = resolution, proposals.count == 1 else {
            Issue.record("\(resolution)")
            return
        }
        #expect(proposals[0].action == .apply([.lock(itemID: "sofa-1")]))
        #expect(proposals[0].notes == ["I found nothing for the swap of armchair-1."])

        // With no direct edit, nothing is proposed.
        let none = EditResolver.directPart([], in: context)
        #expect(EditResolver.finish(.proposals([]), of: swap, direct: none, dropped: [], in: context) == .proposals([]))
    }

    @Test func aFootprintAFewMillimetersIntoAWallStandsAgainstIt() async throws {
        // sofa-1 spans x −0.005 to 2.195: 5 mm into wall-1, as `containment` allows.
        let into = try good(changing: "sofa-1") { $0.position = Vec2(x: 1.095, z: 4.405) }
        let right = await EditResolver.resolve(
            [.move(itemID: "sofa-1", direction: .right, distance: nil)], in: try context(into))
        #expect(right == .refusal("sofa-1 already stands against wall-1."))
        let toward = await EditResolver.resolve(
            [.move(itemID: "sofa-1", direction: .towardWall(wallID: "wall-1"), distance: nil)], in: try context(into))
        #expect(toward == .refusal("sofa-1 already stands against wall-1."))
    }

    @Test func aWallsEndMeetsATurnedFootprintsEdgeFirst() throws {
        // A 0.6 m square turned 45° slides +x toward the reflex corner (3.5, 2) of `living-l-shaped`. Its lowest corner
        // would reach wall-5 after 0.7 m, but the corner's end meets the footprint's lower right edge after 0.376 m.
        let room = try PreparedRoom(fixtureCatalog.room("living-l-shaped"))
        let box = OrientedBox(center: Vec2(x: 2.8, z: 2.1), width: 0.6, depth: 0.6, yawDegrees: 45)
        let contact = try #require(
            WallSweep.contact(
                of: box, along: Vec2(x: 1, z: 0), walls: room.room.walls,
                tolerance: room.constants.containmentTolerance))
        let expected = 3.5 - (2.8 + 0.3 * 2.0.squareRoot() - 0.1)
        #expect(contact.wallID == "wall-5")
        #expect(abs(contact.distance - expected) < 1e-9)
    }

    @Test func refusedDirectEditsKeepTheirWordsWhenTheSearchFindsNothing() throws {
        let locked = try good(changing: "sofa-1") { $0.locked = true }
        let context = try context(locked)
        let swap = RequestedEdit.swap(
            itemID: "armchair-1",
            constraint: SwapConstraint(
                sizeWords: [], priceCeiling: nil, profileID: nil, otherWords: [], words: "a round one"))
        let direct = EditResolver.directPart(
            [.move(itemID: "sofa-1", direction: .left, distance: nil)], in: context)
        let resolution = EditResolver.finish(
            .proposals([]), of: swap, direct: direct,
            dropped: ["One request at a time: ask for the new floor lamp after keeping this."], in: context)
        #expect(
            resolution
                == .refusal(
                    "sofa-1 is locked. Unlock it first, or ask to unlock it. I found nothing for the swap of armchair-1. "
                        + "One request at a time: ask for the new floor lamp after keeping this."))
    }

    /// A size no room of this one holds is refused in words; living-rect is 4.27 m by 4.88 m under a 2.44 m ceiling.
    @Test func aSizeTheRoomCannotHoldIsRefused() async throws {
        let context = try context()
        let cases: [(ResizeRequest, String)] = [
            (
                .size(width: 121.92, depth: nil, height: nil),
                "The room is 14′ 0″ × 16′ 0″; a sofa 400′ 0″ wide does not fit."
            ),
            (.size(width: nil, depth: 6, height: nil), "The room is 14′ 0″ × 16′ 0″; a sofa 19′ 8″ deep does not fit."),
            (.size(width: nil, depth: nil, height: 3), "The ceiling is 8′ 0″ high; a sofa 9′ 10″ tall does not fit."),
        ]
        for (request, words) in cases {
            #expect(
                await EditResolver.resolve([.resize(itemID: "sofa-1", request: request)], in: context)
                    == .refusal(words))
        }
        // One dimension the owner did not name is not judged, and one the room holds is taken.
        let tall = try self.context(try good(changing: "sofa-1") { $0.size.height = 3 })
        let named = try await onlyProposal(
            [.resize(itemID: "sofa-1", request: .size(width: 2.0, depth: nil, height: nil))], in: tall)
        #expect(try item("sofa-1", in: named.layout).size.width == 2.0)
    }

    @Test func aChangeAddsToTheNamedSides() async throws {
        let context = try context()
        let proposal = try await onlyProposal(
            [.resize(itemID: "sofa-1", request: .by(width: -0.1524, depth: 0.0762, height: nil))], in: context)
        let before = try item("sofa-1", in: context.layout).size
        let after = try item("sofa-1", in: proposal.layout).size
        #expect(abs(after.width - before.width + 0.1524) < 1e-9 && abs(after.depth - before.depth - 0.0762) < 1e-9)
        #expect(after.height == before.height)
        #expect(proposal.title == "Make sofa-1 6″ narrower and 3″ deeper" && proposal.notes.isEmpty)
        // As a size is: refused when the room or the ceiling cannot hold the result.
        #expect(
            await EditResolver.resolve(
                [.resize(itemID: "sofa-1", request: .by(width: nil, depth: nil, height: 2.15))], in: context)
                == .refusal("The ceiling is 8′ 0″ high; a sofa 9′ 10″ tall does not fit."))
        #expect(
            await EditResolver.resolve(
                [.resize(itemID: "sofa-1", request: .by(width: -3, depth: nil, height: nil))], in: context)
                == .refusal("sofa-1 is 7′ 2½″ wide, too little to take 9′ 10″ away."))
    }

    /// The note of a dropped second search is not lost when the first finds nothing and nothing was asked directly.
    @Test func aDroppedSearchIsSaidWhenTheOtherFindsNothing() throws {
        let context = try context()
        let note = "One request at a time: ask for the new floor lamp after keeping this."
        let resolution = EditResolver.finish(
            .proposals([]), of: .tryAlternative(scope: .room), direct: EditResolver.directPart([], in: context),
            dropped: [note], in: context)
        #expect(resolution == .refusal("I found nothing for another arrangement of the room. \(note)"))
    }
}
