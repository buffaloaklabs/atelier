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

    /// The coverings drawn: each opening's effective one but `none`.
    static func drawnCoverings(room: Room, layout: Layout?) -> [OpeningCovering] {
        OpeningCovering.effective(room: room, layout: layout).filter { $0.covering.type != .none }
    }

    /// The names a covering's parts may be drawn under, one list per opening of `ids`: its body, the drapery over it, its
    /// solid parts, its rod and its fascia. Every name is made in one call, so a drapery's `<opening>_over` never
    /// collides with an opening's.
    static func coveringPartNames(for ids: [String]) -> [[String]] {
        let ends = ["", "_over", "_solid", "_rod", "_fascia"]
        let names = USDNames.primNames(for: ends.flatMap { end in ids.map { $0 + end } })
        return ids.indices.map { index in ends.indices.map { names[$0 * ids.count + index] } }
    }

    /// The prims under `/Room/Coverings` that may hang on each of `room`'s walls, in the walls' order, for a viewer that
    /// hides a wall with what is on it (decision 2134). A part a covering does not have has no prim.
    public static func coveringNames(of room: Room, layout: Layout?) -> [[String]] {
        let ids = drawnCoverings(room: room, layout: layout).map(\.openingID)
        let parts = zip(ids, coveringPartNames(for: ids))
        return room.walls.map { wall in parts.filter { room.opening($0.0)?.wallID == wall.id }.flatMap(\.1) }
    }
}
