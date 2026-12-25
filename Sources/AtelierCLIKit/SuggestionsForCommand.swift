import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension SuggestionsCommand {
    /// `atelier suggestions for`.
    public struct For: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "for",
            abstract: "List the indexed products suggested for one item of a layout, with why and whether each fits.",
            discussion: """
                Reads the suggestion index in the data directory and matches the item: exactly its kind, within the \
                size tolerances, off-style hidden unless asked, its budget when --max-price is given, ranked by size, \
                taste and a weak style term (decision 870); the best 12 are checked by the rules as the piece on the \
                item. A size read from a product's page in the studio stands in for a size the source does not give (decision 984). Products whose size is unknown are counted, and listed apart with --include-size-unknown (decision 980), which exits 0 when it lists any (decision 989). Products whose terms have expired are hidden unless --include-expired, which shows those still within their grace of a week (decision 957); a source's required credit is printed under its products. Makes no model call. Exit 0 with suggestions, 1 with none, 2 on a usage or load error.
                """
        )

        @Argument(help: "A fixture room, such as living-rect, or a path to a room JSON file.")
        var room: String

        @Argument(help: "A layout: a variant of the fixture room, such as good, or a path to a layout JSON file.")
        var layout: String

        @Argument(help: "The item's ID, such as sofa-1.")
        var itemID: String

        @Option(
            help: ArgumentHelp(
                "The profile to rank under; without it, the layout's own when it names a loaded one.", valueName: "id"))
        var profile: String?

        @Option(help: ArgumentHelp("The item's budget, in US dollars.", valueName: "usd"))
        var maxPrice: Double?

        @Flag(help: "Show products judged off the style.")
        var showOffStyle = false

        @Flag(help: "List products whose size is unknown or held out as a likely misreading, in a block of their own.")
        var includeSizeUnknown = false

        @Flag(help: "With --max-price, include products with no price in US dollars.")
        var includeUnpriced = false

        @Flag(help: "Include products whose every source entry has expired, their price marked (expired).")
        var includeExpired = false

        public init() {}

        public func run() async throws { try execute(console: .standard) }

        func execute(console: Console) throws {
            let loader = InputLoader(fixturesRoot: CommandEnvironment.current.fixturesRoot)
            let loadedRoom: Room
            let loadedLayout: Layout
            do {
                loadedRoom = try loader.room(room)
                loadedLayout = try loader.layout(layout, roomArgument: room, room: loadedRoom)
            } catch {
                console.error(error.description)
                throw ExitCode(2)
            }
            guard let item = loadedLayout.item(itemID) else {
                console.error(
                    "The layout has no item '\(itemID)'; its items are "
                        + "\(loadedLayout.items.map(\.id).joined(separator: ", ")).")
                throw ExitCode(2)
            }
            if let maxPrice, !(maxPrice > 0) {
                throw ArgumentParser.ValidationError("--max-price must be a positive amount of US dollars.")
            }
            let chosen = try resolveProfile(for: loadedLayout, console: console)
            let store = SuggestionsCommand.store
            guard store.hasIndex else {
                console.error("No suggestion index yet; run `atelier suggestions index <source>` first.")
                throw ExitCode(2)
            }
            let clock = SuggestionsCommand.clock
            let now = clock()
            // Products past their grace are purged at the start of every command, with --include-expired too; the
            // expired products still within their grace are what it adds (decision 957).
            try SuggestionsCommand.purgeExpired(store: store, console: console)
            let registry = SourceRegistry.loadInstalled(store: store)
            let products: [SuggestionProduct]
            let judgments: [String: SuggestionJudgmentLine]
            let dismissed: Set<String>
            do {
                products = SuggestionSources.unexpired(
                    try store.products(), now: now, includeExpired: includeExpired)
                judgments = try store.judgments()
                dismissed = try store.dismissed(profileID: chosen?.id)
            } catch {
                console.error(error.description)
                throw ExitCode(2)
            }
            // An unreadable page-size file is a cache of reads that can be redone: ignored, with one warning (decision 989).
            let (pageSizes, pageSizesProblem) = store.pageSizesForMatching()
            if let pageSizesProblem { console.error(pageSizesProblem) }
            let budget = maxPrice.map { Money(amount: Decimal($0), currency: "USD") }
            let query = SuggestionQuery(
                item: item, profile: chosen, budget: budget, dismissed: dismissed, showOffStyle: showOffStyle,
                includeUnpriced: includeUnpriced)
            let list = SuggestionMatcher.candidates(
                query, products: products, judgments: judgments, pageSizes: pageSizes)
            let style = chosen.map { "under \($0.title)" } ?? "with no profile"
            console.output(
                "Suggestions for \(item.id), \(ItemFactory.words(item.kind).lowercased()) "
                    + "\(SuggestionText.size(item.size)), \(style)"
                    + (budget.map { ", up to \($0.words)" } ?? "") + ":")
            guard !list.candidates.isEmpty else {
                console.output(
                    SuggestionText.empty(list.hidden, kind: item.kind, includingSizeUnknown: !includeSizeUnknown))
                printSizeUnknown(list, now: now, registry: registry, profile: chosen, console: console)
                // With --include-size-unknown, a list of products whose size is unknown is still a list (decision 989).
                if includeSizeUnknown, !list.sizeUnknown.isEmpty { return }
                throw ExitCode(1)
            }
            let prepared: PreparedRoom
            do {
                prepared = try PreparedRoom(loadedRoom)
            } catch {
                console.error(error.description)
                throw ExitCode(2)
            }
            let checked = SuggestionFitCheck.check(
                list.candidates, item: item, layout: loadedLayout, variant: layout, room: prepared, profile: chosen)
            for (index, candidate) in checked.enumerated() {
                let product = candidate.product
                console.output("\(index + 1). \(product.name)\(product.maker.map { " · \($0)" } ?? "")")
                console.output(
                    "   \(SuggestionText.size(candidate)) (\(SuggestionText.difference(candidate, item: item.size)))"
                        + " · \(SuggestionText.price(product))\(Self.expiredMark(product, now: now))"
                        + " · \(product.shownEntry?.source ?? "")")
                if let chosen = SuggestionText.sizeChoice(candidate) { console.output("   \(chosen)") }
                if let read = SuggestionText.pageSize(candidate) { console.output("   \(read)") }
                for credit in Self.credits(product, registry: registry) { console.output("   \(credit)") }
                console.output("   \(SuggestionText.why(candidate, profile: chosen))")
                console.output("   \(candidate.fit.map(PieceFitText.verdict) ?? "Not checked")")
                console.output("   \(product.pageURL)")
                if let affiliate = product.affiliateURL { console.output("   Affiliate link: \(affiliate)") }
            }
            let hidden = SuggestionText.hidden(list.hidden, includingSizeUnknown: !includeSizeUnknown)
            if !hidden.isEmpty { console.output("Hidden: \(hidden).") }
            printSizeUnknown(list, now: now, registry: registry, profile: chosen, console: console)
        }

        /// With `--include-size-unknown`, the products whose size is unknown as a block of their own, ranked by style
        /// and taste and never checked (decision 980).
        private func printSizeUnknown(
            _ list: SuggestionList, now: Date, registry: SourceRegistry, profile: DesignProfile?, console: Console
        ) {
            guard includeSizeUnknown, !list.sizeUnknown.isEmpty else { return }
            console.output("")
            console.output(SuggestionText.sizeUnknownHeading(list.sizeUnknown.count) + ":")
            for (index, candidate) in list.sizeUnknown.enumerated() {
                let product = candidate.product
                console.output("\(index + 1). \(product.name)\(product.maker.map { " · \($0)" } ?? "")")
                console.output(
                    "   \(SuggestionText.size(candidate)) · \(SuggestionText.price(product))"
                        + "\(Self.expiredMark(product, now: now)) · \(product.shownEntry?.source ?? "")")
                if let read = SuggestionText.pageSize(candidate) { console.output("   \(read)") }
                for credit in Self.credits(product, registry: registry) { console.output("   \(credit)") }
                console.output("   \(SuggestionText.why(candidate, profile: profile))")
                console.output("   \(product.pageURL)")
            }
        }

        /// The credits of the sources whose data the row shows, each once (decision 1586). Unlike the studio's, they
        /// include those of a source the studio may not show, since the CLI lists it (decision 874).
        static func credits(_ product: SuggestionProduct, registry: SourceRegistry) -> [String] {
            var seen = Set<String>()
            return SuggestionAttribution.shownEntries(of: product)
                .compactMap { registry.source(id: $0.source)?.terms.attribution }
                .filter { seen.insert($0).inserted }
        }

        /// " (expired)" when every source entry of `product` has expired, so its price is not current.
        static func expiredMark(_ product: SuggestionProduct, now: Date) -> String {
            product.sources.allSatisfy { $0.isExpired(at: now) } ? " (expired)" : ""
        }

        /// `--profile`, which must name a loaded profile (else exit 2), or the layout's own when it names one.
        private func resolveProfile(for layout: Layout, console: Console) throws -> DesignProfile? {
            guard let id = profile ?? layout.provenance.profileID else { return nil }
            let profiles = try SuggestionsCommand.profiles(console: console)
            if let found = profiles.first(where: { $0.id == id }) { return found }
            if profile != nil {
                console.error(
                    "No profile with ID '\(id)'; the profiles are \(profiles.map(\.id).joined(separator: ", ")).")
                throw ExitCode(2)
            }
            console.error("The layout names profile '\(id)', which is not loaded; ranking with no profile.")
            return nil
        }
    }
}
