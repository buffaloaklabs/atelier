#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierStudio
    import Foundation
    import Testing

    /// A swap with a price as a model answers it, read by `EditRequestConversion` and resolved by `EditResolver`
    /// (decisions 1203 and 1207), which no one module sees both of.
    struct PricedSwapTests {
        private static func console(_ id: String, price: Decimal) -> Piece {
            var piece = Piece(
                id: id, name: "Made-Up \(id)", kind: .consoleTable,
                size: ItemSize(width: 0.95, depth: 0.35, height: 0.78), status: .considering)
            piece.price = Money(amount: price, currency: "USD")
            return piece
        }

        @Test func aPricedSwapIsProposed() async throws {
            let catalog = FixtureCatalog(root: repoRoot.appending(path: "Fixtures"))
            let room = try PreparedRoom(catalog.room("living-narrow"))
            let layout = try catalog.layout(room: "living-narrow", variant: "good")
            let words = "Replace the entry console with a narrower one under $400"
            let parsed = EditRequestConversion.convert(
                EditRequestWire(
                    edits: [
                        EditWire(
                            type: "swap", itemID: "console-1", sizeWords: ["narrower"], priceCeiling: "under $400")
                    ], question: nil),
                words: words, layout: layout, room: room.room, profileTitles: [:], pieceIDs: [])
            guard case .edits(let edits, let dropped) = parsed else {
                Issue.record("Expected edits, got \(parsed)")
                return
            }
            #expect(dropped.isEmpty)
            let resolution = await EditResolver.resolve(
                edits,
                in: EditResolverContext(
                    room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
                    roomSlug: "living-narrow", variant: "good", profile: nil, profiles: [],
                    pieces: [Self.console("cheap-console", price: 350), Self.console("dear-console", price: 600)],
                    now: Date(timeIntervalSince1970: 1_800_000_000)))
            guard case .proposals(let proposals) = resolution else {
                Issue.record("Expected proposals, got \(resolution)")
                return
            }
            #expect(proposals.map(\.title) == ["Swap console-1 for Made-Up cheap-console"])
        }
    }
#endif
