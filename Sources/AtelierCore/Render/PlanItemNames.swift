import Foundation

/// What a layout's items are called on the plan and beside it (decisions 1886 and 1887): the names of the catalog's
/// pieces they are linked to, so the plan, the inspector and VoiceOver say the same.
public struct PlanItemNames: Sendable, Equatable {
    /// Each named item's name, by item ID; an item with no piece, or whose piece has no name, is not here.
    public let names: [String: String]

    /// No item named: every one keeps its ID.
    public init() { names = [:] }

    /// The items of `layout` by `pieceNames`, names by piece ID. Items that would read alike each get their ID's number,
    /// "Oak Chair 2" for `dining-chair-2`, or the whole ID where the numbers are the same too, so that each can be told
    /// from the others.
    public init(layout: Layout, pieceNames: [String: String]) {
        var names: [String: String] = [:]
        for item in layout.items {
            if let pieceID = item.pieceID, let name = pieceNames[pieceID], !name.isEmpty { names[item.id] = name }
        }
        let alike = Dictionary(grouping: names.keys) { names[$0] ?? "" }.filter { $0.value.count > 1 }
        for (name, ids) in alike {
            let numbers = ids.map { String($0.split(separator: "-").last ?? "") }
            let tellsApart = Set(numbers).count == ids.count && numbers.allSatisfy { $0.allSatisfy(\.isNumber) }
            for (id, number) in zip(ids, numbers) { names[id] = "\(name) \(tellsApart ? number : id)" }
        }
        self.names = names
    }

    /// The item's name, else its ID; the same for any other ID, such as an opening's.
    public subscript(id: String) -> String { names[id] ?? id }

    /// `text` with each item ID in it, whole, as the item's name: "sofa-1" but not the start of "sofa-12".
    public func naming(_ text: String) -> String {
        guard !names.isEmpty else { return text }
        var result = ""
        var word = ""
        func isPart(_ character: Character) -> Bool {
            character.isLetter || character.isNumber || character == "-" || character == "_"
        }
        for character in text {
            if isPart(character) {
                word.append(character)
            } else {
                result += self[word]
                word = ""
                result.append(character)
            }
        }
        return result + self[word]
    }
}
