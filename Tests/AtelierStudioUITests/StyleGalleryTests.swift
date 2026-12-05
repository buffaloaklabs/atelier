#if os(macOS)
    import AtelierCore
    import CoreGraphics
    import Foundation
    import ImageIO
    import Testing
    import UniformTypeIdentifiers

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The style gallery over a made-up photo library of tiny generated images, never photos (decision 289).
    @MainActor
    final class StyleGalleryTests {
        private let house: House
        private let playbook: Playbook
        private let photos: URL

        init() throws {
            house = try smallFixtureHouse()
            playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
            photos = try temporaryDirectory().appending(path: "style-photos")
            try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: photos.deletingLastPathComponent())
        }

        /// A solid 40 × 30 PNG of one gray.
        private func image(_ name: String, gray: CGFloat) throws {
            let context = try #require(
                CGContext(
                    data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(gray: gray, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
            let image = try #require(context.makeImage())
            let url = photos.appending(path: name)
            let destination = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
        }

        private func index(_ entries: [(profile: String, type: String, file: String)]) throws {
            let photos = entries.map {
                ["profileID": $0.profile, "roomType": $0.type, "file": $0.file, "license": "Made-up License"]
            }
            let data = try JSONSerialization.data(
                withJSONObject: ["schemaVersion": 1, "photos": photos] as [String: Any])
            try data.write(to: self.photos.appending(path: "index.json"))
        }

        private func open(library: URL? = nil) async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: playbook)
            model.photoLibraryURL = library ?? photos
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        @Test func openingReadsTheLibraryMeasuresEveryStyleAndLoadsTheThumbnails() async throws {
            try image("j1.png", gray: 0.2)
            try image("j2.png", gray: 0.5)
            try image("bed.png", gray: 0.8)
            try index([
                ("japandi", "livingRoom", "j1.png"), ("japandi", "livingRoom", "j2.png"),
                ("japandi", "bedroom", "bed.png"),
            ])
            let model = try await open()
            model.openStyleGallery()
            #expect(model.showsStyleGallery)
            await model.waitForGallery()
            let selection = model.galleryPhotos(for: "japandi")
            #expect(selection.photos.map(\.file) == ["j1.png", "j2.png"])
            #expect(!selection.isFallback)
            for photo in selection.photos { #expect(model.photoImages.thumbnails[photo.url] != nil) }
            let session = try #require(model.session)
            for profile in model.styleChoices {
                let fit = ProfileFit.measure(session.layout, in: session.room, profile: profile)
                #expect(model.galleryFitLine(for: profile.id) == StyleFitText.summary(fit))
            }
            #expect(model.galleryPhotos(for: "classical-symmetry").photos.isEmpty)
        }

        @Test func choosingAStyleIsTheUndoableChangeStyleAndCloses() async throws {
            let model = try await open()
            model.openStyleGallery()
            await model.chooseGalleryStyle("japandi")
            #expect(!model.showsStyleGallery)
            #expect(model.activeStyleID == "japandi")
            #expect(model.session?.undoName == "Change Style")
            await model.undo()
            #expect(model.activeStyleID == nil)
        }

        @Test func anOtherOrUnsetRoomShowsLivingRoomPhotosLabeled() async throws {
            try image("j1.png", gray: 0.3)
            try index([("japandi", "livingRoom", "j1.png")])
            let model = try await open()
            await model.setRoomType(.other)
            model.openStyleGallery()
            let selection = model.galleryPhotos(for: "japandi")
            #expect(selection.photos.map(\.file) == ["j1.png"])
            #expect(selection.fallbackLabel == "Living room photos")
        }

        @Test func noLibraryIsEmptyAndNoError() async throws {
            let model = try await open(library: photos.appending(path: "absent"))
            model.openStyleGallery()
            #expect(model.photoLibrary?.isEmpty == true)
            #expect(model.photoLibraryError == nil)
            #expect(model.galleryPhotos(for: "japandi").photos.isEmpty)
        }

        @Test func aNewerIndexIsReportedAndShowsNoPhotos() async throws {
            try Data(#"{"schemaVersion": 9, "photos": []}"#.utf8).write(to: photos.appending(path: "index.json"))
            let model = try await open()
            model.openStyleGallery()
            #expect(model.photoLibrary == nil)
            #expect(model.photoLibraryError?.contains("schema version 9") == true)
            #expect(model.galleryPhotos(for: "japandi").photos.isEmpty)
        }

        @Test func theGalleryOpensOnlyWhereTheStyleMayChange() async throws {
            let model = try await open()
            model.mode = .compareAll
            model.openStyleGallery()
            #expect(!model.showsStyleGallery)
        }

        @Test func repairImproveAndTheLayoutEditedWaitWhileTheGalleryIsUp() async throws {
            let model = try await open()
            #expect(model.canRepair && model.canImprove)
            model.openStyleGallery()
            #expect(!model.canRepair && !model.canImprove)
            let active = model.activeVariant
            model.selectAdjacentVariant(1)
            #expect(model.activeVariant == active)
            model.selectVariant("no-lamps")
            #expect(model.activeVariant == active)
            model.closeStyleGallery()
            #expect(model.canRepair)
            model.selectVariant("no-lamps")
            #expect(model.activeVariant == "no-lamps")
        }

        @Test func anUnreadableFileIsRememberedAsFailed() async throws {
            try Data("not an image".utf8).write(to: photos.appending(path: "broken.png"))
            let images = StylePhotoImages()
            let url = photos.appending(path: "broken.png")
            await images.loadThumbnail(url)
            #expect(images.failed.contains(url))
            #expect(images.thumbnails[url] == nil)
        }

        @Test func aThumbnailCoversItsCellForAnyShape() {
            // Landscape 3:2, portrait 2:3, wide 3:1, and an image already smaller than the cell.
            #expect(StylePhotoImages.coveringLongSide(width: 1600, height: 1067) == 330)
            #expect(StylePhotoImages.coveringLongSide(width: 1067, height: 1600) == 480)
            #expect(StylePhotoImages.coveringLongSide(width: 1500, height: 500) == 660)
            #expect(StylePhotoImages.coveringLongSide(width: 100, height: 80) == 100)
            for (width, height) in [(1600, 1067), (1067, 1600), (1500, 500), (1200, 1200)] {
                let long = Double(StylePhotoImages.coveringLongSide(width: width, height: height))
                let scale = long / Double(max(width, height))
                #expect(Double(width) * scale >= 319.99 && Double(height) * scale >= 219.99)
            }
        }

        @Test func aPortraitThumbnailIsDecodedTallEnoughToFill() async throws {
            let context = try #require(
                CGContext(
                    data: nil, width: 400, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let url = photos.appending(path: "portrait.png")
            let destination = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
            let image = try #require(StylePhotoImages.decode(url, maximumPixels: nil))
            #expect(image.width >= 320)
            #expect(image.height == 480)
        }

        @Test func aThumbnailIsDecodedOnceAndCached() async throws {
            try image("j1.png", gray: 0.4)
            let url = photos.appending(path: "j1.png")
            let images = StylePhotoImages()
            await images.loadThumbnail(url)
            let first = try #require(images.thumbnails[url])
            try FileManager.default.removeItem(at: url)
            await images.loadThumbnail(url)
            #expect(images.thumbnails[url] === first)
            await images.loadLarge(photos.appending(path: "gone.png"))
            #expect(images.failed.contains(photos.appending(path: "gone.png")))
        }
    }
#endif
