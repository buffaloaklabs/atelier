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
        /// A failed save says what to try, and a refusal of what was typed keeps its own words (decision 1864).
        @Test func aFailedSaveIsSaidPlainly() {
            let raw = "Error Domain=NSCocoaErrorDomain Code=513"
            let errors: [any Error] = [
                HouseError.unwritable(path: "/Made-up/house.json", reason: raw),
                HouseError.store(.unwritable(path: "/Made-up/house.json", reason: raw)),
                ProjectStoreError.unwritable(path: "/Made-up/house.json", reason: raw),
                PieceCatalogError.unwritable(path: "/Made-up/house.json", reason: raw),
            ]
            for error in errors {
                let problem = HouseFileProblem(saving: error)
                #expect(problem.words.hasPrefix("house.json could not be written, so nothing was saved."))
                #expect(!problem.words.contains("NSCocoa"))
                #expect(problem.detail?.contains(raw) == true)
            }
            let refusal = PieceCatalogError.invalid([ValidationIssue(path: "/pieces/0/name", problem: "is empty")])
            #expect(HouseFileProblem(saving: refusal) == HouseFileProblem(words: refusal.description))
            #expect(HouseFileProblem(saving: HouseError.emptyName).words == HouseError.emptyName.description)
            let unread = PieceCatalogError.unreadable(reason: raw)
            #expect(HouseFileProblem(saving: unread) == HouseFileProblem(unread))
        }

        @Test func aRenameThatCannotBeWrittenSaysSoInTheSheet() async throws {
            let house = try smallFixtureHouse()
            let model = StudioModel(house: house, playbook: nil)
            model.openRenameHouse()
            let folder = house.url.path
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
            #expect(await !model.renameHouse(to: "Elm Street"))
            #expect(model.houseRenameError?.contains("could not be written, so nothing was saved") == true)
            #expect(model.houseRename != nil)
        }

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
