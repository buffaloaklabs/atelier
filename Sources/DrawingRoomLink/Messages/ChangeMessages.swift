import Foundation

/// A change to a piece asked for in the headset (decision 2107): the owner's words about one item or one matching set,
/// which the Mac works out. Everything the headset says is checked against these caps before it is used.
public struct ChangeRequest: Codable, Sendable, Equatable {
    public static let maximumWords = 500
    public static let maximumItems = 12

    /// Names the change in every later message about it.
    public var id: UUID
    /// The scene the owner was looking at.
    public var sendID: UUID
    public var itemIDs: [String]
    public var words: String

    public init(id: UUID, sendID: UUID, itemIDs: [String], words: String) {
        self.id = id
        self.sendID = sendID
        self.itemIDs = itemIDs
        self.words = words
    }

    func check() throws(LinkError) {
        try Self.check(itemIDs)
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw .malformed("a change says nothing")
        }
        guard words.count <= Self.maximumWords else {
            throw .malformed("a change's words are \(words.count) characters")
        }
    }

    static func check(_ itemIDs: [String]) throws(LinkError) {
        guard !itemIDs.isEmpty, itemIDs.count <= maximumItems, Set(itemIDs).count == itemIDs.count else {
            throw .malformed("a change names \(itemIDs.count) items, or one twice")
        }
        guard itemIDs.allSatisfy({ !$0.isEmpty && $0.count <= 80 }) else {
            throw .malformed("a change names an item by no ID or too long a one")
        }
    }
}

/// What the owner does with changes in the headset (decision 2107).
public struct ChangeAction: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Change Pieces was opened: the Mac answers with its `ChangeTerms`. Names no change.
        case begin
        /// Change Pieces was closed. Names no change.
        case finish
        /// May spend `cents` more on models. Names no change.
        case allow
        case keep
        /// Back to what was shown before.
        case undo
        /// Back to the last kept piece.
        case restore
        case another
        case turn
        case cancel
        /// Takes `choice` of what the Mac asked.
        case choose

        var namesAChange: Bool {
            switch self {
            case .begin, .finish, .allow: false
            default: true
            }
        }
    }

    public var kind: Kind
    public var changeID: UUID?
    /// United States cents, one of the amounts the Mac offered; `allow` alone.
    public var cents: Int?
    /// The ID of one of the state's choices; `choose` alone.
    public var choice: Int?

    public init(_ kind: Kind, changeID: UUID? = nil, cents: Int? = nil, choice: Int? = nil) {
        self.kind = kind
        self.changeID = changeID
        self.cents = cents
        self.choice = choice
    }

    func check() throws(LinkError) {
        guard (changeID != nil) == kind.namesAChange, (cents != nil) == (kind == .allow),
            (choice != nil) == (kind == .choose)
        else { throw .malformed("a \(kind.rawValue) says too little or too much") }
        guard cents ?? 0 >= 0, cents ?? 0 <= ChangeTerms.maximumCents else {
            throw .malformed("an allowance of \(cents ?? 0) cents")
        }
    }
}

/// Where a change stands, from the Mac (decision 2107). It replaces what the headset knew of it.
public struct ChangeState: Codable, Sendable, Equatable {
    public enum Phase: String, Codable, Sendable, CaseIterable {
        case working
        /// The Mac needs an answer: one of `choices`.
        case asking
        /// The result is in the scene, not kept.
        case shown
        case kept
        /// Nothing changed; `line` says why.
        case failed
        /// Undone or canceled: the piece is as it was.
        case ended
    }

    public static let maximumLine = 300
    public static let maximumChoices = 12
    public static let maximumNotes = 6
    /// A thumbnail's bytes. It is shown from memory and never saved on the headset (decisions 1010 and 1013).
    public static let maximumThumbnail = 128 * 1024

    public var id: UUID
    public var itemIDs: [String]
    public var phase: Phase
    /// One sentence for the piece's card.
    public var line: String
    public var product: Product?
    public var choices: [Choice]?
    /// Whether Undo would change anything now.
    public var canUndo: Bool

    /// The product shown, in the Mac's words.
    public struct Product: Codable, Sendable, Equatable {
        public var name: String
        public var maker: String?
        public var price: String?
        /// The credit its source asks for.
        public var credit: String?
        /// What does not match the words, and any neighbor that moved.
        public var notes: [String]
        public var thumbnail: Data?

