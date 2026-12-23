#if os(macOS)
    import AtelierCore
    import Foundation
    import SwiftUI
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

        private func openScope(_ model: StudioModel) throws -> FeatureFinishScope {
            let room = try #require(model.session?.room.room)
            return try #require(model.finishSheet?.scope(in: room))
        }

        @Test func savingAScopeWritesOneAnswerAndOneHistoryLine() async throws {
            let model = try await open()
            let store = try house.store(forRoom: "dining-cabinets")
            let lines = try store.history().count
            let top = try store.room().fixedFeature("baseCabinet-1")?.counterFinish
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            let scope = try openScope(model)
            #expect(scope.reach == .kindInRun && scope.featureIDs.count == 4)
            #expect(model.highlightedFeatures.map(\.id) == scope.featureIDs)
            await model.saveBuiltInFinish(sage, scope: scope)
            #expect(model.finishSheet == nil && model.notice == nil && model.highlightedFeatures.isEmpty)
            let stored = try store.room()
            #expect(scope.featureIDs.allSatisfy { stored.fixedFeature($0)?.bodyFinish == sage })
            #expect(stored.fixedFeature("baseCabinet-1")?.counterFinish == top)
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
            model.finishSheet?.reach = .run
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
                model.notice?.message
                    == "Updated from another Mac. The base cabinet baseCabinet-4 is no longer in this room, so the "
                    + "finish was not saved.")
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
            #expect(model.notice?.message == StudioModel.finishesChangedElsewhere)
            #expect(try house.store(forRoom: "dining-cabinets").room() == theirs)

            model.notice = nil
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
                FinishSheet(model: model, state: state, room: room, start: nil).offersImage
            }
            model.openBuiltInFinishSheet(row: try row("baseCabinet", in: model))
            let state = try #require(model.finishSheet)
            #expect(!offersImage(state))
            #expect(offersImage(FinishSheetState(target: .room, surface: .walls)))
            #expect(offersImage(FinishSheetState(target: .room, surface: .floor)))
        }

        /// The form starts from the scope's one finish, never from one of several, and keeps what was entered.
        @Test func theFormStartsFromTheOneFinish() async throws {
            let model = try await open()
            let room = try #require(model.session?.room.room)
            let navy = try #require(room.fixedFeature("baseCabinet-1")?.bodyFinish)
            var state = FinishSheetState(target: .room, surface: .builtIns(featureID: "baseCabinet-1"), reach: .run)
            #expect(FinishSheet.builtInForm(nil, over: state, in: room) == nil)
            state.reach = .kindInRun
            #expect(FinishSheet.builtInForm(nil, over: state, in: room) == FinishForm(navy))
            state.reach = .run
            #expect(FinishSheet.builtInForm(FinishForm(sage), over: state, in: room) == FinishForm(sage))
        }

        @Test func theBuiltInsGroupIsHiddenWithoutRows() async throws {
            let height = { (model: StudioModel) throws -> CGFloat in
                let room = try #require(model.session?.room.room)
                return NSHostingView(rootView: BuiltInRows(model: model, room: room).frame(width: 296)).fittingSize
                    .height
            }
            let living = try await open("living-rect")
            let livingRoom = try #require(living.session?.room.room)
            #expect(BuiltInFinishes.rows(in: livingRoom).isEmpty)
            #expect(try height(living) == 0)
            let dining = try await open()
            #expect(try height(dining) > 100)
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
        }
    }
#endif
