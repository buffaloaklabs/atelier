import AtelierCore
import Foundation

/// The changes asked for in the headset and not kept, over one layout (decision 2111). It belongs to the Mac and not to
/// the connection, so a headset that comes back finds them. It holds what was asked and shown; the room is worked out
/// from them again whenever one changes or the layout does.
public struct ChangeSession: Sendable {
    /// One result of a change.
    public enum Result: Sendable, Equatable {
        case product(ChangedPiece)
        /// A move, a turn or a removal, and the words of its proposal.
        case edit([EditOperation], title: String)
    }

    public struct Change: Sendable, Identifiable {
        public var id: UUID
        public var itemIDs: [String]
        /// The owner's words, asked last.
        public var words: String
        /// Those each result came from, as `trail` holds them, which its history line keeps.
        private var resultWords: [String] = []
        public var shownWords: String? { resultWords.last }
        public var trail = ChangeTrail<Result>()
        /// The products it has shown, which "another" passes over.
        public var seen: Set<String> = []

        init(id: UUID, itemIDs: [String], words: String) {
            self.id = id
            self.itemIDs = itemIDs
            self.words = words
        }

        fileprivate mutating func show(_ result: Result) {
            trail.show(result)
            resultWords.append(words)
        }

        /// Back one result, and to the words it came from.
        public mutating func undo() {
            if trail.undo() { _ = resultWords.popLast() }
        }

        /// Back to the last kept piece.
        public mutating func restore() {
            _ = trail.restore()
            resultWords = []
        }

        /// The product shown now; nil when the last kept piece is.
        public var product: ChangedPiece? {
            for result in trail.results.reversed() {
                if case .product(let piece) = result { return piece }
            }
            return nil
        }
    }

    public let roomSlug: String
    public private(set) var variant: String
    public var allowance = ChangeAllowance()
    /// In the order first asked for: a later one stands in the room the earlier ones make.
    public private(set) var changes: [Change] = []

    public init(roomSlug: String, variant: String) {
        self.roomSlug = roomSlug
        self.variant = variant
    }

    public func change(_ id: UUID) -> Change? { changes.first { $0.id == id } }

    /// The change that holds any of `itemIDs`.
    public func change(of itemIDs: [String]) -> Change? {
        changes.first { !Set($0.itemIDs).isDisjoint(with: itemIDs) }
    }

    /// Takes a request: the change of the same items asked again keeps what it has shown, under the new ID and words;
    /// changes that hold some of these items and not all of them are ended, and returned.
    public mutating func begin(_ id: UUID, itemIDs: [String], words: String) -> [Change] {
        if let index = changes.firstIndex(where: { Set($0.itemIDs) == Set(itemIDs) }) {
            changes[index].id = id
            changes[index].words = words
            return []
        }
        let overlapping = changes.filter { !Set($0.itemIDs).isDisjoint(with: itemIDs) }
        changes.removeAll { change in overlapping.contains { $0.id == change.id } }
        changes.append(Change(id: id, itemIDs: itemIDs, words: words))
        return overlapping
    }

    public mutating func update(_ id: UUID, _ body: (inout Change) -> Void) {
        guard let index = changes.firstIndex(where: { $0.id == id }) else { return }
        body(&changes[index])
    }

    public mutating func show(_ result: Result, in id: UUID) {
        update(id) {
            $0.show(result)
            if case .product(let piece) = result { $0.seen.insert(piece.item.candidate.product.id) }
        }
    }

    public mutating func remove(_ id: UUID) { changes.removeAll { $0.id == id } }

    /// Whether anything is shown and not kept.
    public var hasProposals: Bool { changes.contains { $0.trail.canUndo } }

    // MARK: The room

    /// The layout with the changes in it.
    public struct Composed: Sendable, Equatable {
        public var layout: Layout
        /// The products as pieces, never saved.
        public var pieces: [Piece] = []
        /// The items a change has altered, which the headset names as not kept.
        public var proposed: [String] = []
        /// What each change moved to make room.
        public var moved: [UUID: [String]] = [:]
        /// The hard rules each change breaks, named for people.
        public var problems: [UUID: [String]] = [:]
        /// The changes that can no longer be made: their piece is gone or locked, or an edit no longer applies.
        public var ended: [UUID] = []
    }

    /// `layout` with every change's result, or only `ids`' when given, each in the room the earlier ones make.
    public func composed(
        on layout: Layout, room: PreparedRoom, profile: DesignProfile?, only ids: Set<UUID>? = nil,
        options: PieceFitOptions = .standard
    ) -> Composed {
        var composed = Composed(layout: layout)
        for change in changes where change.trail.canUndo && ids?.contains(change.id) ?? true {
            let items = change.itemIDs.compactMap { layout.item($0) }
            guard items.count == change.itemIDs.count, items.allSatisfy({ !$0.locked }) else {
                composed.ended.append(change.id)
                continue
            }
            var next = composed.layout
            var pieces: [Piece] = []
            var fails = false
            let results = change.trail.results
            // A product replaced by a later one leaves nothing behind; a move or a turn between them does.
            let last = results.lastIndex { if case .product = $0 { true } else { false } }
            for (index, result) in results.enumerated() {
                switch result {
                case .product(let piece):
                    guard index == last else { continue }
                    let made = ProductPreviewRoom.make(
                        placing: [piece.item], in: next, room: room, profile: profile, replacing: true,
                        options: options)
                    guard !made.placedRows.isEmpty else {
                        fails = true
                        continue
                    }
                    next = made.layout
                    pieces = made.pieces
                    composed.moved[change.id] = made.movedItemIDs
                    composed.problems[change.id] = made.problems
                case .edit(let operations, _):
                    let applied = EditApplier.apply(
                        operations, to: next, in: room, profile: profile, placesInClosets: true, placesAgain: true)
                    guard let edited = applied.layout, applied.refused.isEmpty else {
                        fails = true
                        continue
                    }
                    next = edited
                }
            }
            if fails {
                composed.ended.append(change.id)
                composed.moved[change.id] = nil
                composed.problems[change.id] = nil
                continue
            }
            composed.layout = next
            composed.pieces += pieces
            composed.proposed += change.itemIDs
        }
        return composed
    }

    // MARK: Matching pieces

    /// The items that change with `itemID`: those of its kind that are the same piece, or, with none chosen, the same
    /// size, none locked, as six like dining chairs are; in layout order. At most `limit`, else the item alone.
    public static func matchingSet(of itemID: String, in layout: Layout, limit: Int = 12) -> [String] {
        layout.matchingSet(of: itemID, limit: limit)
    }
}
