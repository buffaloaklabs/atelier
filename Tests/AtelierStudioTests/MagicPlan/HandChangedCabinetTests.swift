import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A room update and Find Built-Ins over cabinets the owner changed, removed or added by hand (decisions 1726 to
/// 1728), over the made-up before and after plans with cabinets: `baseCabinet-1` stays where it was in the newer plan,
/// `baseCabinet-2` moves 1 m, `baseCabinet-3` is gone, and one is new.
struct HandChangedCabinetTests {
    private typealias UID = SyntheticMagicPlanUpdate.CabinetUID

    private let navy = SurfaceFinish(kind: .paint, name: "Hale Navy", source: .lab)

    /// Records `answer` on the fixture's room, as the studio does.
    private func answer(_ answer: RoomAnswer, in fixture: CabinetUpdateHouse) throws {
        let store = try fixture.store
        let room = try store.room()
        try store.replaceRoom(
            with: try room.answering(answer), expecting: room,
            recording: HistoryEntry(
                timestamp: UpdateTestHouse.afterDate, variant: "main", roomAnswer: answer, actor: .user))
    }

    /// Changes the feature `id` of the fixture's room by hand.
    private func change(
        _ id: String, in fixture: CabinetUpdateHouse, _ change: (inout FixedFeature) -> Void
    ) throws {
        var feature = try #require(try fixture.store.room().fixedFeature(id))
        change(&feature)
        try answer(.setFixedFeatures([feature]), in: fixture)
    }

    private func remove(_ id: String, uid: String, in fixture: CabinetUpdateHouse) throws {
        try answer(.removeFixedFeatures(featureIDs: [id], sourceUIDs: [id: uid]), in: fixture)
    }

    /// Adds `lines` to the end of the room's history as they are.
    private func append(_ lines: [String], in fixture: CabinetUpdateHouse) throws {
        let file = try fixture.store.url.appending(path: "history.jsonl")
        let earlier = (try? Data(contentsOf: file)) ?? Data()
        try (earlier + Data(lines.map { $0 + "\n" }.joined().utf8)).write(to: file)
    }

    private let newerLine = "{\"schemaVersion\":\(HistoryEntry.currentSchemaVersion + 1)}"

    // MARK: Moved by hand

    @Test func aMovedCabinetMagicPlanLeftAloneIsKeptWithNoQuestion() throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        try change("baseCabinet-1", in: fixture) { $0.height = 0.95 }
        let moved = try #require(try fixture.store.room().fixedFeature("baseCabinet-1"))
        // Even when its box is somehow asked for.
        for choices in [RoomUpdateChoices.defaults, RoomUpdateChoices(features: [UID.kept: true])] {
            let plan = try fixture.review(choices: choices).plan
            #expect(plan.features.contains(.keptAsYours(featureID: "baseCabinet-1")))
            #expect(plan.room.fixedFeature("baseCabinet-1") == moved)
            #expect(!RoomUpdateText.featureGroups(plan).flatMap(\.proposalIDs).contains(UID.kept))
            #expect(RoomUpdateText.featuresWithoutBoxes(plan).contains("baseCabinet-1 kept as you set it"))
        }
    }

    @Test func oneMagicPlanMovedTooIsOfferedUnchecked() throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        try change("baseCabinet-2", in: fixture) { $0.footprint.center.x += 0.2 }
        let moved = try #require(try fixture.store.room().fixedFeature("baseCabinet-2"))
        let plan = try fixture.review().plan
        #expect(plan.uncheckedFeatures[UID.moved] == .yoursAndMoved && !plan.accepted.contains(UID.moved))
        #expect(plan.room.fixedFeature("baseCabinet-2") == moved)
        #expect(RoomUpdateText.keptOverMagicPlans(plan) == "baseCabinet-2")
        // Alone in its group, so a run's box never brings it in.
        let group = try #require(RoomUpdateText.featureGroups(plan).first { $0.proposalIDs.contains(UID.moved) })
        #expect(group.proposalIDs == [UID.moved])
        let proposal = try #require(plan.proposals.first { $0.id == UID.moved })
        #expect(
            RoomUpdateText.label(proposal, in: plan).contains(
                " · you set this one yourself, and MagicPlan has changed it since"))

        let taken = try fixture.review(choices: RoomUpdateChoices(features: [UID.moved: true])).plan
        let feature = try #require(taken.room.fixedFeature("baseCabinet-2"))
        #expect(feature.footprint == proposal.feature.footprint && feature.origin != .annotated)
        #expect(RoomUpdateText.keptOverMagicPlans(taken) == nil)
        #expect(RoomUpdateText.features(taken).contains { $0.hasSuffix("to MagicPlan's place") })
    }

    @Test func withNoEarlierPlanMagicPlansIsOfferedUnchecked() throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        try change("baseCabinet-1", in: fixture) { $0.footprint.center.x += 0.1 }
        try FileManager.default.removeItem(
            at: ImportLibrary(house: fixture.house).url.appending(path: fixture.beforeID))
        let plan = try fixture.review().plan
        #expect(plan.uncheckedFeatures[UID.kept] == .yoursWithNoEarlierPlan && !plan.accepted.contains(UID.kept))
    }

    // MARK: Gone from the plan

    @Test func aChangedCabinetGoneFromThePlanIsAskedAboutEachTime() throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        try change("baseCabinet-3", in: fixture) { $0.height = 0.95 }
        // Left alone twice, asked about twice, and the command's flag takes it out no more than the app does.
        for round in 1...2 {
            for gone in [RoomUpdateChoices.GoneFeatures.removeUnlessRedrawn, .remove, .leave] {
                let plan = try fixture.review(choices: RoomUpdateChoices(gone: gone)).plan
                #expect(plan.features.contains(.goneButYours(featureID: "baseCabinet-3")))
                #expect(plan.featureRemovalDefaults["baseCabinet-3"] == false)
                #expect(RoomUpdateText.removals(plan).map(\.isRemoved) == [false])
                #expect(RoomUpdateText.isKept("baseCabinet-3", in: plan) == false)
                #expect(RoomUpdateText.wouldRemove(plan) == nil && RoomUpdateText.leftThoughGone(plan) == nil)
                #expect(
                    RoomUpdateText.removal(of: "baseCabinet-3", in: plan)
                        == "Remove baseCabinet-3: no longer in the plan. You set this one yourself")
            }
            if round == 1 { _ = try RoomUpdater.apply(try fixture.review(), house: fixture.house) }
            #expect(try fixture.store.room().fixedFeature("baseCabinet-3")?.sourceUID == UID.gone)
        }
        let removed = try fixture.review(choices: RoomUpdateChoices(removals: ["baseCabinet-3": true])).plan
        #expect(removed.features.contains(.removed(featureID: "baseCabinet-3")))
        // Keep makes it the owner's.
        let review = try fixture.review(choices: RoomUpdateChoices(removals: ["baseCabinet-3": false]))
        #expect(RoomUpdateText.isKept("baseCabinet-3", in: review.plan) == true)
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(try fixture.store.room().fixedFeature("baseCabinet-3")?.sourceUID == nil)
        #expect(try fixture.review().plan.features.contains(.onlyInDrawingRoom(featureID: "baseCabinet-3")))
    }

    // MARK: Removed by hand

    /// A line that cannot be read above the removal's does not hide it.
    @Test(arguments: [[], ["newer"], ["not json"], ["newer", "not json"]] as [[String]])
    func aRemovedCabinetIsOfferedAsRemoved(linesAfter: [String]) throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        try remove("baseCabinet-1", uid: UID.kept, in: fixture)
        try append(linesAfter.map { $0 == "newer" ? newerLine : $0 }, in: fixture)
        let plan = try fixture.review().plan
        #expect(plan.uncheckedFeatures[UID.kept] == .removedByHand && !plan.accepted.contains(UID.kept))
        #expect(plan.room.fixedFeatures.allSatisfy { $0.sourceUID != UID.kept })
        let why = "; you removed this one"
        #expect(RoomUpdateText.features(plan).contains { $0.hasSuffix(why) }, "\(RoomUpdateText.features(plan))")
        // Any other new one is left out only when a line was passed over.
        #expect(plan.uncheckedFeatures[UID.added] == (linesAfter.isEmpty ? nil : .historyUnread))
        // Brought back, it has a number of its own.
        let back = try fixture.review(choices: RoomUpdateChoices(features: [UID.kept: true])).plan
        #expect(back.room.fixedFeatures.first { $0.sourceUID == UID.kept }?.id == "baseCabinet-4")
        #expect(RoomUpdater.usedIDs(try fixture.store).contains("baseCabinet-1"))
    }

    @Test func oneBroughtBackIsNoLongerRemoved() throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        try remove("baseCabinet-1", uid: UID.kept, in: fixture)
        _ = try RoomUpdater.apply(
            try fixture.review(choices: RoomUpdateChoices(features: [UID.kept: true])), house: fixture.house)
        #expect(try fixture.review().plan.uncheckedFeatures[UID.kept] == nil)
    }

    /// A removed object still in the plan is no redrawing of one that is gone.
    @Test func aRemovedCabinetLeavesARemovalChecked() throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        try remove("baseCabinet-1", uid: UID.kept, in: fixture)
        let plan = try fixture.review(choices: RoomUpdateChoices(features: [UID.added: true])).plan
        #expect(plan.features.contains(.removed(featureID: "baseCabinet-3")))
    }

    @Test func findBuiltInsOffersARemovedCabinetAsRemoved() throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        try remove("baseCabinet-1", uid: UID.kept, in: fixture)
        let plan = try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house).plan
        #expect(plan.offered.map(\.id) == [UID.kept] && plan.uncheckedFeatures == [UID.kept: .removedByHand])
        #expect(RoomUpdateText.builtIns(plan).contains { $0.contains("you removed this one") })
        // Its replay needs every line.
        try append([newerLine], in: fixture)
        #expect(throws: BuiltInsFinderError.historyUnreadable(slug: fixture.slug)) {
            try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house)
        }
    }

    // MARK: A built-in by hand

    @Test func aBuiltInByHandStaysOne() throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        try change("baseCabinet-1", in: fixture) { $0.kind = .builtIn }
        let plan = try fixture.review().plan
        #expect(plan.uncheckedFeatures[UID.kept] == .yourKind)
        #expect(plan.room.fixedFeature("baseCabinet-1")?.kind == .builtIn)
        #expect(
            RoomUpdateText.whyUnchecked(UID.kept, in: plan)
                == "you made this one a built-in, and MagicPlan has a base cabinet")
        let taken = try fixture.review(choices: RoomUpdateChoices(features: [UID.kept: true])).plan
        #expect(taken.room.fixedFeature("baseCabinet-1")?.kind == .baseCabinet)
        let found = try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house).plan
        #expect(found.uncheckedFeatures[UID.kept] == .yourKind)
    }

    // MARK: Added by hand

    @Test func aNewCabinetOverOneAddedByHandStartsUnchecked() throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        let found = try #require(try fixture.review().plan.proposals.first { $0.id == UID.added })
        // Too far to be the same one, and near enough to stand in it.
        let cases: [(Double, RoomUpdatePlan.FeatureOutcome.UncheckedReason?)] = [
            (0.4, .overlaps(featureID: "baseCabinet-9")), (0.6, nil),
        ]
        for (offset, reason) in cases {
            var mine = found.feature
            mine.id = "baseCabinet-9"
            mine.footprint.center.x += offset
            mine.bodyFinish = navy
            try answer(.setFixedFeatures([mine]), in: fixture)
            let plan = try fixture.review().plan
            #expect(plan.uncheckedFeatures[UID.added] == reason)
            #expect(plan.features.contains(.onlyInDrawingRoom(featureID: "baseCabinet-9")))
            #expect(
                RoomUpdateText.whyUnchecked(UID.added, in: plan)
                    == reason.map { _ in "overlaps baseCabinet-9, which you added" })
        }
    }

    // MARK: The walk

    @Test func theHistorySaysWhatWasChangedByHand() throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        let store = try fixture.store
        #expect(FeatureHistory.read(store) == .none)
        try change("baseCabinet-1", in: fixture) { $0.kind = .builtIn }
        try change("baseCabinet-2", in: fixture) { $0.kind = .builtIn }
        try change("baseCabinet-2", in: fixture) { $0.kind = .tallCabinet }
        try remove("baseCabinet-3", uid: UID.gone, in: fixture)
        let expected = FeatureHistory(
            removedUIDs: [UID.gone], removedIDs: ["baseCabinet-3"], builtInByHand: ["baseCabinet-1"])
        #expect(FeatureHistory.read(store) == expected)
        try append(["not json"], in: fixture)
        var unread = expected
        unread.hasUnreadLines = true
        #expect(FeatureHistory.read(store) == unread)
    }
}
