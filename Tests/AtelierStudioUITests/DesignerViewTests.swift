#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    /// The Designer sheet, the run cards and the Model Calls view, laid out over a model in each state, so `swift test`
    /// builds and draws them (decision 376).
    @MainActor
    struct DesignerViewTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func layOut<V: View>(_ view: V) {
            let host = NSHostingView(rootView: view.frame(width: 900, height: 600))
            host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
            host.layoutSubtreeIfNeeded()
            _ = host.fittingSize
        }

        private func model(calls: (any CallLedgerReading)? = StandInLedger(remaining: 96)) async -> StudioModel {
            let model = StudioModel(
                house: house, playbook: try? Playbook.load(from: repoRoot.appending(path: "Playbook")),
                designer: StandIn([:]), critic: StandInCriticUI(), calls: calls)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        @Test func theSheetLaysOutWithThreeStyles() async throws {
            let model = await model()
            model.openDesigner()
            await model.refreshTally()
            for index in model.designerSheet!.styles.indices {
                model.designerSheet?.styles[index].isChecked = index < 3
            }
            #expect(model.designerSheet?.callCountLine == "3 model calls: one per style")
            layOut(DesignerSheet(model: model))
            layOut(StudioWindow(model: model))
        }

        @Test func theSheetsFieldsOutliveTheirState() async throws {
            let model = await model()
            model.openDesigner()
            model.designerSheet?.brief = "Movies at night."
            let designer = try #require(model.designerSheet)
            let brief = DesignerSheet(model: model).binding(\.brief, in: designer)
            let coverings = DesignerSheet(model: model).binding(\.suggestCoverings, in: designer)
            model.dismissDesigner()
            #expect(brief.wrappedValue == "Movies at night.")
            #expect(coverings.wrappedValue)
            brief.wrappedValue = "Ignored."
            coverings.wrappedValue = false
            #expect(model.designerSheet == nil)
            model.referenceVariant = "no-lamps"
            model.openCritique()
            let critique = try #require(model.critiqueSheet)
            let rounds = CritiqueSheet(model: model).binding(\.rounds, in: critique)
            model.dismissCritique()
            #expect(rounds.wrappedValue == critique.rounds)
        }

        @Test func everyCardStageLaysOut() async throws {
            let model = await model()
            let stages: [DesignRunState.Stage] = [
                .queued, .calling(since: Date()), .solving, .repairing, .saved(isValid: true, score: 0.8),
                .saved(isValid: false, score: 0.4), .failed(DesignFailure(kind: .answer, message: "Made up.")),
                .refused("Made up."), .canceled,
                .critic(call: 3, ofAtMost: 7), .chose("good"), .choseNothing("Made up."),
            ]
            let run = DesignRunState(
                kind: .design, roomSlug: "living-rect", modelName: "made-up:model",
                cards: stages.enumerated().map { .init(id: $0.offset, title: "Style \($0.offset)", stage: $0.element) })
            model.designRun = run
            for card in run.cards {
                layOut(RunCard(model: model, card: card, run: run, width: 124, showsStop: card.id == 0))
            }
            layOut(LayoutStrip(model: model))
            #expect(
                DesignerText.stage(
                    .calling(since: Date(timeIntervalSince1970: 0)), model: "m", now: Date(timeIntervalSince1970: 42))
                    == "Asking m · 0:42")
            #expect(
                DesignerText.stage(.saved(isValid: false, score: 0.4), model: "m", now: Date()) == "Saved · INVALID")
        }

        /// A failed card says what went wrong in a few words, and its tooltip gives the whole reason.
        @Test func aFailedCardReadsAsWords() {
            // A signed-out model says so on the card, and its tooltip what to do (decision 1827).
            let signedOut = DesignFailure(kind: .setup, message: "Not logged in · Please run /login")
            #expect(signedOut.summary == "signed out")
            #expect(
                DesignerText.help(.failed(signedOut), model: "stand-in", now: Date()).contains("Sign in to the model"))
            let missing = DesignFailure(kind: .setup, message: "Made-up: no such program.")
            #expect(missing.summary == "could not start" && missing.remedy == nil)
            #expect(!DesignFailure(kind: .answer, message: "not logged in").isSignedOut)
            #expect(PieceSheetText.judgeFailure(.setup).contains("signed out"))
            #expect(UnreadableWaitingRow.text(count: 1).hasSuffix("Send it again."))
            #expect(UnreadableWaitingRow.text(count: 2).hasSuffix("Send them again."))
            let failed = DesignRunState.Stage.failed(DesignFailure(kind: .answer, message: "Made-up reason."))
            #expect(DesignerText.stage(failed, model: "m", now: Date()) == "Failed: unusable answer")
            #expect(
                DesignerText.help(failed, model: "m", now: Date()) == "Failed: unusable answer. Made-up reason.")
            #expect(DesignerText.help(.repairing, model: "m", now: Date()) == "Repairing")
        }

        /// The card put back at the strip's leading edge when the cards change width (decision 1750).
        @Test func theLeadingCardIsKeptWhenCardsChangeWidth() {
            let items = (0..<5).map { StudioModel.StripItem.variant("layout-\($0)") }
            let step = 140 + 2 * LayoutStrip.cardPadding + LayoutStrip.spacing
            func leading(_ target: StudioModel.StripItem?, offset: CGFloat) -> StudioModel.StripItem? {
                LayoutStrip.leadingItem(of: items, target: target, offset: offset, cardWidth: 140)
            }
            #expect(leading(nil, offset: 2 * step + 10) == items[2])
            #expect(leading(items[3], offset: 2 * step + 10) == items[3])
            // A target no longer in the strip is passed over, and the offset never leaves it.
            #expect(leading(.variant("deleted"), offset: 40 * step) == items[4])
            #expect(leading(nil, offset: -5) == items[0])
            #expect(LayoutStrip.leadingItem(of: [], target: nil, offset: 0, cardWidth: 140) == nil)
        }

        /// The strip is a line taller while a layout's card carries its products (decision 1234).
        @Test func theStripMakesRoomForTheProductsLine() async throws {
            let model = await model()
            func stripHeight() -> CGFloat {
                NSHostingView(rootView: LayoutStrip(model: model).frame(width: 900)).fittingSize.height
            }
            var run = DesignRunState(
                kind: .design, roomSlug: "living-rect", modelName: "made-up:model",
                cards: [
                    .init(id: 0, title: "Japandi", stage: .saved(isValid: true, score: 0.8), variant: "no-lamps"),
                    .init(id: 1, title: "Retro", stage: .saved(isValid: true, score: 0.8), variant: "not-listed"),
                ])
            model.designRun = run
            #expect(stripHeight() == LayoutStrip.height)
            run.cards[0].products = "Products: 9 of 14 items, $6,240"
            run.cards[1].products = "Products: 12 of 14 items, $11,899.50"
            model.designRun = run
            #expect(stripHeight() == LayoutStrip.height + LayoutStrip.productsLineHeight)
            layOut(LayoutStrip(model: model))
            layOut(RunCard(model: model, card: run.cards[1], run: run, width: 124, showsStop: false))
            // The canvas does not move under an item being dragged: the strip changes when the drag ends.
            let armchair = try #require(model.session?.layout.item("armchair-1"))
            let lines = run.cards.map(\.products)
            func show(_ products: [String?]) {
                for index in run.cards.indices { run.cards[index].products = products[index] }
                model.designRun = run
            }
            for (before, during) in [([nil, nil], lines), (lines, [nil, nil])] {
                show(before)
                let height = stripHeight()
                model.beginDrag(itemID: "armchair-1", at: armchair.position)
                #expect(model.isDragging)
                show(during)
                #expect(stripHeight() == height)
                model.cancelDrag()
                #expect(stripHeight() != height)
            }
            show(lines)
            run.kind = .critique
            model.designRun = run
            #expect(stripHeight() == LayoutStrip.height)
        }

        @Test func theModelCallsViewInEachState() async throws {
            let tally = CallTally(subscription: 37, privateCloudCompute: 2, api: 0, sinceLaunch: 4, launchCap: 100)
            #expect(
                ModelCallsView.lines(tally: .success(tally)) == [
                    "This session: 4 of 100 calls",
                    "The ledger holds 37 subscription, 2 Private Cloud Compute and 0 API calls",
                ])
            #expect(ModelCallsView.lines(tally: .failure(CallTallyError("Made-up error."))) == ["Made-up error."])
            #expect(
                ModelCallsView.line(
                    ModelChoice(name: "claude-code:claude-opus-5-5", billing: "subscription", concurrency: 3))
                    == "Claude Opus 5.5  subscription  concurrency 3")
            #expect(
                modelLabel(ModelChoice(name: "claude-code:claude-opus-5-5", billing: "subscription", concurrency: 3))
                    == "Claude Opus 5.5 · subscription")
            #expect(
                DesignerText.stage(.calling(since: Date()), model: "claude-code:claude-opus-5-5", now: Date())
                    .hasPrefix("Asking Claude Opus 5.5 · "))
            let model = await model()
            await model.refreshTally()
            layOut(ModelCallsView(tally: model.callTally, models: model.modelChoices))
            layOut(ModelCallsSheet(model: model))
            layOut(ModelCallsView(tally: nil, models: []))
        }
    }
#endif
