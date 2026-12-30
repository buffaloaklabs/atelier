#if os(macOS)
    import AtelierCore
    import AtelierTestSupport
    import Foundation
    import SwiftUI
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// What the window records in the taste log (decision 1246), over the fixture house, a made-up designer run and a
    /// log in memory.
    @MainActor
    struct StudioModelTasteTests {
        private static let result = "japandi-20261205-1432"
        private static let run = "20261205-143200-design"
        private static let openSpot = Vec2(x: 3.35, z: 0.75)

        private let house: House
        private let log = StandInTasteLog()

        init() throws {
            house = try smallFixtureHouse()
        }

        private func store() throws -> ProjectStore { try house.store(forRoom: "living-rect") }

        /// Saves `result` in `living-rect` as a copy of `source`, with the record of the run that made it, which ended
        /// `hoursAgo`.
        private func addResult(endedHoursAgo hoursAgo: Double = 1, copying source: String = "good") throws {
            try store().addVariant(named: Self.result, layout: try store().layout(variant: source))
            let ended = Date().addingTimeInterval(-hoursAgo * 3600)
            try DesignRunLibrary(house: house).save(
                DesignRunRecord(
                    id: Self.run, kind: .design, room: "living-rect",
                    brief: DesignBrief(
                        text: "Made up.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: []),
                    model: "made-up:model", path: .intent, profileIDs: [nil], startedAt: ended.addingTimeInterval(-60),
                    endedAt: ended,
                    attempts: [.init(attempt: 0, profileID: nil, ending: .saved, variant: Self.result)]))
        }

        private func open(
            _ variant: String? = nil, taste: (any TasteRecording)?
        ) async -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.taste = taste
            model.selectRoom("living-rect")
            await model.waitForVariants()
            if let variant { model.selectVariant(variant) }
            await model.waitForTasteWrites()
            return model
        }

        private func names(_ events: [TasteEvent]) -> [String] {
            events.map { event in
                switch event.kind {
                case .kept: "kept"
                case .discarded: "discarded"
                case .handEdited: "handEdited"
                case .rated: "rated"
                case .suggestionUsed: "suggestionUsed"
                case .suggestionDismissed: "suggestionDismissed"
                case .suggestionShownAgain: "suggestionShownAgain"
                case .pieceStyleChosen: "pieceStyleChosen"
                case .pieceThumb: "pieceThumb"
                }
            }
        }

        private func snapshot(_ event: TasteEvent?) -> TasteSnapshot? {
            switch event?.kind {
            case .kept(let snapshot, let run), .discarded(let snapshot, let run): run == Self.run ? snapshot : nil
            default: nil
            }
        }

        // MARK: Kept and discarded

        @Test func aWindowWithoutTheStoreRecordsNothing() async throws {
            try addResult(endedHoursAgo: 48)
            let model = await open(Self.result, taste: nil)
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            model.selectVariant("good")
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant(Self.result)
            #expect(!model.variants.contains { $0.id == Self.result })
            #expect(!model.hasTasteToWrite)
            #expect(model.tasteState.writes == nil)
            #expect(model.notice?.undoes != nil && model.tasteProblem == nil)
        }

        @Test func deletingADesignerResultRecordsDiscardedOnce() async throws {
            try addResult()
            let model = await open("good", taste: log)
            let deleted = TasteSnapshot.digest(of: try store().layout(variant: Self.result))
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant(Self.result)
            // Refused, since it is gone: nothing more is recorded.
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant(Self.result)
            // A layout no run made.
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant("no-lamps")
            await model.waitForTasteWrites()
            #expect(!model.variants.contains { $0.id == "no-lamps" })
            #expect(names(log.appended) == ["discarded"])
            let event = try #require(log.appended.first)
            #expect(snapshot(event)?.digest == deleted)
            #expect(event.variant == Self.result && event.room == "living-rect")
            #expect(event.house == TasteHouseKey.of(houseName: model.houseName))
            #expect(event.roomType == model.openRoom?.room.room.roomType)
        }

        /// Neither the variant shown nor one another Mac deleted first can be deleted, and a refusal records nothing: the
        /// store is asked first.
        @Test(arguments: [true, false])
        func aRefusedDeletionRecordsNothing(isShown: Bool) async throws {
            try addResult()
            let model = await open(isShown ? Self.result : "good", taste: log)
            if !isShown { try store().removeVariant(named: Self.result) }
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant(Self.result)
            await model.waitForTasteWrites()
            #expect(try store().manifest().variants.contains { $0.name == Self.result } == isShown)
            #expect(model.notice != nil)
            #expect(log.appended.isEmpty)
        }

        @Test func aKeptResultIsStillRecordedDiscarded() async throws {
            try addResult(endedHoursAgo: 48)
            let model = await open("good", taste: log)
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant(Self.result)
            await model.waitForTasteWrites()
            #expect(names(log.appended) == ["kept", "discarded"])
            #expect(TasteEvidence.counts(from: log.appended) == TasteCounts(rated: 0, kept: 0, discarded: 1))
        }

        @Test func deletingARoomRecordsNothing() async throws {
            try addResult()
            let model = await open("good", taste: log)
            model.roomTrash = StandInTrash(folder: try temporaryDirectory().appending(path: "Trash"))
            await model.deleteRoom("living-rect")
            await model.waitForVariants()
            await model.waitForTasteWrites()
            #expect(model.selectedRoom != "living-rect")
            #expect(log.appended.isEmpty)
        }

        @Test func aDayOldResultIsRecordedKeptWhenTheRoomOpens() async throws {
            try addResult(endedHoursAgo: 48)
            let model = await open(taste: log)
            #expect(names(log.appended) == ["kept"])
            #expect(log.appended.first?.variant == Self.result)
            let layout = try store().layout(variant: Self.result)
            #expect(snapshot(log.appended.first)?.digest == TasteSnapshot.digest(of: layout))
            model.selectRoom("living-rect")
            await model.waitForVariants()
            await model.sweepKeptResults()
            #expect(log.appended.count == 1)
        }

        /// Deleting the taste history lasts: the next opening does not record the old results again.
        @Test func aDeletedHistoryIsNotRecordedAgain() async throws {
            try addResult(endedHoursAgo: 48)
            try log.deleteHistory(includingLearned: true, at: Date())
            _ = await open(taste: log)
            #expect(log.appended.isEmpty)
        }

        /// Two sweeps and a first edit asked for together record one `kept`.
        @Test func writesAskedTogetherRecordAResultOnce() async throws {
            try addResult(endedHoursAgo: 48)
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant(Self.result)
            model.taste = log
            model.queueKeptSweep()
            model.queueKeptSweep()
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            await model.sweepKeptResults()
            #expect(names(log.appended) == ["kept"])
        }

        /// A result edited by hand before the sweep's turn is recorded as the run made it, not as edited.
        @Test func aSweepBehindAnEditDoesNotMeasureTheEdit() async throws {
            try addResult(endedHoursAgo: 48)
            let gate = Gate()
            defer { gate.open() }
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant(Self.result)
            let made = TasteSnapshot.digest(of: try #require(model.session?.layout))
            model.taste = SlowTaste(log: log, gate: gate)
            // Holds the sweep back until the edit has landed.
            model.setPieceStyleChoice(typical: ["japandi"], compatible: [], of: "harbor-sofa")
            model.queueKeptSweep()
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            gate.open()
            await model.waitForTasteWrites()
            #expect(names(log.appended) == ["pieceStyleChosen", "kept"])
            #expect(snapshot(log.appended.last)?.digest == made)
        }

        /// While a commit is queued the sweep records nothing, and the result is due the next time.
        @Test func aSweepRecordsNothingWhileACommitIsQueued() async throws {
            try addResult(endedHoursAgo: 48)
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.taste = log
            let gate = Gate()
            defer { gate.open() }
            let commit = Task {
                await model.commit { _ throws(EditSessionError) in
                    gate.wait()
                    return nil
                }
            }
            try await Wait.until("the edit to be queued") { model.queuedCommitCount > 0 }
            await model.sweepKeptResults()
            #expect(log.appended.isEmpty)
            gate.open()
            _ = await commit.value
            await model.sweepKeptResults()
            #expect(names(log.appended) == ["kept"])
        }

        /// A quit stops the sweep, so the events behind it are not held up; its results stay due.
        @Test func aQuitStopsTheSweep() async throws {
            try addResult(endedHoursAgo: 48)
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            let gate = Gate()
            defer { gate.open() }
            model.taste = SlowTaste(log: log, gate: gate)
            model.setPieceStyleChoice(typical: ["japandi"], compatible: [], of: "harbor-sofa")
            model.queueKeptSweep()
            await model.finishTaste(bound: .milliseconds(50))
            gate.open()
            await model.waitForTasteWrites()
            #expect(names(log.appended) == ["pieceStyleChosen"])
            await model.sweepKeptResults()
            #expect(names(log.appended) == ["pieceStyleChosen", "kept"])
        }

        // MARK: Hand edits

        @Test func aFirstHandEditKeepsAndSwitchingAwayRecordsTheEdit() async throws {
            try addResult()
            let model = await open(Self.result, taste: log)
            let session = try #require(model.session)
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            await model.waitForTasteWrites()
            #expect(names(log.appended) == ["kept"])
            // As it was before the edit.
            #expect(snapshot(log.appended.first)?.digest == TasteSnapshot.digest(of: session.layout))
            #expect(log.appended.first?.variant == Self.result)
            let edited = try #require(model.session?.layout)
            model.selectVariant("good")
            await model.waitForTasteWrites()
            #expect(names(log.appended) == ["kept", "handEdited"])
            let event = try #require(log.appended.last)
            #expect(event.variant == nil)
            guard case .handEdited(let edit) = event.kind else { return }
            #expect(edit.run == Self.run)
            #expect(edit.operations == ["move"])
            #expect(edit.itemKinds == [.armchair])
            let before = TendencyReadings.measure(session.layout, in: session.room)
            let after = TendencyReadings.measure(edited, in: session.room)
            #expect(edit.before[.floated] == before[.floated] && edit.before == before)
            #expect(edit.after[.floated] == after[.floated] && edit.after == after)
        }

        @Test func aLayoutNoRunMadeRecordsNoEdit() async throws {
            let model = await open("good", taste: log)
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            model.selectVariant("no-lamps")
            await model.waitForTasteWrites()
            #expect(log.appended.isEmpty)
        }

        @Test func anEditUndoneRecordsNoHandEdit() async throws {
            try addResult()
            let model = await open(Self.result, taste: log)
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            await model.undo()
            await model.endHandEditSession()
            #expect(names(log.appended) == ["kept"])
        }

        /// An edit that lands after another layout is shown is still recorded, once.
        @Test func anEditLandingAfterTheSwitchIsRecorded() async throws {
            try addResult()
            let model = await open(Self.result, taste: log)
            let target = try #require(model.activeTarget)
            model.selectVariant("good")
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot), to: target)
            await model.waitForTasteWrites()
            #expect(names(log.appended) == ["kept", "handEdited"])
            #expect(model.tasteState.handEdits == nil)
        }

        /// A repair accepted is not a hand edit, nor is undoing or redoing it: the session starts from the repaired
        /// layout.
        @Test func aRepairMovesTheStartAndKeepsNothing() async throws {
            try addResult(copying: "chair-in-door-swing")
            let model = await open(Self.result, taste: log)
            await model.proposeRepair()
            #expect(model.repairProposal?.layout != nil)
            await model.acceptRepair()
            await model.undo()
            await model.redo()
            await model.waitForTasteWrites()
            #expect(model.session?.undoName == "Repair")
            #expect(log.appended.isEmpty && model.tasteState.handEdits == nil)
            let repaired = try #require(model.session?.layout)
            await model.apply(.lock(itemID: "sofa-1"))
            await model.endHandEditSession()
            #expect(names(log.appended) == ["kept", "handEdited"])
            #expect(snapshot(log.appended.first)?.digest == TasteSnapshot.digest(of: repaired))
            guard case .handEdited(let edit) = log.appended.last?.kind else { return }
            #expect(edit.operations == ["lock"] && edit.itemKinds == [.sofa])
        }

        /// A proposal kept from the designer conversation is not a hand edit, as a repair accepted is not (decision
        /// 1214).
        @Test func aKeptProposalIsNoHandEdit() async throws {
            try addResult()
            let model = await open(Self.result, taste: log)
            let words = "Slide the coffee table four inches to its left"
            model.editParser = ScriptedEditParser(
                script: ConversationScript(entries: [
                    .init(
                        words: words,
                        parsed: .edits(
                            [.move(itemID: "coffee-table-1", direction: .left, distance: 0.1)], dropped: []))
                ]))
            model.ask(words)
            await model.waitForAsking()
            guard case .proposals(let proposals) = model.conversation.turns.last?.answer else {
                Issue.record("Expected proposals")
                return
            }
            let proposal = try #require(proposals.first)
            await model.keep(proposal)
            await model.waitForTasteWrites()
            #expect(model.proposalState(proposal) == .kept)
            #expect(log.appended.isEmpty && model.tasteState.handEdits == nil)
        }

        /// A repair accepted after a hand edit ends the session before it, so the person's part has its own readings;
        /// the next hand edit starts another, and the result is kept once.
        @Test func aRepairEndsTheSessionBeforeIt() async throws {
            try addResult(copying: "chair-in-door-swing")
            let model = await open(Self.result, taste: log)
            await model.apply(.move(itemID: "coffee-table-1", position: Vec2(x: 1.8, z: 3.18)))
            let edited = try #require(model.session)
            await model.proposeRepair()
            #expect(model.repairProposal?.layout != nil)
            await model.acceptRepair()
            #expect(model.session?.undoName == "Repair")
            #expect(model.tasteState.handEdits == nil)
            model.selectVariant("good")
            await model.waitForTasteWrites()
            #expect(names(log.appended) == ["kept", "handEdited"])
            guard case .handEdited(let edit) = log.appended.last?.kind else { return }
            #expect(edit.operations == ["move"])
            #expect(edit.after == TendencyReadings.measure(edited.layout, in: edited.room))

            model.selectVariant(Self.result)
            // Undoing the next hand edit is one too, and undoing the repair ends the session, which changed nothing.
            await model.apply(.lock(itemID: "sofa-1"))
            await model.undo()
            #expect(model.tasteState.handEdits != nil)
            await model.undo()
            #expect(model.session?.layout == edited.layout)
            #expect(model.tasteState.handEdits == nil)
            await model.waitForTasteWrites()
            #expect(names(log.appended) == ["kept", "handEdited"])

            await model.apply(.lock(itemID: "sofa-1"))
            await model.endHandEditSession()
            #expect(names(log.appended) == ["kept", "handEdited", "handEdited"])
        }

        /// The edits are recorded under the type the room has when they end.
        @Test func aRoomTypeChangedDuringASessionIsItsRoomType() async throws {
            try addResult()
            let model = await open(Self.result, taste: log)
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            await model.commit { session throws(EditSessionError) in
                _ = try session.setRoomType(.bedroom)
                return nil
            }
            await model.endHandEditSession()
            #expect(names(log.appended) == ["kept", "handEdited"])
            #expect(log.appended.first?.roomType != .bedroom)
            #expect(log.appended.last?.roomType == .bedroom)
        }

        /// Neither a style nor a room type is an edit of the items.
        @Test func aStyleOrARoomTypeChangeIsNoHandEdit() async throws {
            try addResult()
            let model = await open(Self.result, taste: log)
            await model.apply(.setProfile(profileID: "japandi"))
            await model.commit { session throws(EditSessionError) in
                _ = try session.setRoomType(.bedroom)
                return nil
            }
            #expect(model.session?.layout.provenance.profileID == "japandi")
            #expect(model.session?.room.room.roomType == .bedroom)
            await model.endHandEditSession()
            #expect(log.appended.isEmpty)
        }

        // MARK: Ratings

        private func key(_ variant: String, in model: StudioModel) -> String {
            TasteRatings.key(
                house: TasteHouseKey.of(houseName: model.houseName), room: "living-rect", variant: variant)
        }

        private var rated: [TasteEvent.Rating] {
            log.appended.compactMap { if case .rated(let rating) = $0.kind { rating } else { nil } }
        }

        @Test func ratingWritesTheFileAndTheLog() async throws {
            let model = await open("good", taste: log)
            #expect(model.keepsRatings && model.canRate)
            #expect(model.ratingState(variant: "good") == .none)
            await model.rate(4, note: "Made-up note")
            let digest = TasteSnapshot.digest(of: try #require(model.session?.layout))
            #expect(model.ratings.ratings[key("good", in: model)]?.stars == 4)
            #expect(try model.ratings == log.ratings())
            #expect(model.ratingState(variant: "good") == .current(stars: 4, note: "Made-up note"))
            #expect(names(log.appended) == ["rated"])
            #expect(rated.first?.stars == 4 && rated.first?.note == "Made-up note")
            #expect(rated.first?.snapshot.digest == digest)
            let event = try #require(log.appended.first)
            #expect(event.variant == nil && event.room == "living-rect" && event.roomType == .livingRoom)
        }

        /// The same stars again write nothing, and other stars keep the note.
        @Test func theSameRatingAgainWritesNothing() async throws {
            let model = await open("good", taste: log)
            await model.rate(4, note: "Made-up note")
            let first = model.ratings
            await model.rate(4)
            model.saveRatingNote(" Made-up note ", ofLayout: "living-rect/good")
            await model.waitForTasteWrites()
            #expect(rated.count == 1 && model.ratings == first)
            await model.rate(2)
            #expect(model.ratingState(variant: "good") == .current(stars: 2, note: "Made-up note"))
            await model.rate(6)
            #expect(rated.map(\.stars) == [4, 2])
        }

        @Test func anEditedLayoutShowsItsRatingStale() async throws {
            let model = await open("good", taste: log)
            await model.rate(4)
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            #expect(model.ratingState(variant: "good") == .stale(stars: 4, note: ""))
            await model.undo()
            #expect(model.ratingState(variant: "good") == .current(stars: 4, note: ""))
            await model.redo()
            // The same stars again are a rating of the layout as it is now.
            await model.rate(4)
            #expect(model.ratingState(variant: "good") == .current(stars: 4, note: ""))
            #expect(rated.count == 2 && rated.first?.snapshot.digest != rated.last?.snapshot.digest)
        }

        @Test func aRemadeVariantShowsItsRatingDimmed() async throws {
            let model = await open("no-lamps", taste: log)
            await model.rate(4)
            model.selectVariant("good")
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant("no-lamps")
            try store().addVariant(named: "no-lamps", layout: try store().layout(variant: "good"))
            model.selectVariant("no-lamps")
            #expect(model.ratingState(variant: "no-lamps") == .stale(stars: 4, note: ""))
        }

        @Test func clearingRemovesTheKeyAndLogsACleared() async throws {
            let model = await open("good", taste: log)
            await model.rate(nil)
            #expect(log.appended.isEmpty)
            await model.rate(4, note: "Made-up note")
            await model.rate(nil)
            #expect(try model.ratings.ratings.isEmpty && log.ratings().ratings.isEmpty)
            #expect(model.ratingState(variant: "good") == .none)
            #expect(rated.map(\.stars) == [4, nil])
            #expect(rated.last?.note == "")
        }

        /// Clearing a rating from before the edits clears the layout rated, so the fit no longer counts it.
        @Test func clearingAStaleRatingClearsTheLayoutRated() async throws {
            let model = await open("good", taste: log)
            await model.rate(5)
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            await model.rate(nil)
            #expect(rated.count == 2 && rated.last?.stars == nil)
            #expect(rated.last?.snapshot == rated.first?.snapshot)
            #expect(TasteEvidence.counts(from: log.appended) == TasteCounts(rated: 0, kept: 0, discarded: 0))
        }

        @Test func aRatingForAMissingVariantIsIgnored() async throws {
            let model = await open("good", taste: log)
            try log.setRating(
                TasteRatings.Entry(stars: 5, note: "", digest: "made-up", ratedAt: Date()),
                forKey: key("no-such-layout", in: model))
            model.readRatings()
            await model.waitForTasteWrites()
            #expect(model.ratings.ratings.count == 1)
            await model.enterCompareAll()
            let columns = try #require(model.comparison?.columns)
            #expect(!columns.isEmpty)
            #expect((columns.map(\.id) + ["no-such-layout"]).allSatisfy { model.ratingState(variant: $0) == .none })
            #expect(!model.comparesRatings)
        }

        /// Compare All reads the stars of layouts that are not open.
        @Test func compareAllShowsARatingOfALayoutNotOpen() async throws {
            let first = await open("no-lamps", taste: log)
            await first.rate(2)
            let model = StudioModel(house: house, playbook: nil)
            model.taste = log
            model.continueTaste(from: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            await model.waitForTasteWrites()
            #expect(model.sessions["living-rect/no-lamps"] == nil)
            await model.enterCompareAll()
            #expect(model.comparesRatings)
            #expect(model.ratingState(variant: "no-lamps") == .current(stars: 2, note: ""))
            #expect(!model.canRate)
        }

        @Test func rateIsOffDuringADrag() async throws {
            let model = await open("good", taste: log)
            model.draggedItemID = "armchair-1"
            #expect(!model.canRate)
            await model.rate(4)
            #expect(model.ratings.ratings.isEmpty && log.appended.isEmpty)
            model.draggedItemID = nil
            #expect(model.canRate)
        }

        @Test func withNoStoreThereIsNoRating() async throws {
            let model = await open("good", taste: nil)
            #expect(!model.keepsRatings && !model.canRate)
            await model.rate(4)
            #expect(model.ratings.ratings.isEmpty)
        }

        @Test func aLongNoteIsCut() async throws {
            let model = await open("good", taste: log)
            await model.rate(3, note: String(repeating: "a", count: 600))
            #expect(try log.ratings().ratings[key("good", in: model)]?.note.count == 500)
            #expect(rated.first?.note.count == 500)
        }

        /// A note typed for one layout and saved once another is shown is the first one's.
        @Test func aNoteIsSavedToTheLayoutItWasTypedFor() async throws {
            let model = await open("good", taste: log)
            await model.rate(4)
            model.selectVariant("no-lamps")
            await model.rate(2)
            model.saveRatingNote("Made-up note", ofLayout: "living-rect/good")
            await model.waitForTasteWrites()
            #expect(model.ratingNote(ofLayout: "living-rect/good") == "Made-up note")
            #expect(model.ratingNote(ofLayout: "living-rect/no-lamps") == "")
            #expect(rated.map(\.stars) == [4, 2, 4])
            #expect(rated.last?.note == "Made-up note" && rated.last?.snapshot == rated.first?.snapshot)
            // A layout without stars has no note.
            model.saveRatingNote("Made-up note", ofLayout: "living-rect/chair-in-door-swing")
            await model.waitForTasteWrites()
            #expect(rated.count == 3)
        }

        /// A note changed after an edit leaves the rating one from before the edits.
        @Test func aNoteDoesNotRateTheEditedLayout() async throws {
            let model = await open("good", taste: log)
            await model.rate(4)
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            model.saveRatingNote("Made-up note", ofLayout: "living-rect/good")
            await model.waitForTasteWrites()
            #expect(model.ratingState(variant: "good") == .stale(stars: 4, note: "Made-up note"))
            #expect(rated.last?.snapshot == rated.first?.snapshot)
        }

        /// The rating is of the layout with the edits asked for before it, and without those asked for after it.
        @Test func aRatingWaitsForTheEditsBeforeItAlone() async throws {
            let gate = Gate()
            defer { gate.open() }
            let model = await open("good", taste: SlowTaste(log: log, gate: gate))
            // Holds the rating's own turn back until the second edit has landed.
            model.setPieceStyleChoice(typical: ["japandi"], compatible: [], of: "harbor-sofa")
            // Runs at once to where it waits for its commit, which has not landed when the rating is asked for.
            let move = Task.immediate { await model.apply(.move(itemID: "armchair-1", position: Self.openSpot)) }
            #expect(model.queuedCommitCount == 1)
            let rating = Task { await model.rate(4) }
            _ = await move.value
            let moved = TasteSnapshot.digest(of: try #require(model.session?.layout))
            for _ in 0..<1000 where model.ratingState(variant: "good") != .current(stars: 4, note: "") {
                try await Task.sleep(for: .milliseconds(10))
            }
            // On screen at once, before anything is written.
            #expect(model.ratingState(variant: "good") == .current(stars: 4, note: ""))
            #expect(log.appended.isEmpty)
            await model.apply(.lock(itemID: "sofa-1"))
            gate.open()
            await rating.value
            #expect(rated.map(\.snapshot.digest) == [moved])
            #expect(model.ratingState(variant: "good") == .stale(stars: 4, note: ""))
        }

        /// Stars that could not be written go back, with the one notice.
        @Test func starsThatAreNotWrittenGoBack() async throws {
            let model = await open("good", taste: log)
            await model.rate(2)
            model.taste = SlowTaste(log: log, failsRatings: true)
            await model.rate(5)
            #expect(model.ratingState(variant: "good") == .current(stars: 2, note: ""))
            #expect(model.notice?.message.contains("the disk is full") == true)
            #expect(rated.map(\.stars) == [2])
            model.notice = nil
            await model.rate(nil)
            #expect(model.ratingState(variant: "good") == .current(stars: 2, note: ""))
            #expect(model.notice == nil)
        }

        /// When the log alone cannot be written, the file goes back too, so no stars are shown that the fit lacks, and
        /// the same change can be made again.
        @Test func aRatingTheLogRefusesGoesBack() async throws {
            let model = await open("good", taste: log)
            await model.rate(2, note: "Made-up note")
            let before = try log.ratings()
            model.taste = SlowTaste(log: log, fails: true)
            await model.rate(5)
            #expect(try log.ratings() == before && model.ratings == before)
            #expect(model.notice?.message.contains("the disk is full") == true)
            await model.rate(nil)
            #expect(try log.ratings() == before && model.ratings == before)
            model.saveRatingNote("Another note", ofLayout: "living-rect/good")
            await model.waitForTasteWrites()
            #expect(try log.ratings() == before && model.ratings == before)

            model.selectVariant("no-lamps")
            await model.rate(4)
            #expect(try log.ratings() == before && model.ratings == before)

            model.selectVariant("good")
            model.taste = log
            await model.rate(nil)
            #expect(rated.map(\.stars) == [2, nil])
            #expect(try log.ratings().ratings.isEmpty)
        }

        /// A rating the log lacks is cleared in the file alone.
        @Test func clearingARatingTheLogLacksLogsNothing() async throws {
            let model = await open("good", taste: log)
            try log.setRating(
                TasteRatings.Entry(stars: 4, note: "", digest: "made-up", ratedAt: Date()),
                forKey: key("good", in: model))
            model.readRatings()
            await model.waitForTasteWrites()
            #expect(model.ratingState(variant: "good") == .stale(stars: 4, note: ""))
            await model.rate(nil)
            #expect(try log.ratings().ratings.isEmpty && model.ratings.ratings.isEmpty)
            #expect(log.appended.isEmpty)
        }

        /// The score card's rating row in a window of its own, `text` typed in its note and not yet saved.
        private func typeNote(
            _ text: String, in model: StudioModel
        ) async throws -> (window: NSWindow, host: NSHostingView<AnyView>) {
            let host = NSHostingView(rootView: AnyView(RatingRow(model: model).frame(width: 300, height: 100)))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            func textField(in view: NSView) -> NSTextField? {
                (view as? NSTextField) ?? view.subviews.lazy.compactMap(textField(in:)).first
            }
            let field = try #require(textField(in: host))
            #expect(window.makeFirstResponder(field))
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.insertText(text, replacementRange: NSRange(location: 0, length: 0))
            // The field has taken focus and the text once the view has told the model and been laid out again.
            for _ in 0..<500 where !model.isEditingNote { try await Task.sleep(for: .milliseconds(10)) }
            #expect(model.isEditingNote && field.stringValue == text)
            host.layoutSubtreeIfNeeded()
            return (window, host)
        }

        /// A note still being typed when the window goes to another house is saved in the house it was typed in.
        @Test func aNoteTypedAsTheHouseChangesIsSavedToTheOldOne() async throws {
            let model = await open("good", taste: log)
            await model.rate(4)
            let otherHouse = try smallFixtureHouse()
            try otherHouse.rename(to: "Made-up other house")
            let other = StudioModel(house: otherHouse, playbook: nil)
            let otherLog = StandInTasteLog()
            other.taste = otherLog
            other.selectRoom("living-rect")
            await other.waitForVariants()
            other.selectVariant("good")
            await other.rate(3)

            let (window, host) = try await typeNote("Made-up note", in: model)
            defer { window.close() }
            host.rootView = AnyView(RatingRow(model: other).frame(width: 300, height: 100))
            host.layoutSubtreeIfNeeded()
            for _ in 0..<200 where model.ratingNote(ofLayout: "living-rect/good").isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            await model.waitForTasteWrites()
            await other.waitForTasteWrites()
            #expect(try log.ratings().ratings[key("good", in: model)]?.note == "Made-up note")
            #expect(try otherLog.ratings().ratings[key("good", in: other)]?.note == "")
        }

        // MARK: A renamed house (decision 1481)

        /// The stars and the log follow the house to its new name, so nothing is recorded a second time.
        @Test func aRenamedHouseKeepsItsRatingsAndItsLog() async throws {
            try addResult(endedHoursAgo: 48)
            let model = await open("good", taste: log)
            await model.rate(4, note: "Made-up note")
            #expect(names(log.appended) == ["kept", "rated"])
            let before = key("good", in: model)
            #expect(await model.renameHouse(to: "Elm Street"))
            #expect(model.ratingState(variant: "good") == .current(stars: 4, note: "Made-up note"))
            await model.waitForTasteWrites()
            #expect(model.ratingState(variant: "good") == .current(stars: 4, note: "Made-up note"))
            #expect(key("good", in: model) != before)
            #expect(try Array(log.ratings().ratings.keys) == [key("good", in: model)])
            #expect(log.appended.allSatisfy { $0.house == TasteHouseKey.of(houseName: "Elm Street") })
            await model.sweepKeptResults()
            #expect(names(log.appended) == ["kept", "rated"])
        }

        /// Another Mac's rename reaches this one's title and ratings, which are kept on each Mac.
        @Test func aHouseRenamedOnAnotherMacKeepsItsRatings() async throws {
            let model = await open("good", taste: log)
            await model.rate(4)
            try House.open(at: house.url).rename(to: "Elm Street")
            model.houseChanged(.roomList)
            await model.waitForHouseChanges()
            await model.waitForTasteWrites()
            #expect(model.houseName == "Elm Street")
            #expect(model.ratingState(variant: "good") == .current(stars: 4, note: ""))
            #expect(try Array(log.ratings().ratings.keys) == [key("good", in: model)])
        }

        /// A rename that cannot be written to the log is told, and the house is renamed all the same.
        @Test func aRenameTheTasteLogRefusesStandsAndIsTold() async throws {
            let model = await open("good", taste: log)
            await model.rate(4)
            model.taste = SlowTaste(log: log, failsRatings: true)
            #expect(await model.renameHouse(to: "Elm Street"))
            await model.waitForTasteWrites()
            #expect(model.houseName == "Elm Street")
            #expect(model.notice?.message.contains("the disk is full") == true)
        }

        /// A note still being typed when the app quits is saved first (decision 1482).
        @Test func aNoteTypedAsTheAppQuitsIsSaved() async throws {
            let model = await open("good", taste: log)
            await model.rate(4)
            #expect(!model.hasTasteToWrite)
            let (window, _) = try await typeNote("Made-up note", in: model)
            defer { window.close() }
            try await quit(model)
            #expect(try log.ratings().ratings[key("good", in: model)]?.note == "Made-up note")
            #expect(rated.map(\.note) == ["", "Made-up note"])
        }

        /// While the note has focus, the Edit menu goes to its text.
        @Test func theEditMenuGoesToTheNote() async throws {
            let model = await open("good", taste: log)
            model.studioWindowIsKey = true
            model.selectedItemID = "armchair-1"
            #expect(model.editMenuReachesLayout && model.canRemoveSelection)
            model.isEditingNote = true
            #expect(!model.editMenuReachesLayout && !model.canRemoveSelection)
        }

        /// No menu command has the rating's keys, ⌥⌘0 to ⌥⌘5, but the rating.
        @Test func theRatingsKeysAreFree() throws {
            let folder = repoRoot.appending(path: "Sources/AtelierStudioUI")
            let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            #expect(files.contains("StudioCommands.swift"))
            let shortcut = try Regex(#"keyboardShortcut\("[0-5]", modifiers: \[[^\]]*option"#)
            for file in files where file.hasSuffix(".swift") {
                let text = try String(contentsOf: folder.appending(path: file), encoding: .utf8)
                #expect(text.firstMatch(of: shortcut) == nil, "\(file)")
            }
        }

        /// The stars are drawn in the palette's colors, and a rating from before the edits without the accent.
        @Test(arguments: [false, true], [false, true])
        func theStarsUseThePalette(isDark: Bool, increasedContrast: Bool) throws {
            let appearance = StudioAppearance(increasedContrast: increasedContrast, reduceTransparency: false)
            let colors = StudioColors.resolve(colorScheme: isDark ? .dark : .light, appearance: appearance)
            func pixels(of color: PlanTheme.Color, _ state: TasteRatingState) throws -> Int {
                let renderer = ImageRenderer(
                    content: RatingStars(state: state) { _ in }.background(colors.card)
                        .environment(\.studioColors, colors).environment(\.studioAppearance, appearance))
                renderer.scale = 2
                let image = try #require(renderer.cgImage)
                var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
                let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
                bytes.withUnsafeMutableBytes { buffer in
                    CGContext(
                        data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                        bytesPerRow: image.width * 4, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                        .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                }
                return stride(from: 0, to: bytes.count, by: 4).filter { offset in
                    abs(Int(bytes[offset]) - color.red) + abs(Int(bytes[offset + 1]) - color.green)
                        + abs(Int(bytes[offset + 2]) - color.blue) <= 6
                }.count
            }
            func accentPixels(_ state: TasteRatingState) throws -> Int { try pixels(of: colors.palette.accent, state) }
            let two = try accentPixels(.current(stars: 2, note: ""))
            let four = try accentPixels(.current(stars: 4, note: ""))
            #expect(two > 50 && four > two)
            #expect(try accentPixels(.stale(stars: 4, note: "")) == 0)
            #expect(try accentPixels(.none) == 0)
            // Under Increase Contrast they are the secondary color itself, and otherwise lighter than it.
            let secondary = try pixels(of: colors.palette.secondaryText, .stale(stars: 4, note: ""))
            #expect(increasedContrast ? secondary > 50 : secondary == 0)
        }

        // MARK: The playbook, read again (decision 1250)

        /// The repo's made-up test playbook, with a personal profile of one learned target.
        private func playbook(learned measure: TendencyMeasure?) throws -> Playbook {
            var playbook = try Playbook.load(from: repoRoot.appending(path: "Tests/Support/Playbook/shipped"))
            playbook.personal = measure.map {
                .learnedOnly([Tendency(measure: $0, minimum: 0.01, maximum: nil)])
            }
            return playbook
        }

        private func defersBalance(_ report: RuleReport?) -> Bool {
            report?.deferrals?.contains { $0.ruleID == "balance" } == true
        }

        /// `living-rect` with `good` and `no-lamps` both saved under the learned profile, `good` open.
        private func openUnderLearnedTaste() async throws -> StudioModel {
            let before = try playbook(learned: .floated)
            let first = StudioModel(house: house, playbook: before)
            first.selectRoom("living-rect")
            await first.waitForVariants()
            for variant in ["no-lamps", "good"] {
                first.selectVariant(variant)
                await first.setStyle(DesignProfile.learnedOnlyID)
            }
            let model = StudioModel(house: house, playbook: before)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            return model
        }

        @Test func aPlaybookReadAgainRescoresEveryLayoutUnderTheProfileAndKeepsUndo() async throws {
            let model = try await openUnderLearnedTaste()
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            await model.undo()
            let layout = try #require(model.session?.layout)
            #expect(!defersBalance(model.session?.report))
            let unopened = try #require(model.variants.first { $0.id == "no-lamps" })
            _ = model.styleFit
            model.openStyleGallery()
            await model.waitForGallery()

            let after = try playbook(learned: .symmetry)
            model.playbookLoader = { .success(after) }
            await model.reloadPlaybook()
            #expect(model.session?.layout == layout)
            #expect(defersBalance(model.session?.report))
            #expect(model.styleFit?.readings.first { $0.measure == .symmetry }?.target != nil)
            await model.waitForGallery()
            #expect(model.galleryFits?.profiles == model.styleChoices)
            #expect(
                model.galleryFits?.fits[DesignProfile.learnedOnlyID]?.readings.first { $0.measure == .symmetry }?.target
                    != nil)
            // `no-lamps` was never opened: its badge is its score with `balance` deferred.
            let room = try PreparedRoom(try store().room())
            let stored = try store().layout(variant: "no-lamps")
            let expected = RuleCatalog.standard.evaluate(
                prepared: room, layout: stored, mode: .scores, profile: after.personal)
            let entry = try #require(model.variants.first { $0.id == "no-lamps" })
            #expect(entry.softScore == expected.softScore && entry.softScore != unopened.softScore)
            #expect(model.session?.canUndo == false && model.session?.canRedo == true)
        }

        @Test func aDragGoesOnWhileThePlaybookIsReadAgain() async throws {
            let model = try await openUnderLearnedTaste()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: Self.openSpot)
            #expect(model.isDragging)
            let after = try playbook(learned: .symmetry)
            model.playbookLoader = { .success(after) }
            await model.reloadPlaybook()
            #expect(model.isDragging && defersBalance(model.session?.report))
            await model.endDrag()
            let moved = try #require(model.session?.layout.item("armchair-1")).position
            #expect((moved - start).length > 0.1)
            #expect(model.session?.profile == after.personal)
        }

        @Test func aPlaybookThatCannotBeReadAgainKeepsTheOldOne() async throws {
            let model = try await openUnderLearnedTaste()
            let report = model.session?.report
            model.playbookLoader = { .failure(.unreadable(path: "profile.md", message: "made up")) }
            await model.reloadPlaybook()
            #expect(model.playbook?.personal?.target(.floated) != nil && model.session?.report == report)
            #expect(model.notice?.message.contains("keeps the one it has") == true)
            model.notice = nil
            model.playbookLoader = { nil }
            await model.reloadPlaybook()
            #expect(model.playbook != nil && model.notice?.message.contains("No design playbook") == true)
        }

        @Test func compareAllIsJudgedAgainWithItsPins() async throws {
            let model = try await openUnderLearnedTaste()
            await model.enterCompareAll()
            model.pinnedVariants = ["no-lamps"]
            let before = try #require(model.comparison?.columns.first { $0.id == "good" })
            let after = try playbook(learned: .symmetry)
            model.playbookLoader = { .success(after) }
            await model.reloadPlaybook()
            let column = try #require(model.comparison?.columns.first { $0.id == "good" })
            #expect(model.mode == .compareAll && model.pinnedVariants == ["no-lamps"])
            #expect(!defersBalance(before.report) && defersBalance(column.report))
        }

        /// Reads a playbook with `measure` as the learned target, in place of the one the model has.
        @discardableResult
        private func reload(_ model: StudioModel, learned measure: TendencyMeasure) async throws -> DesignProfile? {
            let after = try playbook(learned: measure)
            model.playbookLoader = { .success(after) }
            await model.reloadPlaybook()
            return after.personal
        }

        /// The findings list after an edit is the last change's; once the playbook is read again it is the report's.
        @Test func theFindingsListedAfterAReadingAreTheNewOnes() async throws {
            let model = try await openUnderLearnedTaste()
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            #expect(model.lastDelta != nil)
            try await reload(model, learned: .symmetry)
            let report = try #require(model.session?.report)
            #expect(defersBalance(report))
            let lines = InspectorText.findings(report, delta: model.lastDelta)
            let shown = (lines.attention + lines.passing).compactMap(\.change.after)
            #expect(shown.contains { $0.ruleID == "balance" && $0.status == .deferred })
        }

        /// The profiles a stand-in checker was called with, by layout.
        private final class CheckedProfiles: Sendable {
            let seen = Mutex<[(variant: String, profile: DesignProfile?)]>([])
            func take() -> [(variant: String, profile: DesignProfile?)] {
                seen.withLock { calls in
                    defer { calls = [] }
                    return calls
                }
            }
            var checker: PieceFitChecker {
                { piece, layout, variant, room, profile, preferred in
                    self.seen.withLock { $0.append((variant, profile)) }
                    return PieceFitCell(
                        variant: variant, pieceID: piece.id, itemID: preferred, verdict: .fits(plainScore: 0.9),
                        layout: layout,
                        report: RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly))
                }
            }
        }

        @Test func thePiecePickerChecksAgainUnderTheNewProfile() async throws {
            let model = try await openUnderLearnedTaste()
            let checked = CheckedProfiles()
            model.pieceFitChecker = checked.checker
            model.selectedItemID = "sofa-1"
            model.openPiecePicker()
            await model.waitForPiecePicker()
            #expect(!checked.take().isEmpty)
            model.closePiecePicker()
            // Unchanged, every cell comes from the cache.
            model.openPiecePicker()
            await model.waitForPiecePicker()
            #expect(checked.take().isEmpty)
            model.closePiecePicker()

            let next = try await reload(model, learned: .symmetry)
            model.openPiecePicker()
            await model.waitForPiecePicker()
            let again = checked.take()
            #expect(Set(again.map(\.variant)) == ["good", "no-lamps"] && again.allSatisfy { $0.profile == next })

            // One left open is checked again where it stands.
            let last = try await reload(model, learned: .floated)
            await model.waitForPiecePicker()
            let open = checked.take()
            #expect(model.piecePicker?.isChecking == false && model.piecePicker?.itemID == "sofa-1")
            #expect(Set(open.map(\.variant)) == ["good", "no-lamps"] && open.allSatisfy { $0.profile == last })
        }

        @Test func anOpenSuggestSheetIsCheckedAgainUnderTheNewProfile() async throws {
            let model = try await openUnderLearnedTaste()
            let suggestions = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: suggestions, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = suggestions
            let checked = CheckedProfiles()
            model.pieceFitChecker = checked.checker
            model.selectedItemID = "sofa-1"
            model.openSuggestions()
            await model.waitForSuggestions()
            #expect(!checked.take().isEmpty)
            let next = try await reload(model, learned: .symmetry)
            await model.waitForSuggestions()
            let again = checked.take()
            #expect(!again.isEmpty && again.allSatisfy { $0.profile == next })
            #expect(model.suggestionSheet?.fitProfile == next && model.suggestionSheet?.isChecking == false)
            #expect(model.suggestionSheet?.candidates.contains { $0.fit != nil } == true)
        }

        @Test func openProductsAreRankedUnderNoStyleAndCheckedAgainUnderTheNewProfile() async throws {
            let model = try await openUnderLearnedTaste()
            let suggestions = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: suggestions, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = suggestions
            let checked = CheckedProfiles()
            model.pieceFitChecker = checked.checker
            model.enterProducts()
            await model.waitForProductPlan()
            // Learned targets describe no style, so they rank nothing, but the rules still check with them (1242).
            #expect(model.products?.plan != nil && model.products?.profile == nil)
            let first = checked.take()
            #expect(!first.isEmpty && first.allSatisfy { $0.profile?.isLearnedOnly == true })
            let next = try await reload(model, learned: .symmetry)
            await model.waitForProductPlan()
            let again = checked.take()
            #expect(!again.isEmpty && again.allSatisfy { $0.profile == next })
        }

        /// A reading of the playbook writes nothing, so it does not wait for a move of the house, which may fail.
        @Test func aPlaybookIsAdoptedWhileTheHouseMoves() async throws {
            let model = try await openUnderLearnedTaste()
            model.isMovingHouse = true
            let next = try await reload(model, learned: .symmetry)
            #expect(model.session?.profile == next && defersBalance(model.session?.report))
            model.isMovingHouse = false
        }

        /// The room's answer copies each open session and stores it later: the copy takes the profiles read meanwhile.
        @Test func aRoomAnsweredWhileThePlaybookIsReadKeepsTheNewProfiles() async throws {
            let model = try await openUnderLearnedTaste()
            model.selectVariant("no-lamps")
            model.selectVariant("good")
            var room = try #require(model.session?.room.room)
            room.ceilingHeight += 0.1
            let answered = try PreparedRoom(room)
            let after = try playbook(learned: .symmetry)
            // Runs at once to where it waits for the copy of the first session, with no session stored yet.
            let change = Task.immediate { await model.roomChanged(to: answered, slug: "living-rect") }
            #expect(model.openRoom?.room.room == room)
            #expect(model.sessions.values.allSatisfy { $0.room.room != room })
            model.playbook = after
            await change.value
            #expect(model.sessions.count == 2)
            #expect(model.sessions.values.allSatisfy { $0.profile == after.personal && $0.room.room == room })
        }

        /// A designer result saved while the strip is judged again stays in it, and has the new playbook's score.
        @Test func aResultSavedDuringAReadingStaysAndIsJudgedByIt() async throws {
            let model = try await openUnderLearnedTaste()
            var layout = try #require(model.session?.layout)
            layout.id = "living-rect-made"
            layout.name = "Made"
            _ = try store().addVariant(named: "made", layout: layout)
            let after = try playbook(learned: .symmetry)
            model.playbookLoader = { .success(after) }
            let adding = Task { await model.addSavedVariant("made", room: "living-rect") }
            let reading = Task { await model.reloadPlaybook() }
            await adding.value
            await reading.value
            await model.waitForVariants()
            let expected = RuleCatalog.standard.evaluate(
                prepared: try PreparedRoom(try store().room()), layout: layout, mode: .scores, profile: after.personal)
            #expect(model.variants.first { $0.id == "made" }?.softScore == expected.softScore)

            // And one saved behind a reading of the whole strip is not dropped when that reading ends.
            layout.id = "living-rect-later"
            _ = try store().addVariant(named: "later", layout: layout)
            // The reading starts as the layout joins the strip, so it began without it and ends after it
            // (decision 1444).
            let began = Mutex(false)
            withObservationTracking {
                _ = model.variants
            } onChange: {
                MainActor.assumeIsolated {
                    #expect(!model.variants.contains { $0.id == "later" })
                    model.refreshThumbnails()
                }
                began.withLock { $0 = true }
            }
            await model.addSavedVariant("later", room: "living-rect")
            #expect(began.withLock { $0 })
            await model.waitForVariants()
            #expect(model.variants.contains { $0.id == "later" } && model.variants.contains { $0.id == "made" })
        }

        @Test func aRepairUnderTheOldTargetsSaysTheTargetsChanged() async throws {
            let model = try await openUnderLearnedTaste()
            let after = try playbook(learned: .symmetry)
            // Runs at once to where it waits for the repair.
            let repair = Task.immediate { await model.proposeRepair() }
            #expect(model.isRepairing)
            model.playbookLoader = { .success(after) }
            // The session takes the profile while the repair's result is on its way.
            model.sessions["living-rect/good"]?.adoptProfiles(StudioModel.profiles(in: after))
            await repair.value
            #expect(model.repairProposal == nil)
            #expect(model.notice?.message.hasPrefix("Your taste targets changed while repair ran") == true)
        }

        /// Delete Taste History… takes its turn in the window's line of writes: what was queued before it goes, and
        /// what is queued after it stays.
        @Test func aDeletionTakesItsTurnAmongTheWindowsWrites() async throws {
            let gate = Gate()
            defer { gate.open() }
            let slow = SlowTaste(log: log, gate: gate)
            let model = await open("good", taste: slow)
            var asked = false
            let tab = TasteModel(
                store: slow, loadPlaybook: { nil }, onChange: {},
                inTasteTurn: { work in
                    asked = true
                    await model.inTasteTurn(work)
                })
            model.setPieceStyleChoice(typical: ["japandi"], compatible: [], of: "harbor-sofa")
            let deletion = Task { await tab.deleteHistory(includingLearned: false) }
            try await Wait.until("the deletion to ask for its turn") { asked }
            model.setPieceStyleChoice(typical: ["mid-century-modern"], compatible: [], of: "harbor-sofa")
            gate.open()
            await deletion.value
            await model.waitForTasteWrites()
            let events = try log.events().events
            #expect(events.count == 1)
            guard case .pieceStyleChosen(let choice) = events.first?.kind else {
                Issue.record("the later choice is not in the log")
                return
            }
            #expect(choice.typical == ["mid-century-modern"])
        }

        // MARK: Products and pieces

        @Test func aDismissalInProductsIsRecorded() async throws {
            let model = await open("good", taste: log)
            let suggestions = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: suggestions, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = suggestions
            model.pieceFitChecker = CheckedProfiles().checker
            model.enterProducts()
            await model.waitForProductPlan()
            let row = try #require(model.products?.plan?.rows.first { $0.id == "sofa-1" })
            let candidate = try #require(StudioModel.candidates(of: row).first)
            model.dismissProduct(candidate.product.id)
            await model.waitForProductPlan()
            await model.waitForTasteWrites()
            let typical = (candidate.judgment?.verdicts ?? [:]).filter { $0.value == .typical }.keys.sorted()
            #expect(
                log.appended.map(\.kind) == [
                    .suggestionDismissed(
                        TasteEvent.Product(kind: .sofa, maker: candidate.product.maker, typicalOf: typical))
                ])
        }

        /// Show Again takes the dismissal back in the log, once it is written (decision 2101).
        @Test func aProductShownAgainNoLongerCountsAgainstIt() async throws {
            let model = await open("good", taste: log)
            let suggestions = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: suggestions, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = suggestions
            model.pieceFitChecker = CheckedProfiles().checker
            model.selectedItemID = "sofa-1"
            model.openSuggestions()
            await model.waitForSuggestions()
            let id = try #require(model.suggestionSheet?.candidates.first).product.id
            model.dismissSuggestion(id)
            await model.waitForChoices()
            await model.waitForTasteWrites()
            #expect(TasteEvidence.dismissedProducts(from: log.appended).count == 1)
            model.showSuggestionAgain(id)
            await model.waitForChoices()
            await model.waitForTasteWrites()
            #expect(names(log.appended) == ["suggestionDismissed", "suggestionShownAgain"])
            #expect(TasteEvidence.dismissedProducts(from: log.appended).isEmpty)
        }

        @Test func aDismissalAndAUseAreRecordedWithoutNames() async throws {
            let model = await open("good", taste: log)
            let suggestions = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: suggestions, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = suggestions
            model.pieceFitChecker = { piece, layout, variant, room, _, preferred in
                PieceFitCell(
                    variant: variant, pieceID: piece.id, itemID: preferred, verdict: .fits(plainScore: 0.9),
                    layout: layout,
                    report: RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly))
            }
            model.selectedItemID = "sofa-1"
            model.openSuggestions()
            await model.waitForSuggestions()
            let candidate = try #require(
                model.suggestionSheet?.candidates.first { $0.judgment?.verdicts["japandi"] == .typical })
            model.dismissSuggestion(candidate.product.id)
            await model.waitForChoices()
            model.closeSuggestions()

            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            model.suggestionPieceSaved(
                piece, target: SuggestionTarget(roomSlug: "living-rect", variant: "good", itemID: "sofa-1"))
            await model.useSaved(try #require(model.savedSuggestions.first).id)
            await model.waitForTasteWrites()

            #expect(names(log.appended) == ["suggestionDismissed", "suggestionUsed"])
            let typical = try #require(candidate.judgment).verdicts.filter { $0.value == .typical }.keys.sorted()
            #expect(
                log.appended.map(\.kind) == [
                    .suggestionDismissed(
                        TasteEvent.Product(kind: .sofa, maker: candidate.product.maker, typicalOf: typical)),
                    .suggestionUsed(TasteEvent.Product(kind: .sofa, maker: piece.maker, typicalOf: [])),
                ])
            for event in log.appended {
                #expect(event.variant == nil)
                let line = String(decoding: try ContractCoding.encoder.encode(event), as: UTF8.self)
                    .replacingOccurrences(of: "\\/", with: "/")
                let withheld =
                    [
                        candidate.product.name, candidate.product.id, candidate.product.pageURL, piece.name, piece.id,
                        "http", "price", "sofa-1", model.houseName,
                    ] + candidate.product.sources.flatMap { [$0.source, $0.itemID] }
                    + [candidate.product.usdPrice.map { "\($0.amount)" }, piece.productURL].compactMap { $0 }
                for text in withheld { #expect(!line.contains(text), "\(text) is in \(line)") }
            }
        }

        @Test func choosingAPieceStyleIsRecorded() async throws {
            let model = await open("good", taste: log)
            model.setPieceStyleChoice(typical: ["japandi"], compatible: ["japandi", "modern"], of: "harbor-sofa")
            model.setPieceStyleChoice(typical: ["japandi"], compatible: [], of: "no-such-piece")
            await model.waitForTasteWrites()
            #expect(
                log.appended.map(\.kind) == [
                    .pieceStyleChosen(
                        TasteEvent.PieceStyleChoice(kind: .sofa, typical: ["japandi"], compatible: ["modern"]))
                ])
        }

        // MARK: Failures and quitting

        /// Holds a store's writes until it is opened.
        private final class Gate: Sendable {
            private let isOpen = Mutex(false)
            func open() { isOpen.withLock { $0 = true } }
            func wait() { while !isOpen.withLock({ $0 }) { Thread.sleep(forTimeInterval: 0.01) } }
        }

        /// A store whose every write fails, or waits at `gate` first.
        private struct SlowTaste: TasteRecording {
            var log: StandInTasteLog
            var gate: Gate?
            var fails = false
            var failsRatings = false

            func append(_ event: TasteEvent) throws(TasteStoreError) {
                if fails { throw .unwritable(path: "/made-up/choices.jsonl", reason: "the disk is full") }
                gate?.wait()
                try log.append(event)
            }
            func events() throws(TasteStoreError) -> TasteEventsRead { try log.events() }
            func ratings() throws(TasteStoreError) -> TasteRatings { try log.ratings() }
            func setRating(_ entry: TasteRatings.Entry?, forKey key: String) throws(TasteStoreError) {
                if failsRatings { throw .unwritable(path: "/made-up/ratings.json", reason: "the disk is full") }
                try log.setRating(entry, forKey: key)
            }
            func thumbs() throws(TasteStoreError) -> TasteThumbs { try log.thumbs() }
            func setThumb(_ entry: TasteThumbs.Entry?, forKey key: String) throws(TasteStoreError) {
                try log.setThumb(entry, forKey: key)
            }
            func renameHouse(from old: String, to new: String, rooms: Set<String>) throws(TasteStoreError) {
                if failsRatings { throw .unwritable(path: "/made-up/ratings.json", reason: "the disk is full") }
                try log.renameHouse(from: old, to: new, rooms: rooms)
            }
            func learned() throws(TasteStoreError) -> LearnedTargets { try log.learned() }
            func writeLearned(_ targets: LearnedTargets) throws(TasteStoreError) { try log.writeLearned(targets) }
            func deleteHistory(includingLearned: Bool, at date: Date) throws(TasteStoreError) {
                try log.deleteHistory(includingLearned: includingLearned, at: date)
            }
        }

        @Test func aFailedWriteIsOneNoticeAndTheEditStands() async throws {
            try addResult()
            let model = await open(Self.result, taste: SlowTaste(log: log, fails: true))
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            await model.waitForTasteWrites()
            #expect(model.session?.layout.item("armchair-1")?.position == Self.openSpot)
            let message = try #require(model.notice?.message)
            #expect(message.hasPrefix("Drawing Room could not record your choice: "))
            #expect(message.contains("the disk is full"))
            #expect(model.tasteProblem?.contains("the disk is full") == true)
            model.notice = nil
            model.selectVariant("good")
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant(Self.result)
            await model.waitForTasteWrites()
            #expect(!model.variants.contains { $0.id == Self.result })
            #expect(model.notice?.undoes != nil)
        }

        /// The failure leaves another notice up, and is told the next time.
        @Test func aFailureBehindAnotherNoticeIsToldLater() async throws {
            let model = await open("good", taste: SlowTaste(log: log, fails: true))
            model.notice = StudioModel.Notice(message: "Made-up notice")
            model.setPieceStyleChoice(typical: ["japandi"], compatible: [], of: "harbor-sofa")
            await model.waitForTasteWrites()
            #expect(model.notice?.message == "Made-up notice")
            #expect(model.tasteProblem?.contains("the disk is full") == true)
            model.notice = nil
            model.setPieceStyleChoice(typical: ["modern"], compatible: [], of: "harbor-sofa")
            await model.waitForTasteWrites()
            #expect(model.notice?.message.hasPrefix("Drawing Room could not record your choice: ") == true)
        }

        /// The window goes to another house: the next model waits for the last one's writes.
        @Test func anotherHouseWaitsForTheLastOnesWrites() async throws {
            try addResult()
            let gate = Gate()
            defer { gate.open() }
            let store = SlowTaste(log: log, gate: gate)
            let first = await open(Self.result, taste: store)
            await first.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            first.tearDownForSwitch()
            let second = StudioModel(house: house, playbook: nil)
            second.taste = store
            #expect(!second.hasTasteToWrite)
            second.continueTaste(from: first)
            // Long enough for a write of its own to end, if it did not wait.
            try await Task.sleep(for: .milliseconds(500))
            #expect(second.hasTasteToWrite)
            #expect(log.appended.isEmpty)
            gate.open()
            await second.waitForTasteWrites()
            #expect(!second.hasTasteToWrite)
            #expect(names(log.appended) == ["kept", "handEdited"])
        }

        @Test func aFailureToldIsNotToldAgainInAnotherHouse() async throws {
            let store = SlowTaste(log: log, fails: true)
            let first = await open("good", taste: store)
            first.setPieceStyleChoice(typical: ["japandi"], compatible: [], of: "harbor-sofa")
            await first.waitForTasteWrites()
            #expect(first.notice != nil)
            let second = StudioModel(house: house, playbook: nil)
            second.taste = store
            second.continueTaste(from: first)
            second.setPieceStyleChoice(typical: ["modern"], compatible: [], of: "harbor-sofa")
            await second.waitForTasteWrites()
            #expect(second.tasteProblem != nil)
            #expect(second.notice == nil)
        }

        /// Quits, and returns once the quit is answered. `bound` is long unless the test is of the bound itself, so a
        /// busy machine does not end the wait early.
        private func quit(_ model: StudioModel, bound: Duration = .seconds(300)) async throws {
            let replied = Mutex<Bool?>(nil)
            let answer = StudioQuit.shouldTerminate(
                model: model, services: StudioServices(), tasteBound: bound,
                confirm: { _ in
                    Issue.record("the quit asked a question")
                    return false
                }, reply: { quit in replied.withLock { $0 = quit } })
            #expect(answer == .terminateLater)
            for _ in 0..<3000 where replied.withLock({ $0 }) == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(replied.withLock { $0 } == true)
        }

        @Test func quittingWritesTheHandEditFirst() async throws {
            try addResult()
            let model = await open(Self.result, taste: log)
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            try await quit(model)
            #expect(names(log.appended) == ["kept", "handEdited"])
            #expect(model.quitStop == .stopped)
        }

        @Test func quittingWithNothingToWriteIsImmediate() async throws {
            let model = await open("good", taste: log)
            let answer = StudioQuit.shouldTerminate(
                model: model, services: StudioServices(), confirm: { _ in false }, reply: { _ in })
            #expect(answer == .terminateNow)
        }

        /// A write that does not end does not hold the quit past its bound, 2 s in the app.
        @Test func aSlowDiskDoesNotHoldTheQuit() async throws {
            try addResult()
            let gate = Gate()
            defer { gate.open() }
            let model = await open(Self.result, taste: SlowTaste(log: log, gate: gate))
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            try await quit(model, bound: .milliseconds(200))
            #expect(log.appended.isEmpty)
            #expect(model.session?.layout.item("armchair-1")?.position == Self.openSpot)
            gate.open()
            await model.waitForTasteWrites()
            #expect(names(log.appended) == ["kept", "handEdited"])
        }

        @Test func closingTheWindowWritesTheHandEdit() async throws {
            try addResult()
            let model = await open(Self.result, taste: log)
            await model.apply(.move(itemID: "armchair-1", position: Self.openSpot))
            let closes = StudioQuit.shouldClose(
                model: model, services: StudioServices(), confirm: { _ in false }, quit: {})
            #expect(closes)
            for _ in 0..<1000 where log.appended.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(names(log.appended) == ["kept", "handEdited"])
        }
    }
#endif
