#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierPluginTestSupport
    import Foundation
    import SwiftUI
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The designer conversation's pane (decision 1214) over a fixture house in a temporary folder: made-up requests read
    /// by a script or a stand-in, never a model.
    @MainActor
    struct StudioConversationTests {
        /// A parser that answers every request with one result and records what it was asked; `holds` waits until its
        /// task is canceled.
        private final class StandInParser: EditParsing {
            let result: EditParseResult
            let holds: Bool
            private let asked = Mutex<[EditParseRequest]>([])

            init(_ result: EditParseResult, holds: Bool = false) {
                self.result = result
                self.holds = holds
            }

            convenience init(_ parsed: ParsedRequest, holds: Bool = false) {
                self.init(
                    EditParseResult(parsed: parsed, modelName: "made-up-model", attempts: [], failure: nil),
                    holds: holds)
            }

            var requests: [EditParseRequest] { asked.withLock { $0 } }
            var choices: [String] { ["made-up-model"] }
            func chain(chosen: String?) -> [String] { choices }

            func parse(_ request: EditParseRequest, chosen: String?) async -> EditParseResult {
                asked.withLock { $0.append(request) }
                if holds { try? await Task.sleep(for: .seconds(600)) }
                return result
            }
        }

        private static let nudge = "Slide the coffee table a little to its left"
        private static let crowd = "Push the armchair up against the coffee table"
        private static let swap = "Find another chair for armchair-1"
        private static let again = "Try the made-up zone another way"

        private static let addition = "Choose a made-up chair for the corner"

        private static let script = ConversationScript(entries: [
            .init(
                words: addition,
                parsed: .edits(
                    [.add(AddRequest(kind: .armchair, zoneID: nil, besideItemID: nil, pieceID: nil))], dropped: [])),
            .init(
                words: nudge,
                parsed: .edits([.move(itemID: "coffee-table-1", direction: .left, distance: 0.1)], dropped: [])),
            .init(
                words: crowd,
                parsed: .edits(
                    [.move(itemID: "armchair-1", direction: .towardItem(itemID: "coffee-table-1"), distance: 1)],
                    dropped: [])),
            .init(
                words: swap,
                parsed: .edits(
                    [
                        .swap(
                            itemID: "armchair-1",
                            constraint: SwapConstraint(
                                sizeWords: [], priceCeiling: nil, profileID: nil, otherWords: [],
                                words: "another chair"))
                    ], dropped: [])),
            .init(
                words: again, parsed: .edits([.tryAlternative(scope: .zone(id: "made-up"))], dropped: [])),
        ])

        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func open(
            parser: (any EditParsing)? = ScriptedEditParser(script: script), room: String = "living-rect"
        ) async -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.editParser = parser
            model.selectRoom(room)
            await model.waitForVariants()
            model.selectVariant("good")
            return model
        }

        /// Asks `words` and returns the turn's proposals.
        private func proposals(_ words: String, of model: StudioModel) async throws -> [EditProposal] {
            model.ask(words)
            await model.waitForAsking()
            let turn = try #require(model.conversation.turns.last)
            guard case .proposals(let proposals) = turn.answer else {
                Issue.record("Expected proposals, got \(turn.answer)")
                return []
            }
            return proposals
        }

        private func history() throws -> [HistoryEntry] {
            try house.store(forRoom: "living-rect").history()
        }

        // MARK: Showing

        @Test func askingMakesOneProposalShownInTheReferencePane() async throws {
            let model = await open()
            model.referenceVariant = "no-lamps"
            let before = try #require(model.session?.layout)
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            #expect(model.conversation.turns.count == 1)
            #expect(model.shownProposal == proposal)
            #expect(model.canvasReference == .proposal(proposal))
            #expect(model.proposalScene != nil)
            #expect(model.canvasRegion != nil)
            // Nothing is applied until Keep.
            #expect(model.session?.layout == before)
            #expect(model.session?.undoName == nil)
            #expect(try history().isEmpty)
        }

        @Test func discardRestoresTheReferenceVariant() async throws {
            let model = await open()
            model.referenceVariant = "no-lamps"
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            model.discard(proposal)
            #expect(model.shownProposal == nil)
            #expect(model.canvasReference == .variant("no-lamps"))
            #expect(model.proposalState(proposal) == .discarded)
            // A discarded proposal is neither shown nor kept.
            model.show(proposal)
            await model.keep(proposal)
            #expect(model.shownProposal == nil)
            #expect(try history().isEmpty)
        }

        @Test func switchingLayoutsOrChoosingAReferencePutsTheReferenceBack() async throws {
            let model = await open()
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            model.referenceVariant = "no-lamps"
            #expect(model.canvasReference == .variant("no-lamps"))
            model.show(proposal)
            #expect(model.shownProposal == proposal)
            model.selectVariant("no-lamps")
            #expect(model.shownProposal == nil)
            // The proposal is another layout's, so it is neither shown nor kept here.
            #expect(model.proposalState(proposal) == .elsewhere("living-rect / good"))
            model.show(proposal)
            await model.keep(proposal)
            #expect(model.shownProposal == nil)
            #expect(try history().isEmpty)
        }

        @Test func hidingAProposalLeavesItOpen() async throws {
            let model = await open()
            model.referenceVariant = "no-lamps"
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            model.hide(proposal)
            #expect(model.canvasReference == .variant("no-lamps"))
            #expect(model.proposalState(proposal) == .open)
            #expect(model.canKeep(proposal))
            model.show(proposal)
            #expect(model.shownProposal == proposal)
        }

        /// A request is sent with the turns about its own layout alone: another room's name items it lacks, and "a bit
        /// more" would take their distance (decision 1650).
        @Test func aRequestCarriesOnlyItsOwnLayoutsTurns() async throws {
            let parser = StandInParser(.question("Which piece?"))
            let model = await open(parser: parser)
            func ask(_ words: String) async {
                model.ask(words)
                await model.waitForAsking()
            }
            await ask("Move the made-up sofa 6 inches left")
            model.selectVariant("no-lamps")
            await ask("Now this one")
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            await ask("A bit more")
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            await ask("And again")
            #expect(
                parser.requests.map { $0.turns.map(\.words) } == [
                    [], [], [], ["Move the made-up sofa 6 inches left"],
                ])
            // The transcript keeps them all.
            #expect(model.conversation.turns.count == 4)
        }

        /// A proposal whose layout was deleted cannot be opened, so its card does not ask for it (decision 1651).
        @Test func aDeletedLayoutsProposalSaysSo() async throws {
            let model = await open()
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            model.selectVariant("no-lamps")
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant("good")
            let words = try #require(ConversationPaneText.state(model.proposalState(proposal)))
            #expect(!words.contains("Open it"))
            #expect(words.contains("deleted"))
            #expect(!model.canKeep(proposal))
        }

        /// Another Mac's deletion settles them too: of a layout of a room not on screen, and of a room.
        @Test(arguments: [true, false]) func aDeletionOnAnotherMacSaysSo(ofTheRoom: Bool) async throws {
            let model = await open()
            let watcher = StandInHouseWatcher()
            model.watchHouse(with: watcher)
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            if ofTheRoom {
                _ = try model.house.removeRoom(
                    "living-rect", trash: StandInTrash(folder: try temporaryDirectory().appending(path: "Trash")))
                watcher.post(.roomList)
            } else {
                try model.house.store(forRoom: "living-rect").removeVariant(named: "good", activating: "no-lamps")
                watcher.post(.room(slug: "living-rect"))
            }
            await Task.yield()
            await model.waitForHouseChanges()
            #expect(model.proposalState(proposal) == .layoutDeleted)
        }

        @Test func aDeletedRoomsProposalSaysSo() async throws {
            let model = await open()
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            model.roomTrash = StandInTrash(folder: try temporaryDirectory().appending(path: "Trash"))
            await model.deleteRoom("living-rect")
            #expect(model.proposalState(proposal) == .layoutDeleted)
        }

        // MARK: Keeping

        @Test func keepIsOneUndoStepNamedForTheRequest() async throws {
            let model = await open()
            let original = try #require(model.session?.layout)
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            await model.keep(proposal)
            #expect(model.session?.layout.items == proposal.layout.items)
            #expect(model.session?.undoName == proposal.stepName)
            #expect(model.shownProposal == nil)
            #expect(model.proposalState(proposal) == .kept)
            let lines = try history()
            #expect(!lines.isEmpty)
            #expect(
                lines.allSatisfy {
                    $0.request == EditRequestRecord(words: Self.nudge, requested: proposal.requested)
                })
            await model.undo()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout == original)
            #expect(model.session?.undoName == nil)
        }

        /// A kept proposal's card follows its step (decision 2084), and only its own.
        @Test func anUndoneProposalSaysSo() async throws {
            let model = await open()
            let first = try #require(try await proposals(Self.nudge, of: model).first)
            await model.keep(first)
            let second = try #require(try await proposals(Self.nudge, of: model).first)
            await model.keep(second)
            #expect(model.proposalState(second) == .kept)
            await model.undo()
            #expect(model.proposalState(second) == .undone)
            #expect(ConversationPaneText.state(model.proposalState(second)) == "Kept, then undone.")
            #expect(model.proposalState(first) == .kept)
            await model.redo()
            #expect(model.proposalState(second) == .kept)
            await model.undo()
            await model.undo()
            #expect(model.proposalState(first) == .undone)
            // Another edit ends the redo, and the card still says it was undone.
            model.selectedItemID = "armchair-1"
            await model.setSelectedLocked(true)
            #expect(model.session?.canRedo == false)
            #expect(model.proposalState(first) == .undone)
        }

        /// A swap for a house piece is one `setPiece`, and its step is still named for the request.
        @Test func aSwapsStepIsNamedForTheRequest() async throws {
            let model = await open()
            let proposals = try await proposals(Self.swap, of: model)
            let proposal = try #require(proposals.first)
            guard case .apply = proposal.action else {
                Issue.record("Expected a house piece, got \(proposal.action)")
                return
            }
            await model.keep(proposal)
            #expect(model.session?.undoName == "Swap armchair-1")
            #expect(model.session?.layout.items == proposal.layout.items)
        }

        @Test func aFailedApplyLeavesTheLayoutUntouched() async throws {
            let model = await open()
            let before = try #require(model.session?.layout)
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            // Another program saves the layout meanwhile, so the commit is refused.
            var other = before
            other.rationale = "Made-up words another program saved."
            let store = try house.store(forRoom: "living-rect")
            try store.save(layout: other, variant: "good")
            await model.keep(proposal)
            #expect(model.session?.layout == before)
            #expect(model.session?.undoName == nil)
            #expect(try store.layout(variant: "good").rationale == other.rationale)
            #expect(try history().isEmpty)
            #expect(model.notice?.offersReload == true)
            #expect(model.proposalState(proposal) == .open)
        }

        /// While a proposal stands in the reference's place, Ignore and Restore act on the session's layout, as any
        /// other edit does, and the proposal, made from another layout, goes stale (decisions 1206 and 1412).
        @Test func ignoringUnderAProposalActsOnTheSession() async throws {
            let model = await open()
            let before = try #require(model.session?.layout)
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            #expect(model.shownProposal == proposal)
            let report = try #require(model.session?.report)
            let index = try #require(report.findings.firstIndex { IgnoredFindingText.canIgnore($0) })
            let identity = try #require(report.findingIdentities[index])

            await model.ignoreFinding(identity, note: "")
            #expect(model.session?.layout.ignoredFindings?.map(\.identity) == [identity])
            #expect(model.session?.layout.items == before.items)
            #expect(proposal.layout.ignoredFindings == nil)
            #expect(model.shownProposal == nil)
            #expect(model.proposalState(proposal) == .stale)
            await model.keep(proposal)
            #expect(model.session?.layout.ignoredFindings?.map(\.identity) == [identity])

            let next = try #require(try await proposals(Self.nudge, of: model).first)
            #expect(next.layout.ignoredFindings?.map(\.identity) == [identity])
            await model.restoreFinding(identity)
            #expect(model.session?.layout.ignoredFindings == nil)
            #expect(model.session?.layout.items == before.items)
            #expect(model.shownProposal == nil)
            #expect(model.proposalState(next) == .stale)
        }

        /// A zone's purpose and an ignore change no item, so neither counts as a hand edit (decision 1247).
        @Test func tasteCountsNoPurposeAndNoIgnore() throws {
            let before = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            var after = before
            after.zones[0].purpose = .storage
            after.ignoredFindings = [
                IgnoredFinding(
                    identity: FindingIdentity(
                        ruleID: "deadZone", key: "", itemIDs: [], openingIDs: [], featureIDs: []),
                    ignoredAt: Date(timeIntervalSince1970: 0))
            ]
            for (from, to) in [(before, after), (after, before)] {
                let changes = StudioModel.itemChanges(from: from, to: to)
                #expect(changes.operations.isEmpty && changes.kinds.isEmpty)
            }
        }

        @Test func keepingAStaleProposalWritesNothing() async throws {
            let model = await open()
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            await model.apply(.lock(itemID: "plant-1"))
            let edited = try #require(model.session?.layout)
            let lines = try history().count
            #expect(model.proposalState(proposal) == .stale)
            await model.keep(proposal)
            #expect(model.session?.layout == edited)
            #expect(model.session?.undoName == "Lock plant-1")
            #expect(try history().count == lines)
            #expect(model.notice?.message == "The layout has changed since this was proposed. Ask again.")
        }

        /// A proposal was measured in the room as it was, so a changed room makes it stale too.
        @Test func aChangedRoomMakesAProposalStale() async throws {
            let model = await open()
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            let before = try #require(model.session?.layout)
            var room = try #require(model.session?.room.room)
            room.ceilingHeight += 0.1
            await model.roomChanged(to: try PreparedRoom(room), slug: "living-rect")
            #expect(model.session?.room.room == room)
            #expect(model.session?.layout == before)
            #expect(model.proposalState(proposal) == .stale)
            await model.keep(proposal)
            #expect(model.session?.layout == before)
            #expect(try history().isEmpty)
            #expect(model.notice?.message == ConversationText.stale)
        }

        /// An edit queued before Keep lands first, and the proposal is then stale.
        @Test func anEditQueuedBeforeKeepMakesItStale() async throws {
            let model = await open()
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            // Runs at once to where it waits for its commit, which has not landed when Keep is pressed.
            let locking = Task.immediate { await model.apply(.lock(itemID: "plant-1")) }
            #expect(model.queuedCommitCount == 1)
            await model.keep(proposal)
            _ = await locking.value
            #expect(model.proposalState(proposal) == .stale)
            #expect(model.session?.undoName == "Lock plant-1")
            #expect(try history().allSatisfy { $0.request == nil })
        }

        /// A proposal shown when the layout changes gives the reference its place back, and its card says why.
        @Test func aShownProposalThatGoesStaleIsHidden() async throws {
            let model = await open()
            model.referenceVariant = "no-lamps"
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            #expect(model.canvasReference == .proposal(proposal))
            await model.apply(.lock(itemID: "plant-1"))
            #expect(model.canvasReference == .variant("no-lamps"))
            #expect(
                ConversationPaneText.state(model.proposalState(proposal))
                    == "Out of date: the layout has changed since this was proposed. Ask again.")
            // A changed room too.
            let second = try #require(try await proposals(Self.nudge, of: model).first)
            #expect(model.shownProposal == second)
            var room = try #require(model.session?.room.room)
            room.ceilingHeight += 0.1
            await model.roomChanged(to: try PreparedRoom(room), slug: "living-rect")
            #expect(model.shownProposal == nil)
        }

        /// Keep says why it wrote nothing, in the conversation's words.
        @Test func keepSaysWhyAStepWasNotApplied() async throws {
            let model = await open()
            let before = try #require(model.session?.layout)
            var proposal = try #require(try await proposals(Self.nudge, of: model).first)
            proposal.action = .apply([.remove(itemID: "made-up-9")])
            await model.keep(proposal)
            #expect(model.notice?.message == "Nothing was kept. made-up-9 is not in this layout.")
            model.notice = nil
            // A piece as deep as the room is long, half of it outside.
            proposal.action = .apply([.resize(itemID: "sofa-1", size: ItemSize(width: -1, depth: 1, height: 1))])
            await model.keep(proposal)
            #expect(model.notice?.message.hasPrefix("Nothing was kept. ") == true)
            #expect(model.session?.layout == before)
            #expect(model.proposalState(proposal) == .open)
            #expect(try history().isEmpty)
        }

        @Test func keepingOneMakesTheTurnsOthersStale() async throws {
            let model = await open()
            let first = try #require(try await proposals(Self.nudge, of: model).first)
            let second = try #require(try await proposals(Self.crowd, of: model).first)
            #expect(model.proposalState(second) == .open)
            await model.keep(first)
            #expect(model.proposalState(second) == .stale)
        }

        @Test func anInvalidProposalCanBeKept() async throws {
            let model = await open()
            let proposal = try #require(try await proposals(Self.crowd, of: model).first)
            #expect(!proposal.isValid)
            #expect(ConversationPaneText.invalid(proposal) != nil)
            await model.keep(proposal)
            #expect(model.session?.report.isValid == false)
            #expect(model.session?.undoName == "Move armchair-1")
            #expect(model.proposalState(proposal) == .kept)
        }

        // MARK: Asking

        @Test func thePaneIsHeldWhileASheetIsUp() async throws {
            let parser = StandInParser(.question("Which made-up chair?"))
            let model = await open(parser: parser)
            #expect(model.canAsk)
            model.openNewPiece()
            #expect(!model.canAsk)
            model.ask("Move the made-up chair")
            #expect(!model.conversation.isBusy)
            #expect(parser.requests.isEmpty)
        }

        /// Products stands where a proposal is drawn: it hides the one shown and holds the field and Keep until it is left
        /// (decisions 1214 and 1233).
        @Test func productsHidesTheProposalAndHoldsThePane() async throws {
            let model = await open()
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            let proposal = try #require(try await proposals(Self.nudge, of: model).first)
            #expect(model.shownProposal?.id == proposal.id && model.shownPlans.count == 2)
            model.requestFieldHasFocus = true
            #expect(model.isTyping)
            model.enterProducts()
            #expect(model.mode == .products && model.shownProposal == nil && model.shownPlans.count == 1)
            #expect(model.askBlock == "Leave Products first." && !model.canKeep(proposal) && !model.isTyping)
            model.show(proposal)
            #expect(model.shownProposal == nil)
            model.leaveProducts()
            #expect(model.canAsk && model.canKeep(proposal))
            model.show(proposal)
            #expect(model.shownProposal?.id == proposal.id)
        }

        @Test func noCallWhileTyping() async throws {
            let parser = StandInParser(.question("Which made-up chair?"))
            let model = await open(parser: parser)
            for text in ["M", "Mo", "Move the made-up chair"] { model.requestDraft = text }
            await model.waitForAsking()
            #expect(parser.requests.isEmpty)
            model.sendRequest()
            await model.waitForAsking()
            #expect(parser.requests.map(\.words) == ["Move the made-up chair"])
            #expect(model.requestDraft.isEmpty)
            #expect(model.conversation.turns.last?.answer == .question("Which made-up chair?"))
        }

        /// Return in an empty or blank field does nothing.
        @Test func anEmptyDraftIsNotSent() async throws {
            let parser = StandInParser(.question("Never asked"))
            let model = await open(parser: parser)
            for draft in ["", "  \n "] {
                model.requestDraft = draft
                #expect(model.requestProblem == nil)
                #expect(!model.canSendRequest)
                model.sendRequest()
                await model.waitForAsking()
            }
            #expect(model.conversation.turns.isEmpty)
            #expect(parser.requests.isEmpty)
        }

        /// Return on an over-long request keeps the words and says why.
        @Test func anOverlongDraftIsKept() async throws {
            let parser = StandInParser(.question("Never asked"))
            let model = await open(parser: parser)
            let draft = String(repeating: "a", count: Conversation.maximumWords + 1)
            model.requestDraft = draft
            model.sendRequest()
            await model.waitForAsking()
            #expect(model.requestDraft == draft)
            #expect(model.requestProblem == "That request is 501 characters long; ask in 500 or fewer.")
            #expect(!model.canSendRequest)
            #expect(model.conversation.turns.isEmpty)
            #expect(parser.requests.isEmpty)
            model.requestDraft.removeLast()
            #expect(model.requestProblem == nil)
            #expect(model.canSendRequest)
        }

        @Test func aLayoutClosedBeforeTheRequestIsReadSaysSo() async throws {
            let parser = StandInParser(.question("Never asked"))
            let model = await open(parser: parser)
            model.ask("Move the made-up chair")
            model.forgetSession("living-rect/good")
            await model.waitForAsking()
            #expect(
                model.conversation.turns.last?.answer
                    == .failed("The layout was closed before the request was read. Open it and ask again."))
            #expect(parser.requests.isEmpty)
        }

        @Test func aNewAnswerShowsTheTranscriptAgain() async throws {
            let model = await open(parser: StandInParser(.question("Which made-up chair?")))
            #expect(model.showsTranscript)
            model.showsTranscript = false
            model.ask("Move the made-up chair")
            await model.waitForAsking()
            #expect(model.showsTranscript)
        }

        @Test func oneRequestAtATimeAndCancelEndsIt() async throws {
            let parser = StandInParser(.question("Never read"), holds: true)
            let model = await open(parser: parser)
            model.requestDraft = "Move the made-up chair"
            model.sendRequest()
            #expect(model.conversation.isBusy)
            #expect(!model.canAsk)
            for _ in 0..<500 where parser.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            model.ask("Another made-up request")
            model.cancelAsking()
            await model.waitForAsking()
            #expect(parser.requests.count == 1)
            #expect(model.conversation.turns.map(\.answer) == [.failed(ConversationText.canceled)])
            #expect(!model.conversation.isBusy)
            // The words are kept to send again.
            #expect(model.requestDraft == "Move the made-up chair")
        }

        @Test func eachArrangementOfAScopeTakesTheNextSeed() async throws {
            let model = await open()
            for _ in 0..<2 {
                model.ask(Self.again)
                await model.waitForAsking()
            }
            #expect(model.conversation.turns.count == 2)
            var conversation = model.conversation
            #expect(conversation.seed(for: .zone(id: "made-up")) == 3)
        }

        @Test func aTurnReadWithNoModelChosenOffersTheChoice() async throws {
            let parser = StandInParser(
                EditParseResult(
                    parsed: .question("Which made-up chair?"), modelName: "on-device", attempts: [], failure: nil,
                    offersModelChoice: true))
            let model = await open(parser: parser)
            model.ask("Move the made-up chair")
            await model.waitForAsking()
            let turn = try #require(model.conversation.turns.last)
            #expect(turn.answer == .question("Which made-up chair?"))
            #expect(turn.offersModelChoice)
        }

        @Test func quittingWhileARequestIsReadAsksAndStopsIt() async throws {
            let parser = StandInParser(.question("Never read"), holds: true)
            let model = await open(parser: parser)
            #expect(model.quitQuestion == nil)
            model.ask("Move the made-up chair")
            #expect(model.quitQuestion == "A request to the designer is being read. Stop it and quit?")
            #expect(!model.canSwitchHouse)
            await model.stopEverything(endChildProcesses: {})
            #expect(!model.conversation.isBusy)
            #expect(model.quitQuestion == nil)
        }

        /// Once a quit has begun, a request starts no call (decision 1505).
        @Test func quittingStartsNoRequest() async throws {
            let parser = StandInParser(.question("Never read"))
            let model = await open(parser: parser)
            await model.stopEverything(endChildProcesses: {})
            model.ask("Move the made-up chair")
            #expect(!model.conversation.isBusy)
            await model.waitForAsking()
            #expect(parser.requests.isEmpty && model.conversation.turns.isEmpty)
        }

        /// While the request's field has focus, ⌘Z and Delete reach its text, never the plan (decision 670).
        @Test func theFieldTakesUndoAndDelete() async throws {
            let model = await open()
            model.studioWindowIsKey = true
            model.selectedItemID = "armchair-1"
            #expect(model.menuDeleteIsOn)
            model.requestFieldHasFocus = true
            #expect(!model.editMenuReachesLayout)
            #expect(!model.canRemoveSelection)
            #expect(model.menuUndoIsOn)
            #expect(!model.menuDeleteIsOn)
            // The field is held while a request is read, so the keys are the plan's again.
            model.ask(Self.nudge)
            #expect(!model.isEditingRequest)
            #expect(model.editMenuReachesLayout)
            #expect(model.menuDeleteIsOn)
            await model.waitForAsking()
        }

        /// The field is off while a request is read; with the answer it gets its focus back, unless it never had it or the
        /// owner types elsewhere.
        @Test func theFieldGetsItsFocusBackWithTheAnswer() async throws {
            let model = await open()
            model.requestFieldHasFocus = true
            model.ask(Self.nudge)
            // As the view says once the field is off.
            model.requestFieldHasFocus = false
            #expect(model.requestFocusCount == 0)
            await model.waitForAsking()
            #expect(model.requestFocusCount == 1)

            model.ask(Self.nudge)
            await model.waitForAsking()
            #expect(model.requestFocusCount == 1)

            model.requestFieldHasFocus = true
            model.ask(Self.nudge)
            model.requestFieldHasFocus = false
            model.isEditingText = true
            await model.waitForAsking()
            #expect(model.requestFocusCount == 1)
        }

        /// The screenshots' requests over the checked-in script: the swap finds the script's own piece and is kept as one
        /// step named for it, and a proposal that is not there says so.
        @Test func aLaunchAsksInOrderAndKeepsAProposal() async throws {
            let script = try ConversationScript.load(
                from: repoRoot.appending(path: "Fixtures/studio/conversation-script.json"))
            let model = await open(parser: ScriptedEditParser(script: script))
            try script.addPieces(to: model.pieceCatalog)
            model.reloadPieces(readingPlacements: false)
            await model.askAtLaunch(
                ["Move the armchair closer to the coffee table", "Swap the sofa for something narrower"], keeping: 1)
            #expect(model.conversation.turns.count == 2)
            #expect(
                model.conversation.turns.first?.answer
                    == .question("Which armchair: armchair-1 or reading-chair-1?"))
            #expect(model.session?.undoName == "Swap sofa-1")
            #expect(model.session?.layout.item("sofa-1")?.pieceID == "cove-sofa")
            // PIECES says where the kept piece stands.
            await model.waitForPlacements()
            #expect(model.piecePlacements["cove-sofa"]?.first?.variant == "good")
            await model.askAtLaunch(["Move the sofa left a foot"], keeping: 4)
            #expect(model.notice?.message == "The last answer has no proposal 4 to keep.")
        }

        @Test func noParserMeansNoPane() async throws {
            let model = await open(parser: nil)
            #expect(!model.showsConversation)
            #expect(!model.canAsk)
            model.ask(Self.nudge)
            #expect(model.conversation.turns.isEmpty)
            #expect(!model.conversation.isBusy)
        }

        // MARK: Importing

        /// An add's plain item leads to Suggest… (decision 1890): one click keeps it and opens the list on it, and the
        /// button stays while the item is plain.
        @Test func aPlainAddedItemLeadsToProducts() async throws {
            let model = await open()
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            let proposal = try #require(try await proposals(Self.addition, of: model).first)
            let itemID = try #require(proposal.plainAddedItemID)
            // With no store catalogs there is nothing to find.
            #expect(!model.canFindProducts(for: proposal))
            model.suggestionStore = store
            #expect(model.canFindProducts(for: proposal))
            await model.findProducts(for: proposal)
            #expect(model.proposalState(proposal) == .kept)
            #expect(model.selectedItemID == itemID && model.suggestionSheet?.target.itemID == itemID)
            #expect(try history().count == 1)
            model.closeSuggestions()
            #expect(model.canFindProducts(for: proposal))
            await model.findProducts(for: proposal)
            #expect(try history().count == 1 && model.suggestionSheet != nil)
        }

        @Test func anImportProposalStartsAnImportRowWithTheTarget() async throws {
            let model = await open()
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            // No house armchair, so the swap reaches the index.
            model.pieces.removeAll { $0.kind == .armchair }
            let before = try #require(model.session?.layout)
            let proposal = try #require(try await proposals(Self.swap, of: model).first)
            let candidate = try #require(proposal.suggestion)
            // Without the listing services nothing starts, and the notice says why.
            await model.keep(proposal)
            #expect(model.listingRows.isEmpty)
            #expect(model.notice != nil)
            #expect(model.proposalState(proposal) == .open)

            let assets = try ListingScriptAssets.write(into: try temporaryDirectory().appending(path: "assets"))
            model.listingServices = try ScriptedListingServices(
                script: ListingScript(page: "listings/pages/jsonld-product-3dmodel.page.json"),
                fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: try temporaryDirectory().appending(path: "catalog")
            ).services
            await model.keep(proposal)
            let row = try #require(model.listingRows.first)
            #expect(row.target == SuggestionTarget(roomSlug: "living-rect", variant: "good", itemID: "armchair-1"))
            #expect(row.origin?.source == "made-up")
            #expect(row.url?.absoluteString == candidate.product.pageURL)
            #expect(
                model.proposalState(proposal)
                    == .importing("Importing \(candidate.product.name); Use for armchair-1 when it is saved."))
            // An import applies nothing.
            #expect(model.session?.layout == before)
            #expect(try history().isEmpty)
            await model.waitForListing()
        }

        /// An import names its price, size and the credit its source's terms require (decision 951).
        @Test func anImportCarriesItsSourcesCredit() async throws {
            let model = await open()
            let data = try temporaryDirectory()
            let store = SuggestionStore(dataDirectory: data)
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            var mock = MockCatalogPlugin(id: "example-lamps", name: "Example Lamps")
            mock.attribution = "Products from Example Lamps"
            try await mock.installAndRun(dataDirectory: data, scratch: try temporaryDirectory(), at: Date())
            model.suggestionStore = store
            model.pieces.removeAll { $0.kind == .armchair }
            var proposal = try #require(try await proposals(Self.swap, of: model).first)
            let candidate = try #require(proposal.suggestion)
            let facts = try #require(model.importFacts(of: proposal))
            #expect(facts.size == SuggestionText.size(candidate))
            #expect(facts.price == SuggestionText.price(candidate.product))
            #expect(facts.credits.isEmpty)
            let source = try #require(candidate.product.sources.first)
            proposal.suggestion?.product.sources = [
                ProductSourceRef(
                    source: "example-lamps", itemID: source.itemID, fetchedAt: Date(), expiresAt: nil,
                    termsVersion: nil)
            ]
            #expect(model.importFacts(of: proposal)?.credits == ["Products from Example Lamps"])
            let edit = try #require(try await proposals(Self.nudge, of: model).first)
            #expect(model.importFacts(of: edit) == nil)
        }

        /// The index may have changed since the swap was proposed: a product no longer in it starts no import.
        @Test func anImportOfAProductNoLongerListedSaysSo() async throws {
            let model = await open()
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            model.pieces.removeAll { $0.kind == .armchair }
            let proposal = try #require(try await proposals(Self.swap, of: model).first)
            let name = try #require(proposal.suggestion).product.name
            let assets = try ListingScriptAssets.write(into: try temporaryDirectory().appending(path: "assets"))
            model.listingServices = try ScriptedListingServices(
                script: ListingScript(page: "listings/pages/jsonld-product-3dmodel.page.json"),
                fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: try temporaryDirectory().appending(path: "catalog")
            ).services
            try store.write(products: [])
            await model.keep(proposal)
            #expect(model.listingRows.isEmpty)
            #expect(model.notice?.message == "\(name) is no longer among the suggestions. Ask again.")
            #expect(model.proposalState(proposal) == .open)
            await model.waitForListing()
        }

        /// The `import` screenshot's swap: products as narrow as the house pieces must be, one with its credit.
        @Test func theImportShotsSwapShowsACreditedProduct() async throws {
            let script = try ConversationScript.load(
                from: repoRoot.appending(path: "Fixtures/studio/conversation-script.json"))
            let model = await open(parser: ScriptedEditParser(script: script))
            try script.addPieces(to: model.pieceCatalog)
            model.reloadPieces(readingPlacements: false)
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/conversation-suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            let proposals = try await proposals("Swap the sofa for something narrower", of: model)
            #expect(proposals.first?.title == "Swap sofa-1 for Cove Sofa")
            let imports = proposals.compactMap(model.importFacts)
            #expect(!imports.isEmpty)
            #expect(imports.contains { $0.credits == ["Products from Example Loft"] })
        }

        @Test func anUnreadableIndexIsNoted() async throws {
            let model = await open()
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try store.write(products: [])
            try Data("not JSON".utf8).write(to: store.productsFile)
            model.suggestionStore = store
            let proposals = try await proposals(Self.swap, of: model)
            #expect(proposals.first?.notes.contains(ConversationText.suggestionsUnreadable) == true)
            // Only a swap reads the index, so no other request says so.
            let edit = try #require(try await self.proposals(Self.nudge, of: model).first)
            #expect(!edit.notes.contains(ConversationText.suggestionsUnreadable))
        }

        // MARK: The views

        /// The pane and the inspector's Proposal section lay out over each kind of answer.
        @Test func thePaneLaysOutOverEachAnswer() async throws {
            let model = await open()
            _ = try await proposals(Self.nudge, of: model)
            _ = try await proposals(Self.crowd, of: model)
            model.ask("Something the script does not hold")
            await model.waitForAsking()
            model.ask(Self.again)
            await model.waitForAsking()
            #expect(model.conversation.turns.count == 4)
            model.showsTranscript = false
            let field = NSHostingView(
                rootView: ConversationPane(model: model, maximumTranscriptHeight: 200).frame(width: 700))
            field.layoutSubtreeIfNeeded()
            #expect(field.fittingSize.height < 80)
            model.showsTranscript = true
            for scheme in [ColorScheme.light, .dark] {
                let colors = StudioColors.resolve(
                    colorScheme: scheme,
                    appearance: StudioAppearance(increasedContrast: true, reduceTransparency: false))
                let pane = NSHostingView(
                    rootView: ConversationPane(model: model, maximumTranscriptHeight: 200)
                        .environment(\.studioColors, colors).frame(width: 700))
                pane.layoutSubtreeIfNeeded()
                #expect(pane.fittingSize.height > 40 && pane.fittingSize.height < 320)
                let inspector = NSHostingView(
                    rootView: Inspector(model: model).environment(\.studioColors, colors)
                        .frame(width: 300, height: 800))
                inspector.layoutSubtreeIfNeeded()
            }
        }
    }
#endif
