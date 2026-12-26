import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Which MagicPlan symbols and catalog names are cabinets (decision 1371).
struct CabinetRecognitionTests {
    private typealias Kinds = MagicPlanFurnitureKinds

    @Test(arguments: [
        "basecabinet", "basecabinetcarousel", "basecabinetadjustable", "basecabinetdrawers",
        "basecabinetdrawersadjustable", "basecabinetfiller", "kitchencabinet", "basecabinet15.us", "basecabinet18.us",
        "basecabinetcarousel.us", "BaseCabinetFiller.us",
    ])
    func everyBaseSymbolIsABaseCabinet(symbol: String) {
        #expect(Kinds.entry(for: symbol) == .feature(.baseCabinet, words: "Base cabinet"))
    }

    @Test func theCounterAndTheIslandAreNamedExactly() {
        for symbol in ["counterkitchen", "counterkitchen2"] {
            #expect(Kinds.entry(for: symbol) == .feature(.baseCabinet, words: "Kitchen counter"))
            #expect(Kinds.isExact(symbol))
        }
        for symbol in ["kitchenisland", "islandkitchen"] {
            #expect(Kinds.entry(for: symbol) == .feature(.island, words: "Kitchen island"))
            #expect(Kinds.isExact(symbol))
        }
    }

    @Test func aWallCabinetIsAFeatureNow() {
        #expect(Kinds.entry(for: "wallcabinet") == .feature(.wallCabinet, words: "Wall cabinet"))
        #expect(Kinds.entry(for: "cabinetwithhood") == .feature(.wallCabinet, words: "Cabinet with hood"))
        #expect(
            Kinds.entry(for: "furniture-5bbc6918-1cd7-43b3-9bce-7023fa57b60d")
                == .feature(.shelving, words: "Wall shelf"))
    }

    @Test func aSinkIsNeverACabinet() {
        for symbol in ["sinksingle", "sinkdouble", "sinkdouble.us"] {
            #expect(Kinds.entry(for: symbol) == .notAPiece(words: "Sink"))
        }
    }

    @Test func aBookcaseStaysAPiece() {
        #expect(Kinds.entry(for: "bookcase") == .kind(.bookshelf, words: "Bookcase"))
        #expect(Kinds.entry(for: "shelvingunit") == .kind(.shelvingUnit, words: "Shelving unit"))
        #expect(Kinds.entry(for: "tvcabinet") == .kind(.tvStand, words: "TV cabinet"))
        #expect(Kinds.entry(for: "wardrobe") == .kind(.wardrobe, words: "Wardrobe"))
        #expect(
            Kinds.entry(for: "appliances-00000000-0000-4000-8000-000000000001") == .notAPiece(words: "Appliance"))
    }

    @Test(arguments: [
        "basecabinet15.us@edit:00000000-0000-4000-8000-000000000001",
        "wallcabinet@edit:00000000-0000-4000-8000-000000000001", "basecabinet@EDIT:1",
    ])
    func anEditedSymbolIsNeverMatchedByItsPrefix(symbol: String) {
        #expect(Kinds.entry(for: symbol) == nil)
        #expect(!Kinds.isExact(symbol))
    }

    @Test(arguments: [
        ("base cabinet", FixedFeature.Kind.baseCabinet), ("base drawers", .baseCabinet), ("base filler", .baseCabinet),
        ("carousel base cabinet", .baseCabinet), ("kitchen counter", .baseCabinet), ("kitchen island", .island),
        ("wall cabinet", .wallCabinet), ("single wall cabinet", .wallCabinet), ("double wall cabinet", .wallCabinet),
        ("corner wall cabinet", .wallCabinet), ("left corner base", .baseCabinet), ("corner base", .baseCabinet),
    ])
    func aCatalogNameNamesAKind(name: String, kind: FixedFeature.Kind) {
        for written in [
            name, name.capitalized, "  \(name) 15\"", "\(name) 36\u{2033}", "\(name) 16.5\u{201D}",
            "\(name) (Resizable)", "\(name) (Resizable) 18\"", "\(name) 18\" (Resizable) ",
        ] {
            guard case .feature(let found, _) = Kinds.entry(forCatalogName: written) else {
                Issue.record("\(written) names nothing")
                continue
            }
            #expect(found == kind, "\(written)")
        }
    }

    @Test(arguments: [
        "Gas stove", "Single Sink", "", "15\"", "(Resizable)", "Cabinet", "Wall cabinet light", "Base cabinet 15",
        "Wall Shelf",
    ])
    func anUnknownCatalogNameNamesNothing(name: String) {
        #expect(Kinds.entry(forCatalogName: name) == nil)
    }

    // MARK: The names file

    /// A made-up empty house, holding `text` as its names file when given.
    private func withHouse(names text: String?, _ body: (House) throws -> Void) throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        if let text {
            let imports = house.url.appending(path: "imports")
            try FileManager.default.createDirectory(at: imports, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: imports.appending(path: "symbol-names.json"))
        }
        try body(house)
    }

    @Test func aMissingNamesFileIsEmpty() throws {
        try withHouse(names: nil) { #expect(SymbolNames(house: $0) == .none) }
    }

    @Test(arguments: ["{ not json", "[]", #"{"furniture-1": 4}"#, ""])
    func aMalformedNamesFileIsEmpty(text: String) throws {
        try withHouse(names: text) { #expect(SymbolNames(house: $0) == .none) }
    }

    @Test func aNamesFileIsReadWhateverTheCaseOfItsIDsAndIsNoImport() throws {
        try withHouse(names: #"{"Furniture-0A": "Wall Cabinet"}"#) { house in
            let names = SymbolNames(house: house)
            #expect(names.name(of: "furniture-0a") == "Wall Cabinet")
            #expect(names.name(of: "FURNITURE-0A") == "Wall Cabinet")
            #expect(names.name(of: "furniture-0b") == nil)
            // It stands beside the import records and is not a broken one.
            let listing = ImportLibrary(house: house).records()
            #expect(listing.records.isEmpty && listing.problems.isEmpty)
        }
    }

    @Test func aNamesFileThatIsAFolderIsEmpty() throws {
        try withHouse(names: nil) { house in
            try FileManager.default.createDirectory(
                at: house.url.appending(path: "imports/symbol-names.json"), withIntermediateDirectories: true)
            #expect(SymbolNames(house: house) == .none)
        }
    }

    @Test func anOversizedNamesFileIsEmpty() throws {
        let names = #"{"furniture-0a": "Wall Cabinet"}"#
        try withHouse(names: names) { house in
            #expect(SymbolNames(house: house) != .none)
            // The same names, then spaces to one byte past the cap.
            let padding = Data(repeating: 0x20, count: SourceFile.maximumBytes + 1 - names.utf8.count)
            try (Data(names.utf8) + padding).write(to: house.url.appending(path: "imports/symbol-names.json"))
            #expect(SymbolNames(house: house) == .none)
        }
    }

    /// iCloud's copy of the names file (decision 752) is not a broken import; a copy of nothing is still listed.
    @Test func aConflictCopyOfTheNamesFileIsNoImport() throws {
        try withHouse(names: "{}") { house in
            for name in ["symbol-names 2.json", "other 2.json"] {
                try Data("{}".utf8).write(to: house.url.appending(path: "imports/\(name)"))
            }
            let problems = ImportLibrary(house: house).records().problems
            #expect(problems.count == 1 && problems[0].words.hasPrefix("other 2.json"))
        }
    }
}
