import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import AtelierStudio
import Foundation

#if os(macOS)
    import AtelierListing
#endif

/// `atelier listing`: the steps of adding a piece from a product page, one at a time (decisions 433 to 435).
public struct ListingCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "listing",
        abstract: "Read a product page, and fetch or generate its model.",
        subcommands: [Read.self]
    )

    public init() {}

    /// What loads pages: the offscreen web view on macOS. Tests bind a stand-in, so no test loads a real page
    /// (`noTestLoadsARealPage`).
    @TaskLocal public static var pageLoader: (any ProductPageLoading)? = ListingCommand.livePageLoader

    static var livePageLoader: (any ProductPageLoading)? {
        #if os(macOS)
            OffscreenPageLoader.live
        #else
            nil
        #endif
    }

    /// `atelier listing read`.
    public struct Read: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "read",
            abstract: "Read a product page into a listing.",
            discussion: """
                Loads a web address in an offscreen web view, or a saved .html file with every request blocked, and \
                writes page.json (what the page holds), listing.json (the product record, identifiers, dimensions and \
                price Core read, the page's models and photos) and, with --model, proposal.json (the piece form's \
                proposal after one counted model call). Exit 0; 1 when the page does not load; 2 on a usage error.
                """
        )

        @Argument(help: "A web address, or a saved .html file.")
        var source: String

        @Option(help: "The folder to write page.json, listing.json and proposal.json into.")
        var output: String

        @Option(help: "Make one counted extraction call with this model.")
        var model: String?

        public init() {}

        public func run() async throws {
            try await execute(console: .standard)
        }

        func execute(console: Console) async throws {
            let url: URL
            if source.lowercased().hasPrefix("http://") || source.lowercased().hasPrefix("https://") {
                guard let web = URL(string: source), Piece.isWebAddress(source) else {
                    throw ValidationError("\(source) is not a web address.")
                }
                url = web
            } else {
                url = URL(fileURLWithPath: source)
                guard FileManager.default.fileExists(atPath: url.path) else {
                    throw ValidationError("\(source) does not exist.")
                }
            }
            guard let loader = ListingCommand.pageLoader else {
                throw ValidationError("Reading pages needs macOS.")
            }
            let folder = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let page: ProductPage
            do {
                page = try await loader.load(url) { _ in }
            } catch {
                console.error(error.description)
                throw ExitCode(1)
            }
            let listing = ListingParser.parse(page)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try (encoder.encode(page) + Data("\n".utf8)).write(to: folder.appending(path: "page.json"))
            try (encoder.encode(listing) + Data("\n".utf8)).write(to: folder.appending(path: "listing.json"))
            console.output("Name: \(listing.name ?? "not in the page's record")")
            console.output("Maker: \(listing.maker ?? "not in the page's record")")
            console.output("Identifiers: \(listing.identifiers.map(\.key).joined(separator: ", "))")
            for (word, value) in [
                ("Width", listing.dimensions.width), ("Depth", listing.dimensions.depth),
                ("Height", listing.dimensions.height),
            ] {
                console.output(
                    "\(word): \(value.map { "\(Length.feetAndInches($0.value)) (\($0.quote))" } ?? "not found")")
            }
            console.output("Price: \(listing.price.map { "\($0.value.words) (\($0.quote))" } ?? "not found")")
            console.output("Models: \(listing.pageModels.count), photos: \(listing.photos.count)")
            for note in listing.notes { console.output("Note: \(note)") }
            guard let model else { return }
            let proposal = try await extract(listing: listing, modelName: model, console: console)
            let merged = ListingProposal.merged(listing: listing, extracted: proposal)
            try (encoder.encode(merged) + Data("\n".utf8)).write(to: folder.appending(path: "proposal.json"))
            for dropped in merged.dropped { console.output("Dropped: \(dropped)") }
        }

        /// One counted extraction over the listing's description; `nil` when the call is refused or fails, which is
        /// printed.
        private func extract(listing: ProductListing, modelName: String, console: Console) async throws
            -> PieceFormProposal?
        {
            let environment = CommandEnvironment.current
            let descriptor = try environment.descriptor(modelName)
            let ledger = try environment.ledger(cap: nil)
            let languageModel = try descriptor.make()
            let result = await PieceExtractor.extract(
                description: ListingProposal.description(for: listing), model: languageModel,
                modelName: descriptor.name, billing: descriptor.billing, accounting: .counted(in: ledger),
                classifyFailure: descriptor.classifyFailure)
            if let refusal = result.refusal {
                console.error("No call was made: \(refusal)")
                return nil
            }
            guard let proposal = result.proposal else {
                console.error("The extraction failed: \(result.record.failure?.message ?? "no answer").")
                return nil
            }
            return PieceFormProposal(
                name: proposal.name, maker: proposal.maker, kind: proposal.kind,
                width: proposal.width.map { .init(meters: $0.meters, quote: $0.quote) },
                depth: proposal.depth.map { .init(meters: $0.meters, quote: $0.quote) },
                height: proposal.height.map { .init(meters: $0.meters, quote: $0.quote) },
                productURL: proposal.productURL, notes: proposal.notes,
                price: proposal.price.map { .init(money: $0.money, quote: $0.quote) }, dropped: proposal.dropped)
        }
    }
}
