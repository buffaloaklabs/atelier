import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import DrawingRoomLink

/// Changes asked for in the headset, over the link (decision 2107).
struct ChangeMessageTests {
    static let id = UUID(uuidString: "00000000-0000-0000-0000-00000000002A")!

    static func request(items: [String] = ["sofa-1"], words: String = "something rounder, in green") -> ChangeRequest {
        ChangeRequest(id: id, sendID: id, itemIDs: items, words: words)
    }

    static func state(
        _ phase: ChangeState.Phase = .working, line: String = "Looking for sofas…",
        product: ChangeState.Product? = nil, choices: [ChangeState.Choice] = []
    ) -> ChangeState {
        ChangeState(id: id, itemIDs: ["sofa-1"], phase: phase, line: line, product: product, choices: choices)
    }

    static let terms = ChangeTerms(modelCents: 30, offers: [0, 100, 300], usual: 300, left: nil, monthLeft: 1_200)

    @Test func everyChangeMessageRoundTrips() throws {
        let product = ChangeState.Product(
            name: "Example Round Sofa", maker: "Example Makers", price: "$1,200", credit: "Data from Example",
            notes: ["Round, but only in gray."], thumbnail: Data([1, 2, 3]))
        let choices = [
            ChangeState.Choice(id: 1, title: "Photo 1", thumbnail: Data([4])), ChangeState.Choice(id: 2, title: "None"),
        ]
        var messages: [LinkMessage] = [
            .change(Self.request()), .changeTerms(Self.terms), .changeState(Self.state(.shown, product: product)),
            .changeState(Self.state(.asking, choices: choices)),
            .shown(sendID: Self.id, finishes: true, changes: true),
            .pieceThumbs(PieceThumbs(offered: ["sofa-1", "lamp-1"], up: ["sofa-1"], down: ["lamp-1"])),
        ]
        messages += [true, false, nil].map { .pieceThumb(PieceThumb(pieceID: "sofa-1", isUp: $0)) }
        messages += ChangeAction.Kind.allCases.map { kind in
            .changeAction(
                ChangeAction(
                    kind, changeID: kind.namesAChange ? Self.id : nil, cents: kind == .allow ? 300 : nil,
                    choice: kind == .choose ? 1 : nil))
        }
        messages += ChangeState.Phase.allCases.filter { $0 != .asking }.map { .changeState(Self.state($0)) }
        for message in messages {
            #expect(try LinkMessageTests.roundTrip(message) == message)
        }
    }

    static let refused: [LinkMessage] = [
        .pieceThumb(PieceThumb(pieceID: "", isUp: true)), .pieceThumbs(PieceThumbs(offered: [""])),
        .pieceThumbs(PieceThumbs(up: Array(repeating: "a", count: PieceThumbs.maximumPieces + 1))),
        .change(request(words: " \n")),
        .change(request(words: String(repeating: "a", count: ChangeRequest.maximumWords + 1))),
        .change(request(items: [])), .change(request(items: ["sofa-1", "sofa-1"])), .change(request(items: [""])),
        .change(request(items: (0...ChangeRequest.maximumItems).map { "chair-\($0)" })),
        .changeAction(ChangeAction(.keep)), .changeAction(ChangeAction(.begin, changeID: id)),
        .changeAction(ChangeAction(.allow)), .changeAction(ChangeAction(.allow, cents: -1)),
        .changeAction(ChangeAction(.allow, cents: ChangeTerms.maximumCents + 1)),
        .changeAction(ChangeAction(.keep, changeID: id, cents: 100)),
        .changeAction(ChangeAction(.choose, changeID: id)),
        .changeState(state(.asking)), .changeState(state(.shown, choices: [ChangeState.Choice(id: 1, title: "A")])),
        .changeState(
            state(.asking, choices: [ChangeState.Choice(id: 1, title: "A"), ChangeState.Choice(id: 1, title: "B")])),
        .changeState(state(line: String(repeating: "a", count: ChangeState.maximumLine + 1))),
        .changeState(
            state(
                .shown,
                product: ChangeState.Product(
                    name: "A", thumbnail: Data(repeating: 0, count: ChangeState.maximumThumbnail + 1)))),
        .changeState(
            state(
                .shown,
                product: ChangeState.Product(
                    name: "A", notes: Array(repeating: "b", count: ChangeState.maximumNotes + 1)))),
        .changeTerms(ChangeTerms(modelCents: 30, offers: [], usual: nil, left: nil, monthLeft: 0)),
        .changeTerms(ChangeTerms(modelCents: 30, offers: [100, 100], usual: nil, left: nil, monthLeft: 0)),
        .changeTerms(ChangeTerms(modelCents: -30, offers: [100], usual: nil, left: nil, monthLeft: 0)),
    ]

