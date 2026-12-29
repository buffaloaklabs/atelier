import AtelierCore
import Foundation

/// Deleting a piece from the house (decisions 660 to 665): every item that names it, in every layout of every room,
/// becomes a plain item, keeping its place, kind and size, and then the piece leaves the catalog with its models.
public enum PieceDeletion {
    /// The Edit menu's name for the step that clears a deleted piece from an open layout, "Clear <name>"; an undo
    /// brings back the items' `pieceID`, not the piece (decision 663).
    public static func stepName(pieceName: String) -> String {
        "Clear \(pieceName)"
    }

    /// `layout` with no item naming `pieceID`: each such item's `pieceID` cleared and everything else kept, its size
    /// included. A locked item is cleared too, since a lock keeps an item's place and size, which this does not change
    /// (decision 663).
    public static func clearing(_ pieceID: String, from layout: Layout) -> Layout {
        var cleared = layout
        for index in cleared.items.indices where cleared.items[index].pieceID == pieceID {
            cleared.items[index].pieceID = nil
        }
        return cleared
    }

    /// What `delete` did.
    public struct Outcome: Sendable, Equatable {
        /// Each layout cleared of the piece, "<slug>/<variant>".
        public var cleared: [String]
        /// Each layout that names the piece and could not be cleared, "<room> · <variant>: <why>".
        public var failures: [String]
        /// The piece removed from the catalog; `nil` when a layout could not be cleared, or the catalog refused.
        public var removed: Piece?
        /// Why the catalog did not remove the piece, when every layout was cleared and it still did not.
        public var catalogProblem: String?

        public init(cleared: [String], failures: [String], removed: Piece?, catalogProblem: String?) {
            self.cleared = cleared
            self.failures = failures
            self.removed = removed
            self.catalogProblem = catalogProblem
        }
    }

    /// Clears `pieceID` from every layout of every room of `house` whose key, "<slug>/<variant>", is not in `skipping`
    /// (the layouts the studio has open, which it clears through their own sessions, so their undo reaches it), each
    /// as one `EditSession.replace` with its history lines, actor `user`; then, when every layout that names the piece
    /// was cleared, removes the piece and its models from the catalog. When a layout cannot be cleared the piece is
    /// kept, so no layout is left naming a piece that is gone; the layouts already cleared stay cleared (decision
    /// 664). A room or layout that cannot be read is passed over, as `PiecePlacements` passes over it.
    public static func delete(
        _ pieceID: String, house: House, skipping: Set<String> = [], profiles: [DesignProfile] = [],
        at date: Date = Date()
    ) -> Outcome {
        var cleared: [String] = []
        var failures: [String] = []
        let rooms = (try? house.rooms()) ?? []
        for room in rooms where room.problem == nil {
            guard let store = try? house.store(forRoom: room.slug), let manifest = try? store.manifest() else {
                continue
            }
            var prepared: PreparedRoom?
            for variant in manifest.variants {
                let key = "\(room.slug)/\(variant.name)"
                guard !skipping.contains(key), let layout = try? store.layout(variant: variant.name),
                    layout.items.contains(where: { $0.pieceID == pieceID })
                else { continue }
                do {
                    if prepared == nil { prepared = try PreparedRoom(try store.room()) }
                    guard let prepared else { continue }
                    var session = try EditSession.open(
                        store: store, variant: variant.name, room: prepared, profiles: profiles)
                    let outcome = try session.replace(
                        with: clearing(pieceID, from: session.layout), named: "Clear \(pieceID)", actor: .user,
                        at: date)
                    switch outcome {
                    case .applied: cleared.append(key)
                    case .invalid(let issues):
                        failures.append(
                            "\(room.name) · \(variant.displayName): "
                                + issues.map(\.description).joined(separator: "; "))
                    case .refused(let refusal):
                        failures.append("\(room.name) · \(variant.displayName): \(refusal.message)")
                    }
                } catch {
                    failures.append("\(room.name) · \(variant.displayName): \(error)")
                }
            }
        }
        guard failures.isEmpty else {
            return Outcome(cleared: cleared, failures: failures, removed: nil, catalogProblem: nil)
        }
        do {
            let removed = try PieceCatalog(house: house).remove(pieceID)
            return Outcome(cleared: cleared, failures: [], removed: removed, catalogProblem: nil)
        } catch {
            return Outcome(cleared: cleared, failures: [], removed: nil, catalogProblem: error.description)
        }
    }
}

/// The confirmation's words (decision 665): the question names the piece, and the message says where it is placed,
/// what becomes of those items, and that the piece cannot be brought back.
public enum PieceDeletionText {
    /// "Delete the piece “Harbor Sofa”?"
    public static func question(_ piece: Piece) -> String {
        "Delete the piece “\(piece.name)”?"
    }

    /// Where the piece stands and what deleting it does, as one paragraph. `hasSavedModel`: this Mac's product catalog
    /// has the product's model, so adding the product again costs nothing (decision 2013).
    public static func message(_ piece: Piece, placements: [PiecePlacement], hasSavedModel: Bool) -> String {
        var sentences: [String] = []
        if placements.isEmpty {
            sentences.append("It isn't placed in any layout.")
        } else {
            let layouts = Set(placements.map { "\($0.roomSlug)/\($0.variant)" }).count
            var rooms: [String] = []
            for placement in placements where !rooms.contains(placement.roomName) { rooms.append(placement.roomName) }
            let layoutWord = layouts == 1 ? "layout" : "layouts"
            let items =
                placements.count == 1
                ? "that item stays where it is as a plain \(noun(piece.kind, plural: false))"
                : "those items stay where they are as plain \(noun(piece.kind, plural: true))"
            sentences.append(
                "Placed in \(layouts) \(layoutWord) in \(ListFormatter.localizedString(byJoining: rooms)); \(items).")
        }
        let model = piece.modelFile != nil ? " and its model" : ""
        sentences.append("The piece\(model) will be removed from the house, and this can't be undone.")
        if hasSavedModel {
            sentences.append("Adding the product again reuses its saved model at no charge.")
        }
        return sentences.joined(separator: " ")
    }

    /// A kind in words for a sentence: "sofa", "TV stand", "benches", "bookshelves".
    static func noun(_ kind: FurnitureKind, plural: Bool) -> String {
        switch kind {
        case .tv: return plural ? "TVs" : "TV"
        case .tvStand: return plural ? "TV stands" : "TV stand"
        case .bookshelf: return plural ? "bookshelves" : "bookshelf"
        case .wallArt: return plural ? "pieces of wall art" : "piece of wall art"
        case .other: return plural ? "items" : "item"
        default:
            let word = ItemFactory.words(kind).lowercased()
            guard plural else { return word }
            return word.hasSuffix("ch") || word.hasSuffix("sh") ? word + "es" : word + "s"
        }
    }
}
