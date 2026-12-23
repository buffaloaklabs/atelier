import AtelierCore
import Foundation

/// What importing a MagicPlan plan's furniture would do to a catalog (decisions 570 to 576): the pieces to add, Owned,
/// with their names, kinds, sizes and origins; how many are already in the catalog; the types with no matching kind
/// and those that are not furniture, each with its count; and the furniture left out.
public struct FurnitureImportPlan: Sendable, Equatable {
    /// A MagicPlan type and how many pieces of furniture have it.
    public struct TypeCount: Sendable, Equatable, Identifiable {
        public var type: String
        public var count: Int
        /// The table's words for a type that is not furniture; `nil` for an unmapped type.
        public var words: String?
        /// A library symbol named by a UUID, whose name only MagicPlan's app knows.
        public var isLibrarySymbol: Bool

        public var id: String { type }
    }

    /// The pieces to add, in file order. Each is Owned, its height marked unconfirmed, its `id` empty until the catalog
    /// gives it one.
    public var additions: [Piece]
    /// Furniture whose ID a catalog piece already records, left as it is (decision 575).
    public var alreadyInCatalog: Int
    /// Types the table does not name, most common first, then by type (decision 573).
    public var unmapped: [TypeCount]
    /// Types the table names as not furniture, most common first, then by type.
    public var notFurniture: [TypeCount]
    /// Furniture left out while reading (`MagicPlanFurniture.problems`).
    public var problems: [String]

    /// Nothing to add, nothing listed.
    public var isEmpty: Bool {
        additions.isEmpty && alreadyInCatalog == 0 && unmapped.isEmpty && notFurniture.isEmpty && problems.isEmpty
    }

    /// Every piece of furniture the plan holds, read or not.
    public var furnitureCount: Int {
        additions.count + alreadyInCatalog + unmapped.map(\.count).reduce(0, +) + notFurniture.map(\.count).reduce(0, +)
            + problems.count
    }

    /// The plan for `furniture` against the catalog's `pieces`. A piece's name is `<words> · <room>` (the floor's name
    /// for furniture outside any room), numbered "Armchair 2 · …" past any name the catalog or an earlier addition
    /// holds (decision 574); its height is the file's, else the middle of its kind's typical range, and unconfirmed
    /// either way (decision 576). A cabinet known only by its name in `names` is no piece either (decision 1371).
    public init(furniture: MagicPlanFurniture, catalog pieces: [Piece], names: SymbolNames = .none) {
        let recorded = Set(pieces.compactMap(\.magicPlan?.furnitureID))
        var taken = Set(pieces.map(\.name))
        var additions: [Piece] = []
        var already = 0
        var unmapped: [String: Int] = [:]
        var fixtures: [String: (words: String, count: Int)] = [:]
        for item in furniture.items {
            let named = { names.name(of: item.type).flatMap(MagicPlanFurnitureKinds.entry(forCatalogName:)) }
            switch MagicPlanFurnitureKinds.entry(for: item.type) ?? named() {
            case nil:
                unmapped[item.type, default: 0] += 1
            case .notAPiece(let words), .feature(_, let words):
                fixtures[item.type, default: (words, 0)].count += 1
            case .kind(let kind, let words):
                guard !recorded.contains(item.furnitureID) else {
                    already += 1
                    continue
                }
                let place = item.room ?? item.floor
                var number = 1
                var name = "\(words) · \(place)"
                while taken.contains(name) {
                    number += 1
                    name = "\(words) \(number) · \(place)"
                }
                taken.insert(name)
                let typical = kind.typicalSize.height
                let height = item.height ?? (typical.lowerBound + typical.upperBound) / 2
                additions.append(
                    Piece(
                        id: "", name: name, kind: kind,
                        size: ItemSize(width: item.width, depth: item.depth, height: height), status: .owned,
                        magicPlan: Piece.MagicPlanOrigin(
                            furnitureID: item.furnitureID, type: item.type, floor: item.floor, room: item.room),
                        heightUnconfirmed: true))
            }
        }
        let order = { (a: TypeCount, b: TypeCount) in (b.count, a.type) < (a.count, b.type) }
        self.additions = additions
        alreadyInCatalog = already
        self.unmapped = unmapped.map {
            TypeCount(
                type: $0.key, count: $0.value, words: nil,
                isLibrarySymbol: MagicPlanFurnitureKinds.isLibrarySymbol($0.key))
        }.sorted(by: order)
        notFurniture = fixtures.map {
            TypeCount(type: $0.key, count: $0.value.count, words: $0.value.words, isLibrarySymbol: false)
        }.sorted(by: order)
        problems = furniture.problems
    }
}

extension PieceCatalog {
    /// What adding `plan`'s pieces did: the pieces added, and how many were skipped because the catalog had come to
    /// record their furniture since the plan was made.
    public struct FurnitureAddition: Sendable, Equatable {
        public var added: [Piece]
        public var skipped: Int
    }

    /// Adds `plan`'s pieces in one validated write, each given an ID from its name by `Slug`, unique in the catalog.
    /// The catalog is read again here, inside its lock, so furniture another add recorded since the plan was made,
    /// in this process or another, is skipped rather than added twice (decisions 575 and 579).
    @discardableResult
    public func addFurniture(_ plan: FurnitureImportPlan) throws(PieceCatalogError) -> FurnitureAddition {
        try withLock { () throws(PieceCatalogError) -> FurnitureAddition in try addFurnitureLocked(plan) }
    }

    private func addFurnitureLocked(_ plan: FurnitureImportPlan) throws(PieceCatalogError) -> FurnitureAddition {
        var list = try list()
        var recorded = Set(list.pieces.compactMap(\.magicPlan?.furnitureID))
        var taken = Set(list.pieces.map(\.id))
        var added: [Piece] = []
        var skipped = 0
        for addition in plan.additions {
            guard let furnitureID = addition.magicPlan?.furnitureID, recorded.insert(furnitureID).inserted else {
                skipped += 1
                continue
            }
            var piece = addition
            piece.id = Slug.unique(
                base: Slug.base(of: piece.name, fallback: "piece"), maximumLength: PieceCatalog.maximumIDLength
            ) { taken.contains($0) }
            taken.insert(piece.id)
            added.append(piece)
        }
        guard !added.isEmpty else { return FurnitureAddition(added: [], skipped: skipped) }
        list.pieces += added
        try write(list)
        return FurnitureAddition(added: added, skipped: skipped)
    }
}
