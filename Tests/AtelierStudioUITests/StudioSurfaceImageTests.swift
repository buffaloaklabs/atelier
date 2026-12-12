#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A wall's image entered in the window (decision 826): prepared and stored in `images/` when it is entered, then
    /// saved through the room's answer path or the layout's undoable edit, as any finish is. Every image is drawn here.
    @MainActor
    final class StudioSurfaceImageTests {
        private let house: House
        private let directory: URL

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        /// A made-up striped PNG, `name`, in this test's folder.
        private func drawnPNG(_ name: String = "made-up-wallpaper.png", fill: UInt8 = 80) throws -> URL {
            let rgba = (0..<(16 * 8)).flatMap { index -> [UInt8] in
                index % 4 < 2 ? [fill, 120, 160, 255] : [240, 230, 210, 255]
            }
            let url = directory.appending(path: name)
            #expect(FinishImage.writePNG(rgba, width: 16, height: 8, to: url))
            return url
        }

        private func imagesFolderContents() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: house.url.appending(path: "images").path)) ?? [])
                .filter { !$0.hasPrefix(".") }.sorted()
        }

        @Test func aWallImageIsSavedAsARoomAnswer() async throws {
            let model = try await openGood()
            let image = try await model.storeSurfaceImage(from: .file(try drawnPNG())).get()
            #expect(imagesFolderContents() == [image.fileName])
            let surfaces = RoomSurfaces(wallFinishes: [
                WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .paint, source: .image, image: image))
            ])
            await model.setRoomSurfaces(surfaces, replacing: model.roomSurfaces)
            let store = try house.store(forRoom: "living-rect")
            let data = try Data(contentsOf: store.url.appending(path: "room.json"))
            let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(object["schemaVersion"] as? Int == 4)
            let line = try #require(try store.history().last)
            #expect(line.roomAnswer == .surfaces(surfaces) && line.schemaVersion == 6)
            #expect(model.roomSurfaces == surfaces)
            #expect(model.notice == nil)
        }

        @Test func aProposedImageUndoes() async throws {
            let model = try await openGood()
            let image = try await model.storeSurfaceImage(from: .file(try drawnPNG())).get()
            let proposal = RoomSurfaces(walls: SurfaceFinish(kind: .paint, source: .image, image: image))
            await model.setProposedSurfaces(proposal, replacing: model.proposedSurfaces)
            #expect(model.proposedSurfaces == proposal)
            #expect(try house.store(forRoom: "living-rect").layout(variant: "good").schemaVersion == 3)
            await model.undo()
            #expect(model.proposedSurfaces == nil)
            await model.redo()
            #expect(model.proposedSurfaces == proposal)
        }

        @Test func aRefusedImageSaysWhy() async throws {
            let model = try await openGood()
            let text = directory.appending(path: "notes.jpg")
            try Data("Made-up notes, not an image.".utf8).write(to: text)
            let result = await model.storeSurfaceImage(from: .file(text))
            #expect(result == .failure(.notAnImage(name: "notes.jpg")))
            #expect(SurfaceImageError.notAnImage(name: "notes.jpg").description.contains("notes.jpg"))
            #expect(imagesFolderContents().isEmpty)
        }

        @Test func theSameImageOnTwoWallsIsOneFile() async throws {
            let model = try await openGood()
            let url = try drawnPNG()
            let first = try await model.storeSurfaceImage(from: .file(url)).get()
            let second = try await model.storeSurfaceImage(from: .data(try Data(contentsOf: url), name: nil)).get()
            #expect(first == second)
            #expect(imagesFolderContents() == [first.fileName])
        }

        @Test func aStandInPreparerIsUsedWhenSet() async throws {
            let model = try await openGood()
            let bytes = Data([0x89, 0x50, 0x4E, 0x47, 9, 9, 9])
            model.surfaceImagePreparer = StandInSurfaceImagePreparer(
                result: .success(
                    PreparedSurfaceImage(bytes: bytes, fileExtension: .png, pixelWidth: 1, pixelHeight: 1)))
            let image = try await model.storeSurfaceImage(from: .data(Data(), name: "x.png")).get()
            #expect(image.digest == SHA256Digest.hex(of: bytes))
        }

        @Test func theCacheDecodesAStoredImage() async throws {
            let model = try await openGood()
            let image = try await model.storeSurfaceImage(from: .file(try drawnPNG())).get()
            let cache = SurfaceImageCache()
            #expect(cache.image(for: image, in: model.surfaceImageLibrary) == nil)
            await cache.waitForDecodes()
            let decoded = try #require(cache.image(for: image, in: model.surfaceImageLibrary))
            #expect(decoded.width == 16 && decoded.height == 8)
            let missing = SurfaceImage(digest: String(repeating: "1", count: 64), fileExtension: .png)
            #expect(cache.image(for: missing, in: model.surfaceImageLibrary) == nil)
            await cache.waitForDecodes()
            #expect(cache.image(for: missing, in: model.surfaceImageLibrary) == nil)
            #expect(cache.isMissing(missing))
        }

        // MARK: The review's findings 1, 3 and 5

        /// Another Mac's room arrives before its image: the cache looks again until the file is here, then decodes it.
        @Test func aMissingImageIsDrawnOnceItArrives() async throws {
            let model = try await openGood()
            let image = try await model.storeSurfaceImage(from: .file(try drawnPNG())).get()
            let file = try model.surfaceImageLibrary.fileURL(for: image).get()
            let away = directory.appending(path: "away.png")
            try FileManager.default.moveItem(at: file, to: away)
            let cache = SurfaceImageCache(recheckInterval: .milliseconds(50))
            #expect(cache.image(for: image, in: model.surfaceImageLibrary) == nil)
            await cache.waitForDecodes()
            #expect(cache.isMissing(image))
            #expect(model.surfaceImageProblem(nil) == nil)
            try FileManager.default.moveItem(at: away, to: file)
            for _ in 0..<100 where cache.isMissing(image) { try await Task.sleep(for: .milliseconds(20)) }
            #expect(!cache.isMissing(image))
            #expect(cache.image(for: image, in: model.surfaceImageLibrary) == nil)
            await cache.waitForDecodes()
            #expect(cache.image(for: image, in: model.surfaceImageLibrary) != nil)
        }

        @Test func theCacheKeepsAtMostItsCapacity() async throws {
            let model = try await openGood()
            var stored: [SurfaceImage] = []
            for fill in [UInt8(10), 90, 170] {
                stored.append(
                    try await model.storeSurfaceImage(from: .file(try drawnPNG("\(fill).png", fill: fill))).get())
            }
            let cache = SurfaceImageCache(capacity: 2)
            for image in stored {
                _ = cache.image(for: image, in: model.surfaceImageLibrary)
                await cache.waitForDecodes()
            }
            #expect(cache.images.count == 2)
            #expect(cache.images[stored[0].fileName] == nil)
            #expect(cache.pendingDecodes == 0)
        }

        /// An image lands on the row's form as it stands when the image is stored, edits made meanwhile kept.
        @Test func anEnteredImageKeepsEditsMadeMeanwhile() {
            let image = SurfaceImage(digest: String(repeating: "c4", count: 32), fileExtension: .png)
            var walls: FinishForm? = FinishForm(nil)
            walls?.name = "Typed while the image was stored"
            var own: [String: FinishForm] = [:]
            FinishSheet.applying(image, toRow: nil, walls: &walls, own: &own)
            #expect(walls?.image == image && walls?.name == "Typed while the image was stored")
            // A wall row cleared meanwhile takes nothing.
            FinishSheet.applying(image, toRow: "wall-2", walls: &walls, own: &own)
            #expect(own.isEmpty)
        }
    }
#endif
