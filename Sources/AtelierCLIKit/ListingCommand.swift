import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import AtelierStudio
import AtelierUSD
import Foundation

#if os(macOS)
    import AtelierListing
#endif

/// `atelier listing`: the steps of adding a piece from a product page, one at a time (decisions 433 to 435 and 440).
public struct ListingCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "listing",
        abstract: "Read a product page, and fetch or generate its model.",
        subcommands: [Read.self, Model.self]
    )

    public init() {}

    /// What loads pages: the offscreen web view on macOS. Tests bind a stand-in, so no test loads a real page
    /// (`noTestLoadsARealPage`).
    @TaskLocal public static var pageLoader: (any ProductPageLoading)? = ListingCommand.livePageLoader

    /// What downloads models: `URLSessionTransport` on macOS. Tests bind a `StandInTransport`
    /// (`noTestUsesTheLiveTransport`).
    @TaskLocal public static var transport: (any HTTPTransport)? = ListingCommand.liveTransport

    static var liveTransport: (any HTTPTransport)? {
        #if os(macOS)
            URLSessionTransport()
        #else
            nil
        #endif
    }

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

    /// `atelier listing model`.
    public struct Model: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "model",
            abstract: "Prepare a page's own model from files or web addresses.",
            discussion: """
                Takes GLB or USDZ models, as files or web addresses (downloaded, each at most 200 MB), tries them in \
                the order a page's would be (USDZ first), converts and checks each with Apple's USD tools, and \
                writes working.usdz, and full.usdz when a candidate has more detail than the working model's \
                50,000 triangles. Prints each candidate refused and the triangle counts. Exit 0; 1 when none can be \
                used; 2 on a usage error.
                """
        )

        @Argument(help: "GLB or USDZ files or web addresses, the levels of one product.")
        var sources: [String]

        @Option(help: "The folder to write working.usdz and full.usdz into.")
        var output: String

        public init() {}

        public func run() async throws {
            try await execute(console: .standard)
        }

        func execute(console: Console) async throws {
            #if os(macOS)
                guard !sources.isEmpty else { throw ValidationError("Name at least one model.") }
                let folder = URL(fileURLWithPath: output)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let work = FileManager.default.temporaryDirectory.appending(
                    path: "DrawingRoom-model-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: work) }
                var files: [String: URL] = [:]
                var links: [PageModelLink] = []
                var needsWeb = false
                for (index, source) in sources.enumerated() {
                    let lowered = source.lowercased()
                    let isWeb = lowered.hasPrefix("http://") || lowered.hasPrefix("https://")
                    let format: PageModelLink.Format
                    if isWeb {
                        guard URL(string: source) != nil, Piece.isWebAddress(source) else {
                            throw ValidationError("\(source) is not a web address.")
                        }
                        needsWeb = true
                        format = lowered.hasSuffix(".usdz") ? .usdz : .glb
                        links.append(
                            PageModelLink(
                                url: source, format: format, source: format == .usdz ? .arLink : .jsonLD3DModel))
                    } else {
                        let url = URL(fileURLWithPath: source)
                        guard FileManager.default.fileExists(atPath: url.path) else {
                            throw ValidationError("\(source) does not exist.")
                        }
                        format = ModelConverter.kind(of: url) == .usdz ? .usdz : .glb
                        // A file is served to the preparer under a made-up address, keeping its name.
                        let address = "https://file.invalid/\(index)/\(url.lastPathComponent)"
                        files[address] = url
                        links.append(
                            PageModelLink(
                                url: address, format: format, source: format == .usdz ? .arLink : .jsonLD3DModel))
                    }
                }
                var web: (any HTTPTransport)?
                if needsWeb {
                    guard let live = ListingCommand.transport else { throw ValidationError("Downloading needs macOS.") }
                    web = live
                }
                let transport = FilesOrWeb(files: files, web: web)
                let prepared: PreparedPageModel
                do {
                    prepared = try await ListingModelPreparer(transport: transport)
                        .prepare(links, workFolder: work) { console.output($0) }
                } catch {
                    console.error(error.description)
                    throw ExitCode(1)
                }
                for note in prepared.notes {
                    console.output("Refused: \(note.replacingOccurrences(of: "https://file.invalid/", with: ""))")
                }
                let working = folder.appending(path: "working.usdz")
                try? FileManager.default.removeItem(at: working)
                try FileManager.default.copyItem(at: prepared.working, to: working)
                console.output("Working model: \(prepared.workingTriangles.formatted()) triangles, \(working.path)")
                let full = folder.appending(path: "full.usdz")
                try? FileManager.default.removeItem(at: full)
                if let source = prepared.full, let triangles = prepared.fullTriangles {
                    try FileManager.default.copyItem(at: source, to: full)
                    console.output("Full model: \(triangles.formatted()) triangles, \(full.path)")
                } else {
                    console.output("No full model: the working model has every triangle.")
                }
            #else
                throw ValidationError("Preparing models needs macOS.")
            #endif
        }
    }
}

#if os(macOS)
    /// Files named on the command line under made-up `file.invalid` addresses, and web addresses through the live
    /// transport.
    private struct FilesOrWeb: HTTPTransport {
        let files: [String: URL]
        let web: (any HTTPTransport)?

        func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
            guard let web else { throw .unreachable("no network") }
            return try await web.data(for: request)
        }

        func download(
            _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
        ) async throws(TransportError) {
            if let source = files[url.absoluteString] {
                let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                guard size <= maximumBytes else { throw .tooLarge(limit: maximumBytes) }
                do {
                    try? FileManager.default.removeItem(at: file)
                    try FileManager.default.copyItem(at: source, to: file)
                } catch {
                    throw .unreachable(error.localizedDescription)
                }
                progress(1)
                return
            }
            guard let web else { throw .unreachable("no network") }
            try await web.download(url, to: file, maximumBytes: maximumBytes, progress: progress)
        }
    }
#endif
