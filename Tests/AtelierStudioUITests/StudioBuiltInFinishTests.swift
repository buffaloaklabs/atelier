#if os(macOS)
    import AtelierCore
    import Foundation
    import SwiftUI
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A cabinet run finished from the inspector's Built-ins group (decision 1377), in a temporary copy of the fixture
    /// house, over `dining-cabinets/good`.
    @MainActor
    struct StudioBuiltInFinishTests {
        private let house: House
        private let sage = SurfaceFinish(
            kind: .paint, color: LabColor(l: 70, a: -8, b: 10), name: "Made-up Sage", source: .lab)

        init() throws {
            house = try smallFixtureHouse()
        }

        private func open(_ slug: String = "dining-cabinets") async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom(slug)
            await model.waitForVariants()
            return model
        }

        private func row(_ kind: String, in model: StudioModel) throws -> BuiltInRow {
            let room = try #require(model.session?.room.room)
            return try #require(BuiltInFinishes.rows(in: room).first { $0.id.hasSuffix("/\(kind)") })
        }

        /// Selects a row of the sheet's list of scopes.
        private func choose(_ reach: FeatureFinishScope.Reach, in model: StudioModel) throws {
            model.finishSheet?.builtIn?.select(reach, in: try #require(model.session?.room.room))
        }

        private func openScope(_ model: StudioModel) throws -> FeatureFinishScope {
            let room = try #require(model.session?.room.room)
            return try #require(model.finishSheet?.scope(in: room))
        }

        @Test func savingAScopeWritesOneAnswerAndOneHistoryLine() async throws {
            let top = SurfaceFinish(kind: .other, name: "Made-up Quartz", source: .lab)
            _ = try change { room in
                for index in room.fixedFeatures.indices where room.fixedFeatures[index].kind == .baseCabinet {
                    room.fixedFeatures[index].counterFinish = top
                }
            }
            let model = try await open()
            let store = try house.store(forRoom: "dining-cabinets")
            let lines = try store.history().count
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            let scope = try openScope(model)
            #expect(scope.reach == .kindInRun && scope.featureIDs.count == 4)
            #expect(model.highlightedFeatures.map(\.id) == scope.featureIDs)
            await model.saveBuiltInFinish(sage, scope: scope)
            #expect(model.finishSheet == nil && model.notice == nil && model.highlightedFeatures.isEmpty)
            let stored = try store.room()
            #expect(scope.featureIDs.allSatisfy { stored.fixedFeature($0)?.bodyFinish == sage })
            #expect(scope.featureIDs.allSatisfy { stored.fixedFeature($0)?.counterFinish == top })
            let history = try store.history()
            #expect(history.count == lines + 1)
            #expect(
                history.last?.roomAnswer
                    == .featureFinishes(featureIDs: scope.featureIDs, body: .set(sage), counter: .keep))
            #expect(history.last?.variant == "good")
            #expect(model.session?.room.room == stored)
            // The same again is no answer.
            await model.saveBuiltInFinish(sage, scope: scope)
            #expect(try store.history().count == lines + 1 && model.notice == nil)
        }

        @Test func theTwoToneKitchenIsTwoSaves() async throws {
            let model = try await open()
            let oak = SurfaceFinish(kind: .wood, name: "Made-up Oak", source: .lab)
            for (kind, finish) in [("baseCabinet", sage), ("wallCabinet", oak)] {
                model.openBuiltInFinishSheet(row: try row(kind, in: model))
                await model.saveBuiltInFinish(finish, scope: try openScope(model))
            }
            #expect(try row("baseCabinet", in: model).body == .one(sage))
            #expect(try row("wallCabinet", in: model).body == .one(oak))
            let answers = try house.store(forRoom: "dining-cabinets").history().compactMap(\.roomAnswer)
            #expect(answers.count == 2)
            // The run as a whole is mixed, and reads so before a save over it.
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            try choose(.run, in: model)
            let scope = try openScope(model)
            let room = try #require(model.session?.room.room)
            #expect(scope.reach == .run && BuiltInFinishes.finish(of: scope, in: room) == .mixed)
            #expect(model.highlightedFeatures.count == 8)
        }

        /// The room on disk after another writer's `change`.
        private func change(_ change: (inout Room) -> Void) throws -> Room {
            let store = try house.store(forRoom: "dining-cabinets")
            let before = try store.room()
            var room = before
            change(&room)
            room = try room.validated()
            try store.replaceRoom(
                with: room, expecting: before,
                recording: HistoryEntry(
                    timestamp: Date(), variant: "good", roomAnswer: .ceilingHeight(room.ceilingHeight), actor: .user))
            return try store.room()
        }

        @Test func aSaveAgainstAChangedRoomIsRefusedAndSaysSo() async throws {
            let model = try await open()
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            let scope = try openScope(model)
            let theirs = try change { $0.fixedFeatures.removeAll { $0.id == "baseCabinet-4" } }
            await model.saveBuiltInFinish(sage, scope: scope)
            #expect(
                model.finishSheet?.refusal
                    == "Updated from another Mac. The base cabinet baseCabinet-4 is no longer in this room, so the "
                    + "finish was not saved. The sheet now shows the finishes as they are there.")
            #expect(model.notice == nil)
            #expect(try house.store(forRoom: "dining-cabinets").room() == theirs)
            #expect(model.session?.room.room == theirs)
        }

        /// Another Mac's finish on one cabinet of the scope is not written over; one outside it is no matter.
        @Test func aFinishChangedElsewhereIsNotOverwritten() async throws {
            let model = try await open()
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            var scope = try openScope(model)
            let theirs = try change { room in
                let index = room.fixedFeatures.firstIndex { $0.id == "baseCabinet-2" }!
                room.fixedFeatures[index].bodyFinish = nil
            }
            await model.saveBuiltInFinish(sage, scope: scope)
            #expect(model.finishSheet?.refusal?.contains("The finishes changed there") == true)
            #expect(model.notice == nil)
            #expect(try house.store(forRoom: "dining-cabinets").room() == theirs)

            model.closeFinishSheet()
            model.openBuiltInFinishSheet(row: try row("island", in: model))
            scope = try openScope(model)
            _ = try change { $0.fixedFeatures.removeAll { $0.id == "tallCabinet-1" } }
            await model.saveBuiltInFinish(sage, scope: scope)
            #expect(model.notice == nil)
            let stored = try house.store(forRoom: "dining-cabinets").room()
            #expect(stored.fixedFeature("island-1")?.bodyFinish == sage && stored.fixedFeature("tallCabinet-1") == nil)
        }

        @Test func theSheetOffersNoImageForABuiltIn() async throws {
            let model = try await open()
            let room = try #require(model.session?.room.room)
            func offersImage(_ state: FinishSheetState) -> Bool {
                FinishSheet(model: model, state: state, room: room).offersImage
            }
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            let state = try #require(model.finishSheet)
            #expect(!offersImage(state))
            #expect(offersImage(FinishSheetState(target: .room, surface: .walls)))
            #expect(offersImage(FinishSheetState(target: .room, surface: .floor)))
        }

        /// The sheet opens on the row's one finish, and a mixed run chosen over it shows none and has nothing to save.
        @Test func theFormStartsFromTheOneFinish() async throws {
            let model = try await open()
            let room = try #require(model.session?.room.room)
            let navy = try #require(room.fixedFeature("baseCabinet-1")?.bodyFinish)
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            #expect(model.finishSheet?.builtIn?.form == FinishForm(navy))
            try choose(.run, in: model)
            #expect(model.finishSheet?.builtIn?.form == nil)
            #expect(model.finishSheet?.builtIn?.save(in: room) == nil)
        }

        /// What the sheet's Save writes, its form being `form`.
        private func save(_ form: FinishForm?, in model: StudioModel) async throws -> Room {
            model.finishSheet?.builtIn?.form = form
            let room = try #require(model.session?.room.room)
            let save = try #require(model.finishSheet?.builtIn?.save(in: room))
            await model.saveBuiltInFinish(save.finish, scope: save.scope)
            #expect(model.notice == nil)
            return try house.store(forRoom: "dining-cabinets").room()
        }

        /// A paint color's page fills the built-ins' form, and Save gives it to the scope chosen and to nothing else.
        @Test func aPaintPageFillsTheFormAndSavesToTheScope() async throws {
            let model = try await open()
            let page = fixtureCatalog.root.appending(path: "listings/pages/paint-labeled.page.json")
            model.paintPageLoader = StandInPageLoader(
                result: .success(try ProductPage.decoded(from: Data(contentsOf: page))))
            let before = try house.store(forRoom: "dining-cabinets").room()
            model.openBuiltInFinishSheet(row: try row("wallCabinet", in: model))
            try choose(.run, in: model)
            #expect(try openScope(model).featureIDs.count == 8)
            let paint = try await model.readPaintPage("https://www.example.com/colors/lp-218").get()
            func fill(_ form: inout FinishForm?) -> PaintImport? {
                var (floor, walls): (FinishForm?, FinishForm?) = (FinishForm(nil), FinishForm(nil))
                var own = ["wall-1": FinishForm(nil)]
                defer { #expect(floor == FinishForm(nil) && walls == floor && own["wall-1"] == floor) }
                return FinishSheet.importing(
                    paint, surface: .builtIns, toRow: nil, floor: &floor, walls: &walls, own: &own, builtIn: &form)
            }
            var form: FinishForm? = FinishForm(nil)
            #expect(fill(&form)?.form == form)
            #expect(form?.hex == "#5A7380")
            let after = try await save(form, in: model)
            for feature in after.fixedFeatures {
                if feature.id == "island-1" {
                    #expect(feature == before.fixedFeature("island-1"))
                } else {
                    #expect(feature.bodyFinish?.name == "Larkspur Paint Harbor Fog LP-218", "\(feature.id)")
                    #expect(feature.counterFinish == before.fixedFeature(feature.id)?.counterFinish)
                }
            }
            // A form cleared meanwhile takes nothing.
            var cleared: FinishForm? = nil
            #expect(fill(&cleared) == nil && cleared == nil)
        }

        /// A Nix reading does the same, its color adapted to D65.
        @Test func aNixReadingFillsTheFormAndSavesToTheScope() async throws {
            let model = try await open()
            model.scanTextReader = StandInScanTextReader(lines: ["#ece9df", "92.23, -0.10, 4.88", "nix"])
            let before = try house.store(forRoom: "dining-cabinets").room()
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            try choose(.feature, in: model)
            let scan = await model.readNixImage(.data(Data("made up".utf8), name: nil))
            func fill(_ scan: NixScan, _ form: inout FinishForm?) -> PaintImport? {
                var (floor, walls): (FinishForm?, FinishForm?) = (nil, nil)
                var own: [String: FinishForm] = [:]
                return FinishSheet.importing(
                    scan, surface: .builtIns, toRow: nil, floor: &floor, walls: &walls, own: &own, builtIn: &form)
            }
            var form: FinishForm? = FinishForm(sage)
            #expect(fill(scan, &form) != nil)
            #expect(form?.entry == .lab && form?.l == "92.18")
            let after = try await save(form, in: model)
            #expect(after.fixedFeature("baseCabinet-1")?.bodyFinish?.color?.l == 92.18)
            #expect(after.fixedFeatures.dropFirst() == before.fixedFeatures.dropFirst())
            // A reading with no color leaves the form as it is.
            let filled = form
            #expect(fill(.failure(.noColor), &form) == nil && form == filled)
        }

        /// Without a built-in the group is its heading and Add a Built-In… (decision 1733).
        @Test func theBuiltInsGroupHoldsOnlyAddWithoutRows() async throws {
            let height = { (model: StudioModel) throws -> CGFloat in
                let room = try #require(model.session?.room.room)
                return NSHostingView(rootView: BuiltInRows(model: model, room: room).frame(width: 296)).fittingSize
                    .height
            }
            let living = try await open("living-rect")
            let livingRoom = try #require(living.session?.room.room)
            #expect(BuiltInFinishes.rows(in: livingRoom).isEmpty)
            let empty = try height(living)
            #expect(empty > 0 && empty < 90)
            let dining = try await open()
            #expect(try height(dining) > empty + 100)
        }

        /// The Room section holds the group: a room without its cabinets is as much shorter as the group is.
        @Test func theRoomSectionShowsTheBuiltInsGroup() async throws {
            func height(_ view: some View) -> CGFloat {
                NSHostingView(rootView: VStack(spacing: 0) { view }.frame(width: 296)).fittingSize.height
            }
            let full = try await open()
            let group = height(BuiltInRows(model: full, room: try #require(full.session?.room.room)))
            let whole = height(RoomSection(model: full))
            _ = try change { $0.fixedFeatures.removeAll { $0.kind.isCabinetry } }
            let bare = try await open()
            let empty = height(BuiltInRows(model: bare, room: try #require(bare.session?.room.room)))
            #expect(group > 100 && abs(whole - height(RoomSection(model: bare)) - (group - empty)) < 1)
        }

        /// Nothing opens over a sheet that is already up.
        @Test func theSheetDoesNotReplaceAnother() async throws {
            let model = try await open()
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            let opened = model.finishSheet
            #expect(opened != nil && !model.canChangeFinishes)
            model.openBuiltInFinishSheet(row: try row("island", in: model))
            #expect(model.finishSheet == opened)
        }

        /// The finish sheet and the closet sheet are never up together, whichever opened first (decision 1440).
        @Test func theFinishSheetAndTheClosetSheetHoldEachOtherOff() async throws {
            let model = try await open()
            let cabinets = try row("baseCabinet", in: model)
            model.openClosetSheet()
            #expect(model.closetSheet != nil && !model.canChangeFinishes && !model.editMenuReachesLayout)
            model.openBuiltInFinishSheet(row: cabinets)
            model.openFinishSheet(.room, .walls)
            #expect(model.finishSheet == nil)
            model.closeClosetSheet()
            #expect(model.canChangeFinishes && model.editMenuReachesLayout)
            model.openBuiltInFinishSheet(row: cabinets)
            #expect(model.finishSheet != nil && !model.editMenuReachesLayout)
            model.openClosetSheet()
            #expect(model.closetSheet == nil)
            model.closeFinishSheet()
        }

        /// A finish saved, then a closet: two answers, two lines, and the room holds both.
        @Test func aFinishThenAClosetAreBothSaved() async throws {
            let model = try await open()
            let store = try house.store(forRoom: "dining-cabinets")
            let lines = try store.history().count
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            let scope = try openScope(model)
            await model.saveBuiltInFinish(sage, scope: scope)
            model.openClosetSheet()
            let form = ClosetSheet.form(for: try #require(model.closetSheet))
            let room = try #require(model.closetSheet?.room)
            #expect(form.blockedDoorNote(in: room) == nil)
            #expect(await model.saveCloset(try #require(form.answer(in: room))))
            let stored = try store.room()
            #expect(stored.closets?.map(\.id) == ["closet-1"])
            #expect(scope.featureIDs.allSatisfy { stored.fixedFeature($0)?.bodyFinish == sage })
            #expect(stored.fixedFeatures == room.fixedFeatures && stored == model.session?.room.room)
            #expect(try store.history().count == lines + 2)
        }

        /// Save compares the room on disk with the features the sheet opened over, not with the room the window holds by
        /// then.
        @Test func aSaveIsHeldAgainstTheFinishesTheSheetOpenedOver() async throws {
            let model = try await open()
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            let scope = try openScope(model)
            let index = try #require(model.finishSheet?.startFeatures.firstIndex { $0.id == "baseCabinet-2" })
            model.finishSheet?.startFeatures[index].bodyFinish = sage
            let before = try house.store(forRoom: "dining-cabinets").room()
            await model.saveBuiltInFinish(nil, scope: scope)
            #expect(model.finishSheet?.refusal?.contains("The finishes changed there") == true)
            #expect(try house.store(forRoom: "dining-cabinets").room() == before)
        }

        /// A room changed between a save's reading and its writing: when the change is no finish of the scope, the notice
        /// does not say one was.
        @Test func aRoomChangedDuringASaveIsNotBlamedOnFinishes() async throws {
            let model = try await open()
            let scope = FeatureFinishScope(reach: .feature, featureIDs: ["island-1"], label: "This island")
            let file = try house.store(forRoom: "dining-cabinets").url.appending(path: "room.json")
            let sage = sage
            let isFirst = Mutex(true)
            await model.writeRoomFinish { stored in
                if isFirst.withLock({ first in
                    defer { first = false }
                    return first
                }) {
                    var theirs = stored
                    theirs.name = "Made-up Dining Room"
                    try? ContractCoding.encoder.encode(theirs).write(to: file)
                }
                return BuiltInFinishes.answer(sage, for: scope, in: stored).map { .answer($0) } ?? .unchanged
            }
            #expect(!isFirst.withLock { $0 })
            #expect(
                model.notice?.message
                    == "The room changed elsewhere and was read again, so your finish was not saved. Look it over and "
                    + "save again.")
            let room = try house.store(forRoom: "dining-cabinets").room()
            #expect(room.name == "Made-up Dining Room" && room.fixedFeature("island-1")?.bodyFinish != sage)
            #expect(model.session?.room.room == room)
        }

        /// One that did change a finish of the scope is still said to have.
        @Test func aFinishChangedDuringASaveIsSaid() async throws {
            let model = try await open()
            let file = try house.store(forRoom: "dining-cabinets").url.appending(path: "room.json")
            let sage = sage
            let start = try #require(model.session?.room.room.fixedFeature("island-1")).bodyFinish
            let scope = FeatureFinishScope(reach: .feature, featureIDs: ["island-1"], label: "This island")
            await model.writeRoomFinish { stored in
                guard stored.fixedFeature("island-1")?.bodyFinish == start else {
                    return .overtaken(notice: StudioModel.finishesChangedElsewhere)
                }
                var theirs = stored
                theirs.fixedFeatures[theirs.fixedFeatures.firstIndex { $0.id == "island-1" }!].bodyFinish = nil
                try? ContractCoding.encoder.encode(theirs).write(to: file)
                return BuiltInFinishes.answer(sage, for: scope, in: stored).map { .answer($0) } ?? .unchanged
            }
            #expect(model.notice?.message == StudioModel.finishesChangedElsewhere)
        }

        @Test func aBuiltInFinishIsNotOnUndo() async throws {
            let model = try await open()
            model.openBuiltInFinishSheet(row: try row("island", in: model))
            await model.saveBuiltInFinish(nil, scope: try openScope(model))
            #expect(try row("island", in: model).body == .notSet)
            #expect(model.session?.canUndo == false)
        }

        /// A wall cabinet's outline is dashed on the plan, so its highlight is too.
        @Test func anOverheadCabinetIsHighlightedAsDrawn() async throws {
            let model = try await open()
            let scene = try #require(model.displayedScene)
            #expect(FeatureHighlight.isDrawnOverhead("wallCabinet-1", in: scene))
            #expect(!FeatureHighlight.isDrawnOverhead("baseCabinet-1", in: scene))
            #expect(
                !FeatureHighlight.dash(isOverhead: true).isEmpty && FeatureHighlight.dash(isOverhead: false).isEmpty)
        }

        /// `--built-in-finish` finishes its feature's kind in its run, and `--finish-sheet built-ins@…` opens the row
        /// that holds the feature, at another scope when given one (decision 1378).
        @Test func aLaunchFinishesAKindAndOpensItsSheet() async throws {
            let model = try await open()
            let launch = try #require(BuiltInFinishLaunch("wallCabinet-1=#f2efe6"))
            await model.applyLaunchBuiltInFinishes([launch])
            #expect(model.notice == nil && model.finishSheet == nil)
            #expect(try row("wallCabinet", in: model).body == .one(launch.finish))
            let line = try house.store(forRoom: "dining-cabinets").history().last?.roomAnswer
            #expect(
                line
                    == .featureFinishes(
                        featureIDs: ["wallCabinet-1", "wallCabinet-2", "wallCabinet-3"], body: .set(launch.finish),
                        counter: .keep))
            model.openLaunchBuiltInSheet(featureID: "baseCabinet-2", reach: nil)
            #expect(try openScope(model).reach == .kindInRun)
            model.closeFinishSheet()
            model.openLaunchBuiltInSheet(featureID: "baseCabinet-2", reach: .run)
            #expect(try openScope(model).featureIDs.count == 8)
            #expect(model.finishSheet?.builtIn?.form == nil)
        }

        /// What a late paint page and a late photo sample do to the built-ins' form through the form's own ticket.
        private func land(_ model: StudioModel, on ticket: FinishSheetState.FormTicket) throws {
            let paint = PaintColor(name: "Made-up Fog", hex: "#5A7380")
            let binding = model.builtInForm(for: ticket)
            var (floor, walls): (FinishForm?, FinishForm?) = (nil, nil)
            var own: [String: FinishForm] = [:]
            #expect(
                FinishSheet.importing(
                    paint, surface: .builtIns, toRow: nil, floor: &floor, walls: &walls, own: &own,
                    builtIn: &binding.wrappedValue) == nil)
            #expect(
                !FinishSheet.sampling(
                    LabColor(l: 50, a: 1, b: 2), surface: .builtIns, toRow: nil, floor: &floor, walls: &walls,
                    own: &own, builtIn: &binding.wrappedValue))
            binding.wrappedValue = FinishForm(sage)
        }

        /// A page, a reading or a sample that ends after the scope changed, after Clear, or in a sheet closed and opened
        /// again changes nothing (decision 1377).
        @Test func aLateResultChangesNoOtherForm() async throws {
            let model = try await open()
            func ticket() throws -> FinishSheetState.FormTicket { try #require(model.finishSheet?.ticket(row: nil)) }
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            model.finishSheet?.builtIn?.form?.name = "Made-up Dusk"
            var late = try ticket()
            #expect(model.finishSheet?.takes(late) == true)

            try choose(.run, in: model)
            var before = try #require(model.finishSheet)
            try land(model, on: late)
            #expect(model.finishSheet == before && model.finishSheet?.takes(late) == false)

            late = try ticket()
            model.finishSheet?.builtIn?.clear()
            before = try #require(model.finishSheet)
            try land(model, on: late)
            #expect(model.finishSheet == before)
            model.finishSheet?.builtIn?.setFinish()
            before = try #require(model.finishSheet)
            try land(model, on: late)
            #expect(model.finishSheet == before)

            late = try ticket()
            model.closeFinishSheet()
            try land(model, on: late)
            #expect(model.finishSheet == nil)
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            before = try #require(model.finishSheet)
            try land(model, on: late)
            #expect(model.finishSheet == before)
        }

        /// A photo's sample sets the sampled color alone, on the form as it stands when the sample is read.
        @Test func aSampleSetsOnlyItsColor() async throws {
            let model = try await open()
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            let binding = model.builtInForm(for: try #require(model.finishSheet?.ticket(row: nil)))
            model.finishSheet?.builtIn?.form?.name = "Typed Meanwhile"
            var expected = try #require(model.finishSheet?.builtIn?.form)
            var (floor, walls): (FinishForm?, FinishForm?) = (FinishForm(sage), nil)
            var own: [String: FinishForm] = [:]
            let color = LabColor(l: 50, a: 1, b: 2)
            #expect(
                FinishSheet.sampling(
                    color, surface: .builtIns, toRow: nil, floor: &floor, walls: &walls, own: &own,
                    builtIn: &binding.wrappedValue))
            expected.sampled = color
            #expect(model.finishSheet?.builtIn?.form == expected && floor == FinishForm(sage))
        }
    }
#endif
