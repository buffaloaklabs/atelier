import AtelierCore
import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import DrawingRoomLink

/// Sessions end to end over the memory network (decision 523).
struct LinkSessionTests {
    /// A stream that counts what it writes and, past `cutAfter` bytes, writes the rest of that write's prefix and
    /// cuts the link.
    final class CountingStream: ByteStream {
        let inner: MemoryByteStream
        let cutAfter: Int?
        let written = Mutex(0)

        init(_ inner: MemoryByteStream, cutAfter: Int?) {
            self.inner = inner
            self.cutAfter = cutAfter
        }

        func write(_ data: Data) async throws(LinkError) {
            let before = written.withLock { count in
                defer { count += data.count }
                return count
            }
            if let cutAfter, before + data.count > cutAfter {
                try await inner.write(data.prefix(max(0, cutAfter - before)))
                await inner.cut()
                throw .transport("cut")
            }
            try await inner.write(data)
        }

        func read(upTo maximum: Int) async throws(LinkError) -> Data {
            try await inner.read(upTo: maximum)
        }

        func close() async {
            await inner.close()
        }
    }

    /// A transport over the memory network whose streams count, and may cut.
    final class CountingTransport: LinkConnecting {
        let network: MemoryLinkNetwork
        let cutAfter: Int?
        let streams = Mutex<[CountingStream]>([])

        init(_ network: MemoryLinkNetwork, cutAfter: Int? = nil) {
            self.network = network
            self.cutAfter = cutAfter
        }

        func connect(to peer: LinkPeer, key: PreSharedKey) async throws(LinkError) -> any ByteStream {
            guard let stream = try await network.connect(to: peer, key: key) as? MemoryByteStream else {
                throw .transport("not a memory stream")
            }
            let counting = CountingStream(stream, cutAfter: cutAfter)
            streams.withLock { $0.append(counting) }
            return counting
        }

        var lastWritten: Int { streams.withLock { $0.last?.written.withLock { $0 } ?? 0 } }
    }

    /// A paired Mac and headset on a memory network.
    struct Rig {
        let network = MemoryLinkNetwork()
        let identity = ServiceAdvert(id: UUID(), name: "Made-up Vision Pro")
        let cache: ModelCache
        let imageCache: ModelCache
        let server: HeadsetLinkServer
        let record: PairingRecord
        let work: URL

        init(
            cacheCapacity: Int64 = ModelCache.standardCapacity, imageCacheCapacity: Int64 = ModelCache.imageCapacity
        ) async throws {
            work = try temporaryFolder()
            cache = ModelCache(folder: work.appending(path: "cache"), capacity: cacheCapacity)
            imageCache = ModelCache(folder: work.appending(path: "images"), capacity: imageCacheCapacity)
            let headsetKeys = MemoryLinkKeyStore()
            server = HeadsetLinkServer(
                identity: identity, sessionListener: network.listener(), pairingListener: network.listener(),
                keys: headsetKeys, cache: cache, imageCache: imageCache, workFolder: work, random: seededRandom(7))
            try await server.start()
            let code = try await server.offerPairing()
            let pairingPeer = LinkPeer(
                id: identity.id, name: identity.name, offersPairing: true, service: identity.instanceName,
                pairingService: identity.instanceName)
            record = try await AnchoredLinkConnector.pair(
                code: code, with: pairingPeer, macID: UUID(), macName: "Made-up Mac", via: network,
                keys: MemoryLinkKeyStore(), workFolder: work)
        }

        var peer: LinkPeer {
            LinkPeer(
                id: identity.id, name: identity.name, offersPairing: false, service: identity.instanceName,
                pairingService: nil)
        }

        func session(via transport: (any LinkConnecting)? = nil) async throws -> AnchoredLinkSession {
            try await AnchoredLinkConnector.connect(
                with: record, to: peer, via: transport ?? network, workFolder: try temporaryFolder())
        }

        /// `living-rect/good` with `sofa-1` and `armchair-1` on `piece-a` and `reading-chair-1` on `piece-b`, and the
        /// models' files.
        func scene(modelBytes: Int = 3_000) async throws -> (SceneMessage, [String: URL]) {
            let room = try linkFixtures.room("living-rect")
            var layout = try linkFixtures.layout(room: "living-rect", variant: "good")
            for index in layout.items.indices {
                switch layout.items[index].id {
                case "sofa-1", "armchair-1": layout.items[index].pieceID = "piece-a"
                case "reading-chair-1": layout.items[index].pieceID = "piece-b"
                default: break
                }
            }
            let folder = try temporaryFolder()
            let a = folder.appending(path: "a.usdz")
            let b = folder.appending(path: "b.usdz")
            try Data(repeating: 1, count: modelBytes).write(to: a)
            try Data(repeating: 2, count: modelBytes).write(to: b)
            let made = try await SceneMessage.make(
                room: room, layout: layout, layoutName: "living-rect – good", invalidSummary: nil,
                pieceModels: ["piece-a": a, "piece-b": b], digests: ModelDigests())
            return (made.scene, made.files)
        }
    }

