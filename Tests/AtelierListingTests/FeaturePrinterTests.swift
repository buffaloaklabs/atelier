#if os(macOS)
    import Foundation
    import Testing
    import Vision

    @testable import AtelierListing

    /// Vision feature prints of photos drawn at test time (decision 785).
    struct FeaturePrinterTests {
        @Test func printIsStableForOneImage() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appending(path: "made-up.jpg")
            try SyntheticABOFolder.drawPhoto(index: 2, to: file, side: 128)
            let first = try FeaturePrinter.print(of: file)
            let second = try FeaturePrinter.print(of: file)
            #expect(!first.isEmpty)
            #expect(FeaturePrinter.distance(first, second) == 0)
        }

        @Test func differentImagesAreApart() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let square = folder.appending(path: "square.jpg")
            let round = folder.appending(path: "round.jpg")
            try SyntheticABOFolder.drawPhoto(index: 2, to: square, side: 128)
            try SyntheticABOFolder.drawPhoto(index: 7, to: round, side: 128)
            let distance = FeaturePrinter.distance(
                try FeaturePrinter.print(of: square), try FeaturePrinter.print(of: round))
            #expect(distance > 0)
            #expect(distance.isFinite)
            #expect(FeaturePrinter.distance([1, 2], [1]) == .infinity)
            #expect(FeaturePrinter.distance([0, 3], [4, 0]) == 5)
        }

        @Test func unreadableFileThrows() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appending(path: "not-a-photo.jpg")
            try Data("not an image".utf8).write(to: file)
            #expect(throws: FeaturePrinter.PrintError.unreadable(path: file.path)) {
                _ = try FeaturePrinter.print(of: file)
            }
        }

        @Test func revisionIsPinned() {
            #expect(FeaturePrinter.revision == VNGenerateImageFeaturePrintRequestRevision2)
        }
    }
#endif
