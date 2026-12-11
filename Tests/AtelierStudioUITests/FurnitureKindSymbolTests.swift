#if os(macOS)
    import AppKit
    import AtelierCore
    import Testing

    @testable import AtelierStudioUI

    struct FurnitureKindSymbolTests {
        /// Every kind's symbol exists on this system, so no row shows an empty icon (decision 606).
        @Test(arguments: FurnitureKind.allCases)
        func everyKindHasASymbolThatExists(_ kind: FurnitureKind) {
            let name = FurnitureKindSymbol.name(for: kind)
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(kind): \(name)")
        }

        @Test func seatsTablesAndStorageLookDifferent() {
            let names = Set(
                [FurnitureKind.sofa, .armchair, .coffeeTable, .dresser, .bed].map(FurnitureKindSymbol.name))
            #expect(names.count == 5)
        }

        /// The kind menus list kinds alphabetically by their shown names (decision 607).
        @Test func kindsAreAlphabetizedByShownName() {
            let names = FurnitureKindSymbol.alphabetized(FurnitureKind.allCases).map(InspectorText.kind)
            #expect(names == names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
            #expect(names.count == FurnitureKind.allCases.count)
        }
    }
#endif
