import AtelierCore
import Foundation

/// Change Pieces, while it is open (decision 2115): the piece looked at, what the owner is saying of it, and where each
/// change stands. It holds no time of its own and sends nothing: the app tells it what was heard and when, and
/// `HeadsetModel` sends what it returns.
public struct PieceChanging: Sendable, Equatable {
    /// How long the owner pauses for a sentence to be over, in seconds.
    public static let pause = 1.5
    /// How long it listens with nothing heard.
    public static let patience = 12.0
    /// How long the Mac may say nothing of a change it is working on.
    public static let silence = 20.0

    public enum Voice: Sendable, Equatable {
        case off
        /// The number of the listening, so that each is a new one to the app; when it began is `listeningSince`, which
        /// moves without starting another.
        case listening(Int)
        /// The owner types in the window opened for it.
        case typing
    }

    /// One change, by what the Mac last said of it.
    public struct Change: Sendable, Equatable {
        public var state: ChangeState
        var heardAt: Date
    }

    public enum Button: String, Sendable, Equatable, CaseIterable, Identifiable {
        case speak, type, stopListening, keep, another, undo, turn, cancel
        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .speak: "Speak"
            case .type: "Type"
            case .stopListening: "Stop Listening"
            case .keep: "Keep"
            case .another: "Another"
            case .undo: "Undo"
            case .turn: "Turn"
            case .cancel: "Cancel"
            }
        }
    }

    /// The piece pinched, and those that change with it.
    public private(set) var focus: String?
    public private(set) var selection: [String] = []
    /// The real piece `focus` stands for in the room shown; nil for a plain one, or one taken away.
    private var pieceID: String?
    public private(set) var voice = Voice.off
    /// What has been heard of the sentence so far.
    public private(set) var heard = ""
    private var lastHeard: Date?
    private var listenings = 0
    private var listeningSince = Date.distantPast
    /// The changes, oldest first.
    public private(set) var changes: [Change] = []
    /// Those a newer request took the pieces of, whose late words are passed over.
    private var replaced: Set<UUID> = []
    public private(set) var terms: ChangeTerms?
    /// The pieces that may have a thumb, and those that do; nil from a Mac that keeps none (decision 2121).
    public private(set) var thumbs: PieceThumbs?
    /// The owner is choosing to allow more than they have.
    public private(set) var isAllowingMore = false

    public init() {}

    // MARK: Choosing a piece

    /// The owner pinched `itemID`: it and its like are chosen, or the pieces of its change, and it listens.
    public mutating func select(_ itemID: String, in layout: Layout, at time: Date) {
        let open = changes.last { $0.state.itemIDs.contains(itemID) && $0.state.phase != .ended }
        // One a change took away is chosen by its change, to keep that or undo it.
        guard layout.item(itemID) != nil || open != nil else { return }
        focus = itemID
        shows(layout)
        selection = open?.state.itemIDs ?? layout.matchingSet(of: itemID)
        // A question is answered with its buttons.
        if open?.state.phase == .asking { stopListening() } else { listen(at: time) }
    }

    /// `layout` is the one in the room now, where the chosen item may stand for another piece.
    mutating func shows(_ layout: Layout) { pieceID = focus.flatMap { layout.item($0)?.pieceID } }

    public mutating func deselect() {
        stopListening()
        focus = nil
        pieceID = nil
        selection = []
    }

    // MARK: Speaking

    public var isListening: Bool {
        if case .listening = voice { true } else { false }
    }

    public mutating func listen(at time: Date) {
        guard !selection.isEmpty else { return }
        listenings += 1
        listeningSince = time
        voice = .listening(listenings)
        heard = ""
        lastHeard = nil
    }

    public mutating func type() {
        guard !selection.isEmpty else { return }
        stopListening()
        voice = .typing
    }

    public mutating func stopListening() {
        voice = .off
        heard = ""
        lastHeard = nil
    }

    /// What the app's transcription has of the sentence so far.
    public mutating func hear(_ words: String, at time: Date) {
        guard isListening, words != heard else { return }
        heard = words
        lastHeard = time
    }

    /// The sentence, once the owner has paused after it; and it stops listening when nothing is said.
    public mutating func sentence(at time: Date) -> String? {
        guard isListening else { return nil }
        let words = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let lastHeard else {
            if time.timeIntervalSince(listeningSince) >= Self.patience { stopListening() }
            return nil
        }
        guard time.timeIntervalSince(lastHeard) >= Self.pause else { return nil }
        stopListening()
        return words
    }

    /// What to send for `words` about the chosen pieces: an action for one of the fixed phrases about a change, else a
    /// request, whose pieces are muted at once. Nil for no words, or a phrase with nothing to act on.
    public mutating func say(_ words: String, id: UUID, sendID: UUID, at time: Date) -> HeadsetChange? {
        stopListening()
        let words = String(
            words.trimmingCharacters(in: .whitespacesAndNewlines).prefix(ChangeRequest.maximumWords))
        guard !words.isEmpty, !selection.isEmpty else { return nil }
        if let isUp = SpokenPhrases.isLiked(in: words), let thumb = give(isUp) { return .thumb(thumb) }
        if let kind = SpokenPhrases.action(in: words) {
            if let state = current?.state, state.phase != .ended,
                state.phase != .kept || [.undo, .restore].contains(kind)
            {
                // Of a change kept, only the last step can be taken back.
                return .action(ChangeAction(state.phase == .kept ? .undo : kind, changeID: state.id))
            }
            // With no change open, "turn it around" and "another one" are requests like any other.
            guard [.turn, .another].contains(kind) else { return nil }
        }
        // The piece pinched first, which "just this one" means.
        let itemIDs = selection.filter { $0 == focus } + selection.filter { $0 != focus }
        for change in changes where !Set(change.state.itemIDs).isDisjoint(with: itemIDs) {
            replaced.insert(change.state.id)
        }
        let canUndo = current?.state.canUndo == true && current?.state.phase != .kept
        changes.removeAll { replaced.contains($0.state.id) }
        changes.append(
            Change(
                state: ChangeState(
                    id: id, itemIDs: itemIDs, phase: .working, line: PieceChangingText.sent, canUndo: canUndo),
                heardAt: time))
        return .request(ChangeRequest(id: id, sendID: sendID, itemIDs: itemIDs, words: words))
    }

    // MARK: Thumbs

    /// Whether the chosen piece may have a thumb: it stands for a real one, there to be seen.
    public var takesThumb: Bool { pieceID.map { thumbs?.offered.contains($0) == true } ?? false }

    /// The chosen piece's thumb.
    public var isUp: Bool? { pieceID.flatMap { thumbs?.isUp($0) } }

    /// Gives the chosen piece a thumb, lit at once; nil when they may have none.
    mutating func give(_ isUp: Bool?) -> PieceThumb? {
        guard takesThumb, let pieceID else { return nil }
        let thumb = PieceThumb(pieceID: pieceID, isUp: isUp)
        thumbs = thumbs?.giving(thumb)
        return thumb
    }

    /// A thumb's button pinched: the one lit goes out, and the other takes its place.
    public mutating func pressThumb(up: Bool) -> PieceThumb? { give(isUp == up ? nil : up) }

    // MARK: The Mac

    public mutating func received(_ said: MacChange, at time: Date) {
        switch said {
        case .terms(let terms): self.terms = terms
        case .thumbs(let thumbs): self.thumbs = thumbs
        case .state(let state):
            guard !replaced.contains(state.id) else { return }
            let change = Change(state: state, heardAt: time)
            if let index = changes.firstIndex(where: { $0.state.id == state.id }) {
                changes[index] = change
            } else {
                // One the Mac kept while the headset was away.
                changes.append(change)
            }
            // "Just this one" narrows the set the Mac works on.
            if let focus, state.itemIDs.contains(focus), selection != state.itemIDs, current?.state.id == state.id {
                selection = state.itemIDs
            }
            if state.phase == .asking, current?.state.id == state.id { stopListening() }
        }
    }

    /// Something of the link arrived, as a model does for a while: a Mac sending one is not silent.
    public mutating func linkHeard(at time: Date) {
        for index in changes.indices where changes[index].state.phase == .working {
            if time.timeIntervalSince(changes[index].heardAt) >= 2 { changes[index].heardAt = time }
        }
    }

    /// Takes the owner's amount, once: the question goes before the Mac's answer comes, so a second tap allows no more.
    public mutating func allow(_ cents: Int) -> Bool {
        guard offers.contains(cents), var allowed = terms else { return false }
        allowed.left = (allowed.left ?? 0) + cents
        terms = allowed
        isAllowingMore = false
        return true
    }

    public mutating func askForMore() { isAllowingMore = terms?.left != nil }

    /// The amounts to choose from now; none when nothing is asked.
    public var offers: [Int] {
        guard let terms else { return [] }
        if asksAmount { return terms.offers }
        return isAllowingMore ? terms.offers.filter { $0 > 0 } : []
    }

    /// Gives up what the Mac has said nothing of for `silence` seconds.
    public mutating func checkSilence(at time: Date) {
        for index in changes.indices where changes[index].state.phase == .working {
            if time.timeIntervalSince(changes[index].heardAt) >= Self.silence {
                fail(index, PieceChangingText.silent)
            }
        }
    }

    /// Listening has begun, once the microphone and the language are ready.
    public mutating func listeningBegan(at time: Date) {
        if isListening, heard.isEmpty { listeningSince = time }
    }

    /// The connection dropped: nothing is being worked out as far as the owner can see. The Mac says where each change
    /// stands when it is back.
    public mutating func disconnected() {
        for index in changes.indices where [.working, .asking].contains(changes[index].state.phase) {
            fail(index, PieceChangingText.disconnected)
        }
    }

    private mutating func fail(_ index: Int, _ line: String) {
        changes[index].state.phase = .failed
        changes[index].state.line = line
        changes[index].state.choices = nil
    }

    // MARK: What is drawn

    /// The pieces drawn gray and faint, each with a spinner: those being worked on or asked about.
    public var muted: Set<String> {
        Set(changes.filter { [.working, .asking].contains($0.state.phase) }.flatMap(\.state.itemIDs))
    }

    /// The pieces with a spinner: those being worked on.
    public var spinning: Set<String> {
        Set(changes.filter { $0.state.phase == .working }.flatMap(\.state.itemIDs))
    }

    /// The pieces of changes neither kept nor over.
    var open: Set<String> {
        Set(changes.filter { ![.kept, .ended].contains($0.state.phase) }.flatMap(\.state.itemIDs))
    }

    /// The chosen pieces' change.
    public var current: Change? {
        guard let focus else { return nil }
        return changes.last { $0.state.itemIDs.contains(focus) }
    }

    /// The card's buttons, the first the one most wanted.
    public func buttons(isConnected: Bool) -> [Button] {
        guard focus != nil, isConnected else { return [] }
        if isListening { return [.stopListening, .type] }
        guard let state = current?.state else { return [.speak, .type] }
        switch state.phase {
        case .working: return [.cancel]
        case .asking: return []
        case .shown: return [.keep, .another, .undo] + (state.product == nil ? [] : [.turn]) + [.speak, .type]
        case .kept: return (state.canUndo ? [.undo] : []) + [.speak, .type]
        case .failed: return (state.canUndo ? [.keep, .undo] : []) + [.speak, .type]
        case .ended: return [.speak, .type]
        }
    }

    /// The action of `button` on the chosen pieces' change; nil for one that is the headset's own.
    public func action(of button: Button) -> ChangeAction? {
        guard let id = current?.state.id else { return nil }
        switch button {
        case .keep: return ChangeAction(.keep, changeID: id)
        case .another: return ChangeAction(.another, changeID: id)
        case .undo: return ChangeAction(.undo, changeID: id)
        case .turn: return ChangeAction(.turn, changeID: id)
        case .cancel: return ChangeAction(.cancel, changeID: id)
        case .speak, .type, .stopListening: return nil
        }
    }

    /// Whether the owner has still to say what may be spent.
    public var asksAmount: Bool { terms.map { $0.left == nil && $0.modelCents > 0 } ?? false }
}

