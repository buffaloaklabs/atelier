import AtelierCore
import DrawingRoomLink
import Foundation

/// Change Pieces (decision 2115): the owner chooses a piece in the room and says how it should change, and the Mac works
/// it out. The mode excludes aligning and placing.
extension HeadsetModel {
    /// The room is anchored, a Mac that makes changes is connected, and nothing else is going on.
    public var canChangePieces: Bool {
        guard case .anchored = alignment.phase, placement == nil, isConnected, let message = scene?.message else {
            return false
        }
        return message.takesChanges == true && message.layout.items.contains(where: PieceChanging.canChange)
    }

    public func startChanging() {
        guard changing == nil, canChangePieces else { return }
        changing = PieceChanging()
        changingLayoutID = scene?.message.layout.id
        say(.action(ChangeAction(.begin)))
    }

    /// Ends the mode. What is not kept stays shown, and the Mac offers to keep or discard it.
    public func stopChanging() {
        guard changing != nil else { return }
        changing = nil
        changingLayoutID = nil
        fadedPieces = []
        changeCardPoint = nil
        if isConnected { say(.action(ChangeAction(.finish))) }
    }

    // MARK: The owner's actions

    /// The owner pinched `itemID`; `owner` is where they stand in the world, which the card is put toward.
    public func changeSelect(_ itemID: String, owner: Vec2?, at time: Date = Date()) {
        guard let layout = scene?.message.layout else { return }
        changing?.select(itemID, in: layout, at: time)
        placeChangeCard(owner: owner)
    }

    public func changeDeselect() {
        changing?.deselect()
        changeCardPoint = nil
    }

    public func changeHeard(_ words: String, at time: Date = Date()) {
        changing?.hear(words, at: time)
    }

    /// Called a few times a second while the mode is open: sends a finished sentence, and gives up a silent Mac.
    public func changeTick(at time: Date = Date()) {
        guard var session = changing else { return }
        let words = session.sentence(at: time)
        session.checkSilence(at: time)
        if session != changing { changing = session }
        if let words { changeSay(words, at: time) }
    }

    /// `changeTick`, told first whether the link brings anything: while a large model comes, no message can.
    public func changeWatch() async {
        if let last = await server.lastHeard(), ContinuousClock.now - last < .seconds(2) {
            changing?.linkHeard(at: Date())
        }
        changeTick()
    }

    public func changeListeningBegan(at time: Date = Date()) { changing?.listeningBegan(at: time) }

    public func changeSay(_ words: String, at time: Date = Date()) {
        guard isConnected, let sendID = scene?.message.sendID,
            let said = changing?.say(words, id: UUID(), sendID: sendID, at: time)
        else { return }
        say(said)
    }

    public func changePress(_ button: PieceChanging.Button, at time: Date = Date()) {
        switch button {
        case .speak: changing?.listen(at: time)
        case .type: changing?.type()
        case .stopListening: changing?.stopListening()
        default: if let action = changing?.action(of: button) { say(.action(action)) }
        }
    }

    /// The window for typing closed with nothing sent.
    public func changeStopTyping() {
        if changing?.voice == .typing { changing?.stopListening() }
    }

    public func changeChoose(_ choice: Int) {
        guard let state = changing?.current?.state, state.phase == .asking else { return }
        say(.action(ChangeAction(.choose, changeID: state.id, choice: choice)))
    }

    public func changeAllow(_ cents: Int) {
        guard isConnected, changing?.allow(cents) == true else { return }
        say(.action(ChangeAction(.allow, cents: cents)))
    }

    public func changeAskForMore() { changing?.askForMore() }

    // MARK: What the app draws

    /// The chosen piece's name for the card.
    public var changeTitle: String? {
        guard let changing, let focus = changing.focus else { return nil }
        let name =
            changing.current?.state.product?.name ?? scene?.message.layout.item(focus)?.name
            ?? fadedPieces.first { $0.itemID == focus }.map { _ in PieceChangingText.removed }
        return name.map { PieceChangingText.title($0, count: changing.selection.count) }
    }

    /// Puts the card over the chosen piece, or, over one too tall, at the owner's side of it at about eye height. It
    /// stays there while the piece changes.
    private func placeChangeCard(owner: Vec2?) {
        guard let focus = changing?.focus, let piece = (pieces + fadedPieces).first(where: { $0.itemID == focus })
        else {
            changeCardPoint = nil
            return
        }
        changeCardPoint = PieceChanging.cardPoint(of: piece, owner: owner.flatMap(roomPoint))
    }

    // MARK: The scene and the Mac

    /// A scene replaced the one before it: pieces a change took away stay, faint, until it is kept or undone.
    func updateChanging(previous: [PlacedPiece]) {
        guard let session = changing, let message = scene?.message else { return }
        guard message.takesChanges == true, message.layout.id == changingLayoutID else {
            // Another layout's pieces say nothing of the changes of this one.
            stopChanging()
            return
        }
        keepFaded(from: previous + fadedPieces, session: session)
        if changesNeedSaying {
            changesNeedSaying = false
            say(.action(ChangeAction(.begin)))
        }
    }

    private func keepFaded(from pieces: [PlacedPiece], session: PieceChanging) {
        let here = Set(self.pieces.map(\.itemID))
        var kept: [String: PlacedPiece] = [:]
        for piece in pieces where session.open.contains(piece.itemID) && !here.contains(piece.itemID) {
            if kept[piece.itemID] == nil { kept[piece.itemID] = piece }
        }
        let faded = kept.values.sorted { $0.itemID < $1.itemID }
        if faded != fadedPieces { fadedPieces = faded }
    }

    func changeReceived(_ said: MacChange, at time: Date = Date()) {
        guard changing != nil else { return }
        changing?.received(said, at: time)
        if let changing { keepFaded(from: fadedPieces, session: changing) }
    }

    func changeDisconnected() {
        guard changing != nil else { return }
        changing?.disconnected()
        changesNeedSaying = true
    }
}

extension PieceChangingText {
    public static let removed = "Removed piece"
}

extension PieceChanging {
    /// How far over a piece its card is centered, and the highest it goes, in meters.
    static let cardRise = 0.32
    static let highestCard = 1.7
    static let sideCardHeight = 1.35

    /// Where `piece`'s card is centered, in the room's frame; `owner` is where they stand in it.
    public static func cardPoint(of piece: PlacedPiece, owner: Vec2?) -> SIMD3<Double> {
        let base = piece.pose.translation
        let over = base.y + piece.pose.boxHeight + cardRise
        if over <= highestCard { return SIMD3(base.x, over, base.z) }
        // One hung from the ceiling has room under it.
        if base.y - cardRise >= sideCardHeight { return SIMD3(base.x, base.y - cardRise, base.z) }
        guard let owner else { return SIMD3(base.x, sideCardHeight, base.z) }
        let away = owner - Vec2(x: base.x, z: base.z)
        guard away.length > 1e-6 else { return SIMD3(base.x, sideCardHeight, base.z) }
        let direction = away * (1 / away.length)
        // How far the piece reaches that way.
        let local = direction.rotated(byDegrees: -piece.pose.yawDegrees)
        let reach = (abs(local.x) * piece.size.width + abs(local.z) * piece.size.depth) / 2 + 0.1
        return SIMD3(base.x + direction.x * reach, sideCardHeight, base.z + direction.z * reach)
    }
}
