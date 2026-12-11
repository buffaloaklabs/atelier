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
        /// A canceled finish stops, and a work folder deleted meanwhile is not made again (decision 551).
        @Test func aCanceledFinishStopsAndMakesNoFolder() async throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let model = folder.appending(path: "stool.usdz")
            try SyntheticFinishModel.write(.leggedStool(.init()), to: model)
            let request = FinishRequest(
                mirror: true, frontTurnDegrees: 0, legs: try #require(LabColor(srgbHex: "5D402B")))
            let gone = folder.appending(path: "deleted")
            let missing = ListingModelFinisher.finish(
                working: model, full: nil, request: request, workFolder: gone, cancellation: FinishCancellation())
            #expect(missing.failure == .canceled)
            #expect(!FileManager.default.fileExists(atPath: gone.path))
            let cancellation = FinishCancellation()
            cancellation.cancel()
            let canceled = ListingModelFinisher.finish(
                working: model, full: nil, request: request, workFolder: folder, cancellation: cancellation)
            #expect(canceled.failure == .canceled)
            let task = Task {
                try await ListingModelFinisher().finish(
                    working: model, full: nil, request: request, workFolder: folder)
            }
            task.cancel()
            await #expect(throws: ModelFinishError.canceled) { try await task.value }
        }

        /// A full model whose split finds other parts than the working model's is left out, and said (decision 563):
        /// the working model a stool with legs, the full one a pouf without.
        @Test func aFullModelSplitUnlikeTheWorkingOneIsLeftOut() async throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(
                at: folder.appending(path: "work"), withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let working = folder.appending(path: "stool.usdz")
            try SyntheticFinishModel.write(.leggedStool(.init()), to: working)
            let full = folder.appending(path: "pouf.usdz")
            try SyntheticFinishModel.write(.pouf, to: full)
            let finished = try await ListingModelFinisher().finish(
                working: working, full: full,
                request: FinishRequest(
                    mirror: false, frontTurnDegrees: 0, legs: try #require(LabColor(srgbHex: "5D402B"))),
                workFolder: folder.appending(path: "work"))
            #expect(finished.recolored == [.legs] && finished.full == nil)
            #expect(
                finished.notes.contains(
                    "The full-detail model was left out: its parts were found unlike the working model's, so its "
                        + "finish would differ."))
        }

        @Test func bothModelsAreMirroredIntoTheWorkFolder() async throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(
                at: folder.appending(path: "work"), withIntermediateDirectories: true)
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

        /// A swatch request bakes the made-up stool's seat and its legs, and reports the swatch's color; a photo request
        /// gives its fabric's color to the weave (decision 547).
        @Test func aSwatchAndAPhotoAreReadForTheFabric() async throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(
                at: folder.appending(path: "work"), withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let model = folder.appending(path: "stool.usdz")
            try SyntheticFinishModel.write(.leggedStool(.init()), to: model)
            // A made-up swatch: a plain blue weave of two tones.
            let side = 64
            var rgba = [UInt8](repeating: 255, count: side * side * 4)
            for i in 0..<(side * side) {
                let dark = (i % side + i / side) % 2 == 0
                (rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2]) = dark ? (40, 60, 120) : (60, 90, 160)
            }
            let swatch = folder.appending(path: "swatch.png")
            #expect(FinishImage.writePNG(rgba, width: side, height: side, to: swatch))
            let walnut = try #require(LabColor(srgbHex: "5D402B"))
            let finished = try await ListingModelFinisher().finish(
                working: model, full: nil,
                request: FinishRequest(
                    mirror: false, frontTurnDegrees: 0, upholstery: .swatch(file: swatch, meters: 0.1), legs: walnut),
                workFolder: folder.appending(path: "work"))
            #expect(finished.recolored == [.upholstery, .legs] && finished.notes.isEmpty)
            let color = try #require(finished.fabricColor)
            #expect(color.b < -20)
            let photo = try await ListingModelFinisher().finish(
                working: model, full: nil,
                request: FinishRequest(mirror: false, frontTurnDegrees: 0, upholstery: .photo(file: swatch)),
                workFolder: folder.appending(path: "work"))
            #expect(photo.recolored == [.upholstery] && photo.fabricColor != nil)
            // A file that is not an image is said, and the legs still finish.
            let broken = folder.appending(path: "broken.png")
            try Data("not an image".utf8).write(to: broken)
            let unread = try await ListingModelFinisher().finish(
                working: model, full: nil,
                request: FinishRequest(
                    mirror: false, frontTurnDegrees: 0, upholstery: .swatch(file: broken, meters: nil), legs: walnut),
                workFolder: folder.appending(path: "work"))
            #expect(unread.recolored == [.legs])
            #expect(unread.notes == ["The page's swatch could not be read, so the model keeps its fabric."])
        }
    }

    extension Result {
        fileprivate var failure: Failure? {
            if case .failure(let error) = self { return error }
            return nil
        }
    }
#endif