/// The words of Change Pieces, but for those the Mac sends.
public enum PieceChangingText {
    public static let title = "Change Pieces"
    public static let like = "I Like It"
    public static let dislike = "I Don\u{2019}t Like It"
    public static let entry = "Look at a piece and pinch, then say how you would like it changed."
    public static let sent = "Sent to your Mac…"
    public static let listening = "Listening…"
    public static let silent = "Your Mac stopped answering. Ask again in a moment."
    public static let disconnected = "Your Mac disconnected. It comes back on its own when it can."
    public static let notConnected = "Connect your Mac to change pieces."
    public static let more = "Allow More\u{2026}"
    public static let typePrompt = "How would you like it changed?"

    /// The card's title: the piece's name, and how many like it change too.
    public static func title(_ name: String, count: Int) -> String {
        count > 1 ? "\(name), and \(count - 1) more like it" : name
    }

    public static func amount(_ terms: ChangeTerms) -> String {
        "Some products need a 3D model made, about \(dollars(terms.modelCents)) each. How much may be spent on models "
            + "this time? \(dollars(terms.monthLeft)) is left this month."
    }

    public static func offer(_ cents: Int) -> String { cents == 0 ? "Free Ones Only" : dollars(cents) }

    /// What is left to spend; nil before an amount is chosen and where nothing costs anything.
    public static func left(_ terms: ChangeTerms) -> String? {
        guard terms.modelCents > 0, let left = terms.left else { return nil }
        return left == 0 ? "Free models only." : "\(dollars(left)) left to spend on models."
    }

    /// "$3", or "$0.30".
    static func dollars(_ cents: Int) -> String {
        cents % 100 == 0 ? "$\(cents / 100)" : "$\(cents / 100)." + (cents % 100 < 10 ? "0" : "") + "\(cents % 100)"
    }
}
