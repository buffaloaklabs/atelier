#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudioUI

    /// Designer and critique runs in the window's model, over stand-in services: no model is called (decision 376).
    @MainActor
    struct StudioDesignerRunTests {
        private let house: House
        private let date = ISO8601DateFormatter().date(from: "2026-12-05T22:32:00Z")!

        init() throws {
            house = try smallFixtureHouse()
        }

        private func open(
            designer: (any DesignCalling)? = nil, critic: (any CritiqueCalling)? = nil,
            calls: (any CallLedgerReading)? = nil, variant: String = "good",
            extractor: (any PieceExtracting)? = nil
        ) async -> StudioModel {
            let playbook = try? Playbook.load(from: repoRoot.appending(path: "Playbook"))
            let model = StudioModel(
                house: house, playbook: playbook, pieceExtractor: extractor, designer: designer, critic: critic,
                calls: calls ?? StandInLedger(remaining: 100))
            let date = date
            model.designClock = { date }
            model.designTimeZone = TimeZone(identifier: "America/Los_Angeles")!
            model.selectRoom("living-rect")
            model.selectVariant(variant)
            await model.waitForVariants()
            return model
        }

        /// Opens the sheet, checks exactly `styles`, and starts.
        private func start(_ model: StudioModel, styles: [String?], brief: String = "Movies at night.") async {
            model.openDesigner()
            await model.refreshTally()
            model.designerSheet?.brief = brief
            for index in model.designerSheet?.styles.indices ?? 0..<0 {
                let profileID = model.designerSheet?.styles[index].profileID
                model.designerSheet?.styles[index].isChecked = styles.contains(profileID)
            }
            await model.startDesign()
        }

        @Test func aRunAddsItsLayoutsToTheStrip() async throws {
            let designer = StandIn(["japandi": .layout("style-japandi"), "none": .layout("good")])
            let model = await open(designer: designer)
            await start(model, styles: ["japandi", nil])
            await model.waitForRun()
            let names = model.variants.map(\.id)
            #expect(names.contains("japandi-20261205-1432"))
            #expect(names.contains("none-20261205-1432"))
            let entry = try #require(model.variants.first { $0.id == "japandi-20261205-1432" })
            let store = try house.store(forRoom: "living-rect")
            let layout = try store.layout(variant: "japandi-20261205-1432")
            let profile = model.profile(for: layout)
            let report = RuleCatalog.standard.evaluate(
                prepared: try PreparedRoom(try store.room()), layout: layout, profile: profile)
            #expect(entry.softScore == report.softScore)
            #expect(model.designRun?.isFinished == true)
            #expect(model.runCards.isEmpty)
        }

        @Test func cardsFollowTheRun() async throws {
            let designer = StandIn(["japandi": .gated])
            let model = await open(designer: designer)
            await start(model, styles: ["japandi"])
            try await designer.waitForCalls(1)
            await settle {
                model.designRun?.cards.first.map { if case .calling = $0.stage { true } else { false } } == true
            }
            designer.openGate()
            await model.waitForRun()
            #expect(
                model.designRun?.cards.first?.stage
                    == .saved(
                        isValid: true, score: model.variants.first { $0.id == "japandi-20261205-1432" }?.softScore ?? -1
                    ))
        }

        @Test func aRunInAnotherRoomKeepsGoing() async throws {
            let designer = StandIn(["none": .gated])
            let model = await open(designer: designer)
            await start(model, styles: [nil])
            try await designer.waitForCalls(1)
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            #expect(model.runCards.isEmpty)
            designer.openGate()
            await model.waitForRun()
            #expect(
                try house.store(forRoom: "living-rect").manifest().variants.contains { $0.name == "none-20261205-1432" }
            )
            #expect(!model.variants.contains { $0.id == "none-20261205-1432" })
            model.selectRoom("living-rect")
            await model.waitForVariants()
            #expect(model.variants.contains { $0.id == "none-20261205-1432" })
        }

        @Test func stopRunCancelsTheCalls() async throws {
            let designer = StandIn(["japandi": .gated, "none": .gated])
            let model = await open(designer: designer)
            let before = model.variants.map(\.id)
            await start(model, styles: ["japandi", nil])
            try await designer.waitForCalls(2)
            model.stopRun()
            await model.waitForRun()
            #expect(model.designRun?.cards.map(\.stage) == [.canceled, .canceled])
            #expect(model.variants.map(\.id) == before)
        }

        @Test func stopStaysOnTheFirstCardShown() async throws {
            let designer = StandIn(["japandi": .layout("style-japandi"), "none": .gated])
            let model = await open(designer: designer)
            await start(model, styles: ["japandi", nil])
            #expect(model.stopCardID == 0)
            for _ in 0..<1000 where !model.variants.contains(where: { $0.id == "japandi-20261205-1432" }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            // The first style's card gave way to its layout; the next card shown carries Stop.
            #expect(model.runCards.map(\.id) == [1])
            #expect(model.stopCardID == 1)
            designer.openGate()
            await model.waitForRun()
            #expect(model.stopCardID == nil)
        }

        @Test func theStripShowsTheRun() async throws {
            let designer = StandIn(["japandi": .layout("style-japandi"), "none": .gated])
            let model = await open(designer: designer)
            #expect(model.runStripAnchor == nil)
            await start(model, styles: ["japandi", nil])
            // Before any layout lands, the run's first card.
            #expect(model.runStripAnchor == .runCard(0))
            for _ in 0..<1000 where !model.variants.contains(where: { $0.id == "japandi-20261205-1432" }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            // The first style's layout, listed after every other layout, then the card still under way.
            #expect(model.variants.last?.id == "japandi-20261205-1432")
            #expect(model.runStripAnchor == .variant("japandi-20261205-1432"))
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            #expect(model.runStripAnchor == nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            #expect(model.runStripAnchor == .variant("japandi-20261205-1432"))
            // Stopped, the second style's card is left in the strip, so the finished run keeps the anchor.
            model.stopRun()
            await model.waitForRun()
            #expect(model.designRun?.isFinished == true)
            #expect(model.runCards.map(\.id) == [1])
            #expect(model.runStripAnchor == .variant("japandi-20261205-1432"))
            model.dismissRunCard(1)
            #expect(model.runStripAnchor == nil)
        }

        /// A run whose every style saved leaves no card to dismiss; once it finishes it no longer holds the strip.
        @Test func aFinishedRunWithEveryLayoutSavedLetsTheStripGo() async throws {
            let designer = StandIn(["japandi": .layout("style-japandi"), "none": .layout("good")])
            let model = await open(designer: designer)
            await start(model, styles: ["japandi", nil])
            await model.waitForRun()
            #expect(model.designRun?.isFinished == true)
            #expect(model.runCards.isEmpty)
            #expect(model.designRun != nil)
            #expect(model.runStripAnchor == nil)
        }

        @Test func oneRunAtATime() async throws {
            let designer = StandIn(["none": .gated])
            let model = await open(designer: designer, critic: StandInCriticUI())
            #expect(model.canDesign && model.canCritique)
            await start(model, styles: [nil])
            #expect(!model.canDesign)
            #expect(!model.canCritique)
            designer.openGate()
            await model.waitForRun()
            #expect(model.canDesign)
        }

        @Test func noSheetOpensOverAnother() async throws {
            let model = await open(designer: StandIn([:]), critic: StandInCriticUI())
            model.referenceVariant = "no-lamps"
            model.openDesigner()
            #expect(model.designerSheet != nil)
            #expect(!model.canCritique)
            #expect(!model.canShowModelCalls)
            model.openCritique()
            #expect(model.critiqueSheet == nil)
            // Its own sheet does not keep Start off.
            await model.refreshTally()
            model.designerSheet?.brief = "Movies."
            await model.startDesign()
            #expect(model.designRun != nil)
            await model.waitForRun()
            model.openCritique()
            #expect(model.critiqueSheet != nil)
            #expect(!model.canDesign)
            model.dismissCritique()
            #expect(model.canShowModelCalls)
            model.showsModelCalls = true
            #expect(!model.canDesign)
            #expect(!model.canCritique)
        }

        @Test func theDesignerDefaultsFollowTheLayout() async throws {
            let designer = StandIn(["japandi": .layout("style-japandi")])
            let store = try house.store(forRoom: "living-rect")
            try store.save(
                layout: try fixtureCatalog.layout(room: "living-rect", variant: "style-japandi"),
                variant: "style-japandi")
            let model = await open(designer: designer, variant: "style-japandi")
            model.openDesigner()
            #expect(model.designerSheet?.checkedProfileIDs == ["japandi"])
            #expect(model.designerSheet?.keepsLockedPieces == false)
            model.dismissDesigner()
            await model.apply(.lock(itemID: "sofa-1"))
            model.openDesigner()
            #expect(model.designerSheet?.keepsLockedPieces == true)
            await model.refreshTally()
            model.designerSheet?.brief = "Movies."
            await model.startDesign()
            await model.waitForRun()
            #expect(designer.briefs.first?.keptItems.map(\.id) == ["sofa-1"])
            #expect(designer.briefs.first?.keptItems.first?.locked == true)
        }

        @Test func suggestCoveringsDefaultsOnAndTurningItOffReachesTheJob() async throws {
            let designer = StandIn(["none": .layout("good")])
            let model = await open(designer: designer)
            model.openDesigner()
            #expect(model.designerSheet?.suggestCoverings == true)
            await model.refreshTally()
            model.designerSheet?.brief = "Movies."
            await model.startDesign()
            await model.waitForRun()
            #expect(designer.receivedCalls.map(\.includeCoverings) == [true])

            model.openDesigner()
            #expect(model.designerSheet?.suggestCoverings == true)
            model.designerSheet?.suggestCoverings = false
            await model.refreshTally()
            model.designerSheet?.brief = "Movies."
            await model.startDesign()
            await model.waitForRun()
            #expect(designer.receivedCalls.map(\.includeCoverings) == [true, false])

            // The toggle is not remembered between openings.
            model.openDesigner()
            #expect(model.designerSheet?.suggestCoverings == true)
        }

        @Test func startIsOffPastTheLaunchsCount() async throws {
            let model = await open(designer: StandIn([:]), calls: StandInLedger(remaining: 1))
            model.openDesigner()
            await model.refreshTally()
            model.designerSheet?.brief = "Movies."
            for index in model.designerSheet!.styles.indices {
                model.designerSheet?.styles[index].isChecked = index < 2
            }
            #expect(model.designerSheet?.checkedProfileIDs.count == 2)
            #expect(model.designerSheet?.missing(tally: model.callTally)?.contains("1 more model call") == true)
            model.designerSheet?.styles[0].isChecked = false
            #expect(model.designerSheet?.missing(tally: model.callTally) == nil)
        }

        @Test func critiqueDefaultsToThePinnedLayouts() async throws {
            let model = await open(critic: StandInCriticUI())
            await model.enterCompareAll()
            model.pinnedVariants = ["good", "no-lamps", "chair-in-door-swing"]
            model.openCritique()
            #expect(model.critiqueSheet?.checked == ["good", "no-lamps"])
            #expect(model.critiqueSheet?.candidates.first { $0.variant == "chair-in-door-swing" }?.isValid == false)
        }

        @Test func theCritiqueSheetShowsThePlainScore() async throws {
            let store = try house.store(forRoom: "living-rect")
            var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            layout.provenance.profileID = "eclectic-bohemian"
            try store.save(layout: layout, variant: "good-bohemian")
            let model = await open(critic: StandInCriticUI(), variant: "good-bohemian")
            model.openCritique()
            let candidate = try #require(model.critiqueSheet?.candidates.first { $0.variant == "good-bohemian" })
            let report = RuleCatalog.standard.evaluate(
                prepared: try PreparedRoom(try store.room()), layout: layout, profile: model.profile(for: layout))
            let plain = try #require(report.softScoreWithoutDeferrals)
            // Under eclectic-bohemian a finding of `good` defers, so the two scores differ, and the sheet shows the plain one.
            #expect(plain != report.softScore)
            #expect(candidate.score == plain)
        }

        @Test func aCritiqueSavesTheChoice() async throws {
            let model = await open(critic: StandInCriticUI(choosing: "no-lamps"))
            model.referenceVariant = "no-lamps"
            model.openCritique()
            #expect(model.critiqueSheet?.checked == ["good", "no-lamps"])
            await model.refreshTally()
            model.critiqueSheet?.brief = "Movies."
            await model.startCritique()
            await model.waitForRun()
            #expect(model.variants.contains { $0.id == "no-lamps-critic-20261205-1432" })
            #expect(model.designRun?.cards.first?.stage == .chose("no-lamps-critic-20261205-1432"))
            model.showCritiqueResult()
            #expect(model.showsCritiqueResult)
        }

        @Test func quittingStopsTheRunFirst() async throws {
            let designer = StandIn(["none": .gated])
            let extractor = GatedExtractor()
            let model = await open(designer: designer, extractor: extractor)
            await start(model, styles: [nil])
            try await designer.waitForCalls(1)
            model.extractionTask = Task {
                do throws(PieceExtractionError) {
                    return .success(try await extractor.propose(from: "Made up.", modelName: "made-up"))
                } catch {
                    return .failure(error)
                }
            }
            let ended = Mutex(0)
            let services = StudioServices(endChildProcesses: { ended.withLock { $0 += 1 } })
            var asked: String?
            let replied = Mutex<Bool?>(nil)
            let answer = StudioQuit.shouldTerminate(
                model: model, services: services,
                confirm: {
                    asked = $0
                    return true
                },
                reply: { quit in replied.withLock { $0 = quit } })
            #expect(answer == .terminateLater)
            #expect(asked?.contains("designer or critique run") == true)
            for _ in 0..<1000 where replied.withLock({ $0 }) == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(replied.withLock { $0 } == true)
            #expect(ended.withLock { $0 } == 1)
            #expect(designer.sawCancel == 1)
            #expect(extractor.sawCancel)
            #expect(model.designRun?.isFinished == true)
        }

        @Test func cancelingTheQuitLeavesEverythingRunning() async throws {
            let designer = StandIn(["none": .gated])
            let model = await open(designer: designer)
            await start(model, styles: [nil])
            try await designer.waitForCalls(1)
            let answer = StudioQuit.shouldTerminate(
                model: model, services: StudioServices(), confirm: { _ in false }, reply: { _ in })
            #expect(answer == .terminateCancel)
            #expect(model.designRun?.isFinished == false)
            #expect(designer.sawCancel == 0)
            designer.openGate()
            await model.waitForRun()
        }

        @Test func closingTheWindowAsksTheSame() async throws {
            let designer = StandIn(["none": .gated])
            let model = await open(designer: designer)
            let closesAtOnce = StudioQuit.shouldClose(
                model: model, services: StudioServices(), confirm: { _ in false }, quit: {})
            #expect(closesAtOnce)
            await start(model, styles: [nil])
            try await designer.waitForCalls(1)
            var asked: String?
            let closes = StudioQuit.shouldClose(
                model: model, services: StudioServices(),
                confirm: {
                    asked = $0
                    return false
                }, quit: {})
            #expect(!closes)
            #expect(asked?.contains("designer or critique run") == true)
            #expect(model.designRun?.isFinished == false)
            designer.openGate()
            await model.waitForRun()
        }

        @Test func aConfirmedStopIsAskedOnce() async throws {
            let designer = StandIn(["none": .stubborn])
            let model = await open(designer: designer)
            await start(model, styles: [nil])
            try await designer.waitForCalls(1)
            let asked = Mutex(0)
            let confirm: (String) -> Bool = { _ in
                asked.withLock { $0 += 1 }
                return true
            }
            let quit = Mutex(false)
            let closes = StudioQuit.shouldClose(
                model: model, services: StudioServices(), bound: .milliseconds(50), confirm: confirm,
                quit: { quit.withLock { $0 = true } })
            #expect(!closes)
            // A second close while the stop is under way neither asks nor closes.
            let closesAgain = StudioQuit.shouldClose(
                model: model, services: StudioServices(), confirm: confirm, quit: {})
            #expect(!closesAgain)
            let quitDuringTheStop = StudioQuit.shouldTerminate(
                model: model, services: StudioServices(), confirm: confirm, reply: { _ in })
            #expect(quitDuringTheStop == .terminateCancel)
            for _ in 0..<1000 where !quit.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
            #expect(quit.withLock { $0 })
            // The call outlived the bound, so the run is still under way, and the quit that follows does not ask again.
            #expect(model.quitQuestion != nil)
            let quitAfterTheStop = StudioQuit.shouldTerminate(
                model: model, services: StudioServices(), confirm: confirm, reply: { _ in })
            #expect(quitAfterTheStop == .terminateNow)
            #expect(asked.withLock { $0 } == 1)
            designer.openGate()
            await model.waitForRun()
        }

        @Test func aStoppedExtractionIsNoLongerBeingRead() async throws {
            let extractor = GatedExtractor()
            let model = await open(extractor: extractor)
            model.openNewPiece()
            let reading = Task { await model.proposeFromDescription("A made-up sofa.", modelName: "made-up") }
            for _ in 0..<1000 where model.extractionTask == nil { try await Task.sleep(for: .milliseconds(5)) }
            #expect(model.quitQuestion?.contains("piece description") == true)
            await model.stopEverything(bound: .seconds(5), endChildProcesses: {})
            await reading.value
            #expect(extractor.sawCancel)
            #expect(model.extractionTask == nil)
            #expect(model.quitQuestion == nil)
        }

        /// Waits until `condition` holds, a turn of the main actor at a time, for at most two seconds.
        private func settle(_ condition: () -> Bool) async {
            for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        }
    }
#endif
