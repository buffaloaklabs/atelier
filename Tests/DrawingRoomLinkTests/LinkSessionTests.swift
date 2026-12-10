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
        let server: HeadsetLinkServer
        let record: PairingRecord
        let work: URL

        init(cacheCapacity: Int64 = ModelCache.standardCapacity) async throws {
            work = try temporaryFolder()
            cache = ModelCache(folder: work.appending(path: "cache"), capacity: cacheCapacity)
            let headsetKeys = MemoryLinkKeyStore()
            server = HeadsetLinkServer(
                identity: identity, sessionListener: network.listener(), pairingListener: network.listener(),
                keys: headsetKeys, cache: cache, workFolder: work, random: seededRandom(7))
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
}
