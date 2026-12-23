import Foundation

/// MagicPlan's catalog names for its symbols, from `<house>/imports/symbol-names.json`:
/// `{ "<symbol id>": "<MagicPlan catalog name>" }`, written outside the app from MagicPlan's API (decision 1371). Symbol
/// IDs vary by region, so a cabinet the table does not name is recognized by its catalog name
/// (`MagicPlanFurnitureKinds.entry(forCatalogName:)`). A file that is missing or cannot be read is empty.
public struct SymbolNames: Sendable, Equatable {
    static let fileName = "symbol-names.json"

    /// By symbol ID, lowercased.
    private var names: [String: String]

    public static let none = SymbolNames([:])

    init(_ names: [String: String]) {
        // Of two IDs that differ only in case, the first in order.
        self.names = Dictionary(
            names.sorted { $0.key < $1.key }.map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { first, _ in first })
    }

    public init(house: House) {
        let file = ImportLibrary(house: house).url.appending(path: Self.fileName)
        guard let data = try? SourceFile.read(file).data,
            let names = try? JSONDecoder().decode([String: String].self, from: data)
        else {
            self = .none
            return
        }
        self.init(names)
    }

    /// The catalog name of `symbol`, whatever its case.
    public func name(of symbol: String) -> String? {
        names[symbol.lowercased()]
    }
}
