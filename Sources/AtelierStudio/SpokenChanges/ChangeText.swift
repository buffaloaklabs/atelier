import AtelierCore
import Foundation

/// What a change asked for in the headset says on the piece's card (decision 2110).
public enum ChangeText {
    public static let gone = "This piece is no longer in the layout."
    public static let notRead = "I could not make sense of that. Try saying it another way."
    public static let onlyThisPiece = "I can change this piece. Use your Mac for the rest of the room."
    public static let noCatalogs = "Your Mac has no catalogs to look in. Add one in its Settings, under Catalogs."
    public static let noWallArt = "Wall art can't be changed from here yet. Use your Mac for it."

    private static func kinds(_ kind: FurnitureKind) -> String {
        SuggestionText.plural(ItemFactory.words(kind).lowercased())
    }

    /// "Looking for sofas…"
    public static func line(_ step: PieceChangeStep) -> String {
        switch step {
        case .reading: "Reading what you said…"
        case .looking(let kind): "Looking for \(kinds(kind))…"
        case .fetchingModel: "Getting its model…"
        case .makingModel: "Making its model, a minute or two…"
        }
    }

    /// "Harbor Sofa, sofa, 7′ 3″ × 3′ 1″ × 2′ 9″"
    static func current(_ name: String, item: PlacedItem) -> String {
        "\(name), \(ItemFactory.words(item.kind).lowercased()), \(SuggestionText.size(item.size))"
    }

    static func noneFound(_ kind: FurnitureKind, another: Bool) -> String {
        another
            ? "I found no other \(kinds(kind)) like that in your catalogs."
            : "I found no \(kinds(kind)) like that in your catalogs."
    }

    static func noneUsable(_ kind: FurnitureKind) -> String {
        "I found \(kinds(kind)) like that, but could not get a model of any."
    }

    static func noneFree(_ kind: FurnitureKind) -> String {
        "I found \(kinds(kind)) like that, but none has a free model."
    }

    static func notMade(_ name: String, _ reason: String) -> String {
        "\(name) could not be shown: \(reason)"
    }

    // MARK: The card

    public static let stopped = "Stopped."
    public static let oldOneBack = "The old one is back."
    public static let replaced = "Replaced by what you asked for since."
    public static let turned = "Turned around."
    public static let kept = "Kept."
    public static let undoOnMac = "The layout has changed since. Undo it on your Mac."
    public static func madeElsewhere(_ name: String) -> String {
        "The model of \(name) is being made already. Ask again in a few minutes."
    }
    public static func paidEarlier(_ name: String) -> String {
        "The model of \(name) was paid for earlier and has not downloaded. Get it on your Mac, or say "
            + "\u{201C}show me another\u{201D}."
    }
    public static let over = "That change is over. Say what you would like now."
    /// The Edit menu's name for the step Keep makes.
    public static let keepStep = "Change from Vision Pro"
    /// In the Mac's window, when another layout is changed.
    public static let leftBehind = "The changes from the Vision Pro to the layout shown before were not kept."

    /// Within what a change's state may say.
    public static func cut(_ words: String) -> String {
        words.count <= ChangeState.maximumLine ? words : String(words.prefix(ChangeState.maximumLine - 1)) + "…"
    }

    /// Whether the words limit a matching set to the piece looked at.
    public static func onlyOne(_ words: String) -> Bool {
        let words = words.lowercased()
        return ["just this one", "only this one", "just the one", "only the one"].contains { words.contains($0) }
    }

    /// What is said under the product: what does not match, what moved, and any hard rule it breaks.
    public static func notes(
        _ piece: ChangedPiece, moved: [String], problems: [String]
    ) -> [String] {
        var notes: [String] = []
        if let misses = piece.match.misses, !misses.isEmpty { notes.append(misses) }
        if piece.match.isByWords {
            notes.append("Matched by its name, not its look. Settings on your Mac can choose a model that looks.")
        }
        if !moved.isEmpty { notes.append("Moved to make room: \(moved.joined(separator: ", ")).") }
        if !problems.isEmpty { notes.append("Does not fit well here: \(problems.joined(separator: ", ")).") }
        return Array(notes.prefix(ChangeState.maximumNotes))
    }

    // MARK: Questions

    /// The most photos offered, which leaves room for the way out.
    public static let maximumPhotos = ChangeState.maximumChoices - 1
    public static let freeChoice = -1
    public static let leaveChoice = -2

    private static let leave = ChangeState.Choice(id: leaveChoice, title: "Never Mind")

    public static func whichPhoto(_ name: String) -> String { "Which photo shows \(name) best?" }

    public static func photoChoices(_ pictures: [Data?]) -> [ChangeState.Choice] {
        pictures.enumerated().map {
            ChangeState.Choice(id: $0.offset, title: "Photo \($0.offset + 1)", thumbnail: $0.element)
        }
            + [leave]
    }

    public static func costs(_ name: String, _ price: Money, left: Int) -> String {
        let rest = Money(amount: Decimal(left) / 100, currency: "USD").words
        return "\(name)’s model costs \(price.words), and you have \(rest) left to spend."
    }

    /// The amounts that would pay for it, by their cents, then a free one and the way out.
    public static func moneyChoices(for price: Money) -> [ChangeState.Choice] {
        let cost = ChangeAllowance.cents(price) ?? .max
        return ChangeAllowance.offers.filter { $0 > 0 && $0 >= cost }.map {
            ChangeState.Choice(id: $0, title: "Add $\($0 / 100)")
        } + [ChangeState.Choice(id: freeChoice, title: "Show a Free One"), leave]
    }

    // MARK: Keeping

    /// The edit a kept change's history line records, by the saved pieces' IDs.
    public static func requested(_ change: ChangeSession.Change, kept: [String: String]) -> EditOperation? {
        switch change.trail.shown {
        case .edit(let operations, _): return operations.first
        case .product(let shown):
            var piece = shown.item.piece
            piece.id = kept[piece.id] ?? piece.id
            return .setPiece(itemID: change.itemIDs[0], piece: PieceAssignment(piece))
        case nil: return nil
        }
    }
}
