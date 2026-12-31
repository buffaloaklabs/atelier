#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierTestSupport
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudio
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
            // The strip stays where the run left it, and its last layout, listed as it ends, still shows the run's
            // results (decision 1750); a layout deleted later, or the room opened again, shows the active one.
            let count = model.variants.count
            #expect(model.stripRunAnchor == nil)
            // The two calls run at once, so either layout may be saved, and listed, first.
            let made = model.variants.suffix(2).map(\.id)
            #expect(Set(made) == ["japandi-20261205-1432", "none-20261205-1432"])
            #expect(model.stripAnchor(countFrom: count - 1, to: count) == .variant(try #require(made.first)))
            #expect(model.stripAnchor(countFrom: count + 1, to: count) == nil)
            #expect(model.stripAnchor(countFrom: 0, to: count) == nil)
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

        /// Decision 1996: a locked lamp kept without its table would hang in the air in every result.
        @Test func whatALockedPieceStandsOnIsKeptWithIt() async throws {
            let designer = StandIn(["none": .layout("good")])
            let model = await open(designer: designer)
            await model.apply(.lock(itemID: "table-lamp-1"))
            model.openDesigner()
            let sheet = try #require(model.designerSheet)
            #expect(sheet.lockedItems.map(\.id) == ["side-table-1", "table-lamp-1"])
            #expect(sheet.supportCount == 1)
            await model.refreshTally()
            model.designerSheet?.brief = "Movies."
            await model.startDesign()
            await model.waitForRun()
            let kept = try #require(designer.briefs.first).keptItems
            #expect(kept.map(\.id) == ["side-table-1", "table-lamp-1"])
            #expect(kept.allSatisfy { $0.locked && $0.placedBy == .user })
            // The layout itself is as it was: the table is not locked in it.
            #expect(model.session?.layout.item("side-table-1")?.locked == false)
        }

        @Test func theKeepLineCountsOnlyWhatIsLocked() {
            #expect(DesignerText.keepLine(count: 1, layout: "good") == "Keep the 1 locked piece of good")
            #expect(
                DesignerText.keepLine(count: 1, layout: "good", withSupports: true)
                    == "Keep the 1 locked piece of good, and what it stands on")
            #expect(
                DesignerText.keepLine(count: 2, layout: "good", withSupports: true)
                    == "Keep the 2 locked pieces of good, and what they stand on")
        }

        /// A proposed covering becomes the nearest product of the catalog, its swatch in the house (decision 2137).
        @Test func proposedCoveringsAreSavedAsRealProducts() async throws {
            var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            layout.proposedCoverings = [
                OpeningCovering(
                    openingID: "window-1",
                    covering: WindowCovering(
                        type: .roller, mount: .inside, opacity: .lightFiltering, material: "linen",
                        color: LabColor(srgbHex: "#EAE2D3"), source: .designer))
            ]
            for hasCatalog in [true, false] {
                let model = await open(designer: StandIn(["none": .made(layout)]))
                if hasCatalog {
                    model.coveringCatalogSource = CoveringCatalogFolder(
                        url: repoRoot.appending(path: "Fixtures/coverings"))
                }
                model.openDesigner()
                await model.refreshTally()
                model.designerSheet?.brief = "Movies."
                await model.startDesign()
                await model.waitForRun()
                let name = try #require(model.designRun?.cards.first?.variant)
                let saved = try model.house.store(forRoom: "living-rect").layout(variant: name)
                let covering = try #require(saved.proposedCoverings?.first?.covering)
                #expect(covering.product?.entryID == (hasCatalog ? "rl-linen-lf" : nil))
                #expect((covering.texture != nil) == hasCatalog)
                if let image = covering.texture?.image {
                    #expect(throws: Never.self) { try model.surfaceImageLibrary.fileURL(for: image).get() }
                }
            }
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
            #expect(
                model.designerSheet?.missing(tally: model.callTally, openRoom: "living-rect")?.contains(
                    "1 more model call") == true)
            model.designerSheet?.styles[0].isChecked = false
            #expect(model.designerSheet?.missing(tally: model.callTally, openRoom: "living-rect") == nil)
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

        /// Another Mac deletes the room while the sheet is up: Start makes no call and closes the sheet, the window then
        /// goes to the next room, and the brief is not that room's.
        @Test func aSheetOverARoomDeletedElsewhereKeepsNothing() async throws {
            let model = await open(designer: StandIn(["none": .layout("good")]))
            let watcher = StandInHouseWatcher()
            model.watchHouse(with: watcher)
            model.openDesigner()
            await model.refreshTally()
            model.designerSheet?.brief = "Movies at night."
            _ = try model.house.removeRoom(
                "living-rect", trash: StandInTrash(folder: try temporaryDirectory().appending(path: "Trash")))
            watcher.post(.roomList)
            await Task.yield()
            #expect(model.selectedRoom == "living-rect")
            await model.startDesign()
            #expect(model.designRun == nil)
            #expect(model.designerSheet == nil)
            await model.waitForHouseChanges()
            let next = try #require(model.selectedRoom)
            #expect(next != "living-rect")
            #expect(model.designBriefs.isEmpty)
        }

        /// A finished critique's review opens from the card's button and Designer > Show Last Critique, while its card is
        /// held (decision 1645).
        @Test func theReviewCanBeShownWhileTheCritiqueIsHeld() async throws {
            let model = await open(
                designer: StandIn(["none": .layout("good")]), critic: StandInCriticUI(choosing: "no-lamps"))
            #expect(!model.canShowCritiqueResult)
            await start(model, styles: [nil], brief: "Movies.")
            await model.waitForRun()
            #expect(!model.canShowCritiqueResult)
            model.referenceVariant = "no-lamps"
            model.openCritique()
            await model.refreshTally()
            model.critiqueSheet?.brief = "Movies."
            await model.startCritique()
            #expect(!model.canShowCritiqueResult)
            await model.waitForRun()
            #expect(model.canShowCritiqueResult)
            model.dismissRun()
            #expect(!model.canShowCritiqueResult)
        }

        /// Compare All's line speaks of the room's run while it is under way, and of a critique until it is put away
        /// (decision 1648).
        @Test func compareAllSpeaksOfTheRun() async throws {
            let model = await open(critic: StandInCriticUI(choosing: "no-lamps"))
            model.referenceVariant = "no-lamps"
            model.openCritique()
            await model.refreshTally()
            model.critiqueSheet?.brief = "Movies."
            await model.startCritique()
            #expect(model.compareRun == nil)
            await model.enterCompareAll()
            #expect(model.compareRun != nil)
            await model.waitForRun()
            let run = try #require(model.compareRun)
            #expect(run.hasReview)
            #expect(CompareText.run(run, now: .now).hasPrefix("Critic"))
            model.dismissRun()
            #expect(model.compareRun == nil)
        }

        /// A critique started in Compare All adds the layout it saves to the table, and leaves the pins as they were
        /// (decision 1648).
        @Test func aCritiqueInCompareAllAddsItsLayoutToTheTable() async throws {
            let model = await open(critic: StandInCriticUI(choosing: "no-lamps"))
            await model.enterCompareAll()
            model.pinnedVariants = ["good", "no-lamps"]
            model.openCritique()
            await model.refreshTally()
            model.critiqueSheet?.brief = "Movies."
            await model.startCritique()
            await model.waitForRun()
            let saved = "no-lamps-critic-20261205-1432"
            #expect(model.comparisonColumn(saved) != nil)
            #expect(model.pinnedVariants == ["good", "no-lamps"])
            #expect(model.comparison?.rows.allSatisfy { $0.cells.count == model.comparison?.columns.count } == true)
            model.togglePin(saved)
            #expect(model.pinnedScene(for: saved) != nil)
        }

        /// The Designer sheet opens with the brief last written for its room, whether the sheet was canceled or its run
        /// started, and empty in another room (decision 1649).
        @Test func theBriefIsKeptForItsRoom() async throws {
            let model = await open(designer: StandIn(["none": .layout("good")]))
            model.openDesigner()
            #expect(model.designerSheet?.brief == "")
            model.designerSheet?.brief = "Movies at night."
            model.dismissDesigner()
            model.openDesigner()
            #expect(model.designerSheet?.brief == "Movies at night.")
            model.dismissDesigner()
            await start(model, styles: [nil], brief: "A quiet reading room.")
            await model.waitForRun()
            model.openDesigner()
            #expect(model.designerSheet?.brief == "A quiet reading room.")
            model.dismissDesigner()
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            model.openDesigner()
            #expect(model.designerSheet?.brief == "")
        }

        /// The Critique sheet's brief outlives a cancel and a start whose layout could not be read; once a critique ran,
        /// and for a brief left as it was, the sheet follows the room's latest run (decision 1824).
        @Test func theCritiquesBriefIsKeptUntilItRuns() async throws {
            let model = await open(
                designer: StandIn(["none": .layout("good")]), critic: StandInCriticUI(choosing: "no-lamps"))
            await start(model, styles: [nil], brief: "Movies.")
            await model.waitForRun()
            model.referenceVariant = "no-lamps"
            model.openCritique()
            #expect(model.critiqueSheet?.brief == "Movies.")
            model.dismissCritique()
            #expect(model.critiqueBriefs.isEmpty)
            model.openCritique()
            model.critiqueSheet?.brief = "A quiet reading room."
            model.dismissCritique()
            model.openCritique()
            #expect(model.critiqueSheet?.brief == "A quiet reading room.")

            await model.refreshTally()
            let file = house.url.appending(path: "living-rect.atelier/designs/no-lamps.json")
            let stored = try Data(contentsOf: file)
            try Data("made-up damage".utf8).write(to: file)
            await model.startCritique()
            #expect(model.critiqueSheet == nil && model.notice?.message.contains("could not be read") == true)
            try stored.write(to: file)
            model.openCritique()
            #expect(model.critiqueSheet?.brief == "A quiet reading room.")

            // A later run than the designer's, so its record is the room's newest.
            let later = date.addingTimeInterval(60)
            model.designClock = { later }
            await model.refreshTally()
            await model.startCritique()
            await model.waitForRun()
            #expect(model.critiqueBriefs.isEmpty)
            model.openCritique()
            #expect(model.critiqueSheet?.brief == "A quiet reading room.")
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

        /// Holds the thread a commit runs on until opened.
        private final class CommitGate: Sendable {
            private let isOpen = Mutex(false)
            func open() { isOpen.withLock { $0 = true } }
            func wait() { while !isOpen.withLock({ $0 }) { Thread.sleep(forTimeInterval: 0.005) } }
        }

        /// What the quit answered; `nil` while it waits.
        @MainActor private final class QuitReply {
            var value: Bool?
        }

        private func quit(_ model: StudioModel, replied: QuitReply) -> NSApplication.TerminateReply {
            StudioQuit.shouldTerminate(
                model: model, services: StudioServices(),
                confirm: { _ in
                    Issue.record("the quit asked a question")
                    return false
                }, reply: { quit in replied.value = quit })
        }

        /// An edit still landing is written before the app quits, with no taste log to wait for it (decision 1565).
        @Test func quittingWaitsForAQueuedEdit() async throws {
            let model = await open()
            #expect(model.taste == nil)
            let gate = CommitGate()
            defer { gate.open() }
            let start = try #require(model.session?.layout.item("armchair-1")).position
            let moved = start + Vec2(x: 0.1, z: 0)
            let edit = Task.immediate {
                await model.commit { session throws(EditSessionError) in
                    gate.wait()
                    return try session.apply(.move(itemID: "armchair-1", position: moved))
                }
            }
            let replied = QuitReply()
            #expect(quit(model, replied: replied) == .terminateLater)
            try await Task.sleep(for: .milliseconds(100))
            #expect(replied.value == nil)
            gate.open()
            for _ in 0..<1000 where replied.value == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(replied.value == true)
            let stored = try house.store(forRoom: "living-rect").layout(variant: "good")
            #expect(stored.item("armchair-1")?.position == moved)
            _ = await edit.value
        }

        /// So is a room's finish, whose sheet closed as if it were saved.
        @Test func quittingWaitsForARoomsFinishes() async throws {
            let model = await open()
            model.isWritingFinishes = true
            let replied = QuitReply()
            #expect(quit(model, replied: replied) == .terminateLater)
            try await Task.sleep(for: .milliseconds(100))
            #expect(replied.value == nil)
            model.isWritingFinishes = false
            for _ in 0..<1000 where replied.value == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(replied.value == true)
        }

        /// A clock whose sleeps end at once, so a wait of any length takes no time.
        private final class SkippingClock: Clock {
            private let time = Mutex(ContinuousClock.now)
            var now: ContinuousClock.Instant { time.withLock { $0 } }
            var minimumResolution: Duration { .zero }
            func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws {
                time.withLock { $0 = max($0, deadline) }
                await Task.yield()
            }
        }

        /// A write that never ends calls the quit off at the bound, says what is still being written, and lets the next
        /// quit go without waiting (decision 1565).
        @Test func aQuitGivesUpOnAWriteThatNeverEnds() async throws {
            let model = await open()
            model.isWritingFinishes = true
            defer { model.isWritingFinishes = false }
            let replied = QuitReply()
            let clock = SkippingClock()
            let start = clock.now
            let answer = StudioQuit.shouldTerminate(
                model: model, services: StudioServices(), clock: clock, confirm: { _ in false },
                reply: { replied.value = $0 })
            #expect(answer == .terminateLater)
            try await Wait.until("the quit's reply") { replied.value != nil }
            #expect(replied.value == false)
            #expect(start.duration(to: clock.now) >= StudioQuit.houseBound)
            #expect(start.duration(to: clock.now) < StudioQuit.houseBound + .seconds(1))
            #expect(model.notice?.message == StudioModel.quitGaveUp("the room's finish"))
            #expect(!model.isStoppingToQuit)
            #expect(quit(model, replied: QuitReply()) == .terminateNow)
        }

        /// So does closing the window, which stays open; a write that ends in time lets it quit.
        @Test func closingTheWindowWaitsForAWriteOrGivesUp() async throws {
            let model = await open()
            model.isWritingFinishes = true
            defer { model.isWritingFinishes = false }
            var quits = 0
            let closes = StudioQuit.shouldClose(
                model: model, services: StudioServices(), confirm: { _ in false }, quit: { quits += 1 })
            #expect(!closes)
            #expect(model.isStoppingToQuit)
            model.isWritingFinishes = false
            for _ in 0..<1000 where quits == 0 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(quits == 1)

            let stuck = await open()
            stuck.isWritingFinishes = true
            defer { stuck.isWritingFinishes = false }
            var stuckQuits = 0
            let stuckCloses = StudioQuit.shouldClose(
                model: stuck, services: StudioServices(), clock: SkippingClock(), confirm: { _ in false },
                quit: { stuckQuits += 1 })
            #expect(!stuckCloses)
            try await Wait.until("the quit to give up") { !stuck.isStoppingToQuit }
            #expect(stuckQuits == 0)
            #expect(stuck.notice?.message == StudioModel.quitGaveUp("the room's finish"))
        }

        /// Once a quit has begun, neither sheet's Start nor Read Description starts a call (decision 1505).
        @Test func quittingStartsNoRunAndNoExtraction() async throws {
            let designer = StandIn(["none": .layout("good")])
            let model = await open(designer: designer, critic: StandInCriticUI(), extractor: GatedExtractor())
            await model.stopEverything(endChildProcesses: {})
            await start(model, styles: [nil])
            #expect(model.designRun == nil)
            await model.waitForRun()
            #expect(designer.calls == 0)
            model.dismissDesigner()
            model.referenceVariant = "no-lamps"
            model.openCritique()
            model.critiqueSheet?.brief = "Movies."
            await model.startCritique()
            #expect(model.designRun == nil)
            await model.waitForRun()
            model.dismissCritique()
            model.openNewPiece()
            let reading = Task.immediate { await model.proposeFromDescription("A made-up sofa.", modelName: "made-up") }
            #expect(model.pieceSheet?.isExtracting == false && model.extractionTask == nil)
            reading.cancel()
            model.extractionTask?.cancel()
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

        // MARK: A saved card's products (decision 1234)

        private static let japandi = "japandi-20261205-1432"

        /// `open` with the made-up suggestion index installed and a stand-in fit check.
        private func openWithIndex(_ designer: StandIn) async throws -> StudioModel {
            let model = await open(designer: designer)
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            model.pieceFitChecker = StudioProductsTests.fits
            return model
        }

        /// A finished run with one saved card, its products built.
        private func savedRun() async throws -> StudioModel {
            let model = try await openWithIndex(StandIn(["japandi": .layout("style-japandi")]))
            await start(model, styles: ["japandi"])
            await model.waitForRun()
            await model.waitForCardProducts()
            return model
        }

        @Test func aSavedCardShowsItsProductsWhenTheIndexIsSet() async throws {
            let model = try await openWithIndex(
                StandIn(["japandi": .layout("style-japandi"), "none": .layout("good")]))
            await start(model, styles: ["japandi", nil])
            await model.waitForRun()
            await model.waitForCardProducts()
            let cards = try #require(model.designRun?.cards)
            #expect(cards.count == 2)
            for card in cards {
                let variant = try #require(card.variant)
                #expect(card.products?.hasPrefix("Products: ") == true)
                let plan = try #require(await model.productPlanSummary(room: "living-rect", variant: variant))
                #expect(plan.coveredItemCount > 0)
                #expect(card.products == ProductPlanText.summary(plan))
                // The run's card gives way to the layout's own, which carries the line.
                #expect(model.productsCard(forVariant: variant)?.id == card.id)
            }
            #expect(model.runCards.isEmpty)
            #expect(model.showsCardProducts)
            // The run is over, so nothing else holds the strip at its layouts (decision 1235).
            #expect(model.runStripAnchor == nil)
            let first = try #require(model.variants.first { entry in cards.contains { $0.variant == entry.id } })
            #expect(model.cardProductsAnchor == .variant(first.id))
            #expect(model.productsCard(forVariant: "good") == nil)
            #expect(model.mode == .edit && model.activeVariant == "good")
        }

        @Test func noIndexNoLine() async throws {
            let model = try await openWithIndex(StandIn(["japandi": .layout("style-japandi")]))
            for store in [nil, SuggestionStore(dataDirectory: try temporaryDirectory())] {
                model.suggestionStore = store
                await start(model, styles: ["japandi"])
                await model.waitForRun()
                await model.waitForCardProducts()
                let card = try #require(model.designRun?.cards.first)
                #expect(card.variant != nil && card.products == nil)
                #expect(!model.showsCardProducts)
            }
        }

        @Test func theSummaryReadsNoPage() async throws {
            let model = try await openWithIndex(StandIn(["japandi": .layout("style-japandi")]))
            var services = try ScriptedListingServices(
                script: ListingScript(page: "listings/pages/jsonld-product-3dmodel.page.json"),
                fixtures: try FixtureCatalog(),
                assets: try ListingScriptAssets.write(into: try temporaryDirectory().appending(path: "assets")),
                catalogURL: try temporaryDirectory().appending(path: "catalog")
            ).services
            let loader = StudioProductsTests.CountingPageLoader()
            services.pageLoader = loader
            model.listingServices = services
            await start(model, styles: ["japandi"])
            await model.waitForRun()
            await model.waitForCardProducts()
            #expect(model.designRun?.cards.first?.products != nil)
            #expect(loader.loads == 0)
            #expect(model.listingRows.isEmpty)
        }

        @Test func clickingTheLineOpensProductsOnThatVariant() async throws {
            let model = try await savedRun()
            #expect(model.activeVariant == "good")
            model.openCardProducts(0)
            #expect(model.activeVariant == Self.japandi)
            #expect(model.mode == .products)
            #expect(model.products?.variant == Self.japandi)
            await model.waitForProductPlan()
            #expect(model.products?.plan.map(ProductPlanText.summary) == model.designRun?.cards.first?.products)

            // With Products open on another layout, the click moves it; on the same one, it stays as it is.
            model.selectVariant("no-lamps")
            model.openCardProducts(0)
            #expect(model.mode == .products && model.products?.variant == Self.japandi)
            await model.waitForProductPlan()
            let generation = model.productsGeneration
            model.openCardProducts(0)
            #expect(model.productsGeneration == generation)
        }

        /// The line is the layout's own even when the owner changed rooms: the click goes back to its room.
        @Test func aCardOfAnotherRoomIsBuiltAndOpensThere() async throws {
            let designer = StandIn(["japandi": .gated])
            let model = try await openWithIndex(designer)
            await start(model, styles: ["japandi"])
            try await designer.waitForCalls(1)
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            designer.openGate()
            await model.waitForRun()
            await model.waitForCardProducts()
            #expect(model.designRun?.cards.first?.products?.hasPrefix("Products: ") == true)
            #expect(model.selectedRoom == "bedroom-rect" && !model.showsCardProducts)
            #expect(model.cardProductsAnchor == nil)
            model.openCardProducts(0)
            #expect(model.selectedRoom == "living-rect" && model.activeVariant == Self.japandi)
            #expect(model.mode == .products && model.products?.roomSlug == "living-rect")
            await model.waitForVariants()
            #expect(model.productsCard(forVariant: Self.japandi) != nil)
        }

        /// Products never opens on a layout other than the card's: not when it cannot be read, and nothing changes
        /// while a sheet holds the window.
        @Test func aClickThatCannotOpenTheLayoutOpensNoProducts() async throws {
            let model = try await savedRun()
            model.showsStyleGallery = true
            model.openCardProducts(0)
            #expect(model.activeVariant == "good" && model.mode == .edit && model.products == nil)
            model.showsStyleGallery = false
            // Deleted by another Mac, the layout is still listed here.
            try house.store(forRoom: "living-rect").removeVariant(named: Self.japandi)
            model.openCardProducts(0)
            #expect(model.activeVariant == "good" && model.mode == .edit && model.products == nil)
            #expect(model.notice != nil)
        }

        /// A build still under way when its run is dismissed or replaced writes to no card, the next run's included.
        @Test(arguments: [false, true]) func aBuildOutlivingItsRunIsDropped(replaced: Bool) async throws {
            let model = try await openWithIndex(
                StandIn(["japandi": .layout("style-japandi"), "none": .layout("good")]))
            let gate = StudioProductsTests.FitGate()
            defer { gate.open() }
            model.pieceFitChecker = gate.checker
            await start(model, styles: ["japandi", nil])
            await model.waitForRun()
            // The build runs on its own; a loaded machine may take a while to reach its first check.
            for _ in 0..<6_000 where gate.calls == 0 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(gate.calls == 1)
            let build = try #require(model.cardProductsTask)
            model.dismissRun()
            #expect(model.designRun == nil && model.cardProductsTask == nil)
            if replaced {
                // The next run builds no products of its own.
                model.suggestionStore = nil
                await start(model, styles: ["japandi", nil])
                await model.waitForRun()
            }
            gate.open()
            await build.value
            // The check under way was the last: neither the rest of that plan nor the second card's was built.
            #expect(gate.calls == 1)
            #expect(model.designRun?.cards.allSatisfy { $0.variant != nil && $0.products == nil } ?? !replaced)
        }

        /// Products builds the layout's plan again after each change, and the card's line follows it.
        @Test func theLineFollowsProducts() async throws {
            let model = try await savedRun()
            let before = try #require(model.designRun?.cards.first?.products)
            model.openCardProducts(0)
            await model.waitForProductPlan()
            await model.apply(.remove(itemID: "sofa-1"))
            await model.waitForProductPlan()
            let plan = try #require(model.products?.plan)
            #expect(ProductPlanText.summary(plan) != before)
            #expect(model.designRun?.cards.first?.products == ProductPlanText.summary(plan))
        }

        /// The products of the card's layout as it is now, in the line's words.
        private func currentLine(_ model: StudioModel) async throws -> String {
            ProductPlanText.summary(
                try #require(await model.productPlanSummary(room: "living-rect", variant: Self.japandi)))
        }

        private func waitForChecks(_ gate: StudioProductsTests.FitGate) async throws {
            for _ in 0..<6_000 where gate.calls == 0 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(gate.calls == 1)
        }

        /// A proposal kept from the designer conversation changes the run's layout, so its card's line is built again
        /// (decisions 1214 and 1234).
        @Test func theLineFollowsAKeptProposal() async throws {
            let model = try await savedRun()
            let before = try #require(model.designRun?.cards.first?.products)
            model.selectVariant(Self.japandi)
            model.editParser = ScriptedEditParser(
                script: ConversationScript(entries: [
                    .init(words: "Take out the sofa", parsed: .edits([.remove(itemID: "sofa-1")], dropped: []))
                ]))
            model.ask("Take out the sofa")
            await model.waitForAsking()
            guard case .proposals(let proposals) = model.conversation.turns.last?.answer else {
                Issue.record("Expected proposals")
                return
            }
            await model.keep(try #require(proposals.first))
            await model.waitForCardProducts()
            let kept = try await currentLine(model)
            #expect(kept != before)
            #expect(model.designRun?.cards.first?.products == kept)
        }

        /// The line follows a layout edited with Products closed: an edit, an undo, and the file read again.
        @Test func theLineFollowsEditsMadeOutsideProducts() async throws {
            let model = try await savedRun()
            let before = try #require(model.designRun?.cards.first?.products)
            model.selectVariant(Self.japandi)
            await model.apply(.remove(itemID: "sofa-1"))
            // The strip keeps the line's place while the line is built again.
            #expect(model.showsCardProducts)
            await model.waitForCardProducts()
            let edited = try await currentLine(model)
            #expect(edited != before)
            #expect(model.designRun?.cards.first?.products == edited)
            await model.undo()
            await model.waitForCardProducts()
            #expect(model.designRun?.cards.first?.products == before)

            let store = try house.store(forRoom: "living-rect")
            var written = try store.layout(variant: Self.japandi)
            written.items.removeAll { $0.id == "sofa-1" }
            try store.save(layout: written, variant: Self.japandi)
            model.reloadActiveVariant()
            await model.waitForCardProducts()
            #expect(model.designRun?.cards.first?.products == edited)

            var room = try #require(model.openRoom?.room.room)
            room.ceilingHeight += 0.25
            await model.roomChanged(to: try PreparedRoom(room), slug: "living-rect")
            #expect(model.cardProductsTask != nil)
            await model.waitForCardProducts()
            #expect(try await model.designRun?.cards.first?.products == currentLine(model))
        }

        /// A summary of the layout as it was before an edit is never shown, and quick edits wait as one build.
        @Test func anEditDuringTheBuildDropsItsLine() async throws {
            let model = try await openWithIndex(StandIn(["japandi": .layout("style-japandi")]))
            let gate = StudioProductsTests.FitGate()
            defer { gate.open() }
            model.pieceFitChecker = gate.checker
            await start(model, styles: ["japandi"])
            await model.waitForRun()
            try await waitForChecks(gate)
            model.selectVariant(Self.japandi)
            await model.apply(.remove(itemID: "sofa-1"))
            await model.apply(.remove(itemID: "rug-1"))
            #expect(model.cardProductsQueue.count == 1)
            #expect(model.designRun?.cards.first?.products == nil)
            gate.open()
            await model.waitForCardProducts()
            #expect(try await model.designRun?.cards.first?.products == currentLine(model))
        }

        /// A deleted layout's run card comes back to the strip with no products, those still being built included.
        @Test func aDeletedLayoutsCardHasNoProducts() async throws {
            let model = try await savedRun()
            #expect(model.showsCardProducts)
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant(Self.japandi)
            #expect(model.runCards.map(\.id) == [0])
            #expect(model.designRun?.cards.first?.products == nil && !model.showsCardProducts)

            let gate = StudioProductsTests.FitGate()
            defer { gate.open() }
            model.pieceFitChecker = gate.checker
            await start(model, styles: ["japandi"])
            await model.waitForRun()
            try await waitForChecks(gate)
            let variant = try #require(model.designRun?.cards.first?.variant)
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant(variant)
            gate.open()
            await model.waitForCardProducts()
            #expect(model.designRun?.cards.first?.products == nil && !model.showsCardProducts)
        }

        // MARK: Changes that come back through the house's watcher (decision 1234)

        /// Counts the fit checks and the ceiling heights of the rooms they were made in.
        private func countChecks(_ model: StudioModel) -> StudioProductsTests.Mutexed<[Double]> {
            let checks = StudioProductsTests.Mutexed<[Double]>([])
            model.pieceFitChecker = { piece, layout, variant, room, profile, preferred in
                checks.mutate { $0.append(room.room.ceilingHeight) }
                return StudioProductsTests.fits(piece, layout, variant, room, profile, preferred)
            }
            return checks
        }

        private func post(_ changes: [HouseChange], to model: StudioModel, _ watcher: StandInHouseWatcher) async {
            for change in changes { watcher.post(change) }
            await Task.yield()
            await model.waitForHouseChanges()
        }

        /// This window's own writes, read back, build nothing again: neither a line shown nor one being built.
        @Test func aCardIsNotBuiltAgainForTheWindowsOwnWrites() async throws {
            let watcher = StandInHouseWatcher()
            let model = try await savedRun()
            model.watchHouse(with: watcher)
            let line = try #require(model.designRun?.cards.first?.products)
            let checks = countChecks(model)
            let changes: [HouseChange] = [
                .room(slug: "living-rect"), .variant(slug: "living-rect", variant: Self.japandi),
            ]
            await post(changes, to: model, watcher)
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            await post(changes, to: model, watcher)
            #expect(model.cardProductsTask == nil && model.designRun?.cards.first?.products == line)
            #expect(checks.value.isEmpty)

            // Products' own landing knows what it was built from too.
            model.openCardProducts(0)
            await model.waitForProductPlan()
            model.leaveProducts()
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            await post(changes, to: model, watcher)
            #expect(model.cardProductsTask == nil && model.designRun?.cards.first?.products == line)

            // Another Mac's change is another matter.
            let store = try house.store(forRoom: "living-rect")
            var layout = try store.layout(variant: Self.japandi)
            layout.items.removeAll { $0.id == "sofa-1" }
            try store.save(layout: layout, variant: Self.japandi)
            await post(changes, to: model, watcher)
            await model.waitForCardProducts()
            #expect(model.designRun?.cards.first?.products != line)
            #expect(try await model.designRun?.cards.first?.products == currentLine(model))
        }

        @Test func aCardBeingBuiltIsNotStartedAgainForTheWindowsOwnWrites() async throws {
            let watcher = StandInHouseWatcher()
            let model = try await openWithIndex(StandIn(["japandi": .layout("style-japandi")]))
            model.watchHouse(with: watcher)
            let gate = StudioProductsTests.FitGate()
            defer { gate.open() }
            model.pieceFitChecker = gate.checker
            await start(model, styles: ["japandi"])
            await model.waitForRun()
            try await waitForChecks(gate)
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            await post(
                [.room(slug: "living-rect"), .variant(slug: "living-rect", variant: Self.japandi)], to: model, watcher)
            #expect(model.cardProductsQueue.isEmpty)
            #expect(model.cardProductsBuilding == 0)
            gate.open()
            await model.waitForCardProducts()
            #expect(try await model.designRun?.cards.first?.products == currentLine(model))
        }

        /// A room changed while the import mode holds the window leaves the open room as it was read; the card is built
        /// in the room as it is now.
        @Test func aCardIsBuiltInTheRoomOnDiskNotTheOneOpenBefore() async throws {
            let watcher = StandInHouseWatcher()
            let model = try await savedRun()
            model.watchHouse(with: watcher)
            let store = try house.store(forRoom: "living-rect")
            var room = try store.room()
            room.ceilingHeight += 0.25
            model.mode = .importing
            let checks = countChecks(model)
            try ContractCoding.encoder.encode(room).write(to: store.url.appending(path: "room.json"))
            await post([.room(slug: "living-rect")], to: model, watcher)
            #expect(model.openRoom?.room.room.ceilingHeight != room.ceilingHeight)
            await model.waitForCardProducts()
            #expect(Set(checks.value) == [room.ceilingHeight])
            #expect(model.designRun?.cards.first?.products != nil)
            // The room read again is the one the line was built in.
            model.mode = .edit
            model.selectRoom("living-rect")
            await model.waitForVariants()
            await post([.room(slug: "living-rect")], to: model, watcher)
            #expect(model.cardProductsTask == nil)
        }

        /// None of the room's layouts is open, so no session tells that its walls changed.
        @Test func aCardFollowsAnotherMacsChangeToARoomNeverOpened() async throws {
            let watcher = StandInHouseWatcher()
            let model = try await savedRun()
            model.watchHouse(with: watcher)
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            model.forgetSessions(ofRoom: "living-rect")
            await model.waitForCardProducts()
            let store = try house.store(forRoom: "living-rect")
            var room = try store.room()
            room.ceilingHeight += 0.25
            let checks = countChecks(model)
            try ContractCoding.encoder.encode(room).write(to: store.url.appending(path: "room.json"))
            await post([.room(slug: "living-rect")], to: model, watcher)
            await model.waitForCardProducts()
            #expect(Set(checks.value) == [room.ceilingHeight])
        }

        /// The catalogs and the house's pieces are in every line, so a change of either builds them again.
        @Test func aCardFollowsTheCatalogsAndThePieces() async throws {
            let model = try await savedRun()
            model.invalidateSourceRegistry()
            #expect(model.cardProductsTask != nil)
            await model.waitForCardProducts()
            #expect(try await model.designRun?.cards.first?.products == currentLine(model))
            var piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            piece.price = Money(amount: 4321, currency: "USD")
            try model.pieceCatalog.update(piece)
            model.reloadPieces()
            #expect(model.cardProductsTask != nil)
            await model.waitForCardProducts()
            #expect(try await model.designRun?.cards.first?.products == currentLine(model))
            #expect(model.productCache.isEmpty)
        }

        /// The strip stays at the cards that carry products once their run has ended: when the sidebar moves, and when
        /// a layout is added, but not when the room is opened again (decision 389).
        @Test func theStripStaysAtTheProductsWhenItWidensOrGrows() async throws {
            let model = try await savedRun()
            let anchor = try #require(model.cardProductsAnchor)
            let count = model.variants.count
            #expect(model.runStripAnchor == nil)
            #expect(model.stripRunAnchor == anchor)
            #expect(model.stripAnchor(countFrom: count - 1, to: count) == anchor)
            #expect(model.stripAnchor(countFrom: 0, to: count) == nil)
            #expect(model.stripAnchor(countFrom: count + 1, to: count) == nil)
            #expect(model.stripAnchor(countFrom: count, to: count) == nil)
        }

        /// Waits until `condition` holds, a turn of the main actor at a time, for at most two seconds.
        private func settle(_ condition: () -> Bool) async {
            for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        }
    }
#endif