        public init(
            name: String, maker: String? = nil, price: String? = nil, credit: String? = nil, notes: [String] = [],
            thumbnail: Data? = nil
        ) {
            self.name = name
            self.maker = maker
            self.price = price
            self.credit = credit
            self.notes = notes
            self.thumbnail = thumbnail
        }
    }

    public struct Choice: Codable, Sendable, Equatable, Identifiable {
        public var id: Int
        public var title: String
        public var thumbnail: Data?

        public init(id: Int, title: String, thumbnail: Data? = nil) {
            self.id = id
            self.title = title
            self.thumbnail = thumbnail
        }
    }

    public init(
        id: UUID, itemIDs: [String], phase: Phase, line: String, product: Product? = nil, choices: [Choice] = [],
        canUndo: Bool = false
    ) {
        self.id = id
        self.itemIDs = itemIDs
        self.phase = phase
        self.line = line
        self.product = product
        self.choices = choices.isEmpty ? nil : choices
        self.canUndo = canUndo
    }

    func check() throws(LinkError) {
        try ChangeRequest.check(itemIDs)
        let choices = choices ?? []
        guard (phase == .asking) == !choices.isEmpty, choices.count <= Self.maximumChoices,
            Set(choices.map(\.id)).count == choices.count
        else { throw .malformed("a change that is \(phase.rawValue) offers \(choices.count) choices, or one twice") }
        let notes = product?.notes ?? []
        guard notes.count <= Self.maximumNotes else { throw .malformed("a product has \(notes.count) notes") }
        let texts = [line, product?.name, product?.maker, product?.price, product?.credit].compactMap(\.self)
        guard (texts + notes + choices.map(\.title)).allSatisfy({ $0.count <= Self.maximumLine }) else {
            throw .malformed("a change's text is longer than \(Self.maximumLine) characters")
        }
        let thumbnails = [product?.thumbnail].compactMap(\.self) + choices.compactMap(\.thumbnail)
        guard thumbnails.allSatisfy({ !$0.isEmpty && $0.count <= Self.maximumThumbnail }) else {
            throw .malformed("a change's picture is empty or too large")
        }
    }
}

/// What models cost and what may still be spent on them, from the Mac when Change Pieces opens and whenever it changes
/// (decision 2107). In United States cents.
public struct ChangeTerms: Codable, Sendable, Equatable {
    /// $100, far more than is ever offered.
    public static let maximumCents = 10_000
    public static let maximumOffers = 6

    /// What one model costs.
    public var modelCents: Int
    /// The amounts the owner may allow, 0 for free models only.
    public var offers: [Int]
    /// The offer the owner took last time.
    public var usual: Int?
    /// What is left of the owner's allowance; nil until they give one.
    public var left: Int?
    /// What is left of the month's cap.
    public var monthLeft: Int

    public init(modelCents: Int, offers: [Int], usual: Int?, left: Int?, monthLeft: Int) {
        self.modelCents = modelCents
        self.offers = offers
        self.usual = usual
        self.left = left
        self.monthLeft = monthLeft
    }

    func check() throws(LinkError) {
        guard !offers.isEmpty, offers.count <= Self.maximumOffers, Set(offers).count == offers.count else {
            throw .malformed("the terms offer \(offers.count) amounts, or one twice")
        }
        guard (offers + [modelCents, usual ?? 0, left ?? 0]).allSatisfy({ (0...Self.maximumCents).contains($0) }),
            monthLeft >= 0
        else { throw .malformed("the terms name an amount out of range") }
    }
}

/// What the headset says of changes, apart from its answers to scenes.
public enum HeadsetChange: Sendable, Equatable {
    case request(ChangeRequest)
    case action(ChangeAction)

    var message: LinkMessage {
        switch self {
        case .request(let request): .change(request)
        case .action(let action): .changeAction(action)
        }
    }
}

/// What the Mac says of changes, apart from the scenes that show them.
public enum MacChange: Sendable, Equatable {
    case state(ChangeState)
    case terms(ChangeTerms)

    var message: LinkMessage {
        switch self {
        case .state(let state): .changeState(state)
        case .terms(let terms): .changeTerms(terms)
        }
    }
}
