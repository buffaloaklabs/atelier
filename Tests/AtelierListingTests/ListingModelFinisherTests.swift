#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierListing

    /// The live finisher over a made-up sectional: the working and full models mirrored into the work folder, the
    /// catalog's files untouched (decision 545).
    struct ListingModelFinisherTests {
        @Test func bothModelsAreMirroredIntoTheWorkFolder() async throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let working = folder.appending(path: "model.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.sectional, to: working)
            let full = folder.appending(path: "model.full.usdz")
            try FileManager.default.copyItem(at: working, to: full)
            let bytes = try Data(contentsOf: working)
            let finished = try await ListingModelFinisher().finish(
                working: working, full: full, request: FinishRequest(mirror: true, frontTurnDegrees: 0),
                workFolder: folder.appending(path: "work"))
            #expect(finished.mirrored && finished.notes.isEmpty)
            #expect(finished.working.path.hasPrefix(folder.appending(path: "work").path))
            let fullURL = try #require(finished.full)
            for url in [finished.working, fullURL] {
                // The chaise, on −x before, is on +x after.
                let hull = try PieceModelCheck.shape(modelAt: url).footprint.hull
                let front = hull.filter { $0.z > 0.3 }
                #expect(!front.isEmpty && front.allSatisfy { $0.x > 0 })
            }
            #expect(try Data(contentsOf: working) == bytes)
        }
    }
#endif
