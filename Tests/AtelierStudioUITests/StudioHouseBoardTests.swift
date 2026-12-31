#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The house project's window board in the model (decision 897): read for the annotated room, offered as a proposal,
    /// applied as one answer. Made-up files and uids only.
    @MainActor
    struct StudioHouseBoardTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func added() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            let folder = try temporaryDirectory().appending(path: "export")
            try SyntheticMagicPlanExport.row(of: [try fixtureCatalog.room("living-rect").validated()]).write(to: folder)
            await model.importFile(at: folder)
            await model.addFoundRoom(0, name: "Made-up Living", ceilingHeight: 2.44, roomType: .unspecified)
            return model
        }

        /// A made-up board folder with a choice for each window of `room`, joined by the room's `sourceUID`s.
        private func board(for room: Room) throws -> URL {
            let folder = try temporaryDirectory().appending(path: "board")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let windows = room.openings.filter { $0.kind == .window }
            let entries = windows.enumerated().map { index, opening in
                "{\"n\": \(index + 1), \"uid\": \"\(opening.sourceUID ?? "")\", \"name\": \"Example Window \(index + 1)\"}"
            }
            try Data("{\"windows\": [\(entries.joined(separator: ","))]}".utf8).write(
                to: folder.appending(path: "windows.json"))
            let choices = windows.indices.map {
                "\"\($0 + 1)\": {\"type\": \"wood\", \"fabric\": \"Example Basswood\"}"
            }
            try Data("{\"choices\": {\(choices.joined(separator: ","))}}".utf8).write(
                to: folder.appending(path: "choices.json"))
            return folder
        }

        @Test func theBoardsChoicesAreProposedAndAppliedAsOneAnswer() async throws {
            let model = try await added()
            let stored = try house.store(forRoom: "made-up-living").room()
            #expect(stored.openings.allSatisfy { $0.sourceUID != nil })
            #expect(model.houseBoardFolder == nil)
            model.houseBoardFolderOverride = try board(for: stored)
            await model.loadHouseBoard()
            let state = try #require(model.annotation)
            let proposal = try #require(model.houseCoveringsProposal(for: state))
            #expect(proposal.entries.count == stored.openings.filter { $0.kind == .window }.count)
            #expect(model.houseBoardRead?.match == nil)
            // Nothing is applied until asked.
            #expect(try house.store(forRoom: "made-up-living").room().coverings == nil)
            await model.applyHouseCoverings(proposal)
            let room = try house.store(forRoom: "made-up-living").room()
            #expect(room.coverings?.map(\.covering.type) == Array(repeating: .woodBlind, count: proposal.entries.count))
            #expect(room.coverings?.first?.covering.source == .imported(from: .houseProject, value: "wood"))
            #expect(try house.store(forRoom: "made-up-living").history().last?.roomAnswer != nil)
        }

        @Test func aMissingBoardFolderSaysSo() async throws {
            let model = try await added()
            model.houseBoardFolderOverride = try temporaryDirectory().appending(path: "nowhere")
            await model.loadHouseBoard()
            #expect(model.houseBoardRead?.problem != nil)
            #expect(model.houseBoardRead?.board == nil)
        }

        /// Two windows in one cloth share one stored swatch (decision 2133).
        @Test func aChoiceInTheCatalogIsAppliedWithItsSwatch() async throws {
            let model = try await added()
            let stored = try house.store(forRoom: "made-up-living").room()
            let folder = try board(for: stored)
            let choices = folder.appending(path: "choices.json")
            let text = try String(contentsOf: choices, encoding: .utf8).replacingOccurrences(
                of: "\"Example Basswood\"", with: "\"Example Basswood\", \"color\": \"Natural Oak\"")
            try Data(text.utf8).write(to: choices)
            model.houseBoardFolderOverride = folder
            model.coveringCatalogSource = CoveringCatalogFolder(url: repoRoot.appending(path: "Fixtures/coverings"))
            await model.loadHouseBoard()
            let state = try #require(model.annotation)
            let proposal = try #require(model.houseCoveringsProposal(for: state))
            #expect(!proposal.isEmpty && proposal.entries.allSatisfy { $0.product?.entry.id == "wb-oak-rd" })
            // Pressed twice, it is one answer.
            let count = try house.store(forRoom: "made-up-living").history().count
            async let first: Void = model.applyHouseCoverings(proposal)
            async let second: Void = model.applyHouseCoverings(proposal)
            _ = await (first, second)
            #expect(try house.store(forRoom: "made-up-living").history().count == count + 1)
            #expect(!model.isAnswering)
            let coverings = try #require(try house.store(forRoom: "made-up-living").room().coverings)
            #expect(coverings.count == proposal.entries.count)
            #expect(coverings.allSatisfy { $0.covering.texture != nil && $0.covering.product?.entryID == "wb-oak-rd" })
            #expect(Set(coverings.compactMap { $0.covering.texture?.image.digest }).count == 1)
        }
    }
#endif
