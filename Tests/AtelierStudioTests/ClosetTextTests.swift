import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Every word about a closet that a person reads (decisions 1322 and 1323).
struct ClosetTextTests {
    private let closet = ClosetSamples.hallCloset()

    @Test func aClosetIsNamedMeasuredAndPlaced() throws {
        let room = try ClosetSamples.hallWithCloset()
        #expect(ClosetText.title(ClosetSamples.hallCloset(name: "Linen closet")) == "Linen closet")
        #expect(ClosetText.title(closet) == "closet-1")
        #expect(ClosetText.size(closet, in: room) == "9′ 10″ × 6′ 6½″")
        #expect(ClosetText.detail(closet, in: room) == "9′ 10″ × 6′ 6½″ · through door-6, door-7")
        #expect(ClosetText.itemPlace(closet) == "In closet-1")
        #expect(ClosetText.doorDetail(closet) == "Closet door, into closet-1")
        #expect(ClosetText.doorDetail(closet, through: .passage) == "Passage, into closet-1")
    }

    @Test func theSheetNamesADoorAndSaysARefusalInWords() throws {
        let bedroom = try fixtureCatalog.room("bedroom-closets").validated()
        #expect(
            ClosetText.doorChoice(try #require(bedroom.opening("closetDoor-1"))) == "closetDoor-1 · 5′ 0″ on wall-3")
        // Validation's words name a path and meters.
        let issue = ValidationIssue(path: "/closets/0/outline", problem: "is 1.93 m from the room")
        #expect(ClosetText.refusal(.invalid([issue])) == ClosetText.cannotBeSaved)
        #expect(ClosetText.refusal(.unknownElement("door-9")) == "The room has no 'door-9'.")
        #expect(
            ClosetText.layoutNoLongerFits("good")
                == "The layout “good” would no longer fit the room, so the closet was not saved.")
    }

    /// A closet both lower than its door and off its wall is said to be both, so correcting one is not a surprise
    /// (decision 1473).
    @Test func aRefusalNamesTheCeilingAndThePlace() throws {
        let hall = ClosetSamples.hall()
        func refusal(ceiling: Double, movedBy distance: Double) throws -> String {
            var closet = ClosetSamples.hallCloset()
            closet.ceilingHeight = ceiling
            closet.outline = closet.outline.map { $0 + Vec2(x: distance, z: 0) }
            let error = #expect(throws: RoomAnswerError.self) { try hall.answering(.addCloset(closet, door: nil)) }
            return ClosetText.refusal(
                try #require(error), of: closet, in: hall, otherwise: ClosetText.cannotBeAttached)
        }
        let tooLow = try refusal(ceiling: 1.5, movedBy: 0)
        #expect(tooLow.hasPrefix("The ceiling has to be at least as high as the top of door-6"))
        #expect(tooLow.hasSuffix("If the door's height is wrong, correct that instead."))
        #expect(try refusal(ceiling: 2.44, movedBy: 2) == ClosetText.cannotBeAttached)
        #expect(try refusal(ceiling: 1.5, movedBy: 2) == "\(tooLow) \(ClosetText.cannotBeAttached)")
        #expect(
            try refusal(ceiling: 90, movedBy: 2) == "\(ClosetText.ceilingTooHigh) \(ClosetText.cannotBeAttached)")
        #expect(try refusal(ceiling: 90, movedBy: 0) == ClosetText.ceilingTooHigh)
    }

