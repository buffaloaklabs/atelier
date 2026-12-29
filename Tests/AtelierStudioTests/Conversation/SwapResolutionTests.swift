import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A swap resolved over the house's pieces and the suggestion index (decision 1207), in `living-rect/good`: `sofa-1`
/// 2.2 m wide against z = 4.88 with `side-table-1` to its right, `armchair-1` a 0.85 m cube.
struct SwapResolutionTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func context(
        _ layout: Layout? = nil, pieces: [Piece]? = nil, suggestions: SuggestionSnapshot? = nil
    ) throws -> EditResolverContext {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try layout ?? fixtureCatalog.layout(room: "living-rect", variant: "good")
        return EditResolverContext(
            room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
            roomSlug: "living-rect", variant: "good", profile: nil, profiles: [],
            pieces: try pieces ?? fixtureCatalog.pieces().pieces, suggestions: suggestions, now: Self.now)
    }

    /// The made-up index `Fixtures/studio/suggestion-script.json` installs, read back as Suggest… reads it.
    private func snapshot(
        budget: Money? = nil, script name: String = "suggestion-script.json"
    ) throws -> SuggestionSnapshot {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let script = try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/\(name)"))
        try script.install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
        return SuggestionSnapshot(
            products: try store.products(), judgments: try store.judgments(),
            pageSizes: store.pageSizesForMatching().sizes, dismissed: [], budget: budget)
    }

    /// The catalog's pieces other than its armchairs, so an armchair's swap reaches the index.
    private func noArmchairs() throws -> [Piece] {
        try fixtureCatalog.pieces().pieces.filter { $0.kind != .armchair }
    }

    private static func swap(
        _ itemID: String, sizeWords: [SwapConstraint.SizeWord] = [], price: String? = nil, otherWords: [String] = [],
        words: String
    ) -> RequestedEdit {
        .swap(
            itemID: itemID,
            constraint: SwapConstraint(
                sizeWords: sizeWords, priceCeiling: price, profileID: nil, otherWords: otherWords, words: words))
    }

    private func proposals(_ edits: [RequestedEdit], in context: EditResolverContext) async throws -> [EditProposal] {
        let resolution = await EditResolver.resolve(edits, in: context)
        guard case .proposals(let proposals) = resolution, !proposals.isEmpty else {
            Issue.record("Expected proposals, got \(resolution)")
            throw ResolutionMismatch()
        }
        return proposals
    }

    private struct ResolutionMismatch: Error {}

    private static let compactSofa = Piece(
        id: "made-up-compact-sofa", name: "Made-Up Compact Sofa", kind: .sofa,
        size: ItemSize(width: 1.95, depth: 0.9, height: 0.8), status: .considering)

    @Test func aNarrowerHousePieceIsASetPiece() async throws {
        // A narrower sofa must be at most 2.2 − ¼ × 0.6 = 2.05 m wide: Harbor Sofa's 2.134 m is not narrower enough.
        let context = try context(pieces: try fixtureCatalog.pieces().pieces + [Self.compactSofa])
        let sofa = try #require(context.layout.item("sofa-1"))
        #expect(abs(SwapResolution.constrainedItem(sofa, [.narrower]).size.width - 2.05) < 1e-9)
        let proposals = try await proposals(
            [Self.swap("sofa-1", sizeWords: [.narrower], words: "a narrower one")], in: context)
        #expect(proposals.count == 1)
        let proposal = proposals[0]
        #expect(proposal.action == .apply(SuggestionUse.operations(item: sofa, piece: Self.compactSofa)))
        #expect(proposal.title == "Swap sofa-1 for Made-Up Compact Sofa")
        #expect(proposal.stepName == "Swap sofa-1")
        #expect(proposal.requested == .swap(itemID: "sofa-1", constraint: "a narrower one"))
        #expect(proposal.layout.item("sofa-1")?.pieceID == Self.compactSofa.id)
        #expect(proposal.isValid)
    }

    @Test func aHousePieceThatFitsAfterMovingCarriesTheMoves() async throws {
        // Grand Sofa, 2.743 m wide, reaches into side-table-1 where sofa-1 stands; repair moves the table.
        let context = try context()
        let grand = try #require(context.pieces.first { $0.id == "grand-sofa" })
        let cell = PieceFit.check(
            grand, in: context.layout, variant: "good", room: context.room, profile: nil, preferring: "sofa-1")
        guard case .fitsAfterMoving(let moved, _) = cell.verdict else {
            Issue.record("Expected Grand Sofa to fit after moving, got \(cell.verdict)")
            return
        }
        let proposals = try await proposals(
            [Self.swap("sofa-1", otherWords: ["grand"], words: "the grand one")], in: context)
        let proposal = proposals[0]
        #expect(proposal.layout.item("sofa-1")?.pieceID == "grand-sofa")
        guard case .apply(let operations) = proposal.action else {
            Issue.record("Expected operations, got \(proposal.action)")
            return
        }
        let sofa = try #require(context.layout.item("sofa-1"))
        #expect(Array(operations.prefix(1)) == SuggestionUse.operations(item: sofa, piece: grand))
        #expect(operations.count > 1)
        #expect(PoseOperations.matches(proposal.layout, cell.layout, itemIDs: moved))
        #expect(proposal.isValid)
        #expect(proposal.notes.contains("Moves \(moved.joined(separator: ", ")) to make room."))
    }

    /// With an index that could not be read, a swap says that only the house's pieces were considered.
    @Test func anUnreadableIndexIsSaid() async throws {
        let note = "The suggestions could not be read, so only the house's pieces were considered."
        let edits = [Self.swap("armchair-1", words: "another chair")]
        var house = try context()
        house.suggestionsUnreadable = true
        let made = try await proposals(edits, in: house)
        #expect(made.first?.notes.contains(note) == true)
        var none = try context(pieces: try noArmchairs())
        none.suggestionsUnreadable = true
        guard case .refusal(let words) = await EditResolver.resolve(edits, in: none) else {
            Issue.record("Expected a refusal with no chair in the house")
            return
        }
        #expect(words.hasSuffix(note))
    }

    /// A budget set for one item limits that item's swap and no other's.
    @Test func anItemsOwnBudgetLimitsItsSwap() async throws {
        var snapshot = try snapshot()
        let cent = Money(amount: 0.01, currency: "USD")
        let edits = [Self.swap("armchair-1", words: "another chair")]
        snapshot.itemBudgets = ["sofa-1": cent]
        let others = try context(pieces: try noArmchairs(), suggestions: snapshot)
        #expect(try await !proposals(edits, in: others).isEmpty)
        snapshot.itemBudgets = ["armchair-1": cent]
        let own = try context(pieces: try noArmchairs(), suggestions: snapshot)
        guard case .refusal = await EditResolver.resolve(edits, in: own) else {
            Issue.record("Expected nothing within a cent")
            return
        }
    }

    /// Each limit in words: the house alone with no index, what was checked with one, and what a budget hid.
    @Test func aRefusedSwapSaysWhatWasChecked() async throws {
        let edits = [Self.swap("armchair-1", words: "another chair")]
        let house = "No unused armchair in the house fits here."
        #expect(await EditResolver.resolve(edits, in: try context(pieces: noArmchairs())) == .refusal(house))
        var index = try snapshot()
        let chairs = index.products.filter { $0.kind == .armchair }
        index.itemBudgets = ["armchair-1": Money(amount: 0.01, currency: "USD")]
        guard
            case .refusal(let saved) = await EditResolver.resolve(
                edits, in: try context(pieces: noArmchairs(), suggestions: index))
        else {
            Issue.record("Expected a refusal within a cent")
            return
        }
        #expect(saved.hasPrefix("\(house) No suggestion of the right size, style and price was left to check. The "))
        #expect(saved.contains("budget saved for armchair-1 hid "))
        // Every armchair 2 m wide in a room that has no such place: matched, checked, none fits.
        var many = try snapshot()
        let wide = try #require(chairs.first)
        many.products = (0..<14).map { number in
            var chair = wide
            chair.id = "made-up-\(number)"
            chair.variants = nil
            chair.size = ProductSize(width: 0.85, depth: 0.85, height: 0.85, readFrom: .fields)
            return chair
        }
        var boxed = try context(pieces: noArmchairs(), suggestions: many)
        let place = try #require(boxed.layout.items.firstIndex { $0.id == "armchair-1" })
        // Against the sofa, where nothing its size fits.
        boxed.layout.items[place].position = try #require(boxed.layout.item("sofa-1")).position
        guard case .refusal(let checked) = await EditResolver.resolve(edits, in: boxed) else {
            Issue.record("Expected no chair to fit on the sofa")
            return
        }
        #expect(checked == "\(house) None of the 12 closest suggestions fits here either; 2 more were not checked.")
    }

    /// A budget hid only what the size words would have let through, and a product with no height is of unknown size.
    @Test func whatABudgetHidMeetsTheSizeWords() async throws {
        var index = try snapshot()
        let chair = try #require(index.products.first { $0.kind == .armchair && $0.usdPrice != nil })
        func product(_ id: String, width: Double, height: Double?) -> SuggestionProduct {
            var made = chair
            made.id = id
            made.variants = nil
            made.size = ProductSize(width: width, depth: 0.85, height: height, readFrom: .fields)
            return made
        }
        index.products = [
            product("made-up-narrow", width: 0.7, height: 0.8), product("made-up-as-wide", width: 0.85, height: 0.8),
        ]
        index.budget = Money(amount: 0.01, currency: "USD")
        let narrower = [Self.swap("armchair-1", sizeWords: [.narrower], words: "narrower")]
        guard
            case .refusal(let words) = await EditResolver.resolve(
                narrower, in: try context(pieces: [], suggestions: index))
        else {
            Issue.record("Expected a refusal within a cent")
            return
        }
        #expect(words.contains("hid 1 suggestion over it"), "\(words)")

        index.budget = nil
        index.products = [product("made-up-no-height", width: 0.85, height: nil)]
        let lower = [Self.swap("armchair-1", sizeWords: [.lower], words: "lower")]
        guard
            case .refusal(let unknown) = await EditResolver.resolve(
                lower, in: try context(pieces: [], suggestions: index))
        else {
            Issue.record("Expected a refusal with no height to check")
            return
        }
        #expect(unknown.hasSuffix("1 of unknown size was not checked."), "\(unknown)")
    }

    /// A budget the owner saved and may have forgotten is said beside what it let through.
    @Test func aSavedBudgetThatHidSomeIsSaid() async throws {
        let edits = [Self.swap("armchair-1", words: "another chair")]
        var index = try snapshot()
        let all = try await proposals(edits, in: try context(pieces: noArmchairs(), suggestions: index))
        #expect(all.allSatisfy { !$0.notes.contains { $0.contains("budget") } })
        let prices = all.compactMap { $0.suggestion?.product.usdPrice?.amount }
        index.budget = Money(amount: try #require(prices.min()), currency: "USD")
        let made = try await proposals(edits, in: try context(pieces: noArmchairs(), suggestions: index))
        #expect(made.first?.notes.contains { $0.contains("budget saved for this room hid ") } == true)
        // A ceiling the request gives is no saved budget.
        let asked = [Self.swap("armchair-1", price: "$\(try #require(prices.min()))", words: "another chair")]
        let capped = try await proposals(asked, in: try context(pieces: noArmchairs(), suggestions: index))
        #expect(capped.allSatisfy { !$0.notes.contains { $0.contains("budget") } })
    }

    @Test func anIndexProductIsAnImportWithTheItemRemembered() async throws {
        let snapshot = try snapshot()
        let context = try context(pieces: try noArmchairs(), suggestions: snapshot)
        let proposals = try await proposals([Self.swap("armchair-1", words: "another chair")], in: context)
        #expect(!proposals.isEmpty && proposals.count <= SwapResolution.maximumProposals)
        let target = SuggestionTarget(roomSlug: "living-rect", variant: "good", itemID: "armchair-1")
        for proposal in proposals {
            guard case .importSuggestion(let productID, let to) = proposal.action else {
                Issue.record("Expected an import, got \(proposal.action)")
                continue
            }
            #expect(to == target)
            let product = try #require(snapshot.products.first { $0.id == productID })
            #expect(product.kind == .armchair)
            #expect(proposal.title == "Import \(product.name) for armchair-1")
            // The candidate goes along, so its import records the entry and size it was checked at.
            #expect(proposal.suggestion?.product.id == productID)
            #expect(proposal.layout == context.layout)
            #expect(proposal.baseLayout == context.layout)
        }
    }

    @Test func anImportCarriesNoDirectEditsAndAsksForThemAgain() async throws {
        // An import applies nothing, so the request's direct edits are not shown as done (the lane coordinator's ruling).
        let context = try context(pieces: try noArmchairs(), suggestions: try snapshot())
        let proposals = try await proposals(
            [.lock(itemID: "sofa-1"), Self.swap("armchair-1", words: "another chair")], in: context)
        for proposal in proposals {
            guard case .importSuggestion = proposal.action else {
                Issue.record("Expected an import, got \(proposal.action)")
                continue
            }
            #expect(proposal.layout == context.layout)
            #expect(proposal.baseLayout == context.layout)
            #expect(proposal.layout.item("sofa-1")?.locked == false)
            #expect(!proposal.title.contains("Lock"))
            #expect(proposal.notes.contains("Ask for Lock sofa-1 again after the import."))
        }
    }

    @Test func aPriceCeilingFilters() async throws {
        var dear = try #require(try fixtureCatalog.pieces().pieces.first { $0.id == "reading-lounge-chair" })
        dear.price = Money(amount: 1200, currency: "USD")
        let snapshot = try snapshot()
        let context = try context(pieces: [dear], suggestions: snapshot)
        let proposals = try await proposals(
            [Self.swap("armchair-1", price: "$800", words: "under $800")], in: context)
        for proposal in proposals {
            guard case .importSuggestion(let productID, _) = proposal.action else {
                Issue.record("The house piece over $800 was proposed: \(proposal.title)")
                continue
            }
            let price = try #require(snapshot.products.first { $0.id == productID }?.usdPrice)
            #expect(price.amount <= 800)
        }
        // Without the ceiling, the house piece comes first.
        let unbounded = try await self.proposals([Self.swap("armchair-1", words: "another chair")], in: context)
        #expect(unbounded[0].title == "Swap armchair-1 for Reading Lounge Chair")
    }

    @Test func anUnreadablePriceAsks() async throws {
        let resolution = await EditResolver.resolve(
            [Self.swap("armchair-1", price: "cheap", words: "a cheap one")], in: try context())
        #expect(resolution == .question("How much is the most to spend? Write it in dollars, such as $800."))
    }

    @Test func otherWordsRankByName() async throws {
        let context = try context(pieces: try noArmchairs(), suggestions: try snapshot())
        let proposals = try await proposals(
            [Self.swap("armchair-1", otherWords: ["shell"], words: "a shell chair")], in: context)
        #expect(proposals[0].title.contains("Shell"))
        #expect(!proposals[0].notes.contains("Nothing else told these apart."))
    }

    /// Decision 1997: the parser may give a phrase, and a name is split at its hyphens.
    @Test func aPhraseMatchesANameThatHoldsAllItsWords() {
        let name = "Mid-Century Shell Chair"
        #expect(SwapResolution.nameMatches(name, ["mid-century"]) == 1)
        #expect(SwapResolution.nameMatches(name, ["shell chair"]) == 1)
        #expect(SwapResolution.nameMatches(name, ["Mid Century", "mid-century", "shell"]) == 2)
        #expect(SwapResolution.nameMatches(name, ["solid wood"]) == 0)
        #expect(SwapResolution.nameMatches(name, ["wood chair"]) == 0)
        #expect(SwapResolution.nameMatches(name, ["shel", "-", ""]) == 0)
    }

    @Test func noDecidingWordsSaysSo() async throws {
        let context = try context(pieces: try noArmchairs(), suggestions: try snapshot())
        let proposals = try await proposals(
            [Self.swap("armchair-1", otherWords: ["purple"], words: "a purple chair")], in: context)
        #expect(proposals.count > 1)
        #expect(proposals[0].notes.contains("Nothing else told these apart."))
        #expect(proposals.dropFirst().allSatisfy { !$0.notes.contains("Nothing else told these apart.") })
    }

    @Test func aRequestWithNoOtherWordsCarriesNoSuchNote() async throws {
        let context = try context(pieces: try noArmchairs(), suggestions: try snapshot())
        let proposals = try await proposals([Self.swap("armchair-1", words: "another chair")], in: context)
        #expect(proposals.count > 1)
        #expect(proposals.allSatisfy { !$0.notes.contains("Nothing else told these apart.") })
    }

    @Test func noCandidateIsARefusalInWords() async throws {
        // A narrower armchair must be at most 0.85 − ¼ × 0.25 = 0.7875 m wide; Reading Lounge Chair is 0.813 m.
        let resolution = await EditResolver.resolve(
            [Self.swap("armchair-1", sizeWords: [.narrower], words: "narrower")], in: try context())
        #expect(resolution == .refusal("No unused armchair in the house is at least 2½″ narrower and fits here."))
    }

    @Test func aLockedItemIsRefused() async throws {
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[index].locked = true
        let resolution = await EditResolver.resolve(
            [Self.swap("sofa-1", words: "another sofa")], in: try context(layout))
        #expect(resolution == .refusal("sofa-1 is locked. Unlock it first, or ask to unlock it."))
    }

    @Test func constrainedSizesStepEachNamedAxis() throws {
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let sofa = try #require(layout.item("sofa-1"))
        let smaller = SwapResolution.constrainedItem(sofa, [.smaller]).size
        #expect(abs(smaller.width - 2.05) < 1e-9)
        #expect(abs(smaller.depth - 0.9125) < 1e-9)
        #expect(smaller.height == sofa.size.height)
        let lower = SwapResolution.constrainedItem(sofa, [.lower]).size
        #expect(abs(lower.height - 0.8125) < 1e-9)
        #expect(lower.width == sofa.size.width)
        let larger = SwapResolution.constrainedItem(sofa, [.larger]).size
        #expect(abs(larger.width - 2.35) < 1e-9)
    }

    @Test func swapIsDeterministic() async throws {
        let context = try context(suggestions: try snapshot())
        let edits = [Self.swap("armchair-1", words: "another chair")]
        let first = try await proposals(edits, in: context)
        let second = try await proposals(edits, in: context)
        #expect(first.count == second.count)
        for (a, b) in zip(first, second) {
            #expect(a.title == b.title)
            #expect(a.action == b.action)
            #expect(a.notes == b.notes)
            #expect(a.layout == b.layout)
            #expect(a.report == b.report)
        }
    }

    /// A real model answers the ceiling as the owner wrote it, "under $800".
    @Test func aCeilingInTheOwnersWordsFilters() async throws {
        let snapshot = try snapshot()
        let context = try context(pieces: try noArmchairs(), suggestions: snapshot)
        for price in ["under $800", "$800 or less", "800 dollars"] {
            let proposals = try await proposals(
                [Self.swap("armchair-1", price: price, words: "under $800")], in: context)
            for proposal in proposals {
                #expect(try #require(proposal.suggestion?.product.usdPrice).amount <= 800, "\(price)")
            }
        }
        let two = await EditResolver.resolve(
            [Self.swap("armchair-1", price: "$300 to $400", words: "between $300 and $400")], in: context)
        #expect(two == .question(ConversationText.unreadablePrice))
    }

    @Test func aPieceOnAnotherItemIsNotOffered() async throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let chair = try #require(try fixtureCatalog.pieces().pieces.first { $0.id == "reading-lounge-chair" })
        let placed = try #require(
            EditApplier.apply(
                [.setPiece(itemID: "reading-chair-1", piece: PieceAssignment(chair))],
                to: try fixtureCatalog.layout(room: "living-rect", variant: "good"), in: room
            ).layout)
        let edits = [Self.swap("armchair-1", words: "another chair")]
        #expect(try await proposals(edits, in: try context(pieces: [chair])).count == 1)
        guard case .refusal = await EditResolver.resolve(edits, in: try context(placed, pieces: [chair])) else {
            Issue.record("The chair on reading-chair-1 was offered for armchair-1")
            return
        }
    }

    /// Size words bound a product as they bound a house piece: narrower than sofa-1's 2.2 m is at most 2.05 m.
    @Test func sizeWordsBoundIndexProducts() async throws {
        let edits = [Self.swap("sofa-1", sizeWords: [.narrower], words: "narrower")]
        let context = try context(
            pieces: [], suggestions: try snapshot(script: "conversation-suggestion-script.json"))
        let proposals = try await proposals(edits, in: context)
        #expect(proposals.contains { $0.title.hasPrefix("Import Example Loft") })
        for proposal in proposals {
            let size = try #require(proposal.suggestion).orientedSize
            #expect(try #require(size.width) <= 2.05 + 1e-9, "\(proposal.title)")
        }
    }

    /// An import is shown over the session's layout, so it is checked there, not where the request's direct edits put
    /// the item.
    @Test func anImportIsCheckedOnTheSessionsLayout() async throws {
        let context = try context(pieces: [], suggestions: try snapshot())
        let edits = [Self.swap("armchair-1", words: "another chair")]
        let alone = try await proposals(edits, in: context)
        let crowded = try await proposals(
            [.move(itemID: "armchair-1", direction: .towardItem(itemID: "coffee-table-1"), distance: 1)] + edits,
            in: context)
        #expect(crowded.map(\.action) == alone.map(\.action))
        // An item the request unlocks still finds its products.
        var locked = context
        let index = try #require(locked.layout.items.firstIndex { $0.id == "armchair-1" })
        locked.layout.items[index].locked = true
        let unlocked = try await proposals([.unlock(itemID: "armchair-1")] + edits, in: locked)
        #expect(unlocked.map(\.action) == alone.map(\.action))
    }

    /// Words that name one axis twice take the last, the same on every run.
    @Test func sizeWordsApplyInTheirOrder() throws {
        let sofa = try #require(try fixtureCatalog.layout(room: "living-rect", variant: "good").item("sofa-1"))
        for _ in 0..<20 {
            #expect(abs(SwapResolution.constrainedItem(sofa, [.larger, .narrower]).size.width - 2.05) < 1e-9)
            #expect(abs(SwapResolution.constrainedItem(sofa, [.narrower, .larger]).size.width - 2.35) < 1e-9)
        }
    }
}