    /// Made-up image bytes, written under their digest's name in a folder of their own.
    static func madeUpImage(_ byte: UInt8, bytes count: Int = 5_000) throws -> (SurfaceImage, URL) {
        let data = Data(repeating: byte, count: count)
        let image = SurfaceImage(digest: digest(data), fileExtension: .png)
        let file = try temporaryFolder().appending(path: image.fileName)
        try data.write(to: file)
        return (image, file)
    }

    /// The rig's scene with `wall-2` proposed in `wall` and `rug-1` on a piece carrying `rug`, made with the images'
    /// files: the scene, the models' files and the images' files, by digest.
    static func sceneWithImages(
        _ rig: Rig, wall: (SurfaceImage, URL), rug: (SurfaceImage, URL)
    ) async throws -> (SceneMessage, [String: URL], [String: URL]) {
        let (plain, _) = try await rig.scene()
        var layout = plain.layout
        layout.proposedSurfaces = RoomSurfaces(
            wallFinishes: [
                WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .paint, source: .image, image: wall.0))
            ])
        for index in layout.items.indices where layout.items[index].id == "rug-1" {
            layout.items[index].pieceID = "rug-piece"
        }
        let folder = try temporaryFolder()
        let a = folder.appending(path: "a.usdz")
        let b = folder.appending(path: "b.usdz")
        try Data(repeating: 1, count: 3_000).write(to: a)
        try Data(repeating: 2, count: 3_000).write(to: b)
        let made = try await SceneMessage.make(
            room: plain.room, layout: try layout.validated(in: plain.room), layoutName: "living-rect – good",
            invalidSummary: nil, pieceModels: ["piece-a": a, "piece-b": b],
            imageFiles: [wall.0.fileName: wall.1, rug.0.fileName: rug.1], pieceImages: ["rug-piece": rug.0],
            digests: ModelDigests())
        return (made.scene, made.files, made.imageFiles)
    }

    /// The next `.scene` event, skipping connections.
    static func nextScene(_ events: inout AsyncStream<HeadsetLinkEvent>.Iterator) async -> CompleteScene? {
        while let event = await events.next() {
            if case .scene(let scene) = event { return scene }
            if case .connected = event { continue }
            return nil
        }
        return nil
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    @Test func aSceneMessageIsMadeFromTheLayout() async throws {
        let rig = try await Rig()
        let (scene, files) = try await rig.scene()
        let a = Self.digest(Data(repeating: 1, count: 3_000))
        let b = Self.digest(Data(repeating: 2, count: 3_000))
        #expect(
            scene.models
                == [
                    ItemModel(itemID: "sofa-1", digest: a, byteCount: 3_000),
                    ItemModel(itemID: "armchair-1", digest: a, byteCount: 3_000),
                    ItemModel(itemID: "reading-chair-1", digest: b, byteCount: 3_000),
                ].sorted { first, second in
                    scene.layout.items.firstIndex { $0.id == first.itemID }!
                        < scene.layout.items.firstIndex { $0.id == second.itemID }!
                })
        #expect(Set(files.keys) == [a, b])
        #expect(try scene.checked() == scene)
    }

    @Test func aFirstSceneSendsEachModelOnce() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let transport = CountingTransport(rig.network)
        let session = try await rig.session(via: transport)
        let (scene, files) = try await rig.scene(modelBytes: 100_000)
        try await session.send(scene, files: files)
        let shown = try #require(await Self.nextScene(&events))
        #expect(shown.message == scene)
        #expect(Set(shown.modelFiles.keys) == ["sofa-1", "armchair-1", "reading-chair-1"])
        #expect(shown.modelFiles["sofa-1"] == shown.modelFiles["armchair-1"])
        #expect(await rig.server.lastComplete == shown)
        // Two models of 100,000 bytes, each once, and the scene: well under three models' worth.
        #expect(transport.lastWritten > 200_000 && transport.lastWritten < 300_000)
    }

    @Test func aSecondSendIsPosesOnly() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let transport = CountingTransport(rig.network)
        let session = try await rig.session(via: transport)
        var (scene, files) = try await rig.scene(modelBytes: 100_000)
        try await session.send(scene, files: files)
        let before = transport.lastWritten
        scene.sendID = UUID()
        scene.layout.items[0].position.x += 0.1
        try await session.send(scene, files: files)
        #expect(transport.lastWritten - before < 64 * 1024)
        _ = try #require(await Self.nextScene(&events))
        #expect(await Self.nextScene(&events)?.message == scene)
    }

    @Test func aModelCutOffMidwayIsNeverCached() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let (scene, files) = try await rig.scene(modelBytes: 200_000)
        let cutting = CountingTransport(rig.network, cutAfter: 150_000)
        let session = try await rig.session(via: cutting)
        await #expect(throws: LinkError.self) { try await session.send(scene, files: files) }
        #expect(await events.next() == .connected(macName: "Made-up Mac"))
        #expect(await events.next() == .disconnected)
        #expect(await rig.server.lastComplete == nil)
        let digests = Array(files.keys)
        #expect(await rig.cache.missing(digests).count >= 1)
        let missingBefore = await rig.cache.missing(digests)

        let counting = CountingTransport(rig.network)
        let again = try await rig.session(via: counting)
        try await again.send(scene, files: files)
        #expect(await Self.nextScene(&events)?.message == scene)
        #expect(counting.lastWritten >= 200_000 * missingBefore.count)
    }

    @Test func aNewerConnectionReplacesTheOlder() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let older = try await rig.session()
        #expect(await events.next() == .connected(macName: "Made-up Mac"))
        let newer = try await rig.session()
        #expect(await events.next() == .connected(macName: "Made-up Mac"))
        var ended = older.ended.makeAsyncIterator()
        #expect(await ended.next() == .some(.closed))
        let (scene, files) = try await rig.scene()
        try await newer.send(scene, files: files)
        #expect(await Self.nextScene(&events)?.message == scene)
        await #expect(throws: LinkError.closed) { try await older.send(scene, files: files) }
    }

    @Test func stopEndsTheSessionAndKeepsTheScene() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let session = try await rig.session()
        let (scene, files) = try await rig.scene()
        try await session.send(scene, files: files)
        let shown = try #require(await Self.nextScene(&events))
        await session.stop()
        #expect(await events.next() == .stopped)
        #expect(await rig.server.lastComplete == shown)
        var ended = session.ended.makeAsyncIterator()
        #expect(await ended.next() == .some(nil))
    }

    @Test func aModelTheCacheCannotTakeIsRefusedWithWhy() async throws {
        let rig = try await Rig(cacheCapacity: 2_000)
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let session = try await rig.session()
        let (scene, files) = try await rig.scene(modelBytes: 3_000)
        await #expect {
            try await session.send(scene, files: files)
        } throws: { error in
            guard case .refused(let words) = error as? LinkError else { return false }
            return words.contains("more than the Vision Pro's model cache holds")
        }
        #expect(await rig.server.lastComplete == nil)
    }

    // MARK: Images (decision 843)

    @Test func aSceneWithImagesIsShownOnceTheyArrive() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let wall = try Self.madeUpImage(3)
        let rug = try Self.madeUpImage(4)
        let (scene, files, images) = try await Self.sceneWithImages(rig, wall: wall, rug: rug)
        #expect(scene.images?.count == 2)
        let session = try await rig.session()
        let answer = try await session.send(scene, files: files, imageFiles: images)
        #expect(answer.finishes)
        let shown = try #require(await Self.nextScene(&events))
        #expect(Set(shown.imageFiles.keys) == [wall.0.fileName, rug.0.fileName])
        #expect(try Data(contentsOf: try #require(shown.imageFiles[wall.0.fileName])) == Data(contentsOf: wall.1))
        #expect(await rig.imageCache.missing([wall.0.digest, rug.0.digest]).isEmpty)
    }

    @Test func imagesAlreadyCachedAreNotAskedFor() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let (scene, files, images) = try await Self.sceneWithImages(
            rig, wall: try Self.madeUpImage(3, bytes: 100_000), rug: try Self.madeUpImage(4, bytes: 100_000))
        let transport = CountingTransport(rig.network)
        let session = try await rig.session(via: transport)
        try await session.send(scene, files: files, imageFiles: images)
        _ = try #require(await Self.nextScene(&events))
        let before = transport.lastWritten
        var again = scene
        again.sendID = UUID()
        try await session.send(again, files: files, imageFiles: images)
        #expect(transport.lastWritten - before < 64 * 1024)
        #expect(await Self.nextScene(&events)?.imageFiles.count == 2)
    }

    /// A damaged image is dropped, never the scene: the headset shows the scene without it, says which image, and
    /// the Mac's send succeeds (decision 843, as amended).
    @Test func aDamagedImageIsDroppedAndTheSceneShown() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let wall = try Self.madeUpImage(3)
        let rug = try Self.madeUpImage(4)
        let (scene, files, images) = try await Self.sceneWithImages(rig, wall: wall, rug: rug)
        // The wall's file holds other bytes of the same size than its name says.
        let damaged = try temporaryFolder().appending(path: wall.0.fileName)
        try Data(repeating: 9, count: 5_000).write(to: damaged)
        var broken = images
        broken[wall.0.digest] = damaged
        let session = try await rig.session()
        #expect(try await session.send(scene, files: files, imageFiles: broken).finishes)
        let shown = try #require(await Self.nextScene(&events))
        #expect(shown.message == scene)
        #expect(shown.imageFiles[wall.0.fileName] == nil)
        #expect(shown.imageFiles[rug.0.fileName] != nil)
        #expect(
            shown.imageProblems == [
                "The image for wall-2 arrived damaged, so it is not shown. Send again from your Mac."
            ])
        // Sent again whole, it is shown with no problem.
        var again = scene
        again.sendID = UUID()
        #expect(try await session.send(again, files: files, imageFiles: images).finishes)
        let whole = try #require(await Self.nextScene(&events))
        #expect(whole.imageFiles.count == 2)
        #expect(whole.imageProblems.isEmpty)
    }

    /// An image file gone from the Mac between the scene's making and the headset's ask is sent empty, and the
    /// headset shows the scene without it (decision 843, as amended).
    @Test func anImageGoneFromTheMacIsSkipped() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let wall = try Self.madeUpImage(3)
        let rug = try Self.madeUpImage(4)
        let (scene, files, images) = try await Self.sceneWithImages(rig, wall: wall, rug: rug)
        try FileManager.default.removeItem(at: rug.1)
        let session = try await rig.session()
        #expect(try await session.send(scene, files: files, imageFiles: images).finishes)
        let shown = try #require(await Self.nextScene(&events))
        #expect(shown.imageFiles[wall.0.fileName] != nil)
        #expect(shown.imageFiles[rug.0.fileName] == nil)
        #expect(shown.imageProblems == ["The image for rug-1 was not on your Mac, so it is not shown."])
    }

    /// An image larger than a frame may carry is left out of the scene with a note, so the headset never refuses it.
    @Test func anImageTooLargeToSendIsLeftOutWithANote() async throws {
        let wall = try Self.madeUpImage(3, bytes: 3_000_000)
        let room = try linkFixtures.room("living-rect")
        var layout = try linkFixtures.layout(room: "living-rect", variant: "good")
        layout.proposedSurfaces = RoomSurfaces(
            wallFinishes: [
                WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .paint, source: .image, image: wall.0))
            ])
        let made = try await SceneMessage.make(
            room: room, layout: try layout.validated(in: room), layoutName: "living-rect – good",
            invalidSummary: nil, pieceModels: [:], imageFiles: [wall.0.fileName: wall.1], digests: ModelDigests(),
            limits: FrameLimits(messageJSON: 4 << 20, modelJSON: 64 << 10, modelBody: 1 << 20, imageBody: 2 << 20))
        #expect(made.scene.images == nil)
        #expect(made.imageFiles.isEmpty)
        #expect(
            made.notes == [
                "The image \(wall.0.fileName) is 3 MB, more than the 2 MB a Vision Pro takes, so it is not sent."
            ])
    }

    @Test func anImageTheSceneDoesNotListIsDropped() async throws {
        let rig = try await UnreadableSceneTests.Rig()
        let (scene, _, _) = try await Self.sceneWithImages(
            rig.rig, wall: try Self.madeUpImage(3), rug: try Self.madeUpImage(4))
        try await rig.mac.send(.scene(scene))
        guard case .message(.needModels(_, let wanted)) = try await rig.mac.receive() else {
            Issue.record("expected needModels")
            return
        }
        #expect(wanted.count == 2)
        let (stray, file) = try Self.madeUpImage(5)
        try await rig.mac.sendImage(
            ImageHeader(digest: stray.digest, fileExtension: .png, byteCount: 5_000), from: file)
        // The server reads frames in order: its answer to the scene sent again follows the stray image.
        try await rig.mac.send(.scene(scene))
        guard case .message(.needModels(_, let again)) = try await rig.mac.receive() else {
            Issue.record("expected needModels")
            return
        }
        #expect(again == wanted)
        #expect(await rig.rig.imageCache.missing([stray.digest]) == [stray.digest])
        #expect(await rig.rig.server.lastComplete == nil)
    }

    @Test func anOlderMacsSceneAsksForNoImage() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        var (scene, files, _) = try await Self.sceneWithImages(
            rig, wall: try Self.madeUpImage(3), rug: try Self.madeUpImage(4))
        // An older Mac lists no images and no rugs' images, though its proposal names one.
        scene.images = nil
        scene.rugImages = nil
        let session = try await rig.session()
        #expect(try await session.send(scene, files: files).finishes)
        let shown = try #require(await Self.nextScene(&events))
        #expect(shown.imageFiles.isEmpty)
    }

    @Test func wallArtsPictureArrivesWithItsScene() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let (image, file) = try Self.madeUpImage(6)
        var layout = try await rig.scene().0.layout
        layout.items.append(LinkMessageTests.art())
        let made = try await SceneMessage.make(
            room: try linkFixtures.room("living-rect"), layout: layout, layoutName: "x", invalidSummary: nil,
            pieceModels: [:], imageFiles: [image.fileName: file], pieceImages: ["art-piece": image],
            digests: ModelDigests())
        let session = try await rig.session()
        try await session.send(made.scene, files: made.files, imageFiles: made.imageFiles)
        let shown = try #require(await Self.nextScene(&events))
        #expect(shown.message.artImages?.map(\.itemID) == ["art-1"] && shown.imageProblems.isEmpty)
        let arrived = try #require(shown.imageFiles[image.fileName])
        #expect(try Data(contentsOf: arrived) == Data(contentsOf: file))
    }

    /// A headset from before decision 843, scripted: it answers `needModels` without `images` and `shown` without
    /// `finishes`, as its build writes them.
    @Test func anOlderHeadsetShowsPieces() async throws {
        let (macEnd, headsetEnd) = MemoryByteStream.pair()
        let session = AnchoredLinkSession(channel: LinkChannel(stream: macEnd, workFolder: try temporaryFolder()))
        await session.begin()
        let headset = LinkChannel(stream: headsetEnd, workFolder: try temporaryFolder())
        let rig = try await Rig()
        let (scene, files, images) = try await Self.sceneWithImages(
            rig, wall: try Self.madeUpImage(3), rug: try Self.madeUpImage(4))
        async let answer = session.send(scene, files: files, imageFiles: images)
        guard case .message(.scene(let received)) = try await headset.receive() else {
            Issue.record("expected the scene")
            return
        }
        #expect(received.sendID == scene.sendID)
        func raw(_ json: String) -> Data {
            let data = Data(json.utf8)
            return FrameHeader(kind: .message, jsonLength: data.count, bodyLength: 0).encoded() + data
        }
        try await headsetEnd.write(raw(#"{"type":"needModels","digests":[]}"#))
        try await headsetEnd.write(raw(#"{"type":"shown","sendID":"\#(scene.sendID.uuidString)"}"#))
        #expect(try await answer.finishes == false)
        await session.stop()
        // Nothing but the stop followed the scene: no image frame was written.
        #expect(try await headset.receive() == .message(.stop))
    }

    @Test func theShownAndSavedScenesImagesArePinned() async throws {
        let wall = try Self.madeUpImage(3, bytes: 3_000)
        let rug = try Self.madeUpImage(4, bytes: 3_000)
        let rig = try await Rig(imageCacheCapacity: 7_000)
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let (scene, files, images) = try await Self.sceneWithImages(rig, wall: wall, rug: rug)
        let session = try await rig.session()
        try await session.send(scene, files: files, imageFiles: images)
        _ = try #require(await Self.nextScene(&events))
        // Another scene's image cannot push out the shown scene's: the cache is full of images it must keep.
        let other = try Self.madeUpImage(5, bytes: 3_000)
        let (next, nextFiles, nextImages) = try await Self.sceneWithImages(rig, wall: other, rug: rug)
        // The new image is dropped, not the scene, and the Mac's send succeeds (decision 843, as amended).
        #expect(try await session.send(next, files: nextFiles, imageFiles: nextImages).finishes)
        let shown = try #require(await Self.nextScene(&events))
        #expect(shown.message == next)
        #expect(shown.imageFiles[other.0.fileName] == nil)
        #expect(
            shown.imageProblems == [
                "The Vision Pro's image cache is full of images it must keep, so the image for wall-2 is not shown."
            ])
        #expect(await rig.imageCache.missing([wall.0.digest, rug.0.digest]).isEmpty)
        // The saved scene's images are pinned too.
        await rig.server.pinImages([wall.0.digest])
        #expect(await rig.imageCache.missing([wall.0.digest]).isEmpty)
    }
}
