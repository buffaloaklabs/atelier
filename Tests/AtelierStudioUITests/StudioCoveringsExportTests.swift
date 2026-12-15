#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Layout > Export Proposed Coverings in the model (decision 898). Made-up data only.
    @MainActor
    struct StudioCoveringsExportTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        @Test func exportingProposedCoveringsWritesTheFileUnderTheDataDirectory() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            // Nothing to export, and nowhere to write, until both are so.
            #expect(!model.canExportCoverings)
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            model.coveringsExportDirectory = directory
            #expect(!model.canExportCoverings)
            let covering = WindowCovering(type: .roman, source: .lab)
            await model.setProposedCoverings(
                [OpeningCovering(openingID: "window-1", covering: covering)], replacing: nil)
            #expect(model.canExportCoverings)
            await model.exportProposedCoverings()
            let variant = try #require(model.activeVariant)
            let url = CoveringsExport.fileURL(dataDirectory: directory, roomSlug: "living-rect", variant: variant)
            // The fixture room has no MagicPlan uids, so the proposal is listed as unplaced, and the notice says so.
            let back = try ContractCoding.decoder.decode(CoveringsExport.self, from: Data(contentsOf: url))
            #expect(back.openings.isEmpty && back.unplaced.map(\.openingID) == ["window-1"])
            #expect(model.notice?.message.contains("left out for want of a MagicPlan ID") == true)
            #expect(model.notice?.revealedFile == url)
        }
    }
#endif