    @Test(arguments: refused.indices)
    func whatPassesACapIsRefused(_ index: Int) {
        #expect(throws: LinkError.self) { try LinkMessageTests.roundTrip(Self.refused[index]) }
    }

    @Test func theFullestStateFitsInAMessage() throws {
        let picture = Data(repeating: 0xFF, count: ChangeState.maximumThumbnail)
        let choices = (0..<ChangeState.maximumChoices).map {
            ChangeState.Choice(id: $0, title: "Photo", thumbnail: picture)
        }
        let state = Self.state(
            .asking, product: ChangeState.Product(name: "A", thumbnail: picture), choices: choices)
        #expect(try LinkMessageTests.roundTrip(.changeState(state)) == .changeState(state))
    }

    @Test func nothingIsWrittenThatAnOlderBuildWasNotSent() throws {
        func text(_ message: LinkMessage) throws -> String {
            String(decoding: try ContractCoding.encoder.encode(message), as: UTF8.self)
        }
        let scene = try text(.scene(try sampleScene()))
        #expect(!scene.contains("\"proposed\""))
        #expect(!scene.contains("takesChanges"))
        #expect(!(try text(.shown(sendID: Self.id, finishes: true)).contains("changes")))
        var changed = try sampleScene()
        changed.proposed = ["sofa-1"]
        changed.takesChanges = true
        #expect(try LinkMessageTests.roundTrip(.scene(changed)) == .scene(changed))
        changed.proposed = ["no-such-item"]
        #expect(throws: LinkError.self) { try LinkMessageTests.roundTrip(.scene(changed)) }
    }

    /// A newer build's phase is a message this build cannot read, which the link passes over (decision 861).
    @Test func aPhaseThisBuildDoesNotKnowIsPassedOver() async throws {
        let (mac, headset) = MemoryByteStream.pair()
        let sender = LinkChannel(stream: mac, workFolder: try temporaryFolder())
        let receiver = LinkChannel(stream: headset, workFolder: try temporaryFolder())
        let json = String(
            decoding: try ContractCoding.encoder.encode(LinkMessage.changeState(Self.state())), as: UTF8.self)
        let newer = Data(json.replacingOccurrences(of: "working", with: "dreaming").utf8)
        try await mac.write(
            FrameHeader(kind: .message, jsonLength: newer.count, bodyLength: 0).encoded() + newer)
        try await sender.send(.stop)
        guard case .unreadable(let message) = try await receiver.receive() else {
            Issue.record("a phase this build does not know was read")
            return
        }
        #expect(message.type == "changeState")
        #expect(try await receiver.receive() == .message(.stop))
    }

    // MARK: Frames kept whole

    /// Holds its first write past the first until released, as slow Wi-Fi does in the middle of a model.
    final class HeldStream: ByteStream {
        let inner: MemoryByteStream
        private let writes = Mutex(0)
        private let gate = AsyncStream.makeStream(of: Void.self)
        private let reached = AsyncStream.makeStream(of: Void.self)

        init(_ inner: MemoryByteStream) { self.inner = inner }

        func waitUntilHeld() async { for await _ in reached.stream { return } }

        func release() { gate.continuation.finish() }

        func write(_ data: Data) async throws(LinkError) {
            let number = writes.withLock { count in
                count += 1
                return count
            }
            if number == 2 {
                reached.continuation.finish()
                for await _ in gate.stream {}
            }
            try await inner.write(data)
        }

        func read(upTo maximum: Int) async throws(LinkError) -> Data { try await inner.read(upTo: maximum) }

        func close() async { await inner.close() }
    }

    @Test func aMessageSentDuringAModelArrivesAfterItWhole() async throws {
        let source = try temporaryFolder()
        let (file, header) = try LinkChannelTests.madeUpModel(bytes: 3 * 1024 * 1024, in: source)
        let (mac, headset) = MemoryByteStream.pair()
        let held = HeldStream(mac)
        let sender = LinkChannel(stream: held, workFolder: source)
        let receiver = LinkChannel(stream: headset, workFolder: try temporaryFolder())
        #expect(await receiver.lastHeard == nil)
        async let model: Void = sender.sendModel(header, from: file)
        await held.waitUntilHeld()
        // In the middle of the model: its header is written and its first bytes are not.
        async let first: Void = sender.send(.changeState(Self.state()))
        async let second: Void = sender.send(.changeTerms(Self.terms))
        try await Task.sleep(for: .milliseconds(50))
        held.release()
        guard case .model(let received, _) = try await receiver.receive() else {
            Issue.record("the model did not arrive first")
            return
        }
        #expect(received == header)
        #expect(await receiver.lastHeard != nil)
        let after = [try await receiver.receive(), try await receiver.receive()]
        #expect(after.contains(.message(.changeState(Self.state()))))
        #expect(after.contains(.message(.changeTerms(Self.terms))))
        try await model
        try await first
        try await second
    }

