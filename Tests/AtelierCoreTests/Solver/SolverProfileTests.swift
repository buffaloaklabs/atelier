import Foundation
import Testing

@testable import AtelierCore

/// The solver under a design profile (`SolverInput.profile`): a bounded term in what it maximizes, never a screen.
struct SolverProfileTests {
    private typealias S = SolverFixtures

    /// FNV-1a over `data`, 64 bits: a digest that needs nothing but Foundation.
    static func digest(_ data: Data) -> UInt64 {
        data.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01b3 }
    }

    /// The encoded `SolverOutput` of each fixture intent `SolverFixtures.names` holds, solved with
    /// `SolverFixtures.options` and seed 1 at the task's base (`b3e95e4`), by its digest: the sixteen at the defaults in a
    /// release build, the three small intents with small options in a debug build. Task 7's lookaheads changed eight
    /// release outputs, each where a lookahead now finds a pose or seat it did not before (`everyday-dining`,
    /// `keeping-the-table`, `dinner-party-hosts`, `everyday-open-plan`, `fireplace-gathering`, `game-night`,
    /// `family-movie-nights`, `keeping-the-sofa`), and those digests are the ones after it. Of the debug three, `keeping-the-sofa` changed:
    /// its kept sofa faces the coffee table the search places, and a table pose that breaks that facing now ranks after
    /// those that keep it (the same best layout, 0.914, and a second where there was one). Task 9 changed all nineteen:
    /// every layout's report gains `surfaceSupported`'s summary and findings, and with them removed each output is the
    /// one before it, the same layouts, scores and evaluations (entry 196); its fix round changed them again, when
    /// `gapToCeiling` became signed, with the same layouts, scores and evaluations. Task 10 changed the ten whose intents
    /// hold a `beside` or a `flanking` (release: `bay-window-reading`, `bedroom-office`, `calm-guest-room`,
    /// `keeping-the-bed`, `fireplace-gathering`, `tv-and-reading-corner`, `long-and-lean`, `family-movie-nights`,
    /// `keeping-the-sofa`, `keeping-the-desk`; debug: `keeping-the-sofa`, `keeping-the-desk`): their new preferences
    /// rank a lamp level with the front of its seat and a nightstand level with the bed's head first, and
    /// `fireplace-gathering` also states a relation it left out (`centeredOn` on the hearth). `calm-guest-room`'s intent
    /// is as at the base; its digest changed through its `flanking` alone. The task review's fix round counted
    /// `beside`'s front-of-side preference only beside a seat, which changed `bedroom-office` (its lamp beside a desk)
    /// again; its `flanking` still differs from the base. The four rules of entries 238 to 241 changed all nineteen:
    /// every report gains their summaries, and the new soft scores rerank the search. Their review's fix, which counts a
    /// screen behind a sofa only between its back and the entry's approach, changed `tv-and-reading-corner` again, with
    /// the same scores to three places and the same evaluations. Decision 272's two tiers changed the two office
    /// intents' debug outputs, through their shelves' `frontIsOpen` scores, and decision 275's `pendantHeadClearance`
    /// changed all three debug ones, whose reports gain its summary. Decisions 272 to 275 together changed all sixteen
    /// release outputs: every report gains the pendant rule's summary, and the two tiers, the dining walkway and the
    /// chair pitch rescore layouts and resize tables; the release digests were measured once, by `just solver-targets`,
    /// at the pendant rule's commit. The review's I1, which offers each table both lengths, changed `everyday-dining`
    /// and `everyday-open-plan` again, and its M4 and M7, a desk exempt under a pendant and a knee's score printed
    /// as a ratio, changed ten release outputs and both office intents' debug ones. Listing the narrower table length
    /// first (the coordinator's ruling on I1) changed `everyday-dining` and `everyday-open-plan` again.
    static let baseline: [String: UInt64] =
        S.isOptimized
        ? [
            "bedroom-bay--bay-window-reading": 0xd81c_5582_cc92_cf4d,
            "bedroom-bay--bedroom-office": 0x5bbd_d4ce_022d_bdea,
            "bedroom-rect--calm-guest-room": 0x73c2_1e53_3657_093b,
            "bedroom-rect--keeping-the-bed": 0x42aa_1687_4c10_41a6,
            "dining-rect--everyday-dining": 0x3171_3bea_c266_3836,
            "dining-rect--keeping-the-table": 0x87f4_26cc_2510_6fec,
            "living-dining-open--dinner-party-hosts": 0x8ed2_34bc_40ee_57eb,
            "living-dining-open--everyday-open-plan": 0x6a16_2c21_1977_0390,
            "living-l-shaped--fireplace-gathering": 0xfe7f_0f3d_22f0_6c10,
            "living-l-shaped--tv-and-reading-corner": 0x887a_2920_179d_c823,
            "living-narrow--game-night": 0x11ae_c8f7_94a3_cdc9,
            "living-narrow--long-and-lean": 0xb691_c48c_c160_e4c8,
            "living-rect--family-movie-nights": 0x0dbb_3960_e4ab_a5ba,
            "living-rect--keeping-the-sofa": 0xb49c_853a_7abb_1845,
            "office-small--keeping-the-desk": 0x46a7_6b27_e1ed_51a7,
            "office-small--video-calls": 0x283d_1c7e_039d_997c,
        ]
        : [
            "living-rect--keeping-the-sofa": 0x4a1e_470c_d7ac_524c,
            "office-small--keeping-the-desk": 0x43c5_28fb_8315_e2bb,
            "office-small--video-calls": 0xf8e3_dbfe_c823_4c1e,
        ]

    /// With no profile, every fixture intent's output is byte for byte what it was before profiles reached the search.
    /// Task 7 changes the solver with no profile and states which outputs change; it updates these digests.
    @Test(arguments: SolverFixtures.names)
    func noProfileSolveIsByteIdentical(intent name: String) async throws {
        let output = try await S.solved(name).output
        let data = try ContractCoding.encoder.encode(output)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("profileID") && !text.contains("\"fit\"") && !text.contains("objective"))
        #expect(Self.digest(data) == Self.baseline[name], "\(name): \(String(Self.digest(data), radix: 16))")
    }

    // MARK: What the search may not do for a profile

    /// Japandi's `plants` at most 1 against three optional plants: the term is bounded below `droppedItemPenalty`, so
    /// no tendency buys the drop of an optional item, and the fit reports the miss.
    @Test func aProfileDropsNoOptionalItemToMeetACount() async throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let intent = SolverProfileFixtures.livingWithThreeOptionalPlants()
        let japandi = ProfileTestSupport.profile(tendencies: [Tendency(measure: .plants, minimum: nil, maximum: 1)])
        let input = SolverInput(
            room: room, intent: intent, keptItems: [], seed: 1, createdAt: SolverFixtures.date,
            options: SolverFixtures.small, profile: japandi)
        let output = await LayoutSolver.solve(input)
        let best = try #require(output.layouts.first, "\(output.unplaced) \(output.notes)")
        #expect(best.droppedItemIDs.isEmpty)
        #expect(best.layout.items.filter { $0.kind == .plant }.count == 3)
        #expect(best.layout.provenance.profileID == japandi.id)
        let fit = ProfileFit.measure(best.layout, in: room, profile: japandi)
        #expect(fit.readings.first { $0.measure == .plants }?.inside == false)
        #expect(best.fit == fit)
    }

    /// The same three plants, required, under a profile that wants none: every one is placed.
    @Test func aProfileNeverDropsARequiredItem() async throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let intent = SolverProfileFixtures.livingWithThreeOptionalPlants(required: true)
        let none = ProfileTestSupport.profile(tendencies: [Tendency(measure: .plants, minimum: nil, maximum: 0)])
        let output = await LayoutSolver.solve(
            SolverInput(
                room: room, intent: intent, keptItems: [], seed: 1, createdAt: SolverFixtures.date,
                options: SolverFixtures.small, profile: none))
        let best = try #require(output.layouts.first, "\(output.unplaced) \(output.notes)")
        #expect(best.report.isValid)
        #expect(best.droppedItemIDs.isEmpty)
        for item in intent.items { #expect(best.layout.item(item.id) != nil, "\(item.id)") }
        #expect(best.fit?.readings.first { $0.measure == .plants }?.miss == 1)
    }

    /// A made-up 3 × 3 m room asked for `openFloor` of at least 0.85 around a sofa, two armchairs, a coffee table and a
    /// bookshelf, all required: no layout can meet it, and the solver still returns its best valid one, every required
    /// item placed, with the miss in the fit.
    @Test func anUnreachableTendencyStillReturnsAValidLayout() async throws {
        let room = try PreparedRoom(SolverProfileFixtures.smallSquareRoom())
        let intent = SolverProfileFixtures.crowdedSmallRoom()
        let open = ProfileTestSupport.profile(tendencies: [Tendency(measure: .openFloor, minimum: 0.85, maximum: nil)])
        let output = await LayoutSolver.solve(
            SolverInput(
                room: room, intent: intent, keptItems: [], seed: 1, createdAt: SolverFixtures.date,
                options: SolverProfileFixtures.roomier, profile: open))
        let best = try #require(output.layouts.first, "\(output.unplaced) \(output.notes)")
        #expect(best.report.isValid)
        for item in intent.items { #expect(best.layout.item(item.id) != nil, "\(item.id)") }
        let reading = try #require(best.fit?.readings.first { $0.measure == .openFloor })
        #expect(reading.inside == false)
        #expect((reading.miss ?? 0) > 0)
    }

    /// For every layout returned under a profile, the objective is the soft score less `profileTermWeight` × the fit's
    /// mean miss, so the soft score exceeds it by at most the weight.
    @Test func theProfileTermIsBoundedByItsWeight() async throws {
        let weight = RuleConstants.standard.profileTermWeight
        let bound = weight * (1 + RuleConstants.standard.profileMissTailShare)
        #expect(bound < RuleConstants.standard.droppedItemPenalty)
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let profiles = [
            ProfileTestSupport.profile(tendencies: [Tendency(measure: .plants, minimum: nil, maximum: 0)]),
            ProfileTestSupport.profile(tendencies: [
                Tendency(measure: .openFloor, minimum: 0.95, maximum: nil),
                Tendency(measure: .floated, minimum: 1, maximum: nil),
                Tendency(measure: .rugs, minimum: 3, maximum: nil),
            ]),
        ]
        for profile in profiles {
            let output = await LayoutSolver.solve(
                SolverInput(
                    room: room, intent: SolverProfileFixtures.livingWithThreeOptionalPlants(), keptItems: [], seed: 1,
                    createdAt: SolverFixtures.date, options: SolverFixtures.small, profile: profile))
            #expect(!output.layouts.isEmpty)
            for scored in output.layouts {
                let fit = try #require(scored.fit)
                let objective = try #require(scored.objective)
                let constants = RuleConstants.standard
                #expect(
                    abs(objective - (scored.report.softScore - weight * fit.searchMiss(constants: constants))) < 1e-12)
                #expect(scored.report.softScore - objective <= weight * (1 + constants.profileMissTailShare) + 1e-12)
                #expect(scored.report.softScore - objective >= -1e-12)
                #expect(scored.report.profileID == profile.id)
            }
        }
    }

    // MARK: What a profile asks for

    /// `fireplace-gathering` under a `symmetry` minimum of 0.75: the best layout is at least as symmetric as the plain
    /// one, and its fit misses no more. Release stage: at a debug build's small options the intent is not solved.
    ///
    /// A known issue from entries 238 to 241 until the pooled search of decision 1881, which also takes the plain
    /// search's layouts.
    @Test(.enabled(if: SolverFixtures.isOptimized))
    func aSymmetricProfileRaisesSymmetry() async throws {
        let name = "living-l-shaped--fireplace-gathering"
        var symmetric = ProfileTestSupport.profile(
            tendencies: [Tendency(measure: .symmetry, minimum: 0.75, maximum: nil)])
        // Only the symmetry target differs from no profile: no lean toward low pieces.
        symmetric.selection.heightBias = .standard
        let plain = try SolverRun(input: S.input(name)).run()
        var input = try S.input(name)
        input.profile = symmetric
        let output = await LayoutSolver.solve(input)
        let best = try #require(output.layouts.first)
        let plainBest = try #require(plain.layouts.first)
        let plainFit = ProfileFit.measure(plainBest.layout, in: input.room, profile: symmetric)
        let fit = try #require(best.fit)
        let value = fit.readings.first { $0.measure == .symmetry }?.value ?? 0
        let plainValue = plainFit.readings.first { $0.measure == .symmetry }?.value ?? 0
        #expect(fit.miss <= plainFit.miss + 1e-9)
        #expect(value >= plainValue - 1e-9, "\(value) against \(plainValue)")
    }

    /// `fireplace-gathering`'s hand intent under the shipped `classical-symmetry` profile: the search pairs the two
    /// armchairs across the hearth's axis, so each one's mismatch, as `symmetry` measures it, is at most 0.25. Release
    /// stage, as `aSymmetricProfileRaisesSymmetry` is.
    ///
    /// A known issue. The intent turns each armchair to face the coffee table, which stands before the sofa, so the
    /// chairs stand on the table's sides. Out of the room's wing, the shortest sofa, gap and table reach past
    /// `fireplaceClear`'s line, so the sofa's back stays in the wing, off the hearth's axis. A chair, table and chair
    /// row mirrored on the axis closes the walkway from the door to the passage and sets the chairs far apart, so such
    /// layouts are valid but score well below the search's best, by more than the profile term, which is bounded by
    /// design and reads no gradient past `symmetryReach`. `withKnownIssue` fails the test once the search pairs them.
    @Test(.enabled(if: SolverFixtures.isOptimized))
    func aClassicalProfileMirrorsTheArmchairs() async throws {
        let playbook = try Playbook.load(from: PlaybookTestSupport.repositoryPlaybook)
        let classical = try #require(playbook.profile(id: "classical-symmetry"))
        var input = try S.input("living-l-shaped--fireplace-gathering")
        input.profile = classical
        let output = await LayoutSolver.solve(input)
        let best = try #require(output.layouts.first, "\(output.unplaced) \(output.notes)")
        #expect(best.report.isValid)
        let mismatches = try #require(
            GroupTendencies.mismatches(TendencyInput(layout: best.layout, room: input.room)))
        let chairs = try ["armchair-1", "armchair-2"].map { id in
            (id, try #require(mismatches.first { $0.id == id }?.mismatch, "\(id) is in the main group"))
        }
        withKnownIssue("a mirrored chair, table and chair row scores below the best; see the doc comment") {
            for (id, mismatch) in chairs {
                #expect(mismatch <= 0.25, "\(id): \(mismatch)")
            }
        }
    }

    /// An intent whose sofa no relation puts against a wall, under a profile that floats every lounge seat: the sofa
    /// stands floated.
    @Test func aFloatedProfileFloatsTheSofaWhenTheIntentAllows() async throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let floated = ProfileTestSupport.profile(tendencies: [Tendency(measure: .floated, minimum: 1, maximum: nil)])
        let output = await LayoutSolver.solve(
            SolverInput(
                room: room, intent: SolverProfileFixtures.freeSofa(), keptItems: [], seed: 1,
                createdAt: SolverFixtures.date, options: SolverFixtures.small, profile: floated))
        let best = try #require(output.layouts.first, "\(output.unplaced) \(output.notes)")
        let sofa = try #require(best.layout.item("sofa-1"))
        #expect(
            SpaceTendencies.isFloated(sofa, walls: room.room.walls, constants: room.constants),
            "\(sofa.position) at \(sofa.yawDegrees)°")
        #expect(best.fit?.readings.first { $0.measure == .floated }?.inside == true)
    }

    /// Without `allowsRugsOffDirections` every returned rug stands on one of the room's allowed yaws; with it, a rug may
    /// stand `profileRugTurn` off them, and the proposer offers it so. Every other item stays on the room's yaws in both.
    @Test func aRugTurnsOnlyUnderAProfileThatAllowsIt() async throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let yaws = room.directions.yaws
        let turn = room.constants.profileRugTurn
        func onRoomYaws(_ yaw: Double) -> Bool {
            yaws.contains { RoomDirections.difference($0, yaw, period: 360) <= 1e-6 }
        }
        let tendencies = [Tendency(measure: .rugsOffDirections, minimum: 1, maximum: nil)]
        for allows in [false, true] {
            let profile = ProfileTestSupport.profile(tendencies: tendencies, allowsRugsOffDirections: allows)
            let output = await LayoutSolver.solve(
                SolverInput(
                    room: room, intent: SolverProfileFixtures.seatsOnARug(), keptItems: [], seed: 1,
                    createdAt: SolverFixtures.date, options: SolverFixtures.small, profile: profile))
            #expect(!output.layouts.isEmpty, "\(output.unplaced) \(output.notes)")
            for scored in output.layouts {
                for item in scored.layout.items {
                    if item.kind == .rug && allows {
                        let turned = yaws.contains { yaw in
                            [yaw + turn, yaw - turn].contains {
                                RoomDirections.difference($0, item.yawDegrees, period: 360) <= 1e-6
                            }
                        }
                        #expect(onRoomYaws(item.yawDegrees) || turned, "\(item.id) at \(item.yawDegrees)°")
                    } else {
                        #expect(onRoomYaws(item.yawDegrees), "\(item.id) at \(item.yawDegrees)° (allows: \(allows))")
                    }
                }
            }
        }
        // The proposer offers the rug turned only under the flag.
        let sofa = RelationFixtures.item("sofa-1", .sofa, width: 2, depth: 0.9, x: 2.1, z: 4.3, yaw: 180, zone: "zone")
        let intent = SolverProfileFixtures.seatsOnARug()
        let rug = try #require(intent.items.first { $0.kind == .rug })
        for allows in [false, true] {
            var generator = SeededGenerator(seed: 1)
            let poses = PoseProposer.poses(
                for: rug, size: ItemSize(width: 2.4, depth: 1.7, height: 0.01), relationships: intent.relationships,
                zones: intent.zones, placed: [sofa], in: room, directions: room.directions, generator: &generator,
                limit: 40, profile: ProfileTestSupport.profile(allowsRugsOffDirections: allows))
            #expect(!poses.isEmpty)
            #expect(poses.contains { !onRoomYaws($0.yawDegrees) } == allows, "\(poses.map(\.yawDegrees))")
        }
    }

    // MARK: Angled furniture (Amendments, A2)

    /// Under a profile that allows angled furniture, an armchair out in the room is offered, beside each pose's own
    /// yaw, the two 15° steps either side of it and the yaw facing its zone's focal point, after the room's own yaws.
    @Test func anAngledProfileOffersFifteenDegreeStepsAndTheFocalYaw() throws {
        let (room, chair, zones, placed) = try SolverProfileFixtures.chairFacingATV()
        let angled = ProfileTestSupport.profile(allowsAngledFurniture: true)
        var generator = SeededGenerator(seed: 1)
        let poses = PoseProposer.poses(
            for: chair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.9),
            relationships: [.inRoom(item: chair.id)], zones: zones, placed: placed, in: room,
            directions: room.directions, generator: &generator, limit: 1000, profile: angled)
        let roomYaws = room.directions.yaws
        func on(_ yaws: [Double], _ yaw: Double) -> Bool {
            yaws.contains { RoomDirections.difference($0, yaw, period: 360) <= 1e-6 }
        }
        let first = try #require(poses.first)
        #expect(on(roomYaws, first.yawDegrees), "the room's own yaws come first")
        let here = poses.filter { $0.position.distance(to: first.position) < 1e-9 }.map(\.yawDegrees)
        for step in [first.yawDegrees + 15, first.yawDegrees - 15] {
            #expect(on(here, step), "\(step) among \(here)")
        }
        let zone = zones.first.map { Zone(id: $0.id, purpose: $0.purpose, focalPoint: $0.focalPoint) }
        var standing = PlacedItem(
            id: chair.id, kind: chair.kind, name: chair.id, size: ItemSize(width: 0.8, depth: 0.8, height: 0.9),
            position: first.position, yawDegrees: first.yawDegrees, placedBy: .solver, zoneID: chair.zoneID)
        let layout = RelationFixtures.layout(room.room, placed + [standing], zones: zone.map { [$0] } ?? [])
        let focal = try #require(ProfileYaws.focalYaw(for: standing, zone: zone, in: room, layout: layout))
        #expect(!on(roomYaws + ProfileYaws.steps(in: room), focal), "the fixture's bearing is off every grid yaw")
        #expect(on(here, focal), "\(focal) among \(here)")
        standing.yawDegrees = focal
        #expect(on(ProfileYaws.yaws(for: standing, zone: zone, in: room, layout: layout, profile: angled), focal))
        // Every pose is on the profile's set where it stands.
        for pose in poses {
            standing.position = pose.position
            standing.yawDegrees = pose.yawDegrees
            let set = ProfileYaws.yaws(for: standing, zone: zone, in: room, layout: layout, profile: angled)
            #expect(on(set, pose.yawDegrees), "\(pose)")
        }
    }

    /// With no profile, or one that does not allow angled furniture (and targets no turned pieces), the proposer
    /// offers the room's yaws alone, and exactly the poses it offers with no profile.
    @Test func noAngledProfileOffersOnlyTheRoomsYaws() throws {
        let (room, chair, zones, placed) = try SolverProfileFixtures.chairFacingATV()
        func propose(_ profile: DesignProfile?) -> [Pose] {
            var generator = SeededGenerator(seed: 1)
            return PoseProposer.poses(
                for: chair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.9),
                relationships: [.inRoom(item: chair.id)], zones: zones, placed: placed, in: room,
                directions: room.directions, generator: &generator, limit: 1000, profile: profile)
        }
        let plain = propose(nil)
        #expect(!plain.isEmpty)
        for pose in plain {
            #expect(
                room.directions.yaws.contains { RoomDirections.difference($0, pose.yawDegrees, period: 360) <= 1e-6 })
        }
        let square = ProfileTestSupport.profile(
            tendencies: [Tendency(measure: .plants, minimum: 1, maximum: nil)], allowsAngledFurniture: false)
        #expect(propose(square) == plain)
    }

    /// Every yaw returned under a profile that allows angled furniture is a room's yaw, a 15° step or the yaw facing
    /// the item's zone's focal point from where it stands, for every layout of every small intent and a made-up
    /// living room.
    @Test func everyReturnedYawIsInTheProfilesSet() async throws {
        let angled = ProfileTestSupport.profile(
            tendencies: [Tendency(measure: .angledPieces, minimum: 0.5, maximum: nil)], allowsAngledFurniture: true)
        var inputs = try S.names.prefix(S.isOptimized ? 16 : 3).map { name -> SolverInput in
            var input = try S.input(name)
            input.profile = angled
            return input
        }
        let (room, _, _, _) = try SolverProfileFixtures.chairFacingATV()
        inputs.append(
            SolverInput(
                room: room, intent: SolverProfileFixtures.armchairsFacingATV(), keptItems: [], seed: 1,
                createdAt: SolverFixtures.date, options: SolverFixtures.small, profile: angled))
        var offTheRoomsYaws = 0
        for input in inputs {
            let output = await LayoutSolver.solve(input)
            #expect(!output.layouts.isEmpty, "\(output.unplaced) \(output.notes)")
            let keptIDs = Set(input.keptItems.map(\.id))
            for scored in output.layouts {
                for item in scored.layout.items where !keptIDs.contains(item.id) {
                    let zone = item.zoneID.flatMap { scored.layout.zone($0) }
                    // The one set `ProfileYaws` gives where the item stands, as every reader checks it.
                    let allowed =
                        ProfileYaws.yaws(for: item, zone: zone, in: input.room, layout: scored.layout, profile: angled)
                    #expect(
                        allowed.contains { RoomDirections.difference($0, item.yawDegrees, period: 360) <= 1e-6 },
                        "\(item.id) at \(item.yawDegrees)°")
                    if !input.room.directions.yaws.contains(where: {
                        RoomDirections.difference($0, item.yawDegrees, period: 360) <= 1e-6
                    }) {
                        offTheRoomsYaws += 1
                    }
                }
            }
        }
        #expect(offTheRoomsYaws > 0, "no returned item stands off the room's yaws")
    }

    /// The search's graded miss equals the reported miss inside the scale, keeps rising past the cap, strictly and
    /// saturating below `1 + profileMissTailShare`, and leaves `ProfileFit.miss` as it was.
    @Test func theSearchMissKeepsRisingPastTheCap() {
        let constants = RuleConstants.standard
        let profile = ProfileTestSupport.profile(tendencies: [Tendency(measure: .symmetry, minimum: 0.75, maximum: nil)]
        )
        func fit(_ symmetry: Double) -> ProfileFit {
            ProfileFit.fit(TendencyReadings([.symmetry: symmetry]), profile: profile, constants: constants)
        }
        for value in [0.75, 0.7, 0.6, 0.5] {
            #expect(abs(fit(value).searchMiss(constants: constants) - fit(value).miss) < 1e-12, "\(value)")
        }
        let far = [0.5, 0.4, 0.28, 0.11, 0.0].map { fit($0) }
        #expect(far.allSatisfy { $0.miss == 1 })
        let graded = far.map { $0.searchMiss(constants: constants) }
        for (a, b) in zip(graded, graded.dropFirst()) { #expect(b > a, "\(graded)") }
        #expect(graded.allSatisfy { $0 < 1 + constants.profileMissTailShare })
    }

    // MARK: Yaws through the climb and the final check

    /// A lounge seat on its focal yaw: when the climb translates it, or translates the focal item, the seat is turned
    /// to face the focal point again and is among the items the move changed.
    @Test func aMoveReaimsASeatOnItsFocalYaw() throws {
        let (room, chair, zones, placed) = try SolverProfileFixtures.chairFacingATV()
        let angled = ProfileTestSupport.profile(allowsAngledFurniture: true)
        let intent = SolverFixtures.intent(
            [SolverFixtures.item("tv-1", .tv, mount: .wall), chair], [], zones: zones)
        let search = SolverSearch(
            intent: intent, kept: [], room: room, options: S.small, workers: 1,
            provenance: LayoutProvenance(path: .intent, createdAt: S.date), profile: angled)
        let zone = zones.first.map { Zone(id: $0.id, purpose: $0.purpose, focalPoint: $0.focalPoint) }
        var seat = RelationFixtures.item(
            "armchair-1", .armchair, width: 0.8, depth: 0.8, height: 0.9, x: 2.6, z: 3.1, zone: "zone")
        var layout = RelationFixtures.layout(room.room, placed + [seat], zones: zone.map { [$0] } ?? [])
        let focal = try #require(ProfileYaws.focalYaw(for: seat, zone: zone, in: room, layout: layout))
        seat.yawDegrees = focal
        layout.items[1] = seat
        #expect(search.yawIsAllowed(seat, in: layout))
        #expect(!room.directions.yaws.contains { RoomDirections.difference($0, focal, period: 360) <= 1e-6 })
        let climber = HillClimb(search: search)
        for move in [
            HillClimb.Move.translate("armchair-1", Vec2(x: 0.1, z: 0)), .translate("tv-1", Vec2(x: 0, z: 0.1)),
        ] {
            let (moved, changed, reaimed) = try #require(climber.applyCounting(move, to: layout, supports: [:]))
            let after = try #require(moved.item("armchair-1"))
            let expected = try #require(ProfileYaws.focalYaw(for: after, zone: zone, in: room, layout: moved))
            #expect(abs(RoomDirections.difference(after.yawDegrees, expected, period: 360)) < 1e-6, "\(move)")
            #expect(RoomDirections.difference(after.yawDegrees, focal, period: 360) > 1e-6, "\(move)")
            #expect(changed.contains("armchair-1"), "\(move)")
            #expect(search.yawIsAllowed(after, in: moved))
            if case .translate("tv-1", _) = move { #expect(reaimed == 1) }
        }
    }

    /// What rests on a seat turns with it (decision 2000): a cushion keeps its place in the chair's frame, and a cushion
    /// that is locked holds the chair still.
    @Test func aReaimedSeatTakesWhatRestsOnItAlong() throws {
        let (room, chair, zones, placed) = try SolverProfileFixtures.chairFacingATV()
        let angled = ProfileTestSupport.profile(allowsAngledFurniture: true)
        let intent = SolverFixtures.intent(
            [SolverFixtures.item("tv-1", .tv, mount: .wall), chair], [], zones: zones)
        let search = SolverSearch(
            intent: intent, kept: [], room: room, options: S.small, workers: 1,
            provenance: LayoutProvenance(path: .intent, createdAt: S.date), profile: angled)
        let zone = zones.first.map { Zone(id: $0.id, purpose: $0.purpose, focalPoint: $0.focalPoint) }
        var seat = RelationFixtures.item(
            "armchair-1", .armchair, width: 0.8, depth: 0.8, height: 0.9, x: 2.6, z: 3.1, zone: "zone")
        var layout = RelationFixtures.layout(room.room, placed + [seat], zones: zone.map { [$0] } ?? [])
        seat.yawDegrees = try #require(ProfileYaws.focalYaw(for: seat, zone: zone, in: room, layout: layout))
        // Faced from there, then dragged 0.3 m with its cushion, neither turned.
        seat.position = seat.position + Vec2(x: 0.3, z: 0)
        seat.seatHeight = Stacking.seatHeight
        layout.items[1] = seat
        let inFrame = Vec2(x: 0.05, z: -0.12)
        var cushion = RelationFixtures.item(
            "cushion-1", .other, width: 0.45, depth: 0.15, height: 0.4, x: 0, z: 0, yaw: seat.yawDegrees,
            mount: .surface, elevation: Stacking.seatHeight)
        cushion.position = seat.position + inFrame.rotated(byDegrees: seat.yawDegrees)
        cushion.placedBy = .user
        layout.items.append(cushion)
        let supports = Resting.supports(of: layout.items, tolerance: room.constants.restingTolerance)
        #expect(supports == ["cushion-1": "armchair-1"])
        #expect(!search.yawIsAllowed(seat, in: layout))

        let climber = HillClimb(search: search)
        let move = HillClimb.Move.translate("tv-1", Vec2(x: 0, z: 0.1))
        let (moved, changed, reaimed) = try #require(climber.applyCounting(move, to: layout, supports: supports))
        let chairAfter = try #require(moved.item("armchair-1"))
        let after = try #require(moved.item("cushion-1"))
        #expect(RoomDirections.difference(chairAfter.yawDegrees, seat.yawDegrees, period: 360) > 1)
        let frame = (after.position - chairAfter.position).rotated(byDegrees: -chairAfter.yawDegrees)
        #expect((frame - inFrame).length < 1e-9)
        #expect(RoomDirections.difference(after.yawDegrees, chairAfter.yawDegrees, period: 360) < 1e-9)
        #expect((0..<360).contains(after.yawDegrees))
        #expect(changed.contains("cushion-1") && reaimed == 2)
        #expect(Resting.supports(of: moved.items, tolerance: room.constants.restingTolerance) == supports)

        layout.items[2].locked = true
        let (held, _, none) = try #require(climber.applyCounting(move, to: layout, supports: supports))
        #expect(held.item("armchair-1") == seat && held.item("cushion-1") == layout.items[2])
        #expect(none == 0)
    }

    /// `returnable` drops a layout whose seat stands on a yaw that faced its focal point from elsewhere, and says why.
    @Test func returnableDropsALayoutOnAStaleYaw() throws {
        let (room, chair, zones, placed) = try SolverProfileFixtures.chairFacingATV()
        let angled = ProfileTestSupport.profile(allowsAngledFurniture: true)
        let intent = SolverFixtures.intent(
            [SolverFixtures.item("tv-1", .tv, mount: .wall), chair], [], zones: zones)
        let search = SolverSearch(
            intent: intent, kept: [], room: room, options: S.small, workers: 1,
            provenance: LayoutProvenance(path: .intent, createdAt: S.date), profile: angled)
        let zone = zones.first.map { Zone(id: $0.id, purpose: $0.purpose, focalPoint: $0.focalPoint) }
        var seat = RelationFixtures.item(
            "armchair-1", .armchair, width: 0.8, depth: 0.8, height: 0.9, x: 2.6, z: 3.1, zone: "zone")
        var layout = RelationFixtures.layout(room.room, placed + [seat], zones: zone.map { [$0] } ?? [])
        seat.yawDegrees = try #require(ProfileYaws.focalYaw(for: seat, zone: zone, in: room, layout: layout))
        // Faced from here, then moved 0.3 m without turning.
        seat.position = seat.position + Vec2(x: 0.3, z: 0)
        layout.items[1] = seat
        #expect(!search.yawIsAllowed(seat, in: layout))
        let report = search.evaluate(layout, mode: .full)
        try #require(report.isValid)
        let scored = ScoredLayout(
            layout: layout, report: report, repairLog: [], droppedItemIDs: [], preferencesMet: 0, preferencesTotal: 0)
        let (kept, _, reasons) = search.returnable([scored])
        #expect(kept.isEmpty)
        #expect(reasons.count == 1 && reasons[0].contains("armchair-1"), "\(reasons)")
        // Faced from where it stands, it is returned.
        var fixed = layout
        fixed.items[1].yawDegrees = try #require(
            ProfileYaws.focalYaw(for: fixed.items[1], zone: zone, in: room, layout: fixed))
        let fixedScored = ScoredLayout(
            layout: fixed, report: search.evaluate(fixed, mode: .full), repairLog: [], droppedItemIDs: [],
            preferencesMet: 0, preferencesTotal: 0)
        #expect(search.returnable([fixedScored]).layouts.count == 1)
    }

    /// Under a profile that allows angled furniture, `faces` and `facesFocalPoint` accept the item's yaw of its
    /// `ProfileYaws` set toward the target as well as the room's; without the flag, only the room's.
    @Test func facingAcceptsTheProfilesYawOnlyUnderTheFlag() throws {
        let (room, _, zones, placed) = try SolverProfileFixtures.chairFacingATV()
        let zone = zones.first.map { Zone(id: $0.id, purpose: $0.purpose, focalPoint: $0.focalPoint) }
        var seat = RelationFixtures.item(
            "armchair-1", .armchair, width: 0.8, depth: 0.8, height: 0.9, x: 2.6, z: 3.1, zone: "zone")
        var layout = RelationFixtures.layout(room.room, placed + [seat], zones: zone.map { [$0] } ?? [])
        let focal = try #require(ProfileYaws.focalYaw(for: seat, zone: zone, in: room, layout: layout))
        let roomFacing = room.directions.facing(
            from: seat.position, toward: try #require(placed.first).footprint.frontEdge.midpoint)
        for relationship in [
            Relationship.facesFocalPoint(item: "armchair-1", distanceRange: nil),
            .faces(item: "armchair-1", target: .item(id: "tv-1"), distanceRange: nil),
        ] {
            for (yaw, angled, holds) in [
                (focal, true, true), (focal, false, false), (roomFacing, false, true), (roomFacing, true, true),
                (Angle.normalized(focal + 30), true, false),
            ] {
                seat.yawDegrees = yaw
                layout.items[1] = seat
                let check = RelationGeometry.check(
                    relationship, in: layout, room: room, directions: room.directions, constants: .standard,
                    angledFurniture: angled)
                #expect((check.status != .broken) == holds, "\(relationship.tag) at \(yaw)° angled \(angled)")
            }
        }
    }

    // MARK: Determinism

    @Test func sameSeedSameOutputUnderAProfile() async throws {
        let profile = SolverProfileFixtures.everyTarget()
        var input = try S.input("office-small--video-calls")
        input.profile = profile
        let first = await LayoutSolver.solve(input)
        let second = await LayoutSolver.solve(input)
        #expect(!first.layouts.isEmpty)
        #expect(try ContractCoding.encoder.encode(first) == ContractCoding.encoder.encode(second))
    }

    @Test func outputUnderAProfileDoesNotDependOnWorkerCount() async throws {
        let profile = SolverProfileFixtures.everyTarget()
        var one = try S.input("office-small--keeping-the-desk")
        one.profile = profile
        one.options.workers = 1
        var eight = one
        eight.options.workers = 8
        let a = await LayoutSolver.solve(one)
        let b = await LayoutSolver.solve(eight)
        #expect(!a.layouts.isEmpty)
        #expect(try ContractCoding.encoder.encode(a) == ContractCoding.encoder.encode(b))
    }

    // MARK: Sizes

    /// A profile that leans low gives every size the lowest height in its range, at the same footprints as with no
    /// profile, so no smaller footprint comes with a taller piece (decision 850).
    @Test func aLowProfileOffersTheLowestHeightAtEveryFootprint() {
        let item = IntentFixtures.intentItem("sofa-1", .sofa)
        let plain = SizeChooser.sizes(for: item, slots: [])
        let low = SizeChooser.sizes(for: item, slots: [], lowFirst: true)
        #expect(plain.first?.height == 0.9)
        #expect(low.map(\.height) == Array(repeating: 0.75, count: low.count))
        #expect(low.map(\.width) == plain.map(\.width))
        #expect(low.map(\.depth) == plain.map(\.depth))
        for (lowSize, plainSize) in zip(low, plain) { #expect(lowSize.height <= plainSize.height) }
        #expect(SizeChooser.prefersLow(ProfileTestSupport.profile()))  // its selection leans low
        #expect(!SizeChooser.prefersLow(nil))
        var standard = ProfileTestSupport.profile(tendencies: [Tendency(measure: .lowness, minimum: 0.6, maximum: nil)])
        standard.selection.heightBias = .standard
        #expect(SizeChooser.prefersLow(standard))
        standard.tendencies = []
        #expect(!SizeChooser.prefersLow(standard))
    }

    /// Under a profile that wants low pieces, the best layout reads no less low than the no-profile one for the same
    /// intent and seed: sizes under a low lean never pair a smaller footprint with a taller piece (decision 850).
    /// Japandi's `lowness` minimum and low height bias, every fixture intent `SolverFixtures.names` holds whose layouts
    /// hold a piece `lowness` reads.
    @Test(arguments: SolverFixtures.names)
    func aLowProfileReadsNoLessLowThanNone(intent name: String) async throws {
        let playbook = try Playbook.load(from: PlaybookTestSupport.repositoryPlaybook)
        let japandi = try #require(playbook.profile(id: "japandi"))
        #expect(SizeChooser.prefersLow(japandi))
        let plain = try await S.solved(name)
        var input = try S.input(name)
        input.profile = japandi
        let low = await LayoutSolver.solve(input)
        guard let plainBest = plain.output.layouts.first, let lowBest = low.layouts.first else { return }
        let without = TendencyReadings.measure(plainBest.layout, in: plain.room)[.lowness]
        let with = TendencyReadings.measure(lowBest.layout, in: plain.room)[.lowness]
        guard let without, let with else { return }
        #expect(with >= without - 1e-9, "\(name): lowness \(with) under japandi against \(without) with none")
    }

    /// The beam reads only the pose measures on a partial layout; the counts and `openFloor` wait for a complete one.
    @Test func partialLayoutsAreJudgedOnPoseMeasuresAlone() throws {
        #expect(
            TendencyMeasure.allCases.filter(\.isPoseMeasure)
                == [
                    .symmetry, .focalAxisOffset, .floated, .lowness, .tallPiecesAgainstWalls, .rugsOffDirections,
                    .angledPieces,
                    .storageWalls, .casesUnderWindows, .diningGap,
                ])
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let profile = ProfileTestSupport.profile(tendencies: [Tendency(measure: .plants, minimum: 5, maximum: nil)])
        let search = SolverSearch(
            intent: DesignIntent(zones: [], items: [], relationships: [], rationale: ""), kept: [], room: room,
            options: S.small, workers: 1, provenance: layout.provenance, profile: profile)
        let report = search.evaluate(layout, mode: .scores)
        #expect(search.objective(report, of: layout, complete: false) == report.softScore)
        #expect(search.objective(report, of: layout) < report.softScore)
    }
}

/// Made-up intents and rooms for the profile tests.
enum SolverProfileFixtures {
    private typealias S = SolverFixtures

    /// Options with room to repair a crowded room: `SolverFixtures.small` with a budget of 1,500 and a wider beam.
    static let roomier = SolverOptions(
        count: 1, beamWidth: 8, posesPerItem: 10, hillClimbSteps: 10, evaluationBudget: 1500, workers: 2)

    /// A sofa against a wall, a coffee table in front of it and three plants, each `required: false` unless
    /// `required`, in a conversation zone.
    static func livingWithThreeOptionalPlants(required: Bool = false) -> DesignIntent {
        S.intent(
            [
                S.item("sofa-1", .sofa, anchor: true),
                S.item("coffee-table-1", .coffeeTable),
                S.item("plant-1", .plant, required: required),
                S.item("plant-2", .plant, required: required),
                S.item("plant-3", .plant, required: required),
            ],
            [
                .againstWall(item: "sofa-1", wallID: nil),
                .inFrontOf(item: "coffee-table-1", target: .item(id: "sofa-1"), gapRange: nil),
            ])
    }

    /// A sofa with no relation that puts it against a wall, its coffee table in front of it and an armchair facing it.
    static func freeSofa() -> DesignIntent {
        S.intent(
            [
                S.item("sofa-1", .sofa, width: 1.8...2.0, anchor: true),
                S.item("coffee-table-1", .coffeeTable),
                S.item("armchair-1", .armchair),
            ],
            [
                .inFrontOf(item: "coffee-table-1", target: .item(id: "sofa-1"), gapRange: nil),
                .faces(item: "armchair-1", target: .item(id: "sofa-1"), distanceRange: nil),
            ])
    }

    /// A sofa against a wall, an armchair facing it and a rug both stand on with their front legs.
    static func seatsOnARug() -> DesignIntent {
        S.intent(
            [
                S.item("sofa-1", .sofa, width: 1.8...2.0, anchor: true),
                S.item("armchair-1", .armchair),
                S.item("rug-1", .rug, width: 1.6...2.6, depth: 1.2...2.0),
            ],
            [
                .againstWall(item: "sofa-1", wallID: nil),
                .faces(item: "armchair-1", target: .item(id: "sofa-1"), distanceRange: nil),
                .onRug(items: ["sofa-1", "armchair-1"], rug: "rug-1", legs: .front),
            ])
    }

    /// A made-up 3 × 3 m room with a door in its first wall.
    static func smallSquareRoom() throws -> Room {
        try makeRoom(
            id: "small-square",
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 3), Vec2(x: 3, z: 3), Vec2(x: 3, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-1", offset: 0.1, width: 0.8, sillHeight: 0, height: 2.03,
                    swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ]
        ).validated()
    }

    /// A sofa, two armchairs, a coffee table and a bookshelf, all required, for `smallSquareRoom`.
    static func crowdedSmallRoom() -> DesignIntent {
        S.intent(
            [
                S.item("sofa-1", .sofa, width: 1.4...1.6, depth: 0.8...0.85, anchor: true),
                S.item("armchair-1", .armchair, width: 0.6...0.7, depth: 0.6...0.7),
                S.item("armchair-2", .armchair, width: 0.6...0.7, depth: 0.6...0.7),
                S.item("coffee-table-1", .coffeeTable, width: 0.7...0.8, depth: 0.4...0.5),
                S.item("bookshelf-1", .bookshelf, width: 0.6...0.7, depth: 0.25...0.3),
            ],
            [
                .againstWall(item: "sofa-1", wallID: nil),
                .inFrontOf(item: "coffee-table-1", target: .item(id: "sofa-1"), gapRange: nil),
                .againstWall(item: "bookshelf-1", wallID: nil),
            ])
    }

    /// `living-rect` with a TV hung on `wall-1`, the focal point of a conversation zone, and an armchair
    /// for that zone with nothing that sets its facing: the TV stands off center, so the bearing to it from most floor
    /// points is off every room yaw and 15° step.
    static func chairFacingATV() throws -> (PreparedRoom, ItemIntent, [ZoneIntent], [PlacedItem]) {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let tv = RelationFixtures.item(
            "tv-1", .tv, width: 1.2, depth: 0.08, height: 0.7, x: 0.06, z: 0.85, yaw: 90, zone: "zone", mount: .wall,
            elevation: 0.95)
        let zones = [ZoneIntent(id: "zone", purpose: .conversation, focalPoint: .item(id: "tv-1"))]
        return (room, S.item("armchair-1", .armchair), zones, [tv])
    }

    /// Two armchairs out in `living-rect`, in a zone whose focal point is a TV hung on `wall-1`.
    static func armchairsFacingATV() -> DesignIntent {
        S.intent(
            [
                S.item(
                    "tv-1", .tv, width: 1.0...1.2, depth: 0.05...0.08, height: 0.6...0.7, anchor: true, mount: .wall),
                S.item("armchair-1", .armchair),
                S.item("armchair-2", .armchair),
            ],
            [.againstWall(item: "tv-1", wallID: "wall-1"), .inRoom(item: "armchair-1"), .inRoom(item: "armchair-2")],
            zones: [ZoneIntent(id: "zone", purpose: .conversation, focalPoint: .item(id: "tv-1"))])
    }

    /// A profile that targets every reading at once, angled furniture and turned rugs allowed.
    static func everyTarget() -> DesignProfile {
        ProfileTestSupport.profile(
            tendencies: TendencyMeasure.allCases.map { measure in
                measure.unit == .ratio
                    ? Tendency(measure: measure, minimum: 0.5, maximum: 0.9)
                    : Tendency(measure: measure, minimum: 1, maximum: 2)
            }, allowsRugsOffDirections: true, allowsAngledFurniture: true)
    }
}
