import Foundation

/// How a prompt names what is built into a room, the same wherever it does: in the room's description and in the notes of
/// what the room looks like (decisions 1368 and 1379).
extension FixedFeature {
    /// `ids` in words, in number order when they differ only in number: "a-1 to a-4" for three or more numbered one
    /// after another, else each one.
    public static func names(of ids: [String]) -> String {
        let numbered = ids.compactMap { id -> (id: String, prefix: Substring, number: Int)? in
            guard let dash = id.lastIndex(of: "-"), let number = Int(id[id.index(after: dash)...]) else { return nil }
            return (id, id[..<dash], number)
        }
        .sorted { $0.number < $1.number }
        guard numbered.count == ids.count, let first = numbered.first, let last = numbered.last,
            numbered.allSatisfy({ $0.prefix == first.prefix })
        else { return list(ids) }
        let consecutive = zip(numbered, numbered.dropFirst()).allSatisfy { $1.number == $0.number + 1 }
        return ids.count > 2 && consecutive ? "\(first.id) to \(last.id)" : list(numbered.map(\.id))
    }

    /// "a", "a and b", "a, b and c".
    private static func list(_ ids: [String]) -> String {
        guard ids.count > 1, let last = ids.last else { return ids.first ?? "" }
        return "\(ids.dropLast().joined(separator: ", ")) and \(last)"
    }
}

extension FixedFeature.Kind {
    /// "base cabinet", "built-in shelving".
    public var words: String {
        switch self {
        case .builtIn: "built-in"
        case .baseCabinet: "base cabinet"
        case .wallCabinet: "wall cabinet"
        case .tallCabinet: "tall cabinet"
        case .shelving: "built-in shelving"
        case .other: "fixed feature"
        default: rawValue
        }
    }

    /// "base cabinets", "units of built-in shelving".
    public var pluralWords: String {
        self == .shelving ? "units of \(words)" : words + "s"
    }
}

extension CabinetRuns {
    /// The walls the backs of `members`, cabinets of `room`, lie on, in room order.
    public static func wallIDs(of members: [FixedFeature], in room: Room) -> [String] {
        let found = Set(find(among: members, walls: room.walls).flatMap(\.wallIDs))
        return room.walls.map(\.id).filter(found.contains)
    }
}
