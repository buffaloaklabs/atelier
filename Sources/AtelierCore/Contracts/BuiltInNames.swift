import Foundation

/// How a request names what is built into a room (decision 1368): its cabinetry, and its fireplaces, radiators, columns,
/// outlets, vents and earlier `builtIn` features.
extension Room {
    /// The built-in features `text` names, in the room's order: the one with that ID, whatever its case or spacing; those
    /// of a range or a list of names, as a room's text writes them ("baseCabinet-1 to baseCabinet-4", "a-1, a-2 and
    /// b-1"); else every one a name stands for, with or without "the" or "all" and in the singular or plural ("the
    /// island", "base cabinets", "pantries"). Empty when `text`, or any name of its list, names none of the room's. A
    /// `closet` or an `other` feature is never named: a closet is a place items stand in, and `other` says nothing.
    public func builtIns(named text: String) -> [FixedFeature] {
        let named = BuiltInName.features(named: text, among: fixedFeatures.filter { BuiltInName.isBuiltIn($0.kind) })
        return fixedFeatures.filter { feature in named.contains { $0.id == feature.id } }
    }
}

extension Layout {
    /// The items `text` may mean as well as the built-ins of `room` it names (decision 1368): those whose own name or ID
    /// holds the built-in's words as whole words ("Kitchen island" and "Kitchen island cart" for "the island", "China
    /// cabinet" for "the cabinet") or stands for the same kinds, and for a name of shelves every bookshelf and shelving
    /// unit. A list ("the pantry and the cabinet") may mean what any of its names may. None for a name that is no
    /// built-in's, is one's ID or says "built-in".
    public func items(alsoNamed text: String, in room: Room) -> [PlacedItem] {
        guard !room.builtIns(named: text).isEmpty else { return [] }
        let names = BuiltInName.names(in: text).filter { name in
            !name.saysBuiltIn && name.kinds != nil && !room.fixedFeatures.contains { BuiltInName($0.id) == name }
        }
        return items.filter { item in names.contains { $0.mayMean(item) } }
    }
}

/// A name as words: "The Base Cabinets" and `baseCabinet` are both `base`, `cabinet`.
private struct BuiltInName: Equatable {
    /// In lowercase, each in the singular, without a leading "the" or "all".
    var words: [String]

    init(_ text: String) {
        var spaced = ""
        for character in text {
            if character.isUppercase, spaced.last?.isLowercase == true { spaced.append(" ") }
            spaced.append(character)
        }
        words = spaced.lowercased().split { !$0.isLetter && !$0.isNumber }.map { Self.singular(String($0)) }
        while words.count > 1, words[0] == "the" || words[0] == "all" { words.removeFirst() }
        if words.starts(with: ["built", "in"]) { words.replaceSubrange(0..<2, with: ["builtin"]) }
    }

    static func == (a: BuiltInName, b: BuiltInName) -> Bool { a.words.joined() == b.words.joined() }

    /// The number the name ends in, as an ID does.
    var number: Int? { words.count > 1 ? words.last.flatMap(Int.init) : nil }

    var withoutNumber: BuiltInName {
        guard number != nil else { return self }
        var name = self
        name.words.removeLast()
        return name
    }

    var saysBuiltIn: Bool { words.first == "builtin" }

    /// The kinds it stands for; `nil` when it is no name of a built-in.
    var kinds: Set<FixedFeature.Kind>? {
        let own = Self.kinds[words.joined()]
        return own == nil && saysBuiltIn ? Self.kinds[words.dropFirst().joined()] : own
    }

    /// The features of `features` that `text` names, as `Room.builtIns(named:)` says.
    static func features(named text: String, among features: [FixedFeature]) -> [FixedFeature] {
        let name = BuiltInName(text)
        if let one = features.first(where: { BuiltInName($0.id) == name }) { return [one] }
        if let kinds = name.kinds { return features.filter { kinds.contains($0.kind) } }
        let parts = parts(of: text)
        if parts.count > 1 {
            let each = parts.map { Self.features(named: $0, among: features) }
            return each.contains(where: \.isEmpty) ? [] : each.flatMap { $0 }
        }
        return range(text, among: features)
    }

