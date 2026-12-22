import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension SuggestionsCommand {
    /// `atelier suggestions plan` (decision 1230).
    public struct Plan: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "plan",
            abstract:
                "Propose an indexed product for every item of a layout, with the total, and write its shopping list.",
            discussion: """
                Reads the suggestion index in the data directory and matches every item of the layout at once: an \
                item that names a piece keeps it, matching items share one product, and each group is proposed the \
                best-ranked product that fits every item of it, or told why none is (decision 1225). Only the \
                products the studio may show are proposed, under each installed source's terms, since the output is \
                a shopping list; expired products within their grace may be listed as last seen. Dismissals are read; \
                pins and budgets are not, since they are kept per house in the studio (decision 1230). --pieces names \
                a house's pieces/ folder; without it the layout's items name no piece in the catalog. --output writes \
                the shopping list as Markdown there and as CSV beside it, with .csv, so it may not end in .csv \
                (decision 1229). Makes no model \
                call and reads no page. Exit 0 with at least one proposal, 1 with none, 2 on a usage or load error or \
                with no index.
                """
        )

        @Argument(help: "A fixture room, such as living-rect, or a path to a room JSON file.")
        var room: String

        @Argument(help: "A layout: a variant of the fixture room, such as good, or a path to a layout JSON file.")
        var layout: String

        @Option(
            help: ArgumentHelp(
                "The profile to rank under; without it, the layout's own when it names a loaded one.", valueName: "id"))
        var profile: String?

        @Option(
            help: ArgumentHelp("A house's pieces/ folder, for the pieces the layout's items name.", valueName: "dir"))
        var pieces: String?

        @Option(
            help: ArgumentHelp(
                "Write the shopping list as Markdown to this file, and as CSV beside it.", valueName: "list.md"))
        var output: String?

        public init() {}

        public func run() async throws { try execute(console: .standard) }

        func execute(console: Console) throws {
            // The CSV goes beside the Markdown with this extension, so both would be written to one file.
            if let output, URL(fileURLWithPath: output).pathExtension.lowercased() == "csv" {
                console.error("--output is the Markdown file, such as list.md; the CSV is written beside it.")
                throw ExitCode(2)
            }
            let loader = InputLoader(fixturesRoot: CommandEnvironment.current.fixturesRoot)
            let loadedRoom: Room
            let loadedLayout: Layout
            let prepared: PreparedRoom
            do {
                loadedRoom = try loader.room(room)
                loadedLayout = try loader.layout(layout, roomArgument: room, room: loadedRoom)
            } catch {
                console.error(error.description)
                throw ExitCode(2)
            }
            do {
                prepared = try PreparedRoom(loadedRoom)
            } catch {
                console.error("\(error)")
                throw ExitCode(2)
            }
            let catalogPieces = try readPieces(console: console)
            let store = SuggestionsCommand.store
            guard store.hasIndex else {
                console.error("No suggestion index yet; run `atelier suggestions index <source>` first.")
                throw ExitCode(2)
            }
            let (chosen, piecesProfile) = try resolveProfiles(
                for: loadedLayout, pieces: catalogPieces, console: console)
            let now = SuggestionsCommand.clock()
            try SuggestionsCommand.purgeExpired(store: store, console: console)
            let registry = SourceRegistry.loadInstalled(store: store)
            let products: [SuggestionProduct]
            let judgments: [String: SuggestionJudgmentLine]
            let dismissed: Set<String>
            do {
                // The studio's filter, not `for`'s unfiltered list (decision 874): the output is a shopping list.
                products = SuggestionSources.showable(
                    try store.products(), registry: registry, now: now, includeExpired: true)
                judgments = try store.judgments()
                dismissed = try store.dismissed(profileID: chosen?.id)
            } catch {
                console.error(error.description)
                throw ExitCode(2)
            }
            let (pageSizes, pageSizesProblem) = store.pageSizesForMatching()
            if let pageSizesProblem { console.error(pageSizesProblem) }
            let variant = Self.variantName(layout)
            let plan = ProductPlanBuilder.build(
                ProductPlanInput(
                    room: prepared, layout: loadedLayout, variant: variant, pieces: catalogPieces, profile: chosen,
                    piecesProfile: piecesProfile, products: products, judgments: judgments, pageSizes: pageSizes,
                    dismissed: dismissed, registry: registry, now: now))

            let style = chosen.map { "under \($0.title)" } ?? "with no profile"
            console.output("Product plan for \(loadedRoom.id), \(variant), \(style):")
            var proposals = 0
            for row in plan.rows {
                let items = row.itemIDs.joined(separator: ", ") + (ProductPlanText.count(row).map { " \($0)" } ?? "")
                switch row.content {
                case .piece(let pieceID, let piece):
                    let name = piece?.name ?? "\(pieceID) (no longer in the catalog)"
                    let price = piece?.price.map(ProductPlanText.money) ?? "no price"
                    console.output("\(items): \(name), decided · \(price)")
                case .proposal(let proposal):
                    proposals += 1
                    let candidate = proposal.chosen
                    let product = candidate.product
                    let expired = proposal.isExpired ? " (expired, as last seen)" : ""
                    console.output(
                        "\(items): \(product.name)\(product.maker.map { " · \($0)" } ?? "")"
                            + "\(proposal.isPinned ? " (pinned)" : "")")
                    console.output(
                        "   \(SuggestionText.size(candidate)) (\(SuggestionText.difference(candidate, item: row.itemSize)))"
                            + " · \(SuggestionText.price(product))\(expired)"
                            + " · \(candidate.fit.map(PieceFitText.verdict) ?? "Not checked")")
                    for credit in proposal.credits[product.id] ?? [] { console.output("   \(credit)") }
                    console.output("   \(product.pageURL)")
                case .gap(let gap):
                    console.output("\(items): \(ProductPlanText.gap(gap, row: row))")
                    if case .noneWithinTolerance(let nearest) = gap {
                        let credits = SuggestionAttribution.credits(
                            for: nearest.product, registry: registry, now: now, includeExpired: true)
                        for credit in credits { console.output("   \(credit)") }
                    }
                }
            }
            console.output("")
            console.output(ProductPlanText.summary(plan) + ".")
            for note in ProductPlanText.totalNotes(plan.total) { console.output(note) }
            if let words = ProductPlanText.notCovered(plan) { console.output(words) }

            if let output {
                let markdown = URL(fileURLWithPath: output)
                let csv = markdown.deletingPathExtension().appendingPathExtension("csv")
                let list = ShoppingList.make(
                    plan: plan, roomSlug: loadedRoom.id, variant: variant, registry: registry, now: now)
                do {
                    try list.write(markdown: markdown, csv: csv)
                } catch {
                    console.error("Could not write the shopping list: \(error.localizedDescription)")
                    throw ExitCode(2)
                }
                console.output("Wrote \(markdown.path) and \(csv.path).")
            }
            if proposals == 0 { throw ExitCode(1) }
        }

        /// The pieces in `--pieces`, none without it; exit 2 when the catalog does not read.
        private func readPieces(console: Console) throws -> [Piece] {
            guard let pieces else { return [] }
            do {
                return try PieceCatalog(url: URL(fileURLWithPath: pieces, isDirectory: true)).pieces()
            } catch {
                console.error(error.description)
                throw ExitCode(2)
            }
        }

        /// The variant's name: the argument itself for a fixture variant, else the layout file's name up to its first
        /// dot.
        static func variantName(_ argument: String) -> String {
            guard argument.contains("/") || argument.hasSuffix(".json") else { return argument }
            let name = URL(fileURLWithPath: argument).lastPathComponent
            return String(name.prefix { $0 != "." })
        }

        /// `--profile`, which must name a loaded profile (else exit 2), or the layout's own when it names one; and,
        /// with no profile, the one the layout's placed pieces are closest to, the weak style term (decision 1067).
        private func resolveProfiles(
            for layout: Layout, pieces: [Piece], console: Console
        ) throws -> (DesignProfile?, DesignProfile?) {
            let id = profile ?? layout.provenance.profileID
            let placedWithReading = layout.items.contains { item in
                item.pieceID.flatMap { pieceID in pieces.first { $0.id == pieceID }?.style } != nil
            }
            guard id != nil || placedWithReading else { return (nil, nil) }
            let profiles = try SuggestionsCommand.profiles(console: console)
            var chosen: DesignProfile?
            if let id {
                chosen = profiles.first { $0.id == id }
                if chosen == nil {
                    if profile != nil {
                        console.error(
                            "No profile with ID '\(id)'; the profiles are "
                                + "\(profiles.map(\.id).joined(separator: ", ")).")
                        throw ExitCode(2)
                    }
                    console.error("The layout names profile '\(id)', which is not loaded; ranking with no profile.")
                }
            }
            guard chosen == nil, placedWithReading else { return (chosen, nil) }
            let closest = PieceStyleBlend.measure(layout, pieces: pieces, profiles: profiles).closest
            return (nil, closest.flatMap { score in profiles.first { $0.id == score.profileID } })
        }
    }
}
