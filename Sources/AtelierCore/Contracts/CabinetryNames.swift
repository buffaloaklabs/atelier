import Foundation

extension Room {
    /// The cabinetry `text` names, in the room's order: the one feature with that ID, whatever its case or spacing, else
    /// every one a name of cabinets stands for, with or without "the" or "all" and in the singular or plural ("the
    /// island", "base cabinets", "cabinets"). Empty when it names none of the room's (decision 1368).
    public func cabinetry(named text: String) -> [FixedFeature] {
        let cabinetry = fixedFeatures.filter(\.kind.isCabinetry)
        guard !cabinetry.isEmpty else { return [] }
        let name = Self.squashed(text)
        if let one = cabinetry.first(where: { Self.squashed($0.id) == name }) { return [one] }
        let singular = name.hasSuffix("s") ? String(name.dropLast()) : name
        guard let kinds = Self.cabinetryNames[singular] else { return [] }
        return cabinetry.filter { kinds.contains($0.kind) }
    }

    /// Each name of cabinets, squashed and singular, with the kinds it stands for.
    private static let cabinetryNames: [String: Set<FixedFeature.Kind>] = [
        "island": [.island], "kitchenisland": [.island],
        "basecabinet": [.baseCabinet], "lowercabinet": [.baseCabinet], "floorcabinet": [.baseCabinet],
        "wallcabinet": [.wallCabinet], "uppercabinet": [.wallCabinet], "hangingcabinet": [.wallCabinet],
        "overheadcabinet": [.wallCabinet],
        "tallcabinet": [.tallCabinet], "pantry": [.tallCabinet], "pantrycabinet": [.tallCabinet],
        "shelving": [.shelving], "shelf": [.shelving], "shelve": [.shelving], "wallshelf": [.shelving],
        "wallshelve": [.shelving],
        "cabinet": [.baseCabinet, .wallCabinet, .tallCabinet], "cabinetry": [.baseCabinet, .wallCabinet, .tallCabinet],
        "kitchencabinet": [.baseCabinet, .wallCabinet, .tallCabinet],
    ]

    /// "The Base Cabinet 1" → `basecabinet1`.
    private static func squashed(_ text: String) -> String {
        var words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        while words.count > 1, words[0] == "the" || words[0] == "all" { words.removeFirst() }
        return words.joined()
    }
}
