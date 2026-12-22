#if os(macOS)
    import AtelierCore
    import Foundation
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
                case .pieceStyleChosen: "pieceStyleChosen"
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
            await model.deleteVariant(Self.result)
            #expect(!model.variants.contains { $0.id == Self.result })
            #expect(!model.hasTasteToWrite)
            #expect(model.tasteState.writes == nil)
            #expect(model.notice == nil && model.tasteProblem == nil)
        }

        @Test func deletingADesignerResultRecordsDiscardedOnce() async throws {
            try addResult()
            let model = await open("good", taste: log)
            let deleted = TasteSnapshot.digest(of: try store().layout(variant: Self.result))
            await model.deleteVariant(Self.result)
            // Refused, since it is gone: nothing more is recorded.
            await model.deleteVariant(Self.result)
            // A layout no run made.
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

        /// Neither the variant shown nor one another Mac made the active one can be deleted, and a refusal records
        /// nothing: the store is asked first.
        @Test(arguments: [true, false])
        func aRefusedDeletionRecordsNothing(isShown: Bool) async throws {
            try addResult()
            let model = await open(isShown ? Self.result : "good", taste: log)
            if !isShown { try store().setActiveVariant(Self.result) }
            await model.deleteVariant(Self.result)
            await model.waitForTasteWrites()
            #expect(try store().manifest().variants.contains { $0.name == Self.result })
            #expect(model.notice != nil)
            #expect(log.appended.isEmpty)
        }

        @Test func aKeptResultIsStillRecordedDiscarded() async throws {
            try addResult(endedHoursAgo: 48)
            let model = await open("good", taste: log)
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
            while model.queuedCommitCount == 0 { await Task.yield() }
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

        // MARK: Products and pieces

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

            func append(_ event: TasteEvent) throws(TasteStoreError) {
                if fails { throw .unwritable(path: "/made-up/choices.jsonl", reason: "the disk is full") }
                gate?.wait()
                try log.append(event)
            }
            func events() throws(TasteStoreError) -> TasteEventsRead { try log.events() }
            func ratings() throws(TasteStoreError) -> TasteRatings { try log.ratings() }
            func setRating(_ entry: TasteRatings.Entry?, forKey key: String) throws(TasteStoreError) {
                try log.setRating(entry, forKey: key)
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
            await model.deleteVariant(Self.result)
            await model.waitForTasteWrites()
            #expect(!model.variants.contains { $0.id == Self.result })
            #expect(model.notice == nil)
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
