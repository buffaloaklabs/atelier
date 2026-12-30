import AtelierCore
import DrawingRoomLink
import Foundation
import Testing

@testable import AtelierVisionKit

/// Change Pieces in `HeadsetModel` over the memory network (decision 2115), a made-up Mac at the other end: no
/// microphone, no headset, and nothing worked out.
@MainActor
final class HeadsetChangingTests {
    let placing: HeadsetPlacementTests
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    init() throws {
        placing = try HeadsetPlacementTests()
    }

    private func send(
        _ layout: Layout, proposed: [String]? = nil, takesChanges: Bool? = true, over session: AnchoredLinkSession,
        to model: HeadsetModel
    ) async throws {
        var made = try await SceneMessage.make(
            room: try visionFixtures.room("living-rect").validated(), layout: layout, layoutName: layout.name,
            invalidSummary: nil, pieceModels: [:], digests: ModelDigests()
        ).scene
        made.proposed = proposed
        made.takesChanges = takesChanges
        let sendID = made.sendID
        try await session.send(made, files: [:])
        #expect(try await placing.rig.eventually { model.scene?.message.sendID == sendID })
    }

    /// `living-rect/good` anchored, and the Mac's end of the link.
    private func anchored(takesChanges: Bool? = true) async throws -> (HeadsetModel, AnchoredLinkSession) {
        let model = placing.rig.model()
        let session = try await placing.rig.paired(model)
        try await send(placing.goodLayout(), takesChanges: takesChanges, over: session, to: model)
        try await placing.anchor(model)
        return (model, session)
    }

    @Test func itIsOfferedOnlyInAnAnchoredRoomByAMacThatMakesChanges() async throws {
        let (old, _) = try await anchored(takesChanges: nil)
        #expect(!old.canChangePieces)
        old.startChanging()
        #expect(old.changing == nil)
    }

    @Test func aRequestIsSentAndItsAnswerShownAndTheModesExcludeEachOther() async throws {
        let (model, session) = try await anchored()
        var heard = session.changes.makeAsyncIterator()
        #expect(model.canChangePieces && model.canPlacePieces)
        model.startChanging()
        #expect(!model.canPlacePieces)
        #expect(await heard.next() == .action(ChangeAction(.begin)))
        try await session.say(
            .terms(ChangeTerms(modelCents: 30, offers: [0, 100], usual: nil, left: nil, monthLeft: 500)))
        #expect(try await placing.rig.eventually { model.changing?.asksAmount == true })
        model.changeAllow(75)
        model.changeAllow(100)
        #expect(await heard.next() == .action(ChangeAction(.allow, cents: 100)))

        model.changeSelect("sofa-1", owner: .zero, at: now)
        #expect(model.changeCardPoint != nil && model.changeTitle == "Three-seat sofa")
        model.changeHeard("something greener", at: now)
        model.changeTick(at: now.addingTimeInterval(2))
        guard case .request(let request)? = await heard.next() else {
            Issue.record("no request came")
            return
        }
        #expect(request.itemIDs == ["sofa-1"] && request.words == "something greener")
        #expect(request.sendID == model.scene?.message.sendID)
        #expect(model.changing?.muted == ["sofa-1"])
        try await session.say(
            .state(ChangeState(id: request.id, itemIDs: ["sofa-1"], phase: .shown, line: "Here", canUndo: true)))
        #expect(try await placing.rig.eventually { model.changing?.muted.isEmpty == true })
        model.changePress(.keep)
        #expect(await heard.next() == .action(ChangeAction(.keep, changeID: request.id)))
        model.stopChanging()
        #expect(await heard.next() == .action(ChangeAction(.finish)))
        #expect(model.changing == nil && model.changeCardPoint == nil && model.canPlacePieces)
    }

    @Test func aPieceTakenAwayStaysFaintAndAnUnkeptSceneIsNotSaved() async throws {
        let (model, session) = try await anchored()
        let store = SceneStore(folder: placing.rig.supportFolder)
        let saved = store.load()?.message.sendID
        #expect(saved == model.scene?.message.sendID)
        model.startChanging()
        model.changeSelect("sofa-1", owner: nil, at: now)
        model.changeSay("Take it away", at: now)
        let id = try #require(model.changing?.current?.state.id)
        var without = try placing.goodLayout()
        without.items.removeAll { $0.id == "sofa-1" }
        try await send(without, proposed: ["armchair-1"], over: session, to: model)
        #expect(model.fadedPieces.map(\.itemID) == ["sofa-1"])
        #expect(store.load()?.message.sendID == saved)
        // Sent again, it stays; undone, it is a piece of the room again.
        try await send(without, over: session, to: model)
        #expect(model.fadedPieces.count == 1)
        try await send(placing.goodLayout(), over: session, to: model)
        #expect(model.fadedPieces.isEmpty)
        try await send(without, over: session, to: model)
        try await session.say(.state(ChangeState(id: id, itemIDs: ["sofa-1"], phase: .kept, line: "Kept.")))
        #expect(try await placing.rig.eventually { model.fadedPieces.isEmpty })
    }

    @Test func aDroppedConnectionGivesThePiecesBackAndAnotherLayoutEndsTheMode() async throws {
        let (model, session) = try await anchored()
        model.startChanging()
        model.changeSelect("sofa-1", owner: nil, at: now)
        model.changeSay("Something greener", at: now)
        #expect(model.changing?.muted == ["sofa-1"])
        await session.stop()
        #expect(try await placing.rig.eventually { !model.isConnected })
        #expect(model.changing?.muted.isEmpty == true)
        #expect(model.changing?.current?.state.line == PieceChangingText.disconnected)
        model.changeSay("Something greener", at: now)
        #expect(model.changing?.muted.isEmpty == true)
    }

    @Test func anotherLayoutOfTheRoomEndsTheMode() async throws {
        let (model, session) = try await anchored()
        model.startChanging()
        try await send(placing.goodLayout("no-lamps"), over: session, to: model)
        #expect(model.changing == nil)
    }
}
