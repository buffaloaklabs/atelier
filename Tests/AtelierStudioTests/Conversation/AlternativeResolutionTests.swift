import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// Another arrangement and a zone's new purpose resolved with the solver over a derived intent (decisions 1210 and
/// 1211), in `living-rect/good` (zones `media` and `reading`; `plant-1` and `bookshelf-1` in none). The tests that
/// solve for real use a small search; the rest hand the resolver made-up layouts in the solver's place.
struct AlternativeResolutionTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A search small enough for a debug build.
    private static let small = SolverOptions(
        count: 3, beamWidth: 3, posesPerItem: 8, hillClimbSteps: 5, evaluationBudget: 60, workers: 2,
        retryBudgetFactor: 1)

    private func good() throws -> Layout {
        try fixtureCatalog.layout(room: "living-rect", variant: "good")
    }

    private func context(
        _ layout: Layout? = nil, seed: UInt64 = 1, options: SolverOptions = small, profile: DesignProfile? = nil
    ) throws -> EditResolverContext {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try layout ?? good()
        return EditResolverContext(
            room: room, layout: layout,
            report: RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile),
            roomSlug: "living-rect", variant: "good", profile: profile, profiles: profile.map { [$0] } ?? [],
            pieces: try fixtureCatalog.pieces().pieces, alternativeSeed: seed, solverOptions: options, now: Self.now)
    }

    private func changing(_ layout: Layout, _ id: String, _ change: (inout PlacedItem) -> Void) throws -> Layout {
        var layout = layout
        let index = try #require(layout.items.firstIndex { $0.id == id })
        change(&layout.items[index])
        return layout
    }

    private func proposals(_ resolution: EditResolution) throws -> [EditProposal] {
        guard case .proposals(let proposals) = resolution else {
            Issue.record("Expected proposals, got \(resolution)")
            throw CancellationError()
        }
        return proposals
    }

    private func operations(_ proposal: EditProposal) -> [EditOperation] {
        guard case .apply(let operations) = proposal.action else { return [] }
        return operations
    }

    /// A stand-in for the solver that returns `layouts` as they are.
    private func returning(_ layouts: [Layout], in room: PreparedRoom) -> AlternativeResolution.Solve {
        let scored = layouts.map { layout in
            ScoredLayout(
                layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout), repairLog: [],
                droppedItemIDs: [], preferencesMet: 0, preferencesTotal: 0)
        }
        return { input in
            SolverOutput(
                layouts: scored, unplaced: [], failedRelationships: [], roomProblem: nil, evaluations: 0,
                seed: input.seed)
        }
    }

    private func alternatives(
        _ scope: AlternativeScope, in context: EditResolverContext, solve: AlternativeResolution.Solve? = nil
    ) async -> EditResolution {
        await AlternativeResolution.proposals(
            scope: scope, base: context.layout, in: context, shouldStop: { false },
            solve: solve ?? { await LayoutSolver.solve($0) })
    }

    /// `plant-1` standing at `position`, and otherwise `layout`.
    private func plant(at x: Double, _ z: Double, in layout: Layout) throws -> Layout {
        try changing(layout, "plant-1") { $0.position = Vec2(x: x, z: z) }
    }

    // MARK: - What stays

    @Test func noItemOutsideTheScopeMoves() async throws {
        let context = try context()
        for (scope, ids) in [
            (AlternativeScope.zone(id: "reading"), ["reading-chair-1", "floor-lamp-1"]),
            (.item(id: "armchair-1"), ["armchair-1"]),
        ] {
            let proposals = try proposals(await EditResolver.resolve([.tryAlternative(scope: scope)], in: context))
            #expect(!proposals.isEmpty, "\(scope)")
            for proposal in proposals {
                #expect(proposal.layout.items.map(\.id).sorted() == context.layout.items.map(\.id).sorted())
                for item in context.layout.items where !ids.contains(item.id) {
                    #expect(proposal.layout.item(item.id) == item, "\(scope): \(item.id)")
                }
                #expect(ids.contains { proposal.layout.item($0) != context.layout.item($0) })
            }
        }
    }

    /// A person may leave an item at any yaw (decision 1398); one outside the scope keeps it to the degree.
    @Test func aFreeYawItemOutsideTheScopeStaysAsItStands() async throws {
        let turned = try changing(try good(), "armchair-1") { $0.yawDegrees = 283 }
        let context = try context(turned)
        let proposals = try proposals(
            await EditResolver.resolve([.tryAlternative(scope: .zone(id: "reading"))], in: context))
        #expect(!proposals.isEmpty)
        for proposal in proposals {
            #expect(proposal.layout.item("armchair-1") == turned.item("armchair-1"))
        }
    }

    /// The solver turns a scoped item to a yaw it may take, and the proposal stands exactly there; a yaw `EditApplier`
    /// would snap or refuse makes no proposal.
    @Test func aScopedFreeYawItemMatchesOrIsNotProposed() async throws {
        let turned = try changing(try good(), "plant-1") { $0.yawDegrees = 20 }
        let context = try context(turned)
        let square = try changing(try plant(at: 0.25, 4.6, in: turned), "plant-1") { $0.yawDegrees = 90 }
        let odd = try changing(try plant(at: 0.25, 4.6, in: turned), "plant-1") { $0.yawDegrees = 110 }
        let made = try proposals(
            await alternatives(
                .item(id: "plant-1"), in: context, solve: returning([odd, square], in: context.room)))
        #expect(made.count == 1)
        #expect(made.first?.layout.item("plant-1")?.yawDegrees == 90)
    }

    @Test func lockedItemsNeverMove() async throws {
        let layout = try changing(try good(), "floor-lamp-1") { $0.locked = true }
        let context = try context(layout)
        let solved = try proposals(
            await EditResolver.resolve([.tryAlternative(scope: .zone(id: "reading"))], in: context))
        #expect(!solved.isEmpty)
        for proposal in solved {
            for item in layout.items where item.id != "reading-chair-1" {
                #expect(proposal.layout.item(item.id) == item, "\(item.id)")
            }
        }

        // Even a solver that moved it would not move it in a proposal.
        let moved = try changing(try plant(at: 0.25, 4.6, in: try good()), "floor-lamp-1") {
            $0.position = Vec2(x: 4.0, z: 2.0)
        }
        let made = try proposals(
            await alternatives(.item(id: "plant-1"), in: context, solve: returning([moved], in: context.room)))
        #expect(made.count == 1)
        #expect(made.first?.layout.item("floor-lamp-1") == layout.item("floor-lamp-1"))
    }

    /// The solver stands nothing on a seat, so what a person stood there goes where the seat goes (decision 1874).
    @Test func whatStandsOnASeatGoesWithIt() async throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        var loose = try good()
        loose.items.append(
            PlacedItem(
                id: "cushion-1", kind: .other, name: "Cushion", size: ItemSize(width: 0.4, depth: 0.2, height: 0.3),
                position: Vec2(x: 2.6, z: 2.2), yawDegrees: 0, elevation: 0, mount: .floor, locked: false,
                placedBy: .user))
        let layout = try #require(
            EditApplier.apply([.stand(itemID: "cushion-1", on: "reading-chair-1")], to: loose, in: room).layout)
        let context = try context(layout)
        let solved = try proposals(await alternatives(.zone(id: "reading"), in: context))
        #expect(!solved.isEmpty)
        for proposal in solved {
            let chair = try #require(proposal.layout.item("reading-chair-1"))
            let cushion = try #require(proposal.layout.item("cushion-1"))
            #expect((chair.position - cushion.position).length < 1e-6 && cushion.elevation == Stacking.seatHeight)
            #expect(chair.seatHeight == Stacking.seatHeight)
        }
        #expect(
            await alternatives(.item(id: "cushion-1"), in: context)
                == .refusal(ConversationText.standsOnSeat("cushion-1", seatID: "reading-chair-1")))
    }

    @Test func aScopeWithNothingToMoveSaysWhy() async throws {
        var layout = try good()
        for index in layout.items.indices where layout.items[index].zoneID == "reading" {
            layout.items[index].locked = true
        }
        layout = try changing(layout, "table-lamp-1") { $0.locked = true }
        layout.zones.append(Zone(id: "spare", purpose: .storage))
        let context = try context(layout)
        let expected: [(AlternativeScope, String)] = [
            (
                .zone(id: "reading"),
                "Everything in the reading zone is locked or carries a locked item. Unlock something first, or ask to unlock it."
            ),
            (.zone(id: "spare"), "The spare zone holds no items."),
            (.zone(id: "dining"), "dining is not a zone in this layout."),
            (.item(id: "sofa-9"), "sofa-9 is not in this layout."),
            (.item(id: "floor-lamp-1"), "floor-lamp-1 is locked. Unlock it first, or ask to unlock it."),
            (
                .item(id: "side-table-1"),
                "side-table-1 carries the locked table-lamp-1. Unlock table-lamp-1 first, or ask to unlock it."
            ),
        ]
        for (scope, words) in expected {
            #expect(await alternatives(scope, in: context) == .refusal(words))
        }
    }

    // MARK: - What is offered

    @Test func everyAlternativeIsValidAndWithinFivePercent() async throws {
        let context = try context()
        let current = PieceFit.plainScore(context.report)
        let solved = try proposals(await alternatives(.zone(id: "reading"), in: context))
        #expect(!solved.isEmpty)
        for proposal in solved {
            #expect(proposal.isValid)
            #expect(PieceFit.plainScore(proposal.report) >= 0.95 * current - 1e-9)
            #expect(proposal.requested == .tryAlternative(scope: .zone(id: "reading")))
            #expect(proposal.stepName == "Try an Alternative")
        }

        // An invalid layout and one that scores too low are passed over, whatever the solver said of them.
        let blocked = try changing(context.layout, "armchair-1") { $0.position = Vec2(x: 3.4, z: 0.8) }
        let poor = try changing(context.layout, "armchair-1") {
            $0.position = Vec2(x: 3.3, z: 2.4)
            $0.yawDegrees = 90
        }
        let blockedReport = RuleCatalog.standard.evaluate(prepared: context.room, layout: blocked)
        let poorReport = RuleCatalog.standard.evaluate(prepared: context.room, layout: poor)
        #expect(!blockedReport.isValid)
        #expect(poorReport.isValid && PieceFit.plainScore(poorReport) < 0.95 * current)
        #expect(
            await alternatives(
                .item(id: "armchair-1"), in: context, solve: returning([blocked, poor], in: context.room))
                == .refusal(
                    "I found no other arrangement of armchair-1 that differs enough and scores within 5% of this one. Ask again to try more."
                ))
    }

    @Test func alternativesDifferByTheMinimum() async throws {
        let context = try context()
        let good = context.layout
        let least = 0.95 * PieceFit.plainScore(context.report)
        let spots = [Vec2(x: 0.25, z: 4.6), Vec2(x: 4.05, z: 1.3), Vec2(x: 0.25, z: 4.0), Vec2(x: 4.05, z: 1.9)]
        let away = try spots.map { try plant(at: $0.x, $0.z, in: good) }
        let near = [try plant(at: 3.95, 4.2, in: good), try plant(at: 0.25, 4.3, in: good)]
        for layout in away + near {
            let report = RuleCatalog.standard.evaluate(prepared: context.room, layout: layout)
            #expect(
                report.isValid && PieceFit.plainScore(report) >= least,
                "\(layout.item("plant-1")!.position): \(PieceFit.plainScore(report))")
        }
        let made = try proposals(
            await EditResolver.resolve(
                [.tryAlternative(scope: .item(id: "plant-1"))], in: context, shouldStop: { false },
                solve: returning([good, near[0], away[0], near[1]] + away.dropFirst(), in: context.room)))
        // One item's difference is its own distance, however many items the room holds; at most three are offered.
        #expect(made.map { $0.layout.item("plant-1")?.position } == spots.prefix(3).map { Optional($0) })
        #expect(
            made.map(\.title) == [
                "Another arrangement of plant-1, 1 of 3", "Another arrangement of plant-1, 2 of 3",
                "Another arrangement of plant-1, 3 of 3",
            ])
        #expect(made.allSatisfy { $0.notes == ["Moves plant-1."] })
    }

    @Test func theSameSeedGivesTheSameProposals() async throws {
        let context = try context()
        let first = try proposals(await alternatives(.zone(id: "reading"), in: context))
        let second = try proposals(await alternatives(.zone(id: "reading"), in: context))
        #expect(!first.isEmpty)
        #expect(first.map(\.layout) == second.map(\.layout))
        #expect(first.map(\.action) == second.map(\.action))
    }

    @Test func anotherSeedSearchesAgain() async throws {
        let one = try proposals(await alternatives(.item(id: "armchair-1"), in: try context(seed: 1)))
        let two = try proposals(await alternatives(.item(id: "armchair-1"), in: try context(seed: 2)))
        #expect(!one.isEmpty && !two.isEmpty)
        #expect(one.map(\.layout) != two.map(\.layout))
    }

    // MARK: - What is solved

    @Test func aDerivedIntentInventsNoRelation() async throws {
        let context = try context(seed: 7)
        let solved = Mutex<SolverInput?>(nil)
        _ = await AlternativeResolution.proposals(
            scope: .zone(id: "media"), base: context.layout, in: context, shouldStop: { false },
            solve: { input in
                solved.withLock { $0 = input }
                return SolverOutput(
                    layouts: [], unplaced: [], failedRelationships: [], roomProblem: nil, evaluations: 0,
                    seed: input.seed)
            })
        let input = try #require(solved.withLock { $0 })
        let derived = try #require(
            LayoutIntent.derive(from: context.layout, scope: .zone(id: "media"), in: context.room, profile: nil))
        #expect(!input.intent.relationships.isEmpty)
        #expect(input.intent == derived.intent)
        #expect(input.keptItems.map(\.id) == derived.keptItems.map(\.id))
        #expect(input.keptItems.map(\.position) == derived.keptItems.map(\.position))
        #expect(input.seed == 7)
        #expect(input.options == Self.small)
        #expect(input.createdAt == Self.now)
    }

    /// An item with no zone is solved in a zone the intent adds; the proposal takes only its pose, so it holds no such
    /// zone and the item keeps its piece and name.
    @Test func aProposalTakesOnlyPosesFromTheSolver() async throws {
        let base = try changing(try good(), "plant-1") { $0.name = "Made-up fern" }
        let context = try context(base)
        var solved = try plant(at: 0.25, 4.6, in: base)
        solved.zones.append(Zone(id: "unzoned", purpose: .storage))
        solved = try changing(solved, "plant-1") {
            $0.zoneID = "unzoned"
            $0.name = "plant"
        }
        let made = try proposals(
            await alternatives(.item(id: "plant-1"), in: context, solve: returning([solved], in: context.room)))
        let proposal = try #require(made.first)
        #expect(made.count == 1)
        #expect(proposal.title == "Another arrangement of plant-1")
        #expect(proposal.layout.zones == base.zones)
        let expected = try plant(at: 0.25, 4.6, in: base)
        #expect(proposal.layout.item("plant-1") == expected.item("plant-1"))
        #expect(operations(proposal) == [.move(itemID: "plant-1", position: Vec2(x: 0.25, z: 4.6))])
    }

    @Test func directEditsComeFirst() async throws {
        let context = try context()
        let made = try proposals(
            await EditResolver.resolve(
                [.lock(itemID: "sofa-1"), .tryAlternative(scope: .zone(id: "reading"))], in: context))
        #expect(!made.isEmpty)
        for proposal in made {
            #expect(operations(proposal).first == .lock(itemID: "sofa-1"))
            #expect(proposal.title.hasPrefix("Lock sofa-1; Another arrangement of the reading zone"))
            #expect(proposal.baseLayout == context.layout)
        }
    }

    // MARK: - With direct edits

    /// `good` with the bookshelf and the plant in a zone of their own, `spare`.
    private func goodWithSpareZone() throws -> Layout {
        var layout = try good()
        layout.zones.append(Zone(id: "spare", purpose: .storage))
        for id in ["bookshelf-1", "plant-1"] { layout = try changing(layout, id) { $0.zoneID = "spare" } }
        return layout
    }

    /// The bookshelf the owner moved is kept for the solver and stays where the owner put it, though a solver that moved
    /// it would have; the plant is still arranged.
    @Test func anItemMovedDirectlyIsHeldOutOfTheArrangement() async throws {
        let context = try context(goodWithSpareZone())
        let solved = Mutex<SolverInput?>(nil)
        let spots = [Vec2(x: 0.25, z: 4.6), Vec2(x: 4.05, z: 1.3)]
        let layouts = try spots.map { spot in
            try changing(try plant(at: spot.x, spot.z, in: context.layout), "bookshelf-1") { $0.position.z = 3.2 }
        }
        let answer = returning(layouts, in: context.room)
        let made = try proposals(
            await EditResolver.resolve(
                [
                    .move(itemID: "bookshelf-1", direction: .towardWall(wallID: "wall-2"), distance: 0.05),
                    .tryAlternative(scope: .zone(id: "spare")),
                ], in: context, shouldStop: { false },
                solve: { input in
                    solved.withLock { $0 = input }
                    return await answer(input)
                }))
        let input = try #require(solved.withLock { $0 })
        #expect(input.intent.items.map(\.id) == ["plant-1"])
        #expect(abs(try #require(input.keptItems.first { $0.id == "bookshelf-1" }).position.z - 3.35) < 1e-9)
        #expect(made.map { $0.layout.item("plant-1")?.position } == spots.map { Optional($0) })
        for proposal in made {
            let shelf = try #require(proposal.layout.item("bookshelf-1"))
            #expect(abs(shelf.position.z - 3.35) < 1e-9)
            #expect(!shelf.locked)
            #expect(operations(proposal).count == 2)
        }
    }

    /// The owner's turn of the only item in scope is proposed alone; an arrangement would have moved it again.
    @Test func nothingLeftToArrangeLeavesTheDirectEdit() async throws {
        let context = try context(goodWithSpareZone())
        let layouts = [try plant(at: 0.25, 4.6, in: context.layout)]
        for (scope, note) in [
            (AlternativeScope.item(id: "plant-1"), "plant-1 stays as the rest of this request leaves it."),
            (.zone(id: "spare"), "Nothing in the spare zone is left to arrange after the rest of this request."),
        ] {
            var edits: [RequestedEdit] = [.rotate(itemID: "plant-1", target: .quarterLeft)]
            if case .zone = scope {
                edits.append(.move(itemID: "bookshelf-1", direction: .towardWall(wallID: "wall-2"), distance: 0.05))
            }
            let made = try proposals(
                await EditResolver.resolve(
                    edits + [.tryAlternative(scope: scope)], in: context, shouldStop: { false },
                    solve: returning(layouts, in: context.room)))
            #expect(made.count == 1)
            let proposal = try #require(made.first)
            #expect(operations(proposal).count == edits.count)
            #expect(proposal.layout.item("plant-1")?.position == context.layout.item("plant-1")?.position)
            #expect(proposal.layout.item("plant-1")?.yawDegrees == 90)
            #expect(proposal.notes == [note])
        }
    }

    /// Only what the request moved is named: the lamp, not the table that stays because of it.
    @Test func aSupportThatStaysNamesTheRiderThatMoved() async throws {
        let context = try context()
        let made = try proposals(
            await EditResolver.resolve(
                [
                    .move(itemID: "table-lamp-1", direction: .left, distance: 0.03),
                    .tryAlternative(scope: .item(id: "side-table-1")),
                ], in: context, shouldStop: { false }, solve: returning([], in: context.room)))
        #expect(
            made.first?.notes == [
                "side-table-1 was left as it is, since the rest of this request changes table-lamp-1 on it."
            ])
    }

    /// A plan move of `id`, as a search's proposal over `context`'s layout.
    private func moving(_ id: String, to position: Vec2, in context: EditResolverContext) throws -> EditProposal {
        try EditResolver.proposal(
            [.move(itemID: id, position: position)], title: "Another arrangement of the room",
            stepName: "Try an Alternative", notes: [], requested: .tryAlternative(scope: .room), in: context
        ).get()
    }

    /// A search whose proposals cannot follow the direct edits leaves the direct edits, not `sameItemTwice`'s words;
    /// when only some cannot, the rest are numbered without a gap.
    @Test func proposalsThatCannotFollowTheDirectEditsAreLeftOut() throws {
        let context = try context()
        let direct = EditResolver.directPart(
            [.move(itemID: "plant-1", direction: .towardWall(wallID: "wall-4"), distance: 0.1)], in: context)
        #expect(direct.operations.count == 1)
        let clash = try moving("plant-1", to: Vec2(x: 0.25, z: 4.6), in: context)
        let search = RequestedEdit.tryAlternative(scope: .room)

        let alone = try proposals(
            EditResolver.finish(.proposals([clash]), of: search, direct: direct, dropped: [], in: context))
        #expect(alone.count == 1)
        #expect(alone.first.map(operations) == direct.operations)
        #expect(
            alone.first?.notes == [
                "I found another arrangement of the room, but it does not combine with the rest of this request. Ask for "
                    + "it again after keeping this."
            ])

        let others = try [3.35, 3.4].map { try moving("bookshelf-1", to: Vec2(x: 0.175, z: $0), in: context) }
        let made = try proposals(
            EditResolver.finish(
                .proposals([others[0], clash, others[1]]), of: search, direct: direct, dropped: [], in: context))
        #expect(made.count == 2)
        #expect(made.first?.title.hasSuffix("Another arrangement of the room, 1 of 2") == true)
        #expect(made.last?.title.hasSuffix("Another arrangement of the room, 2 of 2") == true)
    }

    /// Another seed cannot mend a layout that fails a hard rule where the scope does not reach.
    @Test func aLayoutThatFailsAHardRuleIsToBeRepairedFirst() async throws {
        let context = try context(
            fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing"))
        #expect(!context.report.isValid)
        let none = returning([], in: context.room)
        let words =
            "I found no other arrangement of plant-1 that differs enough and scores within 5% of this one. This layout fails a hard rule; repair it first."
        #expect(await alternatives(.item(id: "plant-1"), in: context, solve: none) == .refusal(words))
    }

    /// `reading-chair-1` comes before the lamp it faces in the layout, and may turn to the lamp's bearing only once the
    /// lamp has moved, so its turn must be the last operation.
    @Test func aSeatTurnsToItsFocalPointAfterThatHasMoved() async throws {
        let playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
        let angled = playbook.profiles.first { $0.id == "eclectic-bohemian" }
        let profile = try #require(angled)
        var base = try good()
        base.provenance.profileID = profile.id
        let zone = try #require(base.zones.firstIndex { $0.id == "reading" })
        base.zones[zone].focalPoint = .item(id: "floor-lamp-1")
        let context = try context(base, profile: profile)
        let layouts = try [Vec2(x: 4.05, z: 1.3), Vec2(x: 4.05, z: 1.5), Vec2(x: 0.25, z: 4.0)].map { spot in
            var layout = try changing(base, "floor-lamp-1") { $0.position = spot }
            let chair = try #require(layout.item("reading-chair-1"))
            let yaw = try #require(
                ProfileYaws.focalYaw(for: chair, zone: layout.zones[zone], in: context.room, layout: layout))
            layout = try changing(layout, "reading-chair-1") { $0.yawDegrees = yaw }
            return layout
        }
        let made = try proposals(
            await alternatives(.zone(id: "reading"), in: context, solve: returning(layouts, in: context.room)))
        #expect(!made.isEmpty)
        for proposal in made {
            guard case .rotate("reading-chair-1", let yaw) = operations(proposal).last else {
                Issue.record("The chair's turn is not last: \(operations(proposal))")
                continue
            }
            let steps = ProfileYaws.steps(in: context.room)
            #expect(
                steps.allSatisfy { DirectEdits.turn(from: $0, to: yaw) > RoomDirections.mergeTolerance })
        }
    }

    // MARK: - A zone's purpose

    @Test func changeZoneSetsThePurposeFirst() async throws {
        let context = try context()
        let made = try proposals(
            await EditResolver.resolve([.changeZoneIntent(zoneID: "reading", purpose: .conversation)], in: context))
        #expect(!made.isEmpty)
        for proposal in made {
            let operations = operations(proposal)
            #expect(operations.first == .setZonePurpose(zoneID: "reading", purpose: .conversation))
            #expect(operations.count > 1)
            #expect(proposal.layout.zone("reading")?.purpose == .conversation)
            #expect(proposal.title.hasPrefix("Set the reading zone to conversation and rearrange it"))
            #expect(proposal.stepName == "Set reading to Conversation")
            #expect(proposal.requested == .changeZoneIntent(zoneID: "reading", purpose: .conversation))
            for item in context.layout.items where item.zoneID != "reading" {
                #expect(proposal.layout.item(item.id) == item)
            }
        }
    }

    @Test func changeZoneWithNoAlternativeOffersThePurposeAlone() async throws {
        let context = try context()
        let solvedPurpose = Mutex<ZonePurpose?>(nil)
        let resolution = await AlternativeResolution.changeZone(
            zoneID: "reading", purpose: .work, base: context.layout, in: context, shouldStop: { false },
            solve: { input in
                solvedPurpose.withLock { $0 = input.intent.zones.first { $0.id == "reading" }?.purpose }
                return SolverOutput(
                    layouts: [], unplaced: [], failedRelationships: [], roomProblem: nil, evaluations: 0,
                    seed: input.seed)
            })
        #expect(solvedPurpose.withLock { $0 } == .work)
        let made = try proposals(resolution)
        #expect(made.count == 1)
        #expect(made.first.map(operations) == [.setZonePurpose(zoneID: "reading", purpose: .work)])
        #expect(made.first?.layout.items == context.layout.items)
        #expect(made.first?.title == "Set the reading zone to work")
        #expect(
            made.first?.notes == [
                "I found no other arrangement of the reading zone that differs enough and scores within 5% of this one."
            ])
    }

    @Test func changeZoneRefusesAnUnknownZoneAndItsOwnPurpose() async throws {
        let context = try context()
        #expect(
            await EditResolver.resolve([.changeZoneIntent(zoneID: "dining", purpose: .work)], in: context)
                == .refusal("dining is not a zone in this layout."))
        #expect(
            await EditResolver.resolve([.changeZoneIntent(zoneID: "reading", purpose: .reading)], in: context)
                == .refusal("The reading zone's purpose is already reading."))
    }

    // MARK: - Stopping

    /// The stand-in solver ends only when its task is canceled, so the test ends only when `shouldStop` cancels it.
    @Test func aCanceledSearchProposesNothing() async throws {
        let context = try context()
        let started = Mutex(false)
        let canceled = Mutex(false)
        let solve: AlternativeResolution.Solve = { input in
            started.withLock { $0 = true }
            while !Task.isCancelled { await Task.yield() }
            canceled.withLock { $0 = true }
            return SolverOutput(
                layouts: [], unplaced: [], failedRelationships: [], roomProblem: nil, evaluations: 0, seed: input.seed)
        }
        let stopped: @Sendable () -> Bool = { started.withLock { $0 } }
        #expect(
            await AlternativeResolution.proposals(
                scope: .room, base: context.layout, in: context, shouldStop: stopped, solve: solve) == .proposals([]))
        #expect(canceled.withLock { $0 })

        started.withLock { $0 = false }
        #expect(
            await AlternativeResolution.changeZone(
                zoneID: "reading", purpose: .work, base: context.layout, in: context, shouldStop: stopped, solve: solve)
                == .proposals([]))

        // A canceled calling task stops the solver itself.
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await AlternativeResolution.proposals(
                scope: .room, base: context.layout, in: context, shouldStop: { false })
        }
        #expect(await task.value == .proposals([]))
    }

    #if !DEBUG
        /// The whole room with the default options, which a debug build is too slow for.
        @Test func theWholeRoomHasAlternatives() async throws {
            let context = try context(options: SolverOptions(count: 6))
            let made = try proposals(await alternatives(.room, in: context))
            #expect(!made.isEmpty)
            for proposal in made {
                #expect(proposal.isValid)
                #expect(PieceFit.plainScore(proposal.report) >= 0.95 * PieceFit.plainScore(context.report) - 1e-9)
                #expect(proposal.layout.zones == context.layout.zones)
            }
        }
    #endif

    // MARK: - How far

    /// Whether some item of `ids` moved at least 0.5 m or turned at least 45° from `base`.
    private func moves(_ layout: Layout, from base: Layout, _ ids: [String]) throws -> Bool {
        try ids.contains { id in
            let before = try #require(base.item(id))
            let after = try #require(layout.item(id))
            return before.position.distance(to: after.position) >= 0.5 - 1e-9
                || DirectEdits.turn(from: before.yawDegrees, to: after.yawDegrees) >= 45 - 1e-9
        }
    }

    /// Four inches toward the wall changes which wall a chair stands against, and is no other arrangement.
    @Test func aNudgeIsNotAnotherArrangement() async throws {
        let context = try context()
        let nudged = try changing(context.layout, "reading-chair-1") { $0.position.x -= 0.1016 }
        let derived = try #require(
            LayoutIntent.derive(
                from: context.layout, scope: .item(id: "reading-chair-1"), in: context.room, profile: nil))
        let report = RuleCatalog.standard.evaluate(prepared: context.room, layout: nudged)
        #expect(report.isValid && PieceFit.plainScore(report) >= 0.95 * PieceFit.plainScore(context.report))
        try #require(
            AlternativeResolution.difference(context.layout, nudged, of: derived, room: context.room) >= 0.5)
        guard
            case .refusal = await alternatives(
                .item(id: "reading-chair-1"), in: context, solve: returning([nudged], in: context.room))
        else {
            Issue.record("A nudge of 4 inches was offered")
            return
        }
    }

    @Test func everyArrangementMovesAnItemHalfAMeterOrTurnsItAnEighth() async throws {
        let context = try context()
        for (scope, ids) in [
            (AlternativeScope.item(id: "reading-chair-1"), ["reading-chair-1"]),
            (.zone(id: "reading"), ["reading-chair-1", "floor-lamp-1"]),
        ] {
            guard case .proposals(let made) = await alternatives(scope, in: context) else { continue }
            for proposal in made {
                #expect(try moves(proposal.layout, from: context.layout, ids), "\(scope)")
            }
        }
    }

    /// The layout is sound: the request's own move is what fails.
    @Test func aFailureOfTheRequestsOwnIsNotTheLayouts() async throws {
        let context = try context()
        let crowd = RequestedEdit.move(
            itemID: "armchair-1", direction: .towardItem(itemID: "coffee-table-1"), distance: 1)
        let reason = "The rest of this request makes the layout fail a hard rule."
        for (search, words) in [
            (
                RequestedEdit.tryAlternative(scope: .item(id: "plant-1")),
                "I found no other arrangement of plant-1 that differs enough and scores within 5% of this one. \(reason)"
            ),
            (
                .changeZoneIntent(zoneID: "reading", purpose: .work),
                "I found no other arrangement of the reading zone that differs enough and scores within 5% of this one. \(reason)"
            ),
        ] {
            let made = try proposals(
                await EditResolver.resolve(
                    [crowd, search], in: context, shouldStop: { false }, solve: returning([], in: context.room)))
            #expect(made.first?.notes.last == words)
        }
        let failing = try self.context(fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing"))
        let alone = try proposals(
            await AlternativeResolution.changeZone(
                zoneID: "reading", purpose: .work, base: failing.layout, in: failing, shouldStop: { false },
                solve: returning([], in: failing.room)))
        #expect(
            alone.first?.notes == [
                "I found no other arrangement of the reading zone that differs enough and scores within 5% of this one. This layout fails a hard rule; "
                    + "repair it first."
            ])
    }
}
