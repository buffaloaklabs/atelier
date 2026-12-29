#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Add a Closet… and Change… in the studio (decision 1440): the sheet's state, its one write path and its preview,
    /// over made-up houses in temporary folders.
    @MainActor
    struct StudioClosetSheetTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        // MARK: Setup

        private func model(room: String, variant: String = "good") async -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom(room)
            model.selectVariant(variant)
            await model.waitForVariants()
            return model
        }

        private func room(_ slug: String) throws -> Room {
            try house.store(forRoom: slug).room()
        }

        /// The sheet's form as it opens, with `edit` typed into it.
        private func form(_ model: StudioModel, _ edit: (inout ClosetForm) -> Void = { _ in }) throws -> ClosetForm {
            var form = ClosetSheet.form(for: try #require(model.closetSheet))
            edit(&form)
            return form
        }

        private func answer(_ model: StudioModel, _ edit: (inout ClosetForm) -> Void = { _ in }) throws -> RoomAnswer {
            let room = try #require(model.closetSheet?.room)
            return try #require(try form(model, edit).answer(in: room))
        }

        /// Writes `answer` to the room `slug` as another Mac would, past the model.
        private func writeElsewhere(_ answer: RoomAnswer, to slug: String) throws {
            let store = try house.store(forRoom: slug)
            let before = try store.room()
            try store.replaceRoom(
                with: try before.answering(answer), expecting: before,
                recording: HistoryEntry(
                    timestamp: Date(timeIntervalSince1970: 1_790_000_000),
                    variant: try store.manifest().activeVariant, roomAnswer: answer, actor: .user))
        }

        private func layOut<V: View>(_ view: V) {
            let host = NSHostingView(rootView: view.frame(width: 900, height: 600))
            host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
            host.layoutSubtreeIfNeeded()
            _ = host.fittingSize
        }

        // MARK: Saving

        @Test func addingAClosetWithANewDoorWritesOneAnswer() async throws {
            let model = await model(room: "living-rect")
            let store = try house.store(forRoom: "living-rect")
            let lines = try store.history().count
            model.openClosetSheet()
            #expect(model.closetSheet?.room == model.session?.room.room)
            let answer = try answer(model)
            #expect(await model.saveCloset(answer))
            #expect(model.notice == nil)
            let stored = try store.room()
            #expect(stored.closets?.map(\.id) == ["closet-1"])
            #expect(stored.openings.last?.kind == .closetDoor)
            let history = try store.history()
            #expect(history.count == lines + 1)
            #expect(history.last?.roomAnswer == answer)
            #expect(history.last?.variant == "good")
            #expect(history.last?.schemaVersion == HistoryEntry.closetSchemaVersion)
            #expect(model.closetSheet == nil)
            #expect(model.session?.room.room == stored)
        }

        @Test func changingAClosetWritesSetClosetAndMakesItAnnotated() async throws {
            let model = await model(room: "bedroom-closets")
            #expect(try room("bedroom-closets").closet("closet-1")?.origin != .annotated)
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            let answer = try answer(model) {
                $0.name = "Linen closet"
                $0.depth.text = "3′ 0″"
            }
            guard case .setCloset = answer else {
                Issue.record("not a changed closet: \(answer)")
                return
            }
            #expect(await model.saveCloset(answer))
            let closet = try #require(try room("bedroom-closets").closet("closet-1"))
            #expect(closet.name == "Linen closet" && closet.origin == .annotated)
            #expect(abs(closet.area - 1.82 * 3 * 0.3048) < 1e-6)
            #expect(model.session?.room.room.closet("closet-1") == closet)
        }

        @Test func aChangeThatStrandsAnItemWritesNothing() async throws {
            let model = await model(room: "bedroom-closets")
            let before = try room("bedroom-closets")
            model.openClosetSheet(changing: "closet-2", ofRoom: "bedroom-closets")
            let answer = try answer(model) { $0.depth.text = "0.61 m" }
            #expect(await model.saveCloset(answer) == false)
            #expect(try room("bedroom-closets") == before)
            // The layout shown has nothing in the closet; another has.
            #expect(model.notice?.message == ClosetText.strands(variant: "dresser-in-walk-in", count: 1))
            #expect(model.closetSheet != nil)
            #expect(!model.isAnswering)
        }

        @Test func aSaveOverAChangedRoomWritesNothing() async throws {
            let model = await model(room: "living-rect")
            model.openClosetSheet()
            let answer = try answer(model)
            try writeElsewhere(
                .surfaces(RoomSurfaces(floor: SurfaceFinish(kind: .wood, name: "Made-up oak", source: .lab))),
                to: "living-rect")
            let changed = try room("living-rect")
            #expect(await model.saveCloset(answer) == false)
            #expect(model.notice?.message == ClosetText.changedElsewhere)
            #expect(try room("living-rect") == changed)
            #expect(model.session?.room.room == changed)
            // The sheet goes on over the room as it now is, and Save works.
            #expect(model.closetSheet?.room == changed)
            #expect(await model.saveCloset(answer))
            #expect(model.notice == nil)
            let saved = try room("living-rect")
            #expect(saved.closets?.count == 1 && saved.surfaces == changed.surfaces)
        }

        /// The fields hold the closet as it was, so saving them again would undo the other change.
        @Test func aClosetChangedElsewhereClosesItsSheet() async throws {
            let model = await model(room: "bedroom-closets")
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            let answer = try answer(model) { $0.depth.text = "3′ 0″" }
            var renamed = try #require(try room("bedroom-closets").closet("closet-1"))
            renamed.name = "Linen closet"
            try writeElsewhere(.setCloset(renamed), to: "bedroom-closets")
            #expect(await model.saveCloset(answer) == false)
            #expect(model.notice?.message == ClosetText.changedElsewhere)
            #expect(model.closetSheet == nil)
            #expect(try room("bedroom-closets").closet("closet-1")?.name == "Linen closet")
        }

        @Test func aNewClosetSkipsAnIgnoredClosetsID() async throws {
            let store = try house.store(forRoom: "living-rect")
            var layout = try store.layout(variant: "good")
            layout.ignoredFindings = [
                IgnoredFinding(
                    identity: FindingIdentity(
                        ruleID: "doorApproachClear", key: "", itemIDs: [], openingIDs: ["closetDoor-1"],
                        featureIDs: [], closetID: "closet-1"),
                    ignoredAt: Date(timeIntervalSince1970: 1_790_000_000))
            ]
            try store.save(layout: layout, variant: "good")
            let model = await model(room: "living-rect")
            model.openClosetSheet()
            #expect(await model.saveCloset(try answer(model)))
            #expect(try room("living-rect").closets?.map(\.id) == ["closet-2"])
        }

        /// What validation says of a closet names a path and meters, so the write path says it in words of its own.
        @Test func aRefusedAnswerIsSaidInWords() async throws {
            let model = await model(room: "bedroom-closets")
            let before = try room("bedroom-closets")
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            var closet = try #require(before.closet("closet-1"))
            closet.outline = closet.outline.map { $0 + Vec2(x: -1, z: 0) }
            #expect(await model.saveCloset(.setCloset(closet)) == false)
            #expect(model.notice?.message == ClosetText.cannotBeSaved)
            #expect(try room("bedroom-closets") == before)
            #expect(model.closetSheet != nil)
        }

        /// Decision 1430 lets a stored closet lower than its door open, and the sheet is where it is corrected.
        @Test func aStoredClosetLowerThanItsDoorIsSavedOnceItsCeilingIsRaised() async throws {
            let file = try house.store(forRoom: "bedroom-closets").url.appending(path: "room.json")
            var low = try room("bedroom-closets")
            low.closets?[0].ceilingHeight = 1.9
            try ContractCoding.encoder.encode(low).write(to: file)
            let model = await model(room: "bedroom-closets")
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            let opened = try form(model)
            #expect(
                opened.problem(in: try #require(model.closetSheet?.room))
                    == "The ceiling has to be at least as high as the top of closetDoor-1 (6′ 8″).")
            #expect(await model.saveCloset(try answer(model) { $0.ceiling.text = "7′ 0″" }))
            let raised = try #require(try room("bedroom-closets").closet("closet-1"))
            #expect(abs(raised.ceilingHeight - 7 * 0.3048) < 1e-9)
            #expect(raised.outline == low.closets?[0].outline)
        }

        /// The store's own words name the file it cannot read.
        @Test func aRoomThatCannotBeReadIsSaidWithNoPath() async throws {
            let model = await model(room: "bedroom-closets")
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            let answer = try answer(model) { $0.name = "Linen closet" }
            let file = try house.store(forRoom: "bedroom-closets").url.appending(path: "room.json")
            try Data("not a room".utf8).write(to: file)
            #expect(await model.saveCloset(answer) == false)
            #expect(model.notice?.message == ClosetText.cannotReachRoom)
            #expect(model.closetSheet?.refusal == ClosetText.cannotReachRoom)
        }

        /// The sheet shows what its own save was refused for, never an older notice.
        @Test func theSheetShowsOnlyAReasonItsSaveGave() async throws {
            let model = await model(room: "bedroom-closets")
            model.openClosetSheet(changing: "closet-2", ofRoom: "bedroom-closets")
            let stranding = try answer(model) { $0.depth.text = "0.61 m" }
            model.notice = .init(message: "Something else.")
            model.isRenamingHouse = true
            #expect(!model.canEditClosets)
            #expect(await model.saveCloset(stranding) == false)
            #expect(model.closetSheet?.refusal == nil && model.notice?.message == "Something else.")
            model.isRenamingHouse = false
            #expect(await model.saveCloset(stranding) == false)
            #expect(model.closetSheet?.refusal == ClosetText.strands(variant: "dresser-in-walk-in", count: 1))
            // The next save starts with no reason.
            #expect(await model.saveCloset(try answer(model) { $0.name = "Wardrobe" }))
            #expect(model.closetSheet == nil && model.notice == nil)
        }

        @Test func anUneditedSaveWritesNothing() async throws {
            let model = await model(room: "bedroom-closets")
            let store = try house.store(forRoom: "bedroom-closets")
            let before = try store.room()
            let lines = try store.history().count
            #expect(before.closet("closet-1")?.origin != .annotated)
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            #expect(await model.saveCloset(try answer(model)))
            #expect(model.closetSheet == nil && model.notice == nil)
            #expect(try store.room() == before)
            #expect(try store.history().count == lines)
        }

        /// The sheet closed, or another in its place, while the save waits for an edit queued before it.
        @Test(arguments: [false, true])
        func aSheetGoneWhileItsSaveWaitsWritesNothing(isReplaced: Bool) async throws {
            let model = await model(room: "bedroom-closets")
            let before = try room("bedroom-closets")
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            let answer = try answer(model) { $0.name = "Linen closet" }
            // Each runs at once to where it waits, so nothing here gives up the main actor before the sheet is gone.
            let edit = Task.immediate { await model.apply(.lock(itemID: "bed-1")) }
            let save = Task.immediate { await model.saveCloset(answer) }
            #expect(model.isAnswering && model.queuedCommitCount == 1)
            model.closeClosetSheet()
            if isReplaced {
                model.closetSheet = .init(id: UUID(), slug: "bedroom-closets", room: before, closetID: "closet-2")
            }
            #expect(await save.value == false)
            _ = await edit.value
            #expect(try room("bedroom-closets") == before)
            #expect(model.closetSheet?.closetID == (isReplaced ? "closet-2" : nil))
            #expect(model.closetSheet?.refusal == nil)
        }

        /// The history's write fails, and so does putting the earlier room back: the closet is in the room all the same.
        /// With `isUnreadable` the room cannot be read again either.
        private final class FailingHistory: FileCoordinating {
            struct Refused: Error {}
            let isUnreadable: Bool
            private let roomWrites = Mutex(0)

            init(isUnreadable: Bool) {
                self.isUnreadable = isUnreadable
            }

            func coordinateWriting(at url: URL, _ body: (URL) throws -> Void) throws {
                guard url.lastPathComponent == "room.json" else { throw Refused() }
                let isFirst = roomWrites.withLock {
                    $0 += 1
                    return $0 == 1
                }
                if isFirst { return try body(url) }
                if isUnreadable { try Data("not a room".utf8).write(to: url) }
                throw Refused()
            }
        }

        @Test(arguments: [false, true])
        func aClosetSavedWithoutItsHistoryIsSaidToBeSaved(isUnreadable: Bool) async throws {
            let coordinator = FailingHistory(isUnreadable: isUnreadable)
            let model = StudioModel(house: House(url: house.url, coordinator: coordinator), playbook: nil)
            model.selectRoom("bedroom-closets")
            model.selectVariant("good")
            await model.waitForVariants()
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            let isSaved = await model.saveCloset(try answer(model) { $0.name = "Linen closet" })
            #expect(isSaved == !isUnreadable)
            let words = "The closet was saved, but its history line may be missing."
            #expect(model.notice?.message == words)
            if isUnreadable {
                #expect(model.closetSheet?.refusal == words)
            } else {
                #expect(model.closetSheet == nil)
                #expect(try room("bedroom-closets").closet("closet-1")?.name == "Linen closet")
                #expect(model.session?.room.room == (try room("bedroom-closets")))
            }
        }

        @Test func everyOpenLayoutTakesTheSavedRoom() async throws {
            let model = await model(room: "bedroom-closets", variant: "dresser-in-walk-in")
            model.selectVariant("good")
            await model.waitForVariants()
            #expect(model.sessions.count == 2)
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            #expect(await model.saveCloset(try answer(model) { $0.name = "Linen closet" }))
            let stored = try room("bedroom-closets")
            #expect(model.sessions.values.map(\.room.room) == [stored, stored])
        }

        @Test func noClosetAnswerEntersTheUndoStack() async throws {
            let model = await model(room: "bedroom-closets")
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            #expect(await model.saveCloset(try answer(model) { $0.name = "Linen closet" }))
            #expect(model.session?.canUndo == false)
            await model.undo()
            #expect(try room("bedroom-closets").closet("closet-1")?.name == "Linen closet")
        }

        // MARK: The import mode

        /// A made-up hall whose door leads into a closet with the ceiling `ceiling`.
        private func importHall(closetCeiling ceiling: Double?) async throws -> StudioModel {
            typealias Export = SyntheticMagicPlanExport
            func rectangle(_ width: Double, _ depth: Double) -> [Vec2] {
                [Vec2(x: 0, z: 0), Vec2(x: width, z: 0), Vec2(x: width, z: depth), Vec2(x: 0, z: depth)]
            }
            func door(_ uid: String, wall: Int) -> Export.ItemSpec {
                Export.ItemSpec(
                    element: .door, symbolID: "doorhinged", wallIndex: wall, u: 0.5, width: 0.8, height: 2.03, uid: uid)
            }
            let export = Export(floors: [
                .init(
                    floorType: 0, ceilingHeight: 2.5,
                    rooms: [
                        Export.RoomSpec(
                            type: "Hall", label: "Made-up Hall", origin: Vec2(x: 0, z: 0), points: rectangle(4, 3),
                            ceilingHeight: 2.5, items: [door("made-up-entry", wall: 0), door("made-up-door", wall: 1)],
                            uid: "made-up-hall"),
                        Export.RoomSpec(
                            type: "Closet", origin: Vec2(x: 4.12, z: 0), points: rectangle(1.5, 3),
                            ceilingHeight: ceiling, uid: "made-up-closet"),
                    ])
            ])
            let folder = try temporaryDirectory().appending(path: "export")
            try export.write(to: folder)
            let model = await model(room: "living-rect")
            await model.importFile(at: folder)
            return model
        }

        private func index(of name: String, in model: StudioModel) throws -> Int {
            try #require(model.importReview?.record.rooms.firstIndex { $0.name == name })
        }

        @Test func aChangedCeilingSettlesItsToMeasureRow() async throws {
            let model = try await importHall(closetCeiling: nil)
            await model.addFoundRoom(
                try index(of: "Made-up Hall", in: model), name: "Upper Hall", ceilingHeight: 2.5, roomType: .other)
            let value = UnconfirmedValue.closetCeiling(closetID: "closet-1")
            #expect(model.annotation?.unconfirmed.contains(value) == true)
            // A new name alone settles nothing.
            model.openClosetSheet(changing: "closet-1", ofRoom: "upper-hall")
            #expect(await model.saveCloset(try answer(model) { $0.name = "Coats" }))
            #expect(model.annotation?.unconfirmed.contains(value) == true)
            model.openClosetSheet(changing: "closet-1", ofRoom: "upper-hall")
            #expect(await model.saveCloset(try answer(model) { $0.ceiling.text = "7′ 6″" }))
            #expect(model.annotation?.unconfirmed.contains(value) == false)
            #expect(model.importLibrary.pending(forRoom: "upper-hall").unconfirmed.contains(value) == false)
            #expect(model.annotation?.room == (try room("upper-hall")))
            #expect(model.annotation?.room.closet("closet-1")?.name == "Coats")
        }

        @Test func theSheetOpensOverTheChecklistsRoomInTheImportMode() async throws {
            let model = await model(room: "living-rect")
            model.annotateRoom("bedroom-closets", row: "closet-closet-2")
            #expect(model.canEditClosets)
            model.openClosetSheet(changing: "closet-2", ofRoom: "bedroom-closets")
            #expect(model.closetSheet?.slug == "bedroom-closets")
            #expect(model.closetSheet?.room == model.annotation?.room)
            #expect(await model.saveCloset(try answer(model) { $0.name = "Wardrobe" }))
            #expect(model.annotation?.room.closet("closet-2")?.name == "Wardrobe")
            #expect(model.annotation?.selectedRow == "closet-closet-2")
            #expect(try room("living-rect").closets == nil)
            // Leaving the import mode takes the sheet with it.
            model.openClosetSheet(changing: "closet-2", ofRoom: "bedroom-closets")
            #expect(model.closetSheet != nil)
            model.endImport()
            #expect(model.closetSheet == nil)
        }

        /// The checklist's Closet ceiling row and an attach say a low ceiling as the sheet does, with no path and no
        /// meters (decision 1430).
        @Test func theChecklistRefusesALowCeilingInWords() async throws {
            let model = await model(room: "living-rect")
            model.annotateRoom("bedroom-closets", row: "closet-closet-1")
            let before = try room("bedroom-closets")
            var closet = try #require(before.closet("closet-1"))
            for (height, words) in [
                (
                    1.9,
                    "The ceiling has to be at least as high as the top of closetDoor-1 (6′ 8″). If the door's height is "
                        + "wrong, correct that instead."
                ), (11, "The ceiling can't be higher than 32′ 9½″."),
            ] {
                closet.ceilingHeight = height
                await model.answer(.setCloset(closet))
                #expect(model.notice?.message == words)
            }
            closet.ceilingHeight = 2.44
            closet.outline = closet.outline.map { $0 + Vec2(x: -1, z: 0) }
            await model.answer(.setCloset(closet))
            #expect(model.notice?.message == ClosetText.cannotBeSaved)
            #expect(try room("bedroom-closets") == before)
        }

        @Test func anAttachRefusesALowCeilingInWords() async throws {
            let model = try await importHall(closetCeiling: 2.3)
            let record = try #require(model.importReview?.record.id)
            await model.addFoundRoom(
                try index(of: "Made-up Hall", in: model), name: "Upper Hall", ceilingHeight: 2.5, roomType: .other,
                closets: [])
            model.openImport(record)
            let closet = try index(of: "Closet", in: model)
            await model.addFoundRoom(closet, name: "Coats", ceilingHeight: 2.3, roomType: .other)
            // The hall's side of the door is measured taller than the closet.
            let hall = try room("upper-hall")
            for opening in hall.openings {
                try writeElsewhere(
                    .measurement(openingID: opening.id, sillHeight: nil, height: 2.4384), to: "upper-hall")
            }
            model.endImport()
            await model.waitForVariants()
            await model.requestClosetAttach("coats")
            let request = try #require(model.closetAttachRequest)
            await model.attachRoomAsCloset(
                request, to: try #require(request.candidates.first), removingRoom: false)
            let message = try #require(model.notice?.message)
            #expect(message.hasPrefix("Coats was not attached: The ceiling has to be at least as high as the top of "))
            #expect(message.hasSuffix("(8′ 0″). If the door's height is wrong, correct that instead."))
            #expect(!message.contains("/") && !message.contains(" m"))
            #expect(try room("upper-hall").closets == nil)
            // The found room's own Attach as a Closet to… says the same.
            model.openImport(record)
            await model.attachFoundRoom(closet, toRoom: "upper-hall")
            #expect(
                model.notice?.message.hasSuffix("(8′ 0″). If the door's height is wrong, correct that instead.") == true
            )
        }

        /// A found room is no house room yet, so nothing can be written to it.
        @Test func noSheetOpensOverAFoundRoom() async throws {
            let model = try await importHall(closetCeiling: 2.4)
            #expect(model.importReview != nil && !model.canEditClosets)
            model.openClosetSheet()
            #expect(model.closetSheet == nil)
        }

        /// The whole way round for a closet refused for its ceiling (decisions 1323 and 1430).
        @Test func aFoundClosetRefusedForItsCeilingIsAttachedOnceCorrected() async throws {
            let model = try await importHall(closetCeiling: 1.8)
            let record = try #require(model.importReview?.record.id)
            let hall = try index(of: "Made-up Hall", in: model)
            let closet = try index(of: "Closet", in: model)
            #expect(model.checkedClosets(forFound: hall).isEmpty)
            await model.addFoundRoom(hall, name: "Upper Hall", ceilingHeight: 2.5, roomType: .other)
            #expect(try room("upper-hall").closets == nil)
            model.openImport(record)
            #expect(model.attachTargets(forFound: closet).isEmpty)
            // The importer gives the closet's room the door too, so it is no room to add until its ceiling is corrected.
            await model.addFoundRoom(closet, name: "Coats", ceilingHeight: 1.8, roomType: .other)
            #expect(model.notice?.message.hasPrefix("Fix the room's problems first") == true)
            await model.fixFoundRoom(closet, with: .ceilingHeight(2.3))
            #expect(model.notice == nil)
            // Its hall is a house room by now, so it is added as a room and attached from the sidebar.
            await model.addFoundRoom(closet, name: "Coats", ceilingHeight: 2.3, roomType: .other)
            #expect(model.notice == nil)
            #expect(try room("coats").ceilingHeight == 2.3)
            model.endImport()
            await model.waitForVariants()
            await model.requestClosetAttach("coats")
            let request = try #require(model.closetAttachRequest)
            let candidate = try #require(request.candidates.first)
            #expect(candidate.parentSlug == "upper-hall")
            await model.attachRoomAsCloset(request, to: candidate, removingRoom: false)
            #expect(model.notice == nil)
            let closets = try #require(try room("upper-hall").closets)
            #expect(closets.map(\.ceilingHeight) == [2.3])
            #expect(closets.first?.name == "Coats")
        }

        // MARK: Opening and closing

        @Test func addStartsBehindAClosetDoorThatLeadsNowhere() async throws {
            try writeElsewhere(.removeCloset(closetID: "closet-1"), to: "bedroom-closets")
            let model = await model(room: "bedroom-closets")
            model.openClosetSheet()
            #expect(model.closetSheet?.openingID == "closetDoor-1")
            #expect(try form(model).door == .existing(openingID: "closetDoor-1"))
            model.closeClosetSheet()
            model.openClosetSheet(onWall: "wall-1")
            #expect(model.closetSheet?.openingID == nil && model.closetSheet?.wallID == "wall-1")
            model.closeClosetSheet()
            model.openClosetSheet(changing: "closet-9", ofRoom: "bedroom-closets")
            #expect(model.closetSheet == nil)
        }

        /// Change… names its closet's room, so one pressed as the window went on to another room never opens over that
        /// room's closet of the same ID (decision 1456).
        @Test func changeForARoomNoLongerOpenOpensNothing() async throws {
            let living = try room("living-rect")
            let form = ClosetForm.adding(to: living, behind: nil, onWall: "wall-2")
            try writeElsewhere(try #require(form.answer(in: living)), to: "living-rect")
            #expect(try room("living-rect").closet("closet-1") != nil)
            let model = await model(room: "bedroom-closets")
            model.selectRoom("living-rect")
            model.selectVariant("good")
            await model.waitForVariants()
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            #expect(model.closetSheet == nil)
            model.openClosetSheet(changing: "closet-1", ofRoom: "living-rect")
            #expect(model.closetSheet?.slug == "living-rect")
            model.closeClosetSheet()
            model.selectRoom("bedroom-closets")
            await model.waitForVariants()
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            #expect(model.closetSheet?.slug == "bedroom-closets")
        }

        /// A queued change of the room's type would leave the sheet over a room that is no longer the stored one.
        @Test func noSheetOpensWhileAnEditIsQueued() async throws {
            let model = await model(room: "bedroom-closets")
            // The edit runs at once to where it waits for its commit.
            let edit = Task.immediate { await model.apply(.lock(itemID: "bed-1")) }
            #expect(model.queuedCommitCount == 1)
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            #expect(model.closetSheet == nil)
            #expect(model.notice?.message == ClosetText.editBeingSaved)
            _ = await edit.value
            await model.waitForQueuedCommits()
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            #expect(model.closetSheet?.closetID == "closet-1")
        }

        /// `--closet-sheet` (decision 1441).
        @Test func aLaunchOpensTheSheetOrSaysItCannot() async throws {
            let model = await model(room: "bedroom-closets")
            func open(_ launch: ClosetSheetLaunch) -> StudioModel.ClosetSheetState? {
                model.notice = nil
                model.closeClosetSheet()
                model.openClosetSheet(for: launch)
                return model.closetSheet
            }
            #expect(open(ClosetSheetLaunch(.change("closet-2")))?.closetID == "closet-2")
            #expect(open(ClosetSheetLaunch(.add, target: "wall-1"))?.wallID == "wall-1")
            #expect(open(ClosetSheetLaunch(.add, target: "closetDoor-1"))?.openingID == "closetDoor-1")
            #expect(open(ClosetSheetLaunch(.add)) != nil && model.notice == nil)
            for missing in [ClosetSheetLaunch(.change("closet-9")), ClosetSheetLaunch(.add, target: "wall-9")] {
                #expect(open(missing) == nil && model.notice != nil)
            }
        }

        /// The sheet's own reason for staying shut is not written over.
        @Test func aLaunchKeepsTheReasonTheSheetGave() async throws {
            let model = await model(room: "bedroom-closets")
            let edit = Task.immediate { await model.apply(.lock(itemID: "bed-1")) }
            #expect(model.queuedCommitCount == 1)
            model.openClosetSheet(for: ClosetSheetLaunch(.change("closet-1")))
            #expect(model.closetSheet == nil)
            #expect(model.notice?.message == ClosetText.editBeingSaved)
            _ = await edit.value
        }

        @Test func anOpenSheetHoldsTheOtherSheetsOff() async throws {
            let model = await model(room: "bedroom-closets")
            #expect(model.canRenameHouse && model.canRepair && model.canChooseLayout && model.canImport)
            #expect(model.canOpenNewPiece && model.sheetBlock(besides: nil) == nil)
            model.openClosetSheet()
            let sheet = try #require(model.closetSheet)
            #expect(model.isPresentingSheet)
            #expect(!model.canRenameHouse && !model.canRepair && !model.canImprove && !model.canChooseLayout)
            #expect(!model.canImport && !model.canOpenNewPiece && model.sheetBlock(besides: nil) != nil)
            model.selectAdjacentVariant(1)
            #expect(model.activeVariant == "good")
            // A second Add or Change… leaves the open one alone.
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            #expect(model.closetSheet == sheet)
            model.closeClosetSheet()
            #expect(model.canRenameHouse && model.canRepair)
            // Another room takes the sheet with it.
            model.openClosetSheet()
            model.selectRoom("living-rect")
            #expect(model.closetSheet == nil)
        }

        @Test func aClosedSheetSavesNothing() async throws {
            let model = await model(room: "living-rect")
            model.openClosetSheet()
            let answer = try answer(model)
            model.closeClosetSheet()
            #expect(await model.saveCloset(answer) == false)
            #expect(try room("living-rect").closets == nil)
        }

        // MARK: The preview

        @Test func thePreviewFollowsTheSheet() async throws {
            let model = await model(room: "living-rect")
            model.openClosetSheet(onWall: "wall-2")
            #expect(model.closetSheet?.preview == nil && model.closetSheet?.previewDoor == nil)
            var form = try form(model)
            model.previewCloset(form)
            let room = try #require(model.closetSheet?.room)
            #expect(model.closetSheet?.preview == form.closet(in: room))
            #expect(model.closetSheet?.preview?.outline.count == 4)
            let door = try #require(model.closetSheet?.previewDoor)
            #expect(door.wallID == "wall-2")
            let ends = ClosetPreview.ends(of: door, in: room)
            #expect(ends.count == 2 && abs(ends[0].distance(to: ends[1]) - door.width) < 1e-9)
            // A field that is no length draws nothing.
            form.depth.text = "two feet"
            model.previewCloset(form)
            #expect(model.closetSheet?.preview == nil && model.closetSheet?.previewDoor != nil)
            model.closeClosetSheet()
            #expect(model.closetSheet?.preview == nil && model.closetSheet?.previewDoor == nil)
            model.previewCloset(form)
            #expect(model.closetSheet == nil)
        }

        /// The sheet covers the middle of the plan, so it has a plan of its own, which holds the whole closet and moves
        /// nothing when the canvas's preview does (decision 1548).
        @Test func theSheetsOwnPlanHoldsTheCloset() async throws {
            let model = await model(room: "living-rect")
            model.openClosetSheet(onWall: "wall-4")
            model.previewCloset(try form(model))
            let state = try #require(model.closetSheet)
            let closet = try #require(state.preview)
            let scene = ClosetSheetPlan.scene(of: state.room)
            let region = try #require(ClosetSheetPlan.region(of: scene, room: state.room, closet: closet))
            let size = CGSize(width: 280, height: 320)
            // The plan is drawn over the region its overlay is placed by.
            #expect(
                PlanPainter(scene: scene, detail: .thumbnail, theme: .light, drag: nil, fitted: region).region == region
            )
            let mapping = PlanMapping(scene: scene, size: size, region: region)
            for corner in state.room.outline + closet.outline {
                let point = try #require(mapping.viewPoint(corner))
                #expect(CGRect(origin: .zero, size: size).contains(point), "\(corner)")
            }
            let without = try #require(ClosetSheetPlan.region(of: scene, room: state.room, closet: nil))
            #expect(without != region && without.union(region) == region)
        }

        // MARK: The fields

        @Test func anotherDoorKeepsWhatWasTyped() throws {
            var room = try fixtureCatalog.room("bedroom-closets").validated()
            room.closets = nil
            var form = ClosetForm.adding(to: room, behind: "closetDoor-1", onWall: nil)
            form.name = "Linen closet"
            form.depth.text = "3′ 0″"
            let behind = ClosetSheet.form(form, behind: "closetDoor-2", in: room)
            #expect(behind.door == .existing(openingID: "closetDoor-2"))
            #expect(behind.name == "Linen closet" && behind.depth.text == "3′ 0″")
            #expect(abs(behind.width.original - (0.76 + 0.3048)) < 1e-9)
            // On another wall the new door is centered, as wide as it was typed.
            var new = ClosetSheet.form(behind, behind: nil, in: room)
            guard case .new(let first, let offset, var width) = new.door else {
                Issue.record("not a new door")
                return
            }
            width.text = "3′ 0″"
            new.door = .new(wallID: first, offset: offset, width: width)
            let moved = ClosetSheet.form(new, onWall: "wall-1", in: room)
            #expect(
                moved.door
                    == .new(wallID: "wall-1", offset: LengthEntry((3.96 - 3 * 0.3048) / 2), width: width))
            #expect(ClosetSheet.form(form, onWall: "wall-1", in: room) == form)
        }

        // MARK: Views

        @Test func theSheetAndItsPreviewCompile() async throws {
            let model = await model(room: "bedroom-closets")
            layOut(StudioWindow(model: model))
            for closetID in [nil, "closet-1", "closet-2"] {
                if let closetID {
                    model.openClosetSheet(changing: closetID, ofRoom: "bedroom-closets")
                } else {
                    model.openClosetSheet()
                }
                layOut(ClosetSheet(model: model, state: try #require(model.closetSheet)))
                model.previewCloset(try form(model))
                layOut(StudioWindow(model: model))
                model.closeClosetSheet()
            }
            let session = try #require(model.session)
            layOut(ClosetsList(room: session.room.room, layout: session.layout) { _ in })
            model.annotateRoom("bedroom-closets", row: "closetDoor-1")
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            model.previewCloset(try form(model))
            layOut(StudioWindow(model: model))
        }

        // MARK: Removing (decision 2066)

        @Test func theSheetRemovesAnEmptyCloset() async throws {
            let model = await model(room: "bedroom-closets")
            model.openClosetSheet(changing: "closet-1", ofRoom: "bedroom-closets")
            #expect(model.closetSheet?.held == nil)
            #expect(await model.saveCloset(.removeCloset(closetID: "closet-1")))
            #expect(model.closetSheet == nil)
            #expect(try room("bedroom-closets").closet("closet-1") == nil)
            #expect(model.session?.room.room.closet("closet-1") == nil)
        }

        @Test func aClosetHoldingAnItemStays() async throws {
            let model = await model(room: "bedroom-closets")
            let before = try room("bedroom-closets")
            model.openClosetSheet(changing: "closet-2", ofRoom: "bedroom-closets")
            #expect(model.closetSheet?.held == ClosetHoldings(count: 1, layouts: ["dresser-in-walk-in"]))
            #expect(await model.saveCloset(.removeCloset(closetID: "closet-2")) == false)
            #expect(try room("bedroom-closets") == before && model.closetSheet != nil)
        }
    }
#endif
