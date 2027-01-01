#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// The About This Room sheet (decision 2152).
    @MainActor
    struct StudioRoomAboutTests {
        private let house: House
        private let text = "A reading room for two adults and a large dog."

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openLivingRect() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            model.selectVariant("good")
            await model.waitForVariants()
            return model
        }

        @Test func aSaveIsInTheRoomItsHistoryAndTheSession() async throws {
            let model = try await openLivingRect()
            model.openRoomAbout()
            #expect(model.roomAbout?.draft == "" && model.isPresentingSheet)
            await model.saveRoomAbout(" \(text)\n")
            #expect(model.roomAbout == nil && model.notice == nil)
            #expect(model.session?.room.room.about == text)
            let store = try house.store(forRoom: "living-rect")
            #expect(try store.room().about == text)
            #expect(try store.history().last?.schemaVersion == HistoryEntry.aboutSchemaVersion)
            // Blank clears it.
            model.openRoomAbout()
            #expect(model.roomAbout?.draft == text)
            await model.saveRoomAbout("  ")
            #expect(try store.room().about == nil)
        }

        @Test func whatAnotherMacWroteIsReplacedOnlyByASecondSave() async throws {
            let model = try await openLivingRect()
            model.openRoomAbout()
            let store = try house.store(forRoom: "living-rect")
            let stored = try store.room()
            let answer = RoomAnswer.about("Written elsewhere.")
            try store.replaceRoom(
                with: try stored.answering(answer), expecting: stored,
                recording: HistoryEntry(timestamp: Date(), variant: "good", roomAnswer: answer, actor: .user))
            await model.saveRoomAbout(text)
            #expect(model.roomAbout?.error == RoomAboutText.changedElsewhere)
            #expect(try store.room().about == "Written elsewhere.")
            await model.saveRoomAbout(text)
            #expect(model.roomAbout == nil)
            #expect(try store.room().about == text)
        }

        @Test func aTextTooLongIsNotSaved() async throws {
            let model = try await openLivingRect()
            model.openRoomAbout()
            let long = String(repeating: "a", count: RoomAbout.maximumLength + 1)
            #expect(RoomAboutText.tooLong(long) == "1 character too long. The most is 1000.")
            await model.saveRoomAbout(long)
            #expect(model.roomAbout != nil)
            #expect(try house.store(forRoom: "living-rect").room().about == nil)
            model.dismissRoomAbout()
            #expect(model.roomAbout == nil)
        }
    }
#endif
