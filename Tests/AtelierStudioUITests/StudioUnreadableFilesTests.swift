#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A house file that cannot be read is said in plain words, the error's own kept as the detail (decision 1853).
    @MainActor
    struct StudioUnreadableFilesTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        /// A room file that does not decode is said in words, with no Swift type in them.
        @Test func anUnreadableRoomIsSaidInPlainWords() async throws {
            let file = try house.store(forRoom: "living-rect").url.appending(path: "room.json")
            try Data(#"{"schemaVersion": 1, "id": 7}"#.utf8).write(to: file)
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            let notice = try #require(model.notice)
            #expect(notice.message.contains("room.json"))
            #expect(!notice.message.contains("DecodingError") && !notice.message.contains("codingPath"))
            #expect(!notice.message.contains("keyNotFound") && !notice.message.contains("Mismatch"))
            #expect(notice.message.contains("could not be read") && notice.message.contains("backup"))
            // The error's own words stay reachable, as the tooltip.
            #expect(notice.detail?.contains("room.json") == true && notice.detail != notice.message)
            let entry = try #require(model.rooms.first { $0.id == "living-rect" })
            #expect(entry.problem?.contains("could not be read") == true && entry.problemDetail != nil)
        }

        @Test func anUnreadableCatalogIsSaidInPlainWords() throws {
            try Data("{".utf8).write(to: PieceCatalog(house: house).url.appending(path: PieceCatalog.catalogFile))
            let model = StudioModel(house: house, playbook: nil)
            let notice = try #require(model.notice)
            #expect(notice.message.hasPrefix("The pieces catalog could not be read (\(PieceCatalog.catalogFile))."))
            #expect(notice.detail != nil)
        }

        @Test func wordsNameTheFileAndTheWayOn() {
            let newer = HouseFileProblem(
                ProjectStoreError.newerSchemaVersion(file: "room.json", found: 99, supported: 10))
            #expect(newer.words.contains("Update Drawing Room"))
            let missing = HouseFileProblem(
                HouseError.store(.missingFile(file: "project.json", project: "/made-up/living.atelier")))
            #expect(missing.words.hasPrefix("project.json is missing.") && missing.detail?.contains("made-up") == true)
            // An error that already reads as a sentence is left as it is.
            let unknown = HouseFileProblem(HouseError.unknownRoom(slug: "made-up"))
            #expect(unknown == HouseFileProblem(words: "The house has no room 'made-up'."))
        }
    }
#endif
