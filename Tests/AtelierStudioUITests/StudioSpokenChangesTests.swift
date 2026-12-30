#if os(macOS)
    import AtelierCore
    import AtelierTestSupport
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Changes asked for in a headset (decision 2113) over a made-up headset, the made-up suggestion script, made-up
    /// pages and a stand-in generator: no link, no page, no model reads the words, and nothing is paid for.
    @MainActor
    final class StudioSpokenChangesTests {
        private let house: House
        private let directory: URL

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        /// Reads every request as the same edits.
        struct FixedParser: EditParsing {
            var parsed: ParsedRequest
            var choices: [String] { [] }
            func chain(chosen: String?) -> [String] { ["made-up-model"] }
            func parse(_ request: EditParseRequest, chosen: String?) async -> EditParseResult {
                EditParseResult(parsed: parsed, modelName: "made-up-model", attempts: [], failure: nil)
            }
        }

        private struct Room {
            var model: StudioModel
            var viewer: StandInAnchoredViewer
            var generator: StandInGenerator
        }

        private static let greener = ParsedRequest.edits(
            [
                .swap(
                    itemID: "armchair-1",
                    constraint: SwapConstraint(
                        sizeWords: [], priceCeiling: nil, profileID: nil, otherWords: ["green"], words: "green"))
            ], dropped: [])

        /// The window with `living-rect/good` shown in the made-up headset, its products' pages with models or without.
        private func open(
            freeModels: Bool = true, reading parsed: ParsedRequest = greener, playbook: Playbook? = nil
        ) async throws -> Room {
            let model = StudioModel(house: house, playbook: playbook)
            let store = SuggestionStore(dataDirectory: directory.appending(path: "data"))
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            let assets = try ListingScriptAssets.write(into: directory.appending(path: "assets"))
            let clean = PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.99, coverage: 0.5)
            var services = try ScriptedListingServices(
                script: ListingScript(
                    page: "listings/pages/jsonld-product-3dmodel.page.json", withoutPageModels: !freeModels,
                    generator: .done, photoStats: [clean], spentUSD: 1.2, capUSD: 10),
                fixtures: try FixtureCatalog(), assets: assets, catalogURL: directory.appending(path: "catalog")
            ).services
            services.pageLoader = try StudioProductPreviewTests.PageForEach(withoutModels: !freeModels)
            let generator = StandInGenerator(.done(model: assets.generatedModel))
            services.generator = generator
            model.listingServices = services
            model.editParser = FixedParser(parsed: parsed)
            let viewer = StandInAnchoredViewer(.paired)
            model.makeAnchoredViewer = { viewer }
            model.makeSpatialSender = { StandInSpatialPreview(.none) }
            model.sendOptions.set(true, forKey: StudioModel.sendAnchoredKey)
            model.spokenSearchPause = .milliseconds(5)
            model.selectRoom("living-rect")
            model.selectVariant("good")
            await model.waitForVariants()
            await model.sendToVisionPro()
            await model.waitForAnchoredSends()
            model.dismissSend()
            return Room(model: model, viewer: viewer, generator: generator)
        }

        /// Asks for a change of the armchair, which the made-up chair model fits, and waits until the Mac has said how it
        /// ended.
        private func ask(_ room: Room, _ itemIDs: [String] = ["armchair-1"]) async throws -> ChangeState {
            let id = UUID()
            room.viewer.heard?(
                .request(ChangeRequest(id: id, sendID: UUID(), itemIDs: itemIDs, words: "Something greener")))
            return try await settled(room, id)
        }

        private func settled(_ room: Room, _ id: UUID) async throws -> ChangeState {
            try await Wait.until("the change to end") {
                room.model.spoken.tasks.isEmpty && !room.model.spoken.isKeeping
            }
            await room.model.spokenSaying?.value
            return try #require(states(room, id).last)
        }

        private func states(_ room: Room, _ id: UUID) -> [ChangeState] {
            room.viewer.said.compactMap { if case .state(let state) = $0, state.id == id { state } else { nil } }
        }

        private func act(
            _ room: Room, _ kind: ChangeAction.Kind, _ id: UUID? = nil, cents: Int? = nil, choice: Int? = nil
        ) {
            room.viewer.heard?(.action(ChangeAction(kind, changeID: id, cents: cents, choice: choice)))
        }

        private func waitFor(_ phase: ChangeState.Phase, _ room: Room, _ id: UUID) async throws -> ChangeState {
            try await Wait.until("the change to be \(phase.rawValue)") {
                self.states(room, id).last?.phase == phase
            }
            return try #require(states(room, id).last)
        }

        /// A model that answers only when stopped.
        private struct SlowParser: EditParsing {
            var choices: [String] { ["stand-in"] }
            func chain(chosen: String?) -> [String] { choices }
            func parse(_ request: EditParseRequest, chosen: String?) async -> EditParseResult {
                try? await Task.sleep(for: .seconds(600))
                return EditParseResult(parsed: nil, modelName: nil, attempts: [], failure: "Stopped")
            }
        }

        @Test func aSlowModelIsSaidToBeWorkingUntilItIsStopped() async throws {
            let room = try await open()
            room.model.editParser = SlowParser()
            room.model.spokenRepeat = .milliseconds(5)
            let id = UUID()
            room.viewer.heard?(
                .request(ChangeRequest(id: id, sendID: UUID(), itemIDs: ["armchair-1"], words: "Something greener")))
            try await Wait.until("the headset to hear again") { self.states(room, id).count > 3 }
            #expect(Set(states(room, id).map(\.line)) == ["Reading what you said…"])
            #expect(states(room, id).allSatisfy { $0.phase == .working })
            act(room, .cancel, id)
            #expect(try await settled(room, id).phase != .working)
        }

        @Test func aFreeModelIsShownAsAProposalAndOnlyKeepWritesIt() async throws {
            let room = try await open()
            let model = room.model
            let before = try #require(model.session?.layout)
            #expect(room.viewer.sent.last?.takesChanges == true)
            let state = try await ask(room)
            #expect(state.phase == .shown && state.canUndo && state.product != nil)
            #expect(states(room, state.id).first?.phase == .working)
            #expect(states(room, state.id).contains { $0.line == "Looking for armchairs…" })
            let sent = try #require(room.viewer.sent.last)
            let piece = try #require(sent.layout.item("armchair-1")?.pieceID)
            #expect(sent.proposed == ["armchair-1"] && sent.pieceModels[piece] != nil)
            #expect(model.session?.layout == before && model.unkeptChanges.count == 1)
            #expect(model.canvasReference == .changes && model.spokenScene != nil)
            #expect(model.quitQuestion?.contains("not kept") == true)
            #expect(room.generator.submitCount == 0)

            act(room, .keep, state.id)
            #expect(try await waitFor(.kept, room, state.id).canUndo)
            let kept = try #require(model.session?.layout.item("armchair-1")?.pieceID)
            #expect(model.pieces.contains { $0.id == kept && $0.modelFile != nil })
            #expect(room.viewer.sent.last?.proposed == [] && model.unkeptChanges.isEmpty)
            let line = try #require(try house.store(forRoom: "living-rect").readHistory().entries.last)
            #expect(line.request?.words == "Something greener")

            act(room, .undo, state.id)
            _ = try await waitFor(.ended, room, state.id)
            #expect(model.session?.layout == before)
        }

        @Test func nothingIsPaidForUntilTheOwnerAllowsItAndThenOnlyThatMuch() async throws {
            let room = try await open(freeModels: false)
            act(room, .begin)
            let refused = try await ask(room)
            #expect(refused.phase == .failed && refused.line.contains("none has a free model"))
            #expect(room.generator.submitCount == 0)

            // An amount that was not offered allows nothing.
            act(room, .allow, cents: 250)
            #expect(room.model.spoken.session?.allowance.allowed == nil)
            act(room, .allow, cents: 100)
            let shown = try await ask(room)
            #expect(shown.phase == .shown && room.generator.submitCount == 1)
            #expect(room.model.spoken.session?.allowance.left == 70)

            // Too little is left for another: the owner is asked, and only the answer pays.
            #expect(room.model.spoken.session?.allowance.reserve(60, for: UUID()) == true)
            act(room, .another, shown.id)
            let asked = try await settled(room, shown.id)
            #expect(asked.phase == .asking && room.generator.submitCount == 1)
            #expect(asked.choices?.map(\.id) == [100, 300, 500, ChangeText.freeChoice, ChangeText.leaveChoice])
            act(room, .choose, shown.id, choice: 7)
            #expect(room.model.spoken.tasks.isEmpty && room.generator.submitCount == 1)
            act(room, .choose, shown.id, choice: 100)
            #expect(try await settled(room, shown.id).phase == .shown)
            #expect(room.generator.submitCount == 2)
            await room.model.spokenSaying?.value
            let terms = room.viewer.said.compactMap { if case .terms(let terms) = $0 { terms } else { nil } }
            #expect(terms.first?.modelCents == 30 && terms.first?.left == nil)
        }

        @Test func aHeadsetThatComesBackFindsItsChanges() async throws {
            let room = try await open()
            act(room, .allow, cents: 300)
            let state = try await ask(room)
            room.viewer.endFromHeadset()
            #expect(room.model.anchoredSession == nil && room.model.spoken.lost != nil)
            try await Wait.until("the headset to be found") { room.model.anchoredSession != nil }
            await room.model.waitForAnchoredSends()
            #expect(room.model.spoken.lost == nil)
            #expect(room.viewer.sent.last?.proposed == ["armchair-1"])
            #expect(room.model.spoken.session?.allowance.left == 300)
            let count = states(room, state.id).count
            act(room, .begin)
            try await Wait.until("the change to be said again") { self.states(room, state.id).count > count }

            // Stopped here, the allowance ends and what is not kept stays, to be discarded.
            await room.model.stopAnchoredSession()
            #expect(room.model.spoken.session?.allowance.allowed == nil && room.model.unkeptChanges.count == 1)
            await room.model.discardChanges()
            #expect(room.model.spoken.session == nil && room.model.canvasReference == nil)
        }

        @Test func aHeadsetNotFoundInTimeIsGivenUp() async throws {
            let room = try await open()
            _ = try await ask(room)
            room.viewer.mode = .none
            room.model.spokenSearchLimit = .milliseconds(30)
            room.viewer.endFromHeadset()
            try await Wait.until("the headset to be given up") { room.model.spoken.lost == nil }
            #expect(room.model.anchoredSession == nil && room.model.unkeptChanges.count == 1)
        }

        @Test func anEditInTheWindowWorksTheChangeOutAgainAndARemovedPieceEndsIt() async throws {
            let room = try await open()
            let state = try await ask(room)
            let model = room.model
            model.selectedItemID = "reading-chair-1"
            await model.nudgeSelected(by: Vec2(x: 0, z: -Length.metersPerInch))
            await model.refreshSpokenChanges()
            await model.waitForAnchoredSends()
            #expect(room.viewer.sent.last?.proposed == ["armchair-1"])
            #expect(
                room.viewer.sent.last?.layout.item("reading-chair-1") == model.session?.layout.item("reading-chair-1"))
            model.selectedItemID = "armchair-1"
            await model.removeSelected()
            await model.refreshSpokenChanges()
            await model.waitForAnchoredSends()
            await model.spokenSaying?.value
            #expect(states(room, state.id).last?.phase == .ended)
            #expect(states(room, state.id).last?.line == ChangeText.gone)
            #expect(room.viewer.sent.last?.proposed == [] && model.unkeptChanges.isEmpty)
            // With no change left, the edits after it still reach the headset.
            #expect(model.spoken.composed == nil)
            model.selectedItemID = "reading-chair-1"
            await model.nudgeSelected(by: Vec2(x: 0, z: Length.metersPerInch))
            await model.waitForAnchoredSends()
            #expect(room.viewer.sent.last?.layout == model.session?.layout)
        }

        /// The sequences the review of 2026-12-29 found (decision 2117).
        @Test func aChangeReplacedByOneThatFindsNothingLeavesNothingBehind() async throws {
            let room = try await open(reading: .edits([.rotate(itemID: "reading-chair-1", target: .half)], dropped: []))
            let layout = try #require(room.model.session?.layout)
            _ = try await ask(room, ["reading-chair-1"])
            #expect(room.viewer.sent.last?.proposed == ["reading-chair-1"])
            // The two chairs together: the first's change is over, and this one is refused.
            room.model.editParser = FixedParser(parsed: .question("Which one?"))
            let state = try await ask(room, ["armchair-1", "reading-chair-1"])
            #expect(state.phase == .failed)
            await room.model.refreshSpokenChanges()
            await room.model.waitForAnchoredSends()
            #expect(room.viewer.sent.last?.layout == layout && room.viewer.sent.last?.proposed == [])
        }

        @Test func justThisOneChangesThePiecePinched() async throws {
            let room = try await open(reading: .question("How?"))
            let id = UUID()
            room.viewer.heard?(
                .request(
                    ChangeRequest(
                        id: id, sendID: UUID(), itemIDs: ["reading-chair-1", "armchair-1"],
                        words: "Just this one, green")))
            #expect(try await settled(room, id).itemIDs == ["reading-chair-1"])
        }

        @Test func leavingTheModeWithAnotherLayoutShownDropsNoChange() async throws {
            let room = try await open()
            let state = try await ask(room)
            room.model.selectVariant("no-lamps")
            await room.model.waitForAnchoredSends()
            #expect(room.viewer.sent.last?.layout.name == room.model.session?.layout.name)
            act(room, .finish)
            #expect(room.model.spoken.session?.change(state.id) != nil && room.model.unkeptChanges.isEmpty)
            room.model.selectVariant("good")
            await room.model.waitForAnchoredSends()
            #expect(room.model.unkeptChanges.count == 1 && room.viewer.sent.last?.proposed == ["armchair-1"])
        }

        @Test func aQuestionIsNotAskedAgainOnceTheHeadsetWasGivenUp() async throws {
            let room = try await open(freeModels: false)
            act(room, .allow, cents: 100)
            let shown = try await ask(room)
            #expect(room.model.spoken.session?.allowance.reserve(60, for: UUID()) == true)
            act(room, .another, shown.id)
            #expect(try await settled(room, shown.id).phase == .asking)
            await room.model.stopAnchoredSession()
            #expect(room.model.spoken.states.values.allSatisfy { $0.phase == .shown })
        }

        @Test func aSendThatAlwaysFailsEndsTheSearch() async throws {
            let room = try await open()
            _ = try await ask(room)
            room.model.spoken.fruitlessReturns = 3
            room.viewer.endFromHeadset()
            #expect(room.model.spoken.lost == nil && room.model.unkeptChanges.count == 1)
        }

        @Test func undoInTheHeadsetTakesBackTheKeptChangeAlone() async throws {
            let room = try await open()
            let state = try await ask(room)
            act(room, .keep, state.id)
            _ = try await waitFor(.kept, room, state.id)
            await room.model.setRoomType(.other)
            let layout = room.model.session?.layout
            act(room, .undo, state.id)
            #expect(try await waitFor(.failed, room, state.id).line == ChangeText.undoOnMac)
            #expect(room.model.session?.layout == layout && room.model.session?.room.room.roomType == .other)
        }

        /// The Edit menu's Undo is off under the Send sheet, which stays up on the Mac while the headset is worn.
        @Test func undoInTheHeadsetWorksWithTheSendSheetUp() async throws {
            let room = try await open()
            let before = room.model.session?.layout
            let state = try await ask(room)
            act(room, .keep, state.id)
            _ = try await waitFor(.kept, room, state.id)
            await room.model.sendToVisionPro()
            #expect(room.model.sendState != nil && room.model.undoIsOff)
            act(room, .undo, state.id)
            #expect(try await waitFor(.ended, room, state.id).line == ChangeText.oldOneBack)
            #expect(room.model.session?.layout == before)
        }

        @Test func whatIsSaidDuringAKeepWaitsForItInOrder() async throws {
            let room = try await open()
            let state = try await ask(room)
            room.viewer.holdsSends = true
            act(room, .keep, state.id)
            try await Wait.until("the change to be written") { room.model.spoken.kept != nil }
            #expect(!room.model.spoken.keepsUnderWay.isEmpty)
            let first = UUID()
            let second = UUID()
            for (id, words) in [(first, "Something red"), (second, "Something blue")] {
                room.viewer.heard?(
                    .request(ChangeRequest(id: id, sendID: UUID(), itemIDs: ["armchair-1"], words: words)))
            }
            act(room, .cancel, second)
            #expect(room.model.spoken.held.count == 3 && room.model.spoken.tasks.isEmpty)
            room.viewer.releaseSends()
            _ = try await waitFor(.kept, room, state.id)
            try await Wait.until("what was held to be taken") { room.model.spoken.held.isEmpty }
            #expect(room.model.spoken.session?.changes.map(\.id) == [second] && room.model.spoken.tasks.isEmpty)
            await room.model.spokenSaying?.value
            #expect(states(room, second).last?.line == ChangeText.stopped)
        }

        @Test func undoPutsTheOldPieceBackAndATurnTurnsAPlainPiece() async throws {
            let room = try await open(reading: .edits([.rotate(itemID: "reading-chair-1", target: .half)], dropped: []))
            let before = try #require(room.model.session?.layout.item("reading-chair-1"))
            let state = try await ask(room, ["reading-chair-1"])
            #expect(state.phase == .shown && state.product == nil)
            #expect(room.viewer.sent.last?.layout.item("reading-chair-1")?.yawDegrees != before.yawDegrees)
            act(room, .turn, state.id)
            try await Wait.until("the second turn") {
                room.viewer.sent.last?.layout.item("reading-chair-1")?.yawDegrees == before.yawDegrees
            }
            act(room, .restore, state.id)
            _ = try await waitFor(.ended, room, state.id)
            #expect(room.viewer.sent.last?.layout.item("reading-chair-1") == before)
        }

        private func thumbs(_ room: Room) async -> PieceThumbs? {
            await room.model.waitForTasteWrites()
            await room.model.spokenSaying?.value
            return room.viewer.said.compactMap { if case .thumbs(let thumbs) = $0 { thumbs } else { nil } }.last
        }

        /// A thumb down hides the product under the layout's style, and up again shows it; a kept piece has the
        /// proposal's, and a thumb for a piece since replaced is that one's (decision 2121).
        @Test func aThumbHidesOrLikesTheProductAndOutlivesKeep() async throws {
            let room = try await open()
            let log = StandInTasteLog()
            room.model.taste = log
            act(room, .begin)
            #expect(await thumbs(room)?.up == [])
            let state = try await ask(room)
            let shown = try #require(room.model.spoken.session?.change(state.id)?.product?.item)
            let (piece, product) = (shown.piece.id, shown.candidate.product.id)
            #expect(room.viewer.sent.last?.layout.item("armchair-1")?.pieceID == piece)
            #expect(await thumbs(room)?.offered.contains(piece) == true)
            let layout = try #require(room.model.session?.layout)
            let style = room.model.productsProfile(for: layout)?.id
            let store = try #require(room.model.suggestionStore)

            room.viewer.heard?(.thumb(PieceThumb(pieceID: piece, isUp: false)))
            #expect(await thumbs(room)?.down == [piece])
            #expect(try store.dismissed(profileID: style) == [product])
            room.viewer.heard?(.thumb(PieceThumb(pieceID: piece, isUp: true)))
            #expect(await thumbs(room)?.up == [piece])
            #expect(try store.dismissed(profileID: style).isEmpty)
            #expect(room.model.session?.layout == layout && log.appended.count == 2)
            // Searches read what suggestions lean toward, and the maker liked is in it.
            #expect(room.model.tastePieces.contains { $0.maker == shown.piece.maker && $0.status == .chosen })

            act(room, .keep, state.id)
            _ = try await waitFor(.kept, room, state.id)
            let kept = try #require(room.model.session?.layout.item("armchair-1")?.pieceID)
            #expect(await thumbs(room)?.up.contains(kept) == true)
            // The kept piece is found in the index again, so a thumb down hides it too.
            room.viewer.heard?(.thumb(PieceThumb(pieceID: kept, isUp: false)))
            #expect(await thumbs(room)?.down.contains(kept) == true)
            #expect(try store.dismissed(profileID: style) == [product])
        }

        @Test func aThumbForThePieceUndoneIsStillThatPieces() async throws {
            let room = try await open()
            room.model.taste = StandInTasteLog()
            act(room, .begin)
            let state = try await ask(room)
            let shown = try #require(room.model.spoken.session?.change(state.id)?.product?.item)
            _ = await thumbs(room)
            act(room, .undo, state.id)
            _ = try await waitFor(.ended, room, state.id)
            // The headset may show it a moment longer.
            room.viewer.heard?(.thumb(PieceThumb(pieceID: shown.piece.id, isUp: false)))
            #expect(await thumbs(room)?.down == [shown.piece.id])
            let layout = try #require(room.model.session?.layout)
            let style = room.model.productsProfile(for: layout)?.id
            #expect(
                try room.model.suggestionStore?.dismissed(profileID: style) == [shown.candidate.product.id])
        }

        /// The owner's learned targets describe no style, so a thumb down under them hides the product where no style is
        /// set, which is where Suggest… and Products look for such a layout (decision 2121).
        @Test func aThumbDownUnderLearnedTargetsAloneHidesTheProductUnderNoStyle() async throws {
            var playbook = try Playbook.load(from: repoRoot.appending(path: "Tests/Support/Playbook/shipped"))
            playbook.personal = .learnedOnly([Tendency(measure: .floated, minimum: 0.01, maximum: nil)])
            let room = try await open(playbook: playbook)
            room.model.taste = StandInTasteLog()
            await room.model.setStyle(DesignProfile.learnedOnlyID)
            await room.model.waitForAnchoredSends()
            #expect(room.model.session?.layout.provenance.profileID == DesignProfile.learnedOnlyID)
            act(room, .begin)
            let state = try await ask(room)
            let shown = try #require(room.model.spoken.session?.change(state.id)?.product?.item)
            _ = await thumbs(room)
            room.viewer.heard?(.thumb(PieceThumb(pieceID: shown.piece.id, isUp: false)))
            #expect(await thumbs(room)?.down == [shown.piece.id])
            let store = try #require(room.model.suggestionStore)
            #expect(try store.dismissed(profileID: nil) == [shown.candidate.product.id])
            #expect(try store.dismissed(profileID: DesignProfile.learnedOnlyID).isEmpty)
        }

        @Test func whereTasteIsNotRecordedNoThumbIsOffered() async throws {
            let room = try await open()
            act(room, .begin)
            let state = try await ask(room)
            let piece = try #require(room.model.spoken.session?.change(state.id)?.product?.item.piece.id)
            room.viewer.heard?(.thumb(PieceThumb(pieceID: piece, isUp: true)))
            #expect(await thumbs(room) == PieceThumbs() && room.model.thumbs.thumbs.isEmpty)
        }

        @Test func aPictureTurnsOnItsWallAndNotToFaceIt() async throws {
            let room = try await open()
            let state = try await ask(room)
            var piece = try #require(room.model.spoken.session?.change(state.id)?.product)
            let picture = PreparedSurfaceImage(
                bytes: Data("made-up".utf8), fileExtension: .png, pixelWidth: 40, pixelHeight: 30)
            let file = directory.appending(path: "made-up.png")
            piece.item.state = .ready(.picture(picture, quarterTurns: 3, file: file))
            room.model.spoken.session?.update(state.id) { $0.trail.replaceShown(.product(piece)) }
            act(room, .turn, state.id)
            let turned = ProductPreview.Look.picture(picture, quarterTurns: 1, file: file)
            try await Wait.until("the picture to turn") {
                room.model.spoken.session?.change(state.id)?.product?.item.look == turned
            }
            #expect(room.model.spoken.session?.change(state.id)?.trail.results.count == 1)
        }

        /// What hangs on the wall and shows no picture is not turned, and the card says why (decision 2120).
        @Test func aTurnOfWhatHangsOnTheWallIsRefusedInWords() async throws {
            let room = try await open(reading: .edits([.rotate(itemID: "sofa-1", target: .half)], dropped: []))
            await room.model.beginAdding(.wallArt)
            await room.model.placePending(at: Vec2(x: 1.8, z: 4.8))
            await room.model.waitForAnchoredSends()
            let art = try #require(room.model.session?.layout.items.first { $0.kind == .wallArt })
            #expect(art.mount == .wall)
            let state = try await ask(room, [art.id])
            act(room, .turn, state.id)
            try await Wait.until("the card to say why") {
                self.states(room, state.id).last?.line == ChangeText.hangsOnTheWall
            }
            #expect(states(room, state.id).last?.phase == .failed)
            #expect(room.viewer.sent.last?.layout.item(art.id)?.yawDegrees == art.yawDegrees)
        }

        @Test func anotherOneAfterUndoIsOfWhatWasAskedAndNotTheOneUndone() async throws {
            let room = try await open()
            let state = try await ask(room)
            let seen = try #require(room.model.spoken.session?.change(state.id)?.seen)
            act(room, .undo, state.id)
            _ = try await waitFor(.ended, room, state.id)
            let id = UUID()
            room.viewer.heard?(
                .request(
                    ChangeRequest(id: id, sendID: UUID(), itemIDs: ["armchair-1"], words: "Show me another one")))
            _ = try await settled(room, id)
            let change = try #require(room.model.spoken.session?.change(id))
            #expect(change.words == "Something greener" && !seen.isEmpty && change.seen.isSuperset(of: seen))
            if let shown = change.product { #expect(!seen.contains(shown.item.candidate.product.id)) }
        }

        @Test func whatIsHeldForAnotherLayoutIsAnsweredAndWhatIsHeldWhenStoppedIsNot() async throws {
            let room = try await open()
            let state = try await ask(room)
            room.viewer.holdsSends = true
            act(room, .keep, state.id)
            try await Wait.until("the change to be written") { room.model.spoken.kept != nil }
            room.model.selectVariant("no-lamps")
            act(room, .begin)
            let id = UUID()
            room.viewer.heard?(
                .request(ChangeRequest(id: id, sendID: UUID(), itemIDs: ["armchair-1"], words: "Something red")))
            #expect(room.model.spoken.held.count == 2)
            room.viewer.holdsSends = false
            room.viewer.releaseSends()
            try await Wait.until("the request to be taken") { !self.states(room, id).isEmpty }
            #expect(room.model.spoken.session?.variant == "no-lamps" && room.model.spoken.held.isEmpty)

            room.model.spoken.held = [(.action(ChangeAction(.begin)), .init(room: "living-rect", variant: "good"))]
            room.model.headsetGivenUp()
            #expect(room.model.spoken.held.isEmpty)
        }

        @Test func aMacWithNoWayToMakeChangesOffersNoneAndHearsNone() async throws {
            let room = try await open()
            room.model.editParser = nil
            #expect(!room.model.takesSpokenChanges)
            act(room, .begin)
            #expect(room.model.spoken.session == nil && room.viewer.said.isEmpty)
        }
    }
#endif
