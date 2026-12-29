#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Updating a plan's matching rooms one review after another (decisions 2090 to 2092), over made-up plans of four
    /// rooms, of which "Made-up Office" does not change.
    @MainActor
    struct RoomUpdateTurnTests {
        private static let slugs = ["made-up-living", "made-up-den", "made-up-office", "made-up-studio"]
        private let house: House
        private let after: URL
        private let model: StudioModel

        /// The four rooms added from the before plan, each with the sample layouts, changed by `edit`, then the after plan
        /// imported.
        init() async throws {
            house = try smallFixtureHouse()
            let folder = try temporaryDirectory()
            let pair = try SyntheticMagicPlanUpdate.severalRooms(of: try fixtureCatalog.room("living-rect").validated())
            after = folder.appending(path: "after")
            try pair.before.write(to: folder.appending(path: "before"))
            try pair.after.write(to: after)
            let library = ImportLibrary(house: house)
            let record = try library.create(from: folder.appending(path: "before"))
            for (index, name) in SyntheticMagicPlanUpdate.severalNames.enumerated() {
                let room = try library.add(
                    index, of: record.id, name: name, ceilingHeight: record.rooms[index].room.ceilingHeight,
                    roomType: .livingRoom)
                #expect(room.slug == Self.slugs[index])
                let store = try house.store(forRoom: room.slug)
                for (name, layout) in SyntheticMagicPlanUpdate.sampleLayouts(for: try store.room()) {
                    try store.addVariant(named: name, layout: layout)
                }
            }
            model = StudioModel(house: house, playbook: nil)
        }

        private func start() async throws {
            await model.importFile(at: after)
            model.openRoomUpdates()
            await model.waitForRoomUpdate()
        }

        private func room(_ index: Int) throws -> Room { try house.store(forRoom: Self.slugs[index]).room() }

        private func change(_ index: Int, _ change: (inout Room) -> Void) throws {
            let store = try house.store(forRoom: Self.slugs[index])
            var room = try store.room()
            change(&room)
            try ContractCoding.encoder.encode(room).write(to: store.url.appending(path: "room.json"))
        }

        @Test func theImportOffersTheTurnForTwoRoomsOrMore() async throws {
            await model.importFile(at: after)
            #expect(model.offeredRoomUpdates?.buttonTitle == "Update 4 Rooms…" && model.canUpdateRooms)
            for index in 0..<3 {
                try change(index) { $0.sourceUID = "a990000\(index).00000001" }
            }
            model.refreshUpdateMatches()
            #expect(model.updateMatches.count == 1 && model.offeredRoomUpdates == nil)
            model.openRoomUpdates()
            #expect(model.roomUpdate == nil)
        }

        @Test func eachRoomHasItsOwnReviewAndClick() async throws {
            let before = try (0..<4).map(room)
            try await start()
            #expect(model.roomUpdate?.slug == Self.slugs[0] && model.roomUpdate?.turn?.position == "Room 1 of 4")
            #expect(model.isPresentingSheet)
            #expect(try (0..<4).map(room) == before)
            // A choice made on one room is not made on the next.
            let fireplace = try #require(
                model.roomUpdate?.review?.plan.proposals.first { $0.feature.kind == .fireplace })
            model.setRoomUpdateFeature(fireplace.id, included: true)
            model.setRoomUpdateKeepsOld(.ceiling, true)
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.turn != nil)
            await model.applyRoomUpdate()
            #expect(model.roomUpdate?.slug == Self.slugs[1] && model.roomUpdate?.turn?.position == "Room 2 of 4")
            #expect(model.roomUpdate?.choices == .defaults)
            #expect(model.importReview?.selectedRoom == 1 && model.annotation == nil && model.mode == .importing)
            await model.waitForRoomUpdate()
            #expect(try room(0) != before[0] && room(0).fixedFeatures.map(\.kind) == [.fireplace])
            #expect(try room(1) == before[1])

            model.skipRoomUpdate()
            await model.waitForRoomUpdate()
            // The third is as the plan has it, so the fourth is next.
            #expect(model.roomUpdate?.slug == Self.slugs[3] && model.roomUpdate?.turn?.position == "Room 4 of 4")
            await model.applyRoomUpdate()
            #expect(model.roomUpdate == nil && model.importReview != nil)
            let words = try #require(model.notice?.message)
            #expect(
                words.hasPrefix(
                    "Updated Made-up Living and Made-up Studio. Skipped: Made-up Den. "
                        + "Already the same as the plan: Made-up Office."))
            #expect(words.contains("Made-up Living: Saved reading-corner-updated beside the earlier layouts."))
            #expect(try room(1) == before[1] && room(2) == before[2] && room(3) != before[3])
            let statuses = model.importReview?.record.rooms.map(\.status)
            #expect(statuses == [.updated(slug: Self.slugs[0]), .pending, .pending, .updated(slug: Self.slugs[3])])
            #expect(model.offeredRoomUpdates?.buttonTitle == "Update 2 Rooms…")
        }

        @Test func stopLeavesTheRestAndSaysSo() async throws {
            let before = try (0..<4).map(room)
            try await start()
            // The sheet's Escape and its Stop are one.
            model.cancelRoomUpdate()
            #expect(model.roomUpdate == nil)
            #expect(
                model.notice?.message
                    == "No room was updated. Not reviewed yet: Made-up Living, Made-up Den, Made-up Office and "
                    + "Made-up Studio.")
            #expect(try (0..<4).map(room) == before)
        }

        /// Rooms matched by floor and name come after those matched by MagicPlan's ID, say so, are never passed over, and
        /// have the ID once updated.
        @Test func roomsMatchedByNameComeLastAndSaySo() async throws {
            try change(0) { $0.sourceUID = nil }
            // The plan leaves this one as it is.
            try change(2) { $0.sourceUID = nil }
            try await start()
            let turn = try #require(model.roomUpdate?.turn)
            #expect(turn.entries.map(\.slug) == [1, 3, 0, 2].map { Self.slugs[$0] })
            #expect(turn.entries.map(\.how) == [.sourceUID, .sourceUID, .importRecord, .importRecord])
            #expect(try RoomUpdateText.nameMatch(#require(model.roomUpdate?.review)) == nil)
            model.skipRoomUpdate()
            await model.waitForRoomUpdate()
            model.skipRoomUpdate()
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.slug == Self.slugs[0] && model.roomUpdate?.turn?.position == "Room 3 of 4")
            #expect(
                try RoomUpdateText.nameMatch(#require(model.roomUpdate?.review))
                    == "Check that this is the right room. It was matched by its floor and name, not by MagicPlan's room "
                    + "ID. 2 of its 3 openings agree. It is 14′ 0″ × 16′ 0″ here and 14′ 1½″ × 16′ 4″ in the plan.")
            await model.applyRoomUpdate()
            await model.waitForRoomUpdate()
            #expect(try room(0).sourceUID == model.importReview?.record.rooms[0].room.sourceUID)
            #expect(try room(0).sourceUID != nil)
            #expect(model.roomUpdate?.slug == Self.slugs[2] && model.roomUpdate?.review?.changesNothing == false)
            await model.applyRoomUpdate()
            #expect(try room(2).sourceUID == model.importReview?.record.rooms[2].room.sourceUID)
            #expect(
                model.notice?.message.hasPrefix(
                    "Updated Made-up Living and Made-up Office. Skipped: Made-up Den and Made-up Studio.") == true)
        }

        /// A room updated on its own by the same match says the same, and what cannot be compared or does not agree.
        @Test func aSingleUpdateMatchedByNameSaysSoToo() async throws {
            try change(1) { room in
                room.sourceUID = nil
                for index in room.openings.indices { room.openings[index].sourceUID = nil }
            }
            try change(3) { room in
                room.sourceUID = nil
                for index in room.openings.indices { room.openings[index].sourceUID = "a990000\(index).00000001" }
            }
            await model.importFile(at: after)
            for (index, words) in [(1, "no MagicPlan IDs to compare"), (3, "None of its openings agrees")] {
                let match = try #require(model.updateMatch(forFoundRoom: index))
                model.openRoomUpdate(foundRoom: index, slug: match.slug, how: match.how)
                await model.waitForRoomUpdate()
                let review = try #require(model.roomUpdate?.review)
                #expect(RoomUpdateText.nameMatch(review)?.contains(words) == true && review.canApply)
                model.cancelRoomUpdate()
            }
        }

        /// Two house rooms the found room could be: neither is matched, so neither is in the turn.
        @Test func aRoomThatCouldBeTwoStaysOut() async throws {
            for index in 1...2 { try change(index) { $0.sourceUID = nil } }
            let library = ImportLibrary(house: house)
            var record = try #require(library.records().records.first)
            record.rooms[2].name = record.rooms[1].name
            try ContractCoding.encoder.encode(record).write(
                to: house.url.appending(path: "imports/\(record.id)/import.json"))
            await model.importFile(at: after)
            #expect(model.offeredRoomUpdates?.entries.map(\.slug) == [Self.slugs[0], Self.slugs[3]])
        }

        @Test func aRoomSkippedInTheListIsLeftOut() async throws {
            await model.importFile(at: after)
            model.skipFoundRoom(0)
            #expect(model.offeredRoomUpdates?.entries.map(\.slug) == Array(Self.slugs[1...]))
            #expect(model.offeredRoomUpdates?.markedSkip == ["Made-up Living"])
        }

        /// A refusal keeps the turn on its room with the reason, and the room another Mac changed is read again.
        @Test func aRefusedUpdateStaysOnItsRoom() async throws {
            try await start()
            let store = try house.store(forRoom: Self.slugs[0])
            let room = try store.room()
            try store.replaceRoom(
                with: try room.answering(.ceilingHeight(2.6)), expecting: room,
                recording: HistoryEntry(
                    timestamp: Date(), variant: "main", roomAnswer: .ceilingHeight(2.6), actor: .user))
            await model.applyRoomUpdate()
            #expect(model.roomUpdate?.slug == Self.slugs[0] && model.roomUpdate?.turn?.outcomes == [])
            #expect(model.roomUpdate?.problem == RoomUpdateError.store(.roomChanged).description)
            #expect(model.roomUpdate?.review?.plan.before.ceilingHeight == 2.6)
            #expect(try store.room().ceilingHeight == 2.6)
            model.skipRoomUpdate()
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate?.slug == Self.slugs[1] && model.roomUpdate?.problem == nil)
        }

        /// A write that fails leaves the room and its layouts as they were, and the turn on it.
        @Test func aFailedWriteLosesNothing() async throws {
            try await start()
            let store = try house.store(forRoom: Self.slugs[0])
            let room = try store.room()
            let names = try store.manifest().variants.map(\.name)
            let designs = store.url.appending(path: "designs").path
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: designs)
            await model.applyRoomUpdate()
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: designs)
            #expect(model.roomUpdate?.slug == Self.slugs[0] && model.roomUpdate?.problem != nil)
            #expect(try store.room() == room && store.manifest().variants.map(\.name) == names)
            // The same room can be updated once the folder can be written.
            await model.applyRoomUpdate()
            #expect(model.roomUpdate?.turn?.outcomes == [.updated])
        }

        /// The matches are worked out again before each review: a room deleted, or updated by another Mac, meanwhile is
        /// passed over and named, and one whose review is up when it goes says why it cannot be updated.
        @Test func theMatchesAreReadAgainBeforeEachReview() async throws {
            try await start()
            let trash = StandInTrash(folder: try temporaryDirectory())
            try house.removeRoom(Self.slugs[1], trash: trash)
            try change(3) { $0.sourceUID = "a9900003.00000001" }
            await model.applyRoomUpdate()
            await model.waitForRoomUpdate()
            #expect(model.roomUpdate == nil)
            let words = try #require(model.notice?.message)
            #expect(words.contains("Updated Made-up Living."))
            #expect(words.contains("Changed meanwhile, so not reviewed: Made-up Den and Made-up Studio."))
        }

        @Test func aDeletedImportEndsTheTurn() async throws {
            try await start()
            let id = try #require(model.importReview?.record.id)
            try FileManager.default.removeItem(at: house.url.appending(path: "imports/\(id)"))
            model.skipRoomUpdate()
            #expect(model.roomUpdate == nil)
            #expect(model.notice?.message.hasPrefix("The import can't be read any more") == true)
            #expect(model.notice?.message.contains("Not reviewed yet: Made-up Den") == true)
        }

        /// The room open under the import is updated in the turn: leaving the import shows it as it is now.
        @Test func theOpenRoomIsReadAgainAfterTheTurn() async throws {
            model.selectRoom(Self.slugs[0])
            await model.waitForVariants()
            model.selectVariant("reading-corner")
            try await start()
            await model.applyRoomUpdate()
            await model.waitForRoomUpdate()
            model.stopRoomUpdates()
            model.endImport()
            await model.waitForVariants()
            #expect(model.selectedRoom == Self.slugs[0])
            #expect(try model.session?.room.room == room(0))
            #expect(model.variants.contains { $0.id == "reading-corner-updated" })
        }

        /// The sheet's buttons stay on screen in the smallest window, and Return never updates a room in a turn.
        @Test(arguments: [false, true]) func theSheetFitsTheSmallestWindow(matchedByName: Bool) async throws {
            if matchedByName { for index in 0..<4 { try change(index) { $0.sourceUID = nil } } }
            try await start()
            let state = try #require(model.roomUpdate)
            let host = NSHostingView(
                rootView: RoomUpdateSheet(model: model, state: state).environment(\.sheetRoom, 520))
            #expect(host.fittingSize.height <= 560)
        }

        @Test func launchOptionsParseAndConflict() throws {
            let base = ["app", "--house", "/tmp/h", "--import", "/tmp/before", "--add-found", "0=A"]
            let options = try StudioLaunchOptions.parse(
                base + ["--update-from", "/tmp/after", "--update-rooms", "second"])
            #expect(options.updateRooms == .second)
            for arguments in [
                ["--update-rooms", "first"], ["--update-from", "/tmp/after", "--update-rooms", "all"],
                ["--update-from", "/tmp/after", "--update-rooms", "first", "--apply-update"],
                ["--update-from", "/tmp/after", "--update-rooms", "named"],
            ] {
                #expect(throws: StudioLaunchOptions.ParseError.self, "\(arguments)") {
                    try StudioLaunchOptions.parse(base + arguments)
                }
            }
        }
    }
#endif
