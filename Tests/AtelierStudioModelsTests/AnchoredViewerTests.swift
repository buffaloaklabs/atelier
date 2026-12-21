#if os(macOS)
    import AtelierCore
    import AtelierStudioUI
    import DrawingRoomLink
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudioModels

    /// `AnchoredViewer` end to end over the memory network, a `HeadsetLinkServer` as the far end (decision 526).
    @MainActor
    final class AnchoredViewerTests {
        let network = MemoryLinkNetwork()
        let identity = ServiceAdvert(id: UUID(), name: "Made-up Vision Pro")
        let work: URL
        let server: HeadsetLinkServer
        let macKeys = MemoryLinkKeyStore()
        let events: AsyncStream<HeadsetLinkEvent>

        init() async throws {
            work = FileManager.default.temporaryDirectory.appending(path: "anchored-viewer-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            server = HeadsetLinkServer(
                identity: identity, sessionListener: network.listener(), pairingListener: network.listener(),
                keys: MemoryLinkKeyStore(), cache: ModelCache(folder: work.appending(path: "cache")),
                imageCache: ModelCache(folder: work.appending(path: "images")), workFolder: work,
                random: { UInt64.random(in: 0...UInt64.max) })
            counting = CountingTransport(network: network)
            events = server.events
            try await server.start()
        }

        deinit {
            try? FileManager.default.removeItem(at: work)
        }

        /// The Mac's transport, counting every byte it writes.
        let counting: CountingTransport

        func viewer(timeout: Duration = .seconds(3)) -> AnchoredViewer {
            AnchoredViewer(
                browser: network, transport: counting, keys: macKeys, macID: UUID(), macName: "Made-up Mac",
                workFolder: work, discoveryTimeout: timeout)
        }

        /// `living-rect/good` with `sofa-1` on a made-up piece model.
        func payload() throws -> AnchoredPayload {
            let fixtures = FixtureCatalog(root: repoRoot.appending(path: "Fixtures"))
            let room = try fixtures.room("living-rect").validated()
            var layout = try fixtures.layout(room: "living-rect", variant: "good")
            for index in layout.items.indices where layout.items[index].id == "sofa-1" {
                layout.items[index].pieceID = "piece-a"
            }
            let model = work.appending(path: "a.usdz")
            try Data(repeating: 1, count: 200_000).write(to: model)
            return AnchoredPayload(
                room: room, layout: layout, name: "living-rect – good", invalidSummary: nil,
                pieceModels: ["piece-a": model])
        }

        /// Pairs `viewer` under the code the server offers.
        func pair(_ viewer: AnchoredViewer) async throws {
            let code = try await server.offerPairing()
            #expect(try await viewer.pair(code: code.digits) == "Made-up Vision Pro")
            #expect(await nextEvent() == .paired(macName: "Made-up Mac"))
        }

        /// The server's next event.
        func nextEvent() async -> HeadsetLinkEvent? {
            await Self.next(of: events)
        }

        nonisolated static func next(of events: AsyncStream<HeadsetLinkEvent>) async -> HeadsetLinkEvent? {
            var iterator = events.makeAsyncIterator()
            return await iterator.next()
        }

        /// The next scene the server shows, skipping connections.
        func nextScene() async -> CompleteScene? {
            while let event = await nextEvent() {
                if case .scene(let scene) = event { return scene }
                if case .connected = event { continue }
                return nil
            }
            return nil
        }

        @Test func pairingThenSendingShowsTheScene() async throws {
            let viewer = viewer()
            try await pair(viewer)
            #expect(viewer.pairedName == "Made-up Vision Pro")
            #expect(try await viewer.start() == "Made-up Vision Pro")
            let payload = try payload()
            _ = try await viewer.send(payload)
            let scene = try #require(await nextScene())
            #expect(scene.message.layout == payload.layout)
            #expect(scene.modelFiles["sofa-1"] != nil)
        }

        @Test func aSecondSendSendsNoModel() async throws {
            let viewer = viewer()
            try await pair(viewer)
            _ = try await viewer.start()
            var payload = try payload()
            _ = try await viewer.send(payload)
            _ = await nextScene()
            let before = counting.written.withLock { $0 }
            #expect(before > 200_000)
            payload.name = "living-rect – good again"
            _ = try await viewer.send(payload)
            let scene = try #require(await nextScene())
            #expect(scene.message.layoutName == "living-rect – good again")
            #expect(counting.written.withLock { $0 } - before < 100_000)
        }

        /// The proposal's image and a rug's reach the headset's image cache, and the headset says it draws finishes
        /// (decision 846).
        @Test func aSendCarriesTheProposalsImage() async throws {
            let viewer = viewer()
            try await pair(viewer)
            _ = try await viewer.start()
            var payload = try payload()
            let drawn = work.appending(path: "drawn.png")
            try (Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: 9, count: 3_000)).write(to: drawn)
            let image = SurfaceImage(digest: try ModelDigests.sha256(of: drawn), fileExtension: .png)
            payload.layout.proposedSurfaces = RoomSurfaces(wallFinishes: [
                WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .other, source: .image, image: image))
            ])
            payload.layout.schemaVersion = Layout.schemaVersion(
                forProposedSurfaces: payload.layout.proposedSurfaces, items: payload.layout.items)
            payload.imageFiles = [image.fileName: drawn]
            let shown = try await viewer.send(payload)
            #expect(shown.drawsFinishes)
            let scene = try #require(await nextScene())
            #expect(scene.message.images?.map(\.digest) == [image.digest])
            let cached = try #require(scene.imageFiles[image.fileName])
            #expect(try Data(contentsOf: cached) == (try Data(contentsOf: drawn)))
        }

        /// A room or layout that no longer validates for the headset says so, not that a file could not be read; any
        /// other error is still a file that could not be read.
        @Test func aSceneThatDoesNotValidateSaysSo() {
            let invalid = ValidationError(issues: [ValidationIssue(path: "/surfaces/walls", problem: "made-up problem")]
            )
            #expect(
                AnchoredViewer.sceneError(invalid)
                    == .failed(
                        "The room or layout could not be prepared for the Vision Pro: /surfaces/walls: made-up problem")
            )
            let unreadable = CocoaError(.fileReadNoSuchFile)
            #expect(
                AnchoredViewer.sceneError(unreadable)
                    == .failed("A piece's model or an image could not be read: \(unreadable.localizedDescription)"))
        }

        @Test func noAdvertisedHeadsetIsNoHeadset() async throws {
            let lonely = AnchoredViewer(
                browser: MemoryLinkNetwork(), transport: MemoryLinkNetwork(), keys: MemoryLinkKeyStore(),
                macID: UUID(), macName: "Made-up Mac", workFolder: work, discoveryTimeout: .milliseconds(50))
            await #expect(throws: AnchoredViewerError.noHeadset) { try await lonely.pair(code: "123456") }
        }

        @Test func aWrongCodeIsWrongCode() async throws {
            let viewer = viewer()
            let code = try await server.offerPairing()
            let wrong = code.digits == "000000" ? "000001" : "000000"
            await #expect(throws: AnchoredViewerError.wrongCode) { try await viewer.pair(code: wrong) }
            #expect(viewer.pairedName == nil)
        }

        @Test func theHeadsetStoppingEndsTheSession() async throws {
            let viewer = viewer()
            try await pair(viewer)
            _ = try await viewer.start()
            let (ended, signal) = AsyncStream.makeStream(of: String?.self)
            viewer.sessionEnded = { words in signal.yield(words) }
            await server.stop()
            var iterator = ended.makeAsyncIterator()
            let words = await iterator.next()
            #expect(words == .some("The Vision Pro closed the session."))
            #expect(!viewer.isConnected)
        }

        @Test func unpairForgetsTheKey() async throws {
            let viewer = viewer()
            try await pair(viewer)
            try viewer.unpair()
            #expect(viewer.pairedName == nil)
            await #expect(throws: AnchoredViewerError.notPaired) { try await viewer.start() }
        }
    }

    /// The memory network, counting what the Mac writes.
    final class CountingTransport: LinkConnecting {
        let network: MemoryLinkNetwork
        let written: Mutex<Int>

        init(network: MemoryLinkNetwork) {
            self.network = network
            written = Mutex(0)
        }

        func connect(to peer: LinkPeer, key: PreSharedKey) async throws(LinkError) -> any ByteStream {
            CountingStream(inner: try await network.connect(to: peer, key: key), transport: self)
        }
    }

    struct CountingStream: ByteStream {
        let inner: any ByteStream
        let transport: CountingTransport

        func write(_ data: Data) async throws(LinkError) {
            transport.written.withLock { $0 += data.count }
            try await inner.write(data)
        }

        func read(upTo maximum: Int) async throws(LinkError) -> Data {
            try await inner.read(upTo: maximum)
        }

        func close() async {
            await inner.close()
        }
    }
#endif
