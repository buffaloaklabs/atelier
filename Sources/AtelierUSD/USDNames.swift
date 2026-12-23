import AtelierCore
import Foundation

/// Prim names for the IDs of walls, features and items.
///
/// A USD prim name is an identifier: letters, digits and underscores, not starting with a digit. Every other
/// character of an ID (the hyphen in `sofa-1`) becomes an underscore, a name that would start with a digit gets a
/// leading underscore, and a name already taken gets `_2`, `_3`, … in order, so `sofa-1` is the prim `sofa_1`. The
/// ID itself is kept as the prim's `displayName`.
enum USDNames {
    /// One name per ID, in order, each valid and unique among them.
    static func primNames(for ids: [String]) -> [String] {
        var taken = Set<String>()
        return ids.map { id in
            let base = identifier(id)
            var name = base
            var suffix = 2
            while taken.contains(name) {
                name = "\(base)_\(suffix)"
                suffix += 1
            }
            taken.insert(name)
            return name
        }
    }

    static func identifier(_ id: String) -> String {
        var name = String(
            id.unicodeScalars.map { scalar -> Character in
                let isValid = scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_")
                return isValid ? Character(scalar) : "_"
            })
        if name.isEmpty || name.first?.isNumber == true {
            name = "_" + name
        }
        return name
    }
}

extension USDExporter {
    /// The name of the prim each of `room`'s walls is drawn as, under `/Room/Walls`, in the walls' order.
    public static func wallNames(of room: Room) -> [String] {
        USDNames.primNames(for: room.walls.map(\.id))
    }
}