    // MARK: Sessions

    /// A Mac's session and the headset's end of it, driven by the test.
    static func session(deadline: Duration = .seconds(30)) async throws -> (AnchoredLinkSession, LinkChannel) {
        let (mac, headset) = MemoryByteStream.pair()
        let session = AnchoredLinkSession(
            channel: LinkChannel(stream: mac, workFolder: try temporaryFolder()), answerDeadline: deadline)
        await session.begin()
        return (session, LinkChannel(stream: headset, workFolder: try temporaryFolder()))
    }

    @Test func aChangeDuringASendIsNoAnswerToIt() async throws {
        let (session, headset) = try await Self.session()
        var scene = try sampleScene()
        scene.models = []
        let sent = scene
        let shown = Task { try await session.send(sent, files: [:]) }
        #expect(try await headset.receive() == .message(.scene(sent)))
        try await headset.send(.change(Self.request()))
        try await headset.send(.needModels(digests: [], images: []))
        try await headset.send(.changeAction(ChangeAction(.begin)))
        try await headset.send(.shown(sendID: sent.sendID, finishes: true, changes: true))
        #expect(try await shown.value == ShownAnswer(finishes: true, changes: true))
        var changes = session.changes.makeAsyncIterator()
        #expect(await changes.next() == .request(Self.request()))
        #expect(await changes.next() == .action(ChangeAction(.begin)))
    }

    @Test func aChangeDoesNotExtendTheWaitForAnAnswer() async throws {
        let (session, headset) = try await Self.session(deadline: .milliseconds(300))
        var scene = try sampleScene()
        scene.models = []
        let sent = scene
        let shown = Task { try await session.send(sent, files: [:]) }
        _ = try await headset.receive()
        let talking = Task {
            for _ in 0..<200 {
                try await headset.send(.changeAction(ChangeAction(.begin)))
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        defer { talking.cancel() }
        await #expect(throws: LinkError.timedOut) { _ = try await shown.value }
    }

    @Test func aHeadsetThatOnlyAskedForAChangeHasNotAnsweredTheScene() async throws {
        let (session, headset) = try await Self.session()
        let sent = try sampleScene()
        let shown = Task { try await session.send(sent, files: [:]) }
        _ = try await headset.receive()
        try await headset.send(.changeAction(ChangeAction(.begin)))
        await headset.close()
        await #expect(throws: LinkError.closedBeforeAnswer) { _ = try await shown.value }
    }

    @Test func aChangeBetweenSendsIsKeptAndTheStreamEndsWithTheLink() async throws {
        let (session, headset) = try await Self.session()
        try await headset.send(.change(Self.request()))
        var changes = session.changes.makeAsyncIterator()
        #expect(await changes.next() == .request(Self.request()))
        try await session.say(.terms(Self.terms))
        #expect(try await headset.receive() == .message(.changeTerms(Self.terms)))
        await session.stop()
        #expect(await changes.next() == nil)
        await #expect(throws: LinkError.self) { try await session.say(.terms(Self.terms)) }
    }

    @Test func theHeadsetAndTheMacTalkOfChanges() async throws {
        let rig = try await LinkSessionTests.Rig()
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        await #expect(throws: LinkError.closed) { try await rig.server.say(.request(Self.request())) }
        #expect(await rig.server.lastHeard() == nil)
        let session = try await rig.session()
        #expect(await events.next() == .connected(macName: "Made-up Mac"))
        try await rig.server.say(.request(Self.request()))
        var changes = session.changes.makeAsyncIterator()
        #expect(await changes.next() == .request(Self.request()))
        try await session.say(.state(Self.state()))
        #expect(await events.next() == .change(.state(Self.state())))
        let thumb = PieceThumb(pieceID: "made-up-sofa", isUp: false)
        let thumbs = PieceThumbs(offered: ["made-up-sofa"], down: ["made-up-sofa"])
        try await rig.server.say(.thumb(thumb))
        #expect(await changes.next() == .thumb(thumb))
        try await session.say(.thumbs(thumbs))
        #expect(await events.next() == .change(.thumbs(thumbs)))
        #expect(await rig.server.lastHeard() != nil)
        // This headset has not said it takes changes.
        let (scene, files) = try await rig.scene()
        #expect(try await session.send(scene, files: files) == ShownAnswer(finishes: true, changes: false))
    }
}