    @Test func aProposalSaysWhatItIs() {
        func row(_ name: String?) -> String {
            var closet = closet
            closet.name = name
            let proposal = ClosetProposal(
                foundIndex: 3, closet: closet, recognized: true, ceilingUnconfirmed: false, gap: 0.12)
            return ClosetText.foundRow(proposal, in: ClosetSamples.hall())
        }
        let detail = " · 9′ 10″ × 6′ 6½″ · through door-6, door-7"
        #expect(row(nil) == "Closet" + detail)
        #expect(row("Closet") == "Closet" + detail)
        #expect(row("Made-up Linen Closet") == "Made-up Linen Closet" + detail)
        #expect(row("Made-up Walk-in") == "Closet: Made-up Walk-in" + detail)
        #expect(ClosetText.closetOf("Made-up Hall") == "Closet of Made-up Hall")
        #expect(
            ClosetText.alreadyAttached("closet-1", "Made-up Hall") == "Already attached to Made-up Hall as closet-1.")
    }

    @Test func theSummaryIsInWholeSquareFeet() {
        var reachIn = closet
        reachIn.outline = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 0.6), Vec2(x: 1.92, z: 0.6), Vec2(x: 1.92, z: 0)]
        #expect(ClosetText.summary([closet, reachIn]) == "2 · 77 sq ft")
    }

    @Test func theFixtureBedroomsClosetsAreSummarized() throws {
        let closets = try #require(try fixtureCatalog.room("bedroom-closets").closets)
        #expect(ClosetText.summary(closets) == "2 · 43 sq ft")
        #expect(ClosetText.itemPlace(closets[1]) == "In Walk-in")
        #expect([0, 1, 2].map(ClosetText.itemCount) == ["No items", "1 item", "2 items"])
        #expect(ClosetText.removeQuestion(closets[0]) == "Remove closet-1 from the room?")
    }

    @Test func aClosetHoldingItemsSaysSo() {
        #expect(
            ClosetText.holdsItems(closet, ClosetHoldings(count: 2, layouts: ["good", "winter"]))
                == "closet-1 holds 2 items, in good and winter. Move them into the room before removing it.")
        #expect(
            ClosetText.holdsItems(closet, ClosetHoldings(count: 1, layouts: ["a", "b", "c", "d"]))
                == "closet-1 holds 1 item, in 4 layouts. Move it into the room before removing it.")
    }

    @Test func theNotesReadAsWritten() {
        #expect(
            ClosetText.noWayInWarning
                == "With these closets attached the room has no door or passage left. Add the way in after adding the "
                + "room.")
        #expect(ClosetText.separateRoomNote == "It will be a separate room, not part of another room's plan.")
        #expect(
            ClosetText.unconnectedNote
                == "No door to another room was found. Add it as a room.")
        #expect(
            ClosetText.removeNote(closet)
                == "Its doors stay in the room. You can't undo this here. You can add the closet again, or attach it again "
                + "if it came from an imported room.")
    }

    @Test func improveSaysAClosetComesFirst() {
        var named = closet
        named.name = "Walk-in"
        #expect(
            ClosetText.improveNeeds([closet])
                == "closet-1 fails a hard rule, and Improve leaves a closet's items where they stand, so fix it first.")
        #expect(
            ClosetText.improveNeeds([closet, named])
                == "closet-1 and Walk-in fail a hard rule, and Improve leaves a closet's items where they stand, so fix "
                + "them first.")
    }

    // MARK: A room update's Closets section (decisions 1457 to 1461)

    /// A closet behind the hall's east wall, `width` along it from its north end and `depth` across it, through
    /// `doors`.
    private func made(
        _ id: String, name: String? = nil, width: Double = 2.6, depth: Double = 1.6, at z: Double = 0,
        ceiling: Double = 2.44, doors: [String] = ["door-6"], uid: String? = "uid"
    ) -> Closet {
        let (near, far) = (6.12, 6.12 + depth)
        return Closet(
            id: id, name: name,
            outline: [
                Vec2(x: near, z: z), Vec2(x: far, z: z), Vec2(x: far, z: z + width), Vec2(x: near, z: z + width),
            ],
            ceilingHeight: ceiling, openingIDs: doors, origin: uid == nil ? .annotated : .detected,
            sourceUID: uid)
    }

    /// A review whose plan says `outcomes` of the hall's closets, `before` and `after` the update. The updated hall has
    /// no opening of `gone`, and one of `windows` is a window.
    private func review(
        _ outcomes: [RoomUpdatePlan.ClosetOutcome], before: [Closet] = [], after: [Closet] = [],
        without gone: Set<String> = [], windows: Set<String> = [], contents: ClosetContents = [:],
        unread: [String] = [], _ change: (inout RoomUpdatePlan) -> Void = { _ in }
    ) throws -> RoomUpdateReview {
        var hall = ClosetSamples.hall()
        hall.openings.append(
            Opening(
                id: "door-9", kind: .closetDoor, wallID: "wall-1", offset: 1, width: 0.8, sillHeight: 0, height: 2.03))
        let found = FoundRoom(
            name: hall.name, floor: nil, proposals: .none, ceilingSource: nil, unconfirmed: [], issues: [], room: hall,
            log: ExtractionLog(), status: .pending)
        var plan = RoomUpdatePlan.make(
            old: hall, oldUnconfirmed: [], found: found, reading: .none,
            match: RoomUpdateMatch(foundIndex: 0, slug: hall.id, how: .sourceUID))
        // As both rooms were, whatever the plan named the openings it could not match.
        plan.before = hall
        plan.room = hall
        plan.before.closets = before
        plan.room.closets = after
        plan.room.openings.removeAll { gone.contains($0.id) }
        for index in plan.room.openings.indices where windows.contains(plan.room.openings[index].id) {
            plan.room.openings[index].kind = .window
        }
        plan.closets = outcomes
        change(&plan)
        return madeUpReview(of: plan, contents: contents, variants: ["good", "dressed"], unread: unread)
    }

    private func feet(_ meters: Double) -> String { Length.feetAndInches(meters) }
    private func size(_ along: Double, _ across: Double) -> String { "\(feet(along)) × \(feet(across))" }

    @Test func theClosetsSectionSaysWhatHappens() throws {
        #expect(try RoomUpdateText.closets(review([])) == ["none"])
        let small = made("closet-1")
        #expect(
            try RoomUpdateText.closets(
                review(
                    [
                        .unchanged(closetID: "closet-1"), .kept(closetID: "closet-2", why: "made-up reason"),
                        .unchanged(closetID: "closet-3"),
                    ], before: [small, made("closet-2"), made("closet-3")],
                    after: [small, made("closet-2"), made("closet-3")]))
                == ["unchanged: closet-1 and closet-3", "closet-2: kept as it was: made-up reason"])

        // What MagicPlan changed.
        let walkIn = made("closet-1", name: "Made-up Walk-in")
        func changed(to after: Closet) throws -> [String] {
            try RoomUpdateText.closets(
                review([.changed(closetID: "closet-1", from: walkIn)], before: [walkIn], after: [after]))
        }
        let name = "Made-up Walk-in"
        #expect(
            try changed(to: made("closet-1", name: name, depth: 2)) == ["\(name): \(size(2.6, 1.6)) → \(size(2.6, 2))"])
        #expect(try changed(to: made("closet-1", name: name, at: 0.2)) == ["\(name): moved \(feet(0.2))"])
        #expect(
            try changed(to: made("closet-1", name: name, ceiling: 2.5))
                == ["\(name): its ceiling \(feet(2.44)) → \(feet(2.5))"])
        #expect(
            try changed(to: made("closet-1", name: "Made-up Den", depth: 2, ceiling: 2.5))
                == [
                    "\(name): \(size(2.6, 1.6)) → \(size(2.6, 2))", "\(name): now named Made-up Den",
                    "\(name): its ceiling \(feet(2.44)) → \(feet(2.5))",
                ])
        // What the resize does not explain is a move.
        let from = size(2.6, 1.6)
        #expect(
            try changed(to: made("closet-1", name: name, width: 2.8, at: 0.6))
                == ["\(name): \(from) → \(size(2.8, 1.6)) and moved \(feet(0.6))"])
        #expect(
            try changed(to: made("closet-1", name: name, width: 2.8, depth: 1.8, at: -0.5))
                == ["\(name): \(from) → \(size(2.8, 1.8)) and moved \(feet(0.3))"])
        for start in [0, -0.4, -0.2] {
            #expect(
                try changed(to: made("closet-1", name: name, width: 3, at: start))
                    == ["\(name): \(from) → \(size(3, 1.6))"], "from \(start)")
        }
        #expect(
            try changed(to: made("closet-1", name: name, width: 2, at: 0.6)) == ["\(name): \(from) → \(size(2, 1.6))"])
        // Changes that read the same in half inches.
        #expect(try changed(to: made("closet-1", name: name, at: 0.0055)) == ["\(name): moved less than half an inch"])
        #expect(
            try changed(to: made("closet-1", name: name, ceiling: 2.442))
                == ["\(name): its ceiling changed by less than half an inch"])
        // A notch cut out of one corner leaves the size as it was.
        var notched = walkIn
        notched.outline = [
            Vec2(x: 6.12, z: 0), Vec2(x: 7.2, z: 0), Vec2(x: 7.2, z: 0.5), Vec2(x: 7.72, z: 0.5), Vec2(x: 7.72, z: 2.6),
            Vec2(x: 6.12, z: 2.6),
        ]
        #expect(try changed(to: notched) == ["\(name): its outline changed"])
        notched.outline = notched.outline.map { $0 + Vec2(x: 0, z: 0.6) }
        #expect(try changed(to: notched) == ["\(name): its outline changed and it moved \(feet(0.6))"])

        // New closets.
        var pantry = made("closet", name: "Made-up Pantry", doors: ["door-9"])
        pantry.outline = [Vec2(x: 1, z: 3.12), Vec2(x: 2.2, z: 3.12), Vec2(x: 2.2, z: 3.73), Vec2(x: 1, z: 3.73)]
        let label = "Made-up Pantry · \(size(1.2, 0.61)) · door-9"
        func new(_ outcome: RoomUpdatePlan.ClosetOutcome, _ closet: Closet) throws -> RoomUpdateReview {
            try review([outcome]) { $0.closetProposals = [4: closet] }
        }
        let added = try new(.added(closetID: "closet-4", foundIndex: 4), pantry)
        #expect(RoomUpdateText.closets(added) == ["\(label): will be added as closet-4"])
        #expect(RoomUpdateText.newClosetLabel(4, in: added.plan) == label)
        #expect(
            try RoomUpdateText.closets(new(.offered(foundIndex: 4, reason: nil), pantry)) == ["\(label): not chosen"])
        let note = "an earlier plan had it and this room does not"
        #expect(
            try RoomUpdateText.closets(new(.offered(foundIndex: 4, reason: .hadEarlier), pantry))
                == ["\(label): not chosen; \(note)"])
        let refused = RoomUpdatePlan.ClosetOutcome.refused(foundIndex: 4, why: "closet-1, which is yours, is there")
        #expect(
            try RoomUpdateText.closets(new(refused, pantry))
                == ["Made-up Pantry: can't be added: closet-1, which is yours, is there"])
        pantry.name = nil
        #expect(
            try RoomUpdateText.closets(new(refused, pantry)) == [
                "New closet · \(size(1.2, 0.61)) · door-9: can't be added: closet-1, which is yours, is there"
            ])
        #expect(
            ClosetText.noWayInAfterUpdate == "The room would have no way in: every door leads into a closet.")
        #expect(
            try RoomUpdateText.closets(
                review([.unchanged(closetID: "closet-1")], before: [small], after: [small]) { $0.leavesNoWayIn = true })
                == ["unchanged: closet-1", ClosetText.noWayInAfterUpdate])
    }

    /// Whatever happens to the closet, a door it lost or gained is named.
    @Test func aClosetsDoorsAreNamed() throws {
        let both = made("closet-1", doors: ["door-6", "door-7"])
        let after = made("closet-1", doors: ["door-7"])
        func lines(
            _ outcome: RoomUpdatePlan.ClosetOutcome, _ after: Closet, without gone: Set<String> = ["door-6"],
            windows: Set<String> = []
        ) throws -> [String] {
            try RoomUpdateText.closets(
                review([outcome], before: [both], after: [after], without: gone, windows: windows) {
                    $0.goneClosets = ["closet-1": false]
                })
        }
        let changed = RoomUpdatePlan.ClosetOutcome.changed(closetID: "closet-1", from: both)
        let gone = "closet-1: door-6 is gone; it keeps door-7"
        #expect(try lines(changed, after) == [gone])
        #expect(
            try lines(changed, made("closet-1", doors: ["door-7", "door-6"]), without: [])
                == ["closet-1: its doors are in another order"])
        #expect(
            try lines(changed, after, without: [], windows: ["door-6"])
                == ["closet-1: door-6 is now a window; it keeps door-7"])
        #expect(try lines(changed, after, without: []) == ["closet-1: door-6 no longer leads into it; it keeps door-7"])
        #expect(
            try lines(changed, made("closet-1", doors: ["door-9"]), without: ["door-6", "door-7"])
                == ["closet-1: door-6 and door-7 are gone; door-9 now leads into it"])
        #expect(
            try lines(.movedWithDoor(closetID: "closet-1", by: 0.2), after)
                == ["closet-1: moved \(feet(0.2)) with door-7", gone])
        #expect(
            try lines(.movedWithDoor(closetID: "closet-1", by: 0.002), both, without: [])
                == ["closet-1: moved less than half an inch with door-6"])
        #expect(
            try lines(.kept(closetID: "closet-1", why: "MagicPlan's shape no longer fits behind its wall"), after) == [
                gone, "closet-1: otherwise kept as it was: MagicPlan's shape no longer fits behind its wall",
            ])
        #expect(
            try lines(.leftThoughGone(closetID: "closet-1", canRemove: true), after)
                == ["closet-1 is gone from the plan: kept; its shape may be yours", gone])
    }

    @Test func aGoneClosetSaysWhyItStays() throws {
        let coats = made("closet-2", name: "Made-up Coat Closet")
        func review(
            _ outcome: RoomUpdatePlan.ClosetOutcome = .leftThoughGone(closetID: "closet-2", canRemove: true),
            after: [Closet]? = nil, contents: [String: [String]] = [:], unread: [String] = [], byDefault: Bool = false
        ) throws -> RoomUpdateReview {
            try self.review(
                [outcome], before: [coats], after: after ?? [coats], contents: ["closet-2": contents], unread: unread
            ) { $0.goneClosets = ["closet-2": byDefault] }
        }
        let gone = "Made-up Coat Closet is gone from the plan: "
        let remove = "Remove Made-up Coat Closet: no longer in the plan"
        let furnished = try review(contents: ["dressed": ["bookcase-1"], "good": ["bookcase-1"]])
        #expect(RoomUpdateText.closets(furnished) == [gone + "kept; bookcase-1 stands in it in good and dressed"])
        #expect(
            RoomUpdateText.closetRemovalLabel("closet-2", in: furnished)
                == remove + "; bookcase-1 stands in it in good and dressed; its door stays")
        #expect(
            try RoomUpdateText.closets(
                review(contents: ["dressed": ["bookcase-1"], "good": ["bookcase-1", "rack-1"]]))
                == [gone + "kept; bookcase-1 and rack-1 stand in it in good; bookcase-1 stands in it in dressed"])
        #expect(try RoomUpdateText.closets(review()) == [gone + "kept; its shape may be yours"])
        #expect(
            try RoomUpdateText.closetRemovalLabel("closet-2", in: review())
                == remove + "; its shape may be yours; its door stays")
        #expect(try RoomUpdateText.closets(review(byDefault: true)) == [gone + "kept"])
        let theirs = made("closet-2", name: "Made-up Coat Closet", uid: nil)
        #expect(
            try RoomUpdateText.closets(review(after: [theirs], byDefault: true)) == [
                gone + "kept, and yours from now on"
            ])
        let unreadable = RoomUpdatePlan.ClosetOutcome.leftThoughGone(closetID: "closet-2", canRemove: false)
        #expect(
            try RoomUpdateText.closets(review(unreadable, unread: ["old"]))
                == [gone + "kept; the layout old cannot be read"])
        #expect(
            try RoomUpdateText.closets(review(unreadable, unread: ["old", "older"]))
                == [gone + "kept; the layouts old and older cannot be read"])
        let removed = try review(.removed(closetID: "closet-2"), after: [], byDefault: true)
        #expect(RoomUpdateText.closets(removed) == [gone + "will be removed; its door stays"])
        #expect(RoomUpdateText.closetRemovalLabel("closet-2", in: removed) == remove + "; its door stays")
        #expect(
            try RoomUpdateText.closets(
                review(.removed(closetID: "closet-2"), after: [], contents: ["good": ["bookcase-1"]]))
                == [gone + "will be removed; bookcase-1 stands in it in good; its door stays"])
    }

    /// One the update cannot place: MagicPlan's is taken out, and any other stops the update.
    @Test func aClosetWithNoPlaceSaysWhoseItIs() throws {
        let fits = "it no longer fits behind its wall"
        let doors = "door-6 is no longer in the room"
        func line(_ closet: Closet, why: String, gone: Bool = false, keepsShape: Bool = false) throws -> String {
            let review = try review([.blocked(closetID: closet.id, why: why)], before: [closet]) { plan in
                if gone { plan.goneClosets = [closet.id: false] }
                if keepsShape {
                    plan.closetConflicts = [
                        ClosetShapeConflict(
                            closetID: closet.id, old: closet, new: made(closet.id, depth: 2), keepsOld: true,
                            keepsOldByDefault: true)
                    ]
                }
            }
            let line = try #require(RoomUpdateText.closets(review).first)
            #expect(RoomUpdateText.whyUpdateIsOff(review.plan) == [line])
            #expect(
                RoomUpdateText.closetsWithoutControls(review) == [line]
                    && RoomUpdateText.closetRemovalLabel(closet.id, in: review) == "Remove closet-1: its door stays")
            return line
        }
        let drawn = made("closet-1", uid: nil)
        let edited = made("closet-1")
        #expect(
            try line(drawn, why: fits)
                == "closet-1, which is yours, no longer fits behind its wall. Remove it to update the room.")
        #expect(
            try line(drawn, why: doors)
                == "closet-1, which is yours, has no place in the updated room: \(doors). Remove it to update the room."
        )
        #expect(
            try line(edited, why: fits)
                == "closet-1, whose shape may be yours, no longer fits behind its wall. Remove it to update the room.")
        #expect(
            try line(edited, why: fits, keepsShape: true)
                == "closet-1, whose shape may be yours, no longer fits behind its wall. Remove it or take MagicPlan's "
                + "shape to update the room.")
        #expect(
            try line(edited, why: fits, gone: true)
                == "closet-1 is gone from the plan and no longer fits behind its wall. Remove it to update the room.")
        // Once its removal is checked.
        let removed = try review([.removed(closetID: "closet-1")], before: [drawn])
        #expect(
            RoomUpdateText.closets(removed)
                == ["closet-1 has no place in the updated room and will be removed; its door stays"])
        #expect(
            RoomUpdateText.closetRemovalLabel("closet-1", in: removed)
                == "Remove closet-1: it has no place in the updated room; its door stays")
    }

    /// Two shapes of one size are told apart by how far one is from the other.
    @Test func aShapeConflictOfOneSizeSaysHowTheyDiffer() throws {
        let old = made("closet-1")
        func shapes(_ new: Closet) throws -> String {
            let review = try review([.unchanged(closetID: "closet-1")], before: [old], after: [old]) {
                $0.closetConflicts = [
                    ClosetShapeConflict(
                        closetID: "closet-1", old: old, new: new, keepsOld: true, keepsOldByDefault: true)
                ]
            }
            return try #require(RoomUpdateText.closets(review).last)
        }
        #expect(
            try shapes(made("closet-1", at: 0.2))
                == "closet-1's shape: yours \(size(2.6, 1.6)), MagicPlan's the same size, \(feet(0.2)) away (yours kept)"
        )
        #expect(
            try shapes(made("closet-1", depth: 2)).hasSuffix(", MagicPlan's \(size(2.6, 2)) (yours kept)"))
        #expect(
            try shapes(made("closet-1", depth: 2, at: 0.6))
                == "closet-1's shape: yours \(size(2.6, 1.6)), MagicPlan's \(size(2.6, 2)), \(feet(0.6)) away "
                + "(yours kept)")
        var notched = old
        notched.outline[1...1] = [Vec2(x: 7.2, z: 0), Vec2(x: 7.2, z: 0.5), Vec2(x: 7.72, z: 0.5)]
        #expect(
            try shapes(notched)
                == "closet-1's shape: yours \(size(2.6, 1.6)), MagicPlan's the same size with another outline (yours kept)"
        )
    }

    /// The sheet's boxes and pickers say the rest.
    @Test func theLinesBesideTheControlsLeaveOutWhatTheySay() throws {
        let closets = [1, 2, 3, 4, 5, 6, 8].map { made("closet-\($0)") }
        let why = "made-up reason"
        let note = "it is a room of its own in the house, made-up-den"
        let review = try review(
            [
                .unchanged(closetID: "closet-1"), .removed(closetID: "closet-2"),
                .leftThoughGone(closetID: "closet-3", canRemove: true),
                .leftThoughGone(closetID: "closet-4", canRemove: false), .kept(closetID: "closet-5", why: why),
                .dropped(closetID: "closet-6", why: why), .added(closetID: "closet-7", foundIndex: 1),
                .offered(foundIndex: 2, reason: nil), .refused(foundIndex: 3, why: why),
                .offered(foundIndex: 4, reason: .ownRoom(name: "made-up-den")),
                .leftThoughGone(closetID: "closet-8", canRemove: true),
            ], before: closets,
            after: closets.filter { !["closet-2", "closet-6", "closet-8"].contains($0.id) }
                + [made("closet-8", uid: nil)], unread: ["old"]
        ) { plan in
            plan.goneClosets = ["closet-2": true, "closet-3": false, "closet-4": false, "closet-8": true]
            plan.closetProposals = Dictionary(
                uniqueKeysWithValues: (1...4).map { ($0, made("closet", name: "Made-up \($0)")) })
            plan.closetConflicts = [
                ClosetShapeConflict(
                    closetID: "closet-1", old: closets[0], new: made("closet-1", depth: 2), keepsOld: true,
                    keepsOldByDefault: true)
            ]
            plan.conflicts = [
                ValueConflict(
                    value: .closetCeiling(closetID: "closet-1"), old: 2.44, new: 2.6, keepsOld: true,
                    keepsOldByDefault: true)
            ]
            plan.leavesNoWayIn = true
        }
        let beside = RoomUpdateText.closetsWithoutControls(review)
        #expect(
            beside == [
                "unchanged: closet-1", "closet-4 is gone from the plan: kept; the layout old cannot be read",
                "closet-5: kept as it was: \(why)",
                "closet-6 will be removed: \(why); the layout old cannot be read",
                "Made-up 3: can't be added: \(why)", "Made-up 4: \(note)",
                "closet-8 is gone from the plan: kept, and yours from now on", ClosetText.noWayInAfterUpdate,
            ])
        let all = RoomUpdateText.closets(review)
        // The note's line says less beside its box, which has the closet's size and door.
        #expect(all.contains("Made-up 4 · \(size(2.6, 1.6)) · door-6: not chosen; \(note)"))
        #expect(all.count == beside.count + 6, "\(all)")
        #expect(beside.filter { $0 != "Made-up 4: \(note)" }.allSatisfy(all.contains), "\(all)")
        #expect(try RoomUpdateText.closetsWithoutControls(self.review([])) == ["none"])

        // The six are what these boxes and pickers say. Two more boxes have a line beside them, with what they leave out.
        let plan = review.plan
        #expect(RoomUpdateText.newClosets(plan).map(\.foundIndex) == [1, 2, 4])
        #expect(RoomUpdateText.newClosets(plan).map(\.isAdded) == [true, false, false])
        #expect(RoomUpdateText.closetRemovals(plan).map(\.closetID) == ["closet-2", "closet-3", "closet-8"])
        #expect(RoomUpdateText.closetRemovals(plan).map(\.isRemoved) == [true, false, false])
        #expect(RoomUpdateText.closetShapeConflicts(plan).map(\.closetID) == ["closet-1"])
        #expect(RoomUpdateText.closetCeilingConflicts(plan).map(\.value) == [.closetCeiling(closetID: "closet-1")])
        #expect(RoomUpdateText.answerConflicts(plan).isEmpty)
    }

    /// A size or ceiling a picker shows has no "→" line beside it; a name has one, and so has a move the picker does not
    /// state.
    @Test func theLinesBesideAPickerLeaveOutWhatItShows() throws {
        let name = "Made-up Walk-in"
        let old = made("closet-1", name: name)
        func beside(
            _ after: Closet, magicPlans: Closet? = nil, asksCeiling: Bool = true,
            _ outcome: RoomUpdatePlan.ClosetOutcome? = nil
        ) throws -> [String] {
            let review = try review(
                [outcome ?? .changed(closetID: "closet-1", from: old)], before: [old], after: [after]
            ) { plan in
                plan.closetConflicts = [
                    ClosetShapeConflict(
                        closetID: "closet-1", old: old, new: magicPlans ?? after, keepsOld: false,
                        keepsOldByDefault: false)
                ]
                guard asksCeiling else { return }
                plan.conflicts = [
                    ValueConflict(
                        value: .closetCeiling(closetID: "closet-1"), old: 2.44, new: 2.5, keepsOld: false,
                        keepsOldByDefault: false)
                ]
            }
            // The command has no picker, so its text says them.
            #expect(RoomUpdateText.closets(review).contains { $0.contains("→") || $0.contains(": moved ") })
            return RoomUpdateText.closetsWithoutControls(review)
        }
        let after = made("closet-1", name: "Made-up Den", depth: 2, ceiling: 2.5)
        #expect(try beside(after) == ["\(name): now named Made-up Den"])
        #expect(
            try beside(after, asksCeiling: false)
                == ["\(name): now named Made-up Den", "\(name): its ceiling \(feet(2.44)) → \(feet(2.5))"])
        #expect(try beside(made("closet-1", name: name, depth: 2)).isEmpty)
        // The picker says "the same size, 0′ 8″ away".
        #expect(try beside(made("closet-1", name: name, at: 0.2)).isEmpty)
        #expect(
            try beside(made("closet-1", name: name, at: 0.6), magicPlans: made("closet-1", name: name, depth: 2))
                == ["\(name): moved \(feet(0.6))"])
        #expect(
            try beside(
                made("closet-1", name: name, ceiling: 2.5), .kept(closetID: "closet-1", why: "made-up reason"))
                == ["\(name): otherwise kept as it was: made-up reason"])
    }

    /// With no name of its own a closet is told by its size and door.
    @Test func anUnnamedClosetsNoteHasItsFullLabel() throws {
        let note = "an earlier plan had it and this room does not"
        let review = try review([.offered(foundIndex: 4, reason: .hadEarlier)]) {
            $0.closetProposals = [4: made("closet")]
        }
        #expect(
            RoomUpdateText.closetsWithoutControls(review) == ["New closet · \(size(2.6, 1.6)) · door-6: \(note)"])
    }

    /// The red line gives the reason while a closet stops the update; its box gives it once it is checked.
    @Test func aBlockedClosetsBoxLeavesTheReasonToItsLine() throws {
        let closet = made("closet-1", uid: nil)
        let blocked = RoomUpdatePlan.ClosetOutcome.blocked(closetID: "closet-1", why: "door-6 is no longer in the room")
        func label(
            _ outcome: RoomUpdatePlan.ClosetOutcome, contents: ClosetContents = [:], isGone: Bool = false
        ) throws -> String {
            RoomUpdateText.closetRemovalLabel(
                "closet-1",
                in: try review([outcome], before: [closet], without: ["door-6"], contents: contents) {
                    if isGone { $0.goneClosets = ["closet-1": false] }
                })
        }
        #expect(try label(blocked) == "Remove closet-1")
        #expect(try label(blocked, isGone: true) == "Remove closet-1")
        #expect(
            try label(blocked, contents: ["closet-1": ["good": ["bookcase-1"]]])
                == "Remove closet-1: bookcase-1 stands in it in good")
        #expect(
            try label(.removed(closetID: "closet-1")) == "Remove closet-1: it has no place in the updated room")
    }

    /// A closet that stops the update has its box and its choices, and one taken out only its box.
    @Test func aClosetWithNoPlaceKeepsItsControls() throws {
        let closet = made("closet-1", uid: nil)
        func controls(_ outcome: RoomUpdatePlan.ClosetOutcome) throws -> (removed: [Bool], choices: Int) {
            let plan = try review([outcome], before: [closet]) { plan in
                plan.closetConflicts = [
                    ClosetShapeConflict(
                        closetID: "closet-1", old: closet, new: made("closet-1", depth: 2), keepsOld: true,
                        keepsOldByDefault: true)
                ]
                plan.conflicts = [
                    ValueConflict(
                        value: .closetCeiling(closetID: "closet-1"), old: 2.44, new: 2.6, keepsOld: true,
                        keepsOldByDefault: true)
                ]
            }.plan
            return (
                RoomUpdateText.closetRemovals(plan).map(\.isRemoved),
                RoomUpdateText.closetShapeConflicts(plan).count + RoomUpdateText.closetCeilingConflicts(plan).count
            )
        }
        let blocked = try controls(.blocked(closetID: "closet-1", why: "made-up reason"))
        #expect(blocked.removed == [false] && blocked.choices == 2)
        let removed = try controls(.removed(closetID: "closet-1"))
        #expect(removed.removed == [true] && removed.choices == 0)
        let dropped = try controls(.dropped(closetID: "closet-1", why: "made-up reason"))
        #expect(dropped.removed.isEmpty)
    }

    /// A layout that cannot be read may have furniture in a closet that goes.
    @Test func aClosetThatGoesSaysWhatCouldNotBeRead() throws {
        let closet = made("closet-1")
        let contents = ["closet-1": ["good": ["bookcase-1"]]]
        let dropped = RoomUpdatePlan.ClosetOutcome.dropped(closetID: "closet-1", why: "made-up reason")
        #expect(
            try RoomUpdateText.closets(
                review([dropped], before: [closet], contents: contents, unread: ["old", "older"]))
                == [
                    "closet-1 will be removed: made-up reason; 1 item stands in it; the layouts old and older cannot be "
                        + "read"
                ])
        let removed = try review([.removed(closetID: "closet-1")], before: [closet], unread: ["old"])
        #expect(
            RoomUpdateText.closets(removed) == [
                "closet-1 has no place in the updated room and will be removed; the layout old cannot be read; its door "
                    + "stays"
            ])
        #expect(
            RoomUpdateText.closetRemovalLabel("closet-1", in: removed)
                == "Remove closet-1: it has no place in the updated room; the layout old cannot be read; its door stays"
        )
    }

    /// Nothing is left to choose for a closet the owner takes out, and nothing is kept of one that has no place.
    @Test func aConflictOfAClosetNotInTheRoomIsNotSaidToBeKept() throws {
        let closet = made("closet-1", uid: nil)
        func said(_ outcome: RoomUpdatePlan.ClosetOutcome) throws -> (conflicts: [String], isLive: Bool) {
            let review = try review([outcome], before: [closet]) { plan in
                plan.closetConflicts = [
                    ClosetShapeConflict(
                        closetID: "closet-1", old: closet, new: made("closet-1", depth: 2), keepsOld: true,
                        keepsOldByDefault: true)
                ]
                plan.conflicts = [
                    ValueConflict(
                        value: .closetCeiling(closetID: "closet-1"), old: 2.44, new: 2.6, keepsOld: true,
                        keepsOldByDefault: true)
                ]
            }
            return (Array(RoomUpdateText.closets(review).dropFirst()), review.plan.hasLiveConflicts("closet-1"))
        }
        let removed = try said(.removed(closetID: "closet-1"))
        #expect(removed.conflicts.isEmpty && !removed.isLive, "\(removed)")
        // The other answer may give it a place, so the choice stays.
        for outcome in [
            RoomUpdatePlan.ClosetOutcome.blocked(closetID: "closet-1", why: "it no longer fits behind its wall")
        ] {
            let said = try said(outcome)
            #expect(said.isLive)
            #expect(
                said.conflicts == [
                    "closet-1's shape: yours \(size(2.6, 1.6)), MagicPlan's \(size(2.6, 2))",
                    "closet-1's ceiling: yours \(feet(2.44)), MagicPlan's \(feet(2.6))",
                ])
        }
        #expect(try said(.unchanged(closetID: "closet-1")).conflicts.allSatisfy { $0.hasSuffix(" (yours kept)") })
    }

    /// What the command prints of each conflict: whose stands, nothing of a closet that is taken out, and that neither is
    /// kept of one with no place (decision 1464).
    @Test func theCommandSaysWhoseValueStands() throws {
        let closet = made("closet-1", name: "Made-up Walk-in", uid: nil)
        func said(_ outcome: RoomUpdatePlan.ClosetOutcome, keepsOld: Bool) throws -> [String] {
            let review = try review([outcome], before: [closet]) { plan in
                plan.closetConflicts = [
                    ClosetShapeConflict(
                        closetID: "closet-1", old: closet, new: made("closet-1", depth: 2), keepsOld: keepsOld,
                        keepsOldByDefault: true)
                ]
                plan.conflicts = [
                    ValueConflict(
                        value: .closetCeiling(closetID: "closet-1"), old: 2.44, new: 2.6, keepsOld: keepsOld,
                        keepsOldByDefault: true),
                    ValueConflict(value: .ceiling, old: 2.5, new: 2.6, keepsOld: keepsOld, keepsOldByDefault: true),
                ]
            }
            return RoomUpdateText.whoseStands(review.plan, otherwise: "made-up hint")
        }
        let shapes = "Made-up Walk-in's shape: yours \(size(2.6, 1.6)), MagicPlan's \(size(2.6, 2))"
        let ceilings = "Made-up Walk-in's ceiling: yours \(feet(2.44)), MagicPlan's \(feet(2.6))"
        let room = "the ceiling: yours \(feet(2.5)), MagicPlan's \(feet(2.6))"
        let kept = RoomUpdatePlan.ClosetOutcome.unchanged(closetID: "closet-1")
        #expect(
            try said(kept, keepsOld: true)
                == [ceilings, room, shapes].map { "Kept yours for \($0) (made-up hint)" })
        #expect(try said(kept, keepsOld: false) == [ceilings, room, shapes].map { "Kept MagicPlan's for \($0)" })
        #expect(
            try said(.removed(closetID: "closet-1"), keepsOld: true) == ["Kept yours for \(room) (made-up hint)"])
        for outcome in [
            RoomUpdatePlan.ClosetOutcome.blocked(closetID: "closet-1", why: "it no longer fits behind its wall")
        ] {
            #expect(
                try said(outcome, keepsOld: true) == [
                    "Kept neither for \(ceilings) (made-up hint)", "Kept yours for \(room) (made-up hint)",
                    "Kept neither for \(shapes) (made-up hint)",
                ])
        }
    }

    /// Those the defaults would add and take out, and no other.
    @Test func whatAcceptingClosetsWouldDoIsNamed() throws {
        let closets = (1...4).map { made("closet-\($0)", name: $0 == 1 ? "Made-up Coat Closet" : nil) }
        var kept = closets
        kept[3] = made("closet-4", uid: nil)
        let review = try review(
            [
                .leftThoughGone(closetID: "closet-1", canRemove: true),
                .leftThoughGone(closetID: "closet-2", canRemove: true),
                .leftThoughGone(closetID: "closet-4", canRemove: true), .offered(foundIndex: 1, reason: nil),
                .offered(foundIndex: 2, reason: .ownRoom(name: "Made-up Den")), .offered(foundIndex: 3, reason: nil),
                .offered(foundIndex: 4, reason: .hadEarlier),
            ], before: closets, after: kept
        ) { plan in
            plan.goneClosets = ["closet-1": true, "closet-2": false, "closet-4": true]
            plan.closetProposals = [
                1: made("closet", name: "Made-up Pantry"), 2: made("closet", name: "Made-up Den"),
                3: made("closet", doors: ["door-9"]), 4: made("closet", name: "Made-up Nook"),
            ]
        }
        #expect(
            RoomUpdateText.leftClosets(review.plan)
                == "add Made-up Pantry, a new closet behind door-9 and Made-up Nook and remove Made-up Coat Closet")
        #expect(try RoomUpdateText.leftClosets(self.review([]).plan) == nil)
    }

    /// The closet sheet's words that `ClosetFormTests` does not reach (decision 1439).
    @Test func theSheetsWordsReadAsWritten() {
        #expect(ClosetText.sheetTitle(changing: nil) == "Add a Closet")
        #expect(ClosetText.sheetTitle(changing: closet) == "Change closet-1")
        #expect(ClosetText.leftNote == "Seen from inside the room, facing the closet.")
        #expect(
            ClosetText.addHelp
                == "Draw a closet behind one of the room's walls. This can't be undone, but Change… can remove "
                + "the closet.")
        #expect(
            ClosetText.notARectangle
                == "This closet isn't a rectangle square to its wall, so its shape can't be changed here. You can rename "
                + "it and set its ceiling.")
        #expect(
            ClosetText.strands(variant: "good", count: 1)
                == "The layout “good” has 1 item in this closet that would no longer be inside it. Move it first.")
        #expect(
            ClosetText.strands(variant: "good", count: 2)
                == "The layout “good” has 2 items in this closet that would no longer be inside it. Move them first.")
        #expect(
            ClosetText.changedElsewhere
                == "The room changed while you were editing, so the closet was not saved.")
    }
}