    /// The names `text` holds: itself when it is one, else each of its list.
    static func names(in text: String) -> [BuiltInName] {
        let name = BuiltInName(text)
        return name.kinds == nil ? parts(of: text).map { BuiltInName($0) } : [name]
    }

    /// "a, b and c" → "a", "b", "c".
    private static func parts(of text: String) -> [String] {
        text.replacingOccurrences(of: " and ", with: ",", options: .caseInsensitive)
            .split(separator: ",").map(String.init)
            .filter { !$0.allSatisfy(\.isWhitespace) }
    }

    /// Whether this name may mean `item`, as `Layout.items(alsoNamed:in:)` says.
    func mayMean(_ item: PlacedItem) -> Bool {
        guard let kinds else { return false }
        if kinds == [.shelving], item.kind == .bookshelf || item.kind == .shelvingUnit { return true }
        return [item.name, item.id].map { BuiltInName($0).withoutNumber }.contains { own in
            own.kinds == kinds
                || own.words.indices.contains { own.words[$0...].starts(with: words) }
        }
    }

    /// The features numbered from the first ID to the last in "a-1 to a-4".
    private static func range(_ text: String, among features: [FixedFeature]) -> [FixedFeature] {
        let ends = text.replacingOccurrences(of: " to ", with: "\n", options: .caseInsensitive)
            .split(separator: "\n").map { BuiltInName(String($0)) }
        guard ends.count == 2, let first = ends[0].number, let last = ends[1].number, first <= last,
            ends[0].withoutNumber == ends[1].withoutNumber,
            ends.allSatisfy({ end in features.contains { BuiltInName($0.id) == end } })
        else { return [] }
        return features.filter { feature in
            let id = BuiltInName(feature.id)
            return id.withoutNumber == ends[0].withoutNumber && id.number.map { (first...last).contains($0) } == true
        }
    }

    static func isBuiltIn(_ kind: FixedFeature.Kind) -> Bool {
        switch kind {
        case .baseCabinet, .wallCabinet, .tallCabinet, .island, .shelving, .fireplace, .radiator, .builtIn, .column,
            .vent, .outlet:
            true
        case .closet, .other: false
        }
    }

    /// "shelves" → "shelf", "pantries" → "pantry", "cupboards" → "cabinet", which is the same thing.
    private static func singular(_ word: String) -> String {
        let one =
            if word.hasSuffix("shelves") {
                String(word.dropLast(3)) + "f"
            } else if word.hasSuffix("ies") {
                String(word.dropLast(3)) + "y"
            } else if word.hasSuffix("s"), !word.hasSuffix("ss") {
                String(word.dropLast())
            } else {
                word
            }
        return one == "cupboard" ? "cabinet" : one
    }

    private static let cabinets: Set<FixedFeature.Kind> = [.baseCabinet, .wallCabinet, .tallCabinet]

    /// Each name, its words joined, with the kinds it stands for.
    private static let kinds: [String: Set<FixedFeature.Kind>] = [
        "island": [.island], "kitchenisland": [.island],
        "basecabinet": [.baseCabinet], "lowercabinet": [.baseCabinet], "floorcabinet": [.baseCabinet],
        "counter": [.baseCabinet, .island], "kitchencounter": [.baseCabinet, .island],
        "wallcabinet": [.wallCabinet], "uppercabinet": [.wallCabinet], "hangingcabinet": [.wallCabinet],
        "overheadcabinet": [.wallCabinet],
        "tallcabinet": [.tallCabinet], "pantry": [.tallCabinet], "pantrycabinet": [.tallCabinet],
        "shelving": [.shelving], "shelf": [.shelving], "wallshelf": [.shelving], "builtinbookcase": [.shelving],
        "builtinbookshelf": [.shelving], "builtinshelvingunit": [.shelving],
        "cabinet": cabinets, "cabinetry": cabinets, "kitchencabinet": cabinets,
        "builtin": cabinets.union([.island, .shelving, .builtIn]),
        "fireplace": [.fireplace], "radiator": [.radiator], "column": [.column], "vent": [.vent], "outlet": [.outlet],
    ]
}
