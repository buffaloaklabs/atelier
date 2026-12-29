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

/// `atelier listing`: the steps of adding a piece from a product page, one at a time (decisions 433 to 435, 440 and 443).
public struct ListingCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "listing",
        abstract: "Read a product page, and fetch or generate its model.",
        subcommands: [Read.self, Model.self, Generate.self, Isolate.self, EditPhoto.self]
    )

    // Every service below that reaches outside the data directory is unbound by default, and a command that needs one
    // refuses without it. The executable binds the live ones with `AtelierCommand.withLiveParts`, and tests bind
    // stand-ins, so a test that forgets one fails and pays for nothing (decision 2050).

    /// What finds a photo's objects and cuts them out: Vision on macOS (decision 1332). Tests bind a
    /// `StandInSubjectFinder`, so no test runs Vision without `ATELIER_VISION_TESTS=1`.
    @TaskLocal public static var subjectFinder: (any PhotoSubjectFinding)? = nil

    static var liveSubjectFinder: (any PhotoSubjectFinding)? {
        #if os(macOS)
            VisionSubjectIsolator()
        #else
            nil
        #endif
    }

    public init() {}

    /// What loads pages: the offscreen web view on macOS. Tests bind a stand-in, so no test loads a real page
    /// (`noTestLoadsARealPage`).
    @TaskLocal public static var pageLoader: (any ProductPageLoading)? = nil

    /// What downloads models: `URLSessionTransport` on macOS. Tests bind a `StandInTransport`
    /// (`noTestUsesTheLiveTransport`).
    @TaskLocal public static var transport: (any HTTPTransport)? = nil

    static var liveTransport: (any HTTPTransport)? {
        #if os(macOS)
            URLSessionTransport()
        #else
            nil
        #endif
    }

    /// What generates models: Tripo on macOS, with the key in `secrets`. Tests bind a `StandInGenerator`
    /// (`noTestCallsTripo`).
    @TaskLocal public static var generator: (any ModelGenerating)? = nil

    /// What makes the editor of photos for a model's name: Tripo on macOS, with the key in `secrets` (decision 1338).
    /// Tests bind one over a stand-in (`noTestEditsAPhotoForReal`).
    @TaskLocal public static var editor: (@Sendable (String) -> any PhotoEditing)? = nil

    /// Where the Tripo key is kept: the Keychain on macOS (decision 447). While a store is bound, a paid command refuses
    /// unless it holds a key. Tests bind an `InMemorySecretStore`, or none beside a stand-in that needs no key
    /// (`noTestReachesTheKeychain`).
    @TaskLocal public static var secrets: (any SecretStore)? = nil

    /// The dataset lookup a read product goes through, measurement only (decision 452): the index in the data
    /// directory when unbound, which does nothing when no dataset is indexed.
    @TaskLocal public static var datasets: (any DatasetLooking)? = nil

    /// What caps generation in dollars: the budget ledger in `CommandEnvironment`'s data directory when unbound.
    @TaskLocal public static var spending: (any GenerationSpending)? = nil

    /// Runs `body` with the live page loader, network, Tripo, Keychain and Vision bound: part of the executable's entry
    /// (`AtelierCommand.withLiveParts`). Making them reads no key and sends nothing.
    static func withLiveParts<Result: Sendable>(_ body: @Sendable () async -> Result) async -> Result {
        await $subjectFinder.withValue(liveSubjectFinder) {
            await $pageLoader.withValue(livePageLoader) {
                await $transport.withValue(liveTransport) {
                    await $secrets.withValue(liveSecrets) {
                        await $generator.withValue(liveGenerator) {
                            await $editor.withValue(liveEditor) { await body() }
                        }
                    }
                }
            }
        }
    }

    static var liveSecrets: (any SecretStore)? {
        #if os(macOS)
            KeychainSecretStore()
        #else
            nil
        #endif
    }

    static var liveGenerator: (any ModelGenerating)? {
        #if os(macOS)
            TripoClient.live(secrets: KeychainSecretStore())
        #else
            nil
        #endif
    }

    /// An edit resumed is only downloaded, so a model this build does not know gets the default's client; a new edit
    /// with one is refused before this is asked (`EditPhoto.validate`).
    static var liveEditor: (@Sendable (String) -> any PhotoEditing)? {
        #if os(macOS)
            return { model in
                TripoClient.live(
                    secrets: KeychainSecretStore(),
                    editModel: TripoClient.EditModel(rawValue: model) ?? TripoClient.editModel)
            }
        #else
            return nil
        #endif
    }

    /// Asks a person a yes-or-no question on the terminal; `nil` when there is no terminal to ask on.
    @TaskLocal public static var confirm: @Sendable (String) -> Bool? = ListingCommand.askOnTerminal

    @Sendable static func askOnTerminal(_ question: String) -> Bool? {
        guard isatty(STDIN_FILENO) != 0 else { return nil }
        FileHandle.standardError.write(Data("\(question) ".utf8))
        guard let answer = readLine() else { return false }
        return ["y", "yes"].contains(answer.trimmingCharacters(in: .whitespaces).lowercased())
    }

    #if os(macOS)
        /// `part`, the generator or editor bound; refused when there is none, or when the secret store bound holds no
        /// Tripo key. Asked before a price is shown, so nothing is asked or reserved without them.
        static func paidPart<Part>(_ part: Part?, named name: String, console: Console) throws -> Part {
            guard let part else {
                console.error("No \(name) is available (none on this platform, or none bound).")
                throw ExitCode(2)
            }
            if let secrets = ListingCommand.secrets, !secrets.hasSecret(for: .tripo) {
                console.error(SecretError.missing(.tripo).description)
                throw ExitCode(2)
            }
            return part
        }
    #endif

    /// Prints the price and the month's spend against the cap, then asks to go on unless `yes`; exits 2 without
    /// consent. `what`, `verb` and `done` name the paid step: "generation", "Generate", "generated".
    static func askToPay(
        _ estimate: Money, what: String, verb: String, done: String, yes: Bool, spending: any GenerationSpending,
        console: Console
    ) async throws {
        let spent: Money
        let cap: Money
        do {
            spent = try await spending.monthToDate()
            cap = try await spending.cap()
        } catch {
            console.error(error.description)
            throw ExitCode(1)
        }
        console.output(
            "This \(what) costs \(estimate.words); this month's come to \(spent.words) of the \(cap.words) cap.")
        if yes { return }
        guard let answer = confirm("\(verb) for \(estimate.words)? [y/N]") else {
            console.error("Nothing was \(done): without a terminal to ask on, pass --yes.")
            throw ExitCode(2)
        }
        guard answer else {
            console.output("Nothing was \(done).")
            throw ExitCode(2)
        }
    }

    static var livePageLoader: (any ProductPageLoading)? {
        #if os(macOS)
            PagesAndFiles(web: OffscreenPageLoader.live, file: OffscreenPageLoader(policy: .offline))
        #else
            nil
        #endif
    }

    /// `web` for an address, and `file`, which blocks every request, for a saved page (decision 2075).
    struct PagesAndFiles: ProductPageLoading {
        let web: any ProductPageLoading
        let file: any ProductPageLoading

        func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
            -> ProductPage
        {
            try await (url.isFileURL ? file : web).load(url, progress: progress)
        }
    }

    /// `atelier listing isolate` (decision 1332).
    public struct Isolate: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "isolate",
            abstract: "Find a photo's separate objects and cut the chosen ones out on white.",
            discussion: """
                Finds the photo's separate objects with Vision, prints each one's number, its share of the photo and \
                its box, and writes the kept objects on white as a PNG, cropped to them with a margin and at most \
                3072 pixels on its longer side. Keeps the largest object unless --keep names others. With --marked, \
                also writes the photo with each object outlined and numbered, as a JPEG. Makes no model call and \
                reaches no network. Exit 0; 1 when nothing is found or the cut-out cannot be made; 2 on a usage \
                error, a number the photo does not have included.
                """
        )

        @Argument(help: "A JPEG or PNG photo.")
        var photo: String

        @Option(help: "The PNG file to write the cut-out to.")
        var output: String

        @Option(help: "The numbers of the objects to keep, separated by commas; the largest when not given.")
        var keep: String?

        @Option(help: "A JPEG file to write the photo with each object outlined and numbered to.")
        var marked: String?

        public init() {}

        /// The numbers `--keep` names; `nil` when it is not given.
        var keptNumbers: [Int]? {
            get throws {
                guard let keep else { return nil }
                let parts = keep.split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                let numbers = parts.compactMap { Int($0) }
                guard !parts.isEmpty, numbers.count == parts.count else {
                    throw ValidationError("--keep takes object numbers separated by commas, such as 1,3.")
                }
                return numbers
            }
        }

        public func validate() throws {
            _ = try keptNumbers
        }

        public func run() async throws {
            try await execute(console: .standard)
        }

        func execute(console: Console) async throws {
            guard let finder = ListingCommand.subjectFinder else {
                throw ValidationError("No object finder is available (none on this platform, or none bound).")
            }
            let photoURL = URL(fileURLWithPath: photo)
            guard FileManager.default.fileExists(atPath: photoURL.path) else {
                throw ValidationError("\(photo) does not exist.")
            }
            guard let found = await finder.subjects(in: photoURL) else {
                console.error(PhotoPreparationError.unreadable.description)
                throw ExitCode(1)
            }
            guard let largest = found.largest else {
                console.error(PhotoPreparationError.noSubjects.description)
                throw ExitCode(1)
            }
            for subject in found.subjects {
                console.output(Self.line(subject))
            }
            let keeping = try keptNumbers ?? [largest]
            let missing = keeping.filter { !found.numbers.contains($0) }
            guard missing.isEmpty else {
                let has = found.numbers.map(String.init).joined(separator: ", ")
                let named = missing.map(String.init).joined(separator: ", ")
                throw ValidationError("This photo has no object \(named); its objects are \(has).")
            }
            let kept = found.numbers.filter { keeping.contains($0) }
            if let marked {
                let markedURL = URL(fileURLWithPath: marked)
                guard await finder.markedPhoto(of: photoURL, subjects: found, into: markedURL) else {
                    console.error("Drawing Room couldn't write the marked photo to \(marked).")
                    throw ExitCode(1)
                }
                console.output("Marked photo: \(markedURL.path)")
            }
            let outputURL = URL(fileURLWithPath: output)
            let shortSide: Int
            do {
                shortSide = try await finder.cutOut(photoURL, keeping: Set(kept), into: outputURL)
            } catch {
                console.error(error.description)
                throw ExitCode(1)
            }
            let keptWords = kept.map(String.init).joined(separator: ", ")
            console.output("Kept \(kept.count) of \(found.subjects.count) objects: \(keptWords).")
            console.output("Cut-out: \(shortSide) pixels on its short side, \(outputURL.path)")
            if shortSide < PhotoInstructionText.warningShortSide {
                console.output(
                    "Warning: under \(PhotoInstructionText.warningShortSide) pixels on its short side, a model made "
                        + "from it may lack detail.")
            }
        }

        /// "Object 3: 18.0% of the photo, box from 10% across and 20% down, 40% wide and 60% high".
        static func line(_ subject: PhotoSubject) -> String {
            func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
            let share = String(format: "%.1f%%", subject.share * 100)
            return "Object \(subject.number): \(share) of the photo, box from \(percent(subject.x)) across and "
                + "\(percent(subject.y)) down, \(percent(subject.width)) wide and \(percent(subject.height)) high"
        }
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
                throw ValidationError("No page loader is available (none on this platform, or none bound).")
            }
            let folder = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let page: ProductPage
            do throws(PageLoadError) {
                page = try await loader.load(url) { _ in }
                if let refusal = page.refusal { throw refusal }
            } catch {
                console.error(error.description)
                throw ExitCode(1)
            }
            let listing = ListingParser.parse(page)
            if listing.name != nil || !listing.identifiers.isEmpty {
                let datasets =
                    ListingCommand.datasets
                    ?? LocalDatasetLookup(
                        dataDirectory: DataDirectory.url(environment: CommandEnvironment.current.variables))
                await datasets.lookUp(listing, at: Date())
            }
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

    /// `atelier listing generate`.
    public struct Generate: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "generate",
            abstract: "Generate a model from one product photo, confirmed and capped.",
            discussion: """
                Prints the generation's price and this month's spend against the cap in generation.json, asks to go \
                on (or takes --yes; without a terminal, --yes is required), reserves the price in the budget ledger, \
                records the generation as pending in the catalog before asking Tripo to create it, uploads the photo, \
                waits for the model, downloads it to tripo.glb and prepares working.usdz, and full.usdz when it has \
                more detail. With --product-url, the record names the product, so the studio finds it when the \
                product is added. A generation interrupted, timed out or not downloaded stays pending and is \
                finished with --resume <task-id>, without paying again. When Tripo's answer to the request is lost, \
                the generation is counted as charged and kept as pending. The key is the one entered in Drawing \
                Room's Settings, read from the Keychain when the call is made; macOS may ask to allow it. Exit 0; 1 \
                when the generation fails or is left pending; 2 with no key saved, without consent or on a usage \
                error; 3 when the month's cap would be passed.
                """
        )

        @Argument(help: "A JPEG or PNG photo of the product alone; not with --resume.")
        var photo: String?

        @Option(help: "The folder to write tripo.glb, working.usdz and full.usdz into.")
        var output: String

        @Option(help: "The product page the photo came from, recorded with the pending generation.")
        var productURL: String?

        @Option(help: "Finish a pending generation by its task ID, without paying again.")
        var resume: String?

        @Flag(help: "Detailed texture ($0.40 rather than $0.30).")
        var detailed = false

        @Flag(help: "Remove lighting baked into the photo.")
        var delight = false

        @Flag(help: "Generate without asking.")
        var yes = false

        public init() {}

        public func validate() throws {
            if resume != nil && photo != nil { throw ValidationError("--resume takes no photo.") }
            if resume == nil && photo == nil { throw ValidationError("Give a photo, or --resume <task-id>.") }
            if let productURL, !Piece.isWebAddress(productURL) {
                throw ValidationError("\(productURL) is not a web address.")
            }
        }

        public func run() async throws {
            try await execute(console: .standard)
        }

        func execute(console: Console) async throws {
            #if os(macOS)
                let variables = CommandEnvironment.current.variables
                let generator = try ListingCommand.paidPart(
                    ListingCommand.generator, named: "model generator", console: console)
                let spending = ListingCommand.spending ?? LedgerGenerationSpending.live(environment: variables)
                let catalog = LocalProductCatalog(url: LocalProductCatalog.standardURL(environment: variables))
                let pending: PendingGeneration
                if let resume {
                    guard
                        let found = catalog.pendingGenerations(now: Date()).first(where: {
                            $0.taskID == resume && $0.isGeneration
                        })
                    else {
                        console.error("No pending generation has the task ID \(resume).")
                        throw ExitCode(2)
                    }
                    guard found.isConfirmed else {
                        console.error(
                            "Tripo's answer to that request was lost, so its task cannot be found; it is counted as "
                                + "charged.")
                        throw ExitCode(1)
                    }
                    pending = found
                } else {
                    pending = try await submit(
                        generator: generator, spending: spending, catalog: catalog, console: console)
                }
                try await finish(
                    pending, generator: generator, spending: spending, catalog: catalog, console: console)
            #else
                throw ValidationError("Generating models needs macOS.")
            #endif
        }

        #if os(macOS)
            /// Why a product whose generation is pending is not paid for again, and how to finish that one (decision 1902).
            private static func pendingLine(_ pending: PendingGeneration) -> String {
                let start = "A generation of this product is pending, so nothing was paid."
                if !pending.isConfirmed {
                    return
                        "\(start) Tripo's answer to its request was lost, so its task cannot be found; it is counted as "
                        + "charged. Import the product in Drawing Room to discard it."
                }
                guard pending.canRetry else { return "\(start) \(ListingJob.unfinishableReason(pending))" }
                return "\(start) Finish it without paying again: atelier listing generate --resume \(pending.taskID) "
                    + "--output <folder>"
            }

            /// Asks, reserves, records and submits; the pending generation it leaves.
            private func submit(
                generator: any ModelGenerating, spending: any GenerationSpending, catalog: LocalProductCatalog,
                console: Console
            ) async throws -> PendingGeneration {
                let photoURL = URL(fileURLWithPath: photo ?? "")
                guard FileManager.default.fileExists(atPath: photoURL.path) else {
                    console.error("\(photo ?? "") does not exist.")
                    throw ExitCode(2)
                }
                let identifiers = productURL.flatMap(ProductIdentifier.fromWebAddress) ?? []
                let earlier: PendingGeneration?
                do {
                    earlier = try catalog.pending(matching: identifiers, now: Date())
                } catch {
                    console.error("\(error.description) Nothing was paid.")
                    throw ExitCode(1)
                }
                if let earlier {
                    console.error(Self.pendingLine(earlier))
                    throw ExitCode(1)
                }
                let options = GenerationOptions(textureQuality: detailed ? .detailed : .standard, delight: delight)
                let estimate = generator.estimate(options)
                try await ListingCommand.askToPay(
                    estimate, what: "generation", verb: "Generate", done: "generated", yes: yes, spending: spending,
                    console: console)
                do {
                    let submitted = try await RecordedSubmission.submit(
                        photo: photoURL, options: options, estimate: estimate,
                        product: RecordedSubmission.Product(
                            identifiers: identifiers, name: photoURL.deletingPathExtension().lastPathComponent,
                            maker: nil, productURL: productURL ?? ""),
                        generator: generator, spending: spending, catalog: catalog)
                    console.output("Submitted task \(submitted.pending.taskID).")
                    return submitted.pending
                } catch {
                    console.error(error.description)
                    if case .capReached = error { throw ExitCode(3) }
                    throw ExitCode(1)
                }
            }

            /// Waits for the task, downloads and prepares its model, settles its cost and removes its record; a
            /// generation interrupted, timed out or not downloaded stays pending for `--resume`.
            private func finish(
                _ pending: PendingGeneration, generator: any ModelGenerating, spending: any GenerationSpending,
                catalog: LocalProductCatalog, console: Console
            ) async throws {
                let reservation = pending.ledgerReservationID.map {
                    SpendingReservation(id: $0, service: pending.service, estimate: pending.estimate)
                }
                let folder = URL(fileURLWithPath: output)
                let generated: GeneratedModel
                do {
                    generated = try await generator.wait(
                        for: SubmittedGeneration(taskID: pending.taskID, submittedAt: pending.submittedAt),
                        into: folder
                    ) { progress in
                        console.output("\(progress.status) \(Int((progress.fraction * 100).rounded()))%")
                    }
                } catch {
                    switch error {
                    case .ended:
                        if !pending.isCostSettled, let reservation { await spending.release(reservation) }
                        try? catalog.removePending(taskID: pending.taskID)
                    case .expired:
                        if !pending.isCostSettled, let reservation {
                            await spending.settle(reservation, cost: pending.estimate)
                        }
                        try? catalog.removePending(taskID: pending.taskID)
                    default:
                        console.error(
                            "The generation stays pending; finish it with --resume \(pending.taskID) within seven days."
                        )
                    }
                    console.error(error.description)
                    throw ExitCode(1)
                }
                if !pending.isCostSettled, let reservation {
                    await spending.settle(reservation, cost: generated.cost)
                }
                try? catalog.removePending(taskID: pending.taskID)
                console.output("Downloaded \(generated.file.path); it cost \(generated.cost.words).")
                let work = FileManager.default.temporaryDirectory.appending(
                    path: "DrawingRoom-generate-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: work) }
                let prepared: LevelsOfDetail.PreparedModels
                do {
                    prepared = try LevelsOfDetail.prepare(candidates: [generated.file], workFolder: work)
                } catch {
                    console.error("The model could not be prepared: \(error.description)")
                    throw ExitCode(1)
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
                }
                console.output("The model faces +x; turn it by \(Int(generated.frontTurnDegrees))° to face front.")
            }
        #endif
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
                    guard let bound = ListingCommand.transport else {
                        throw ValidationError(
                            "No network transport is available (none on this platform, or none bound).")
                    }
                    web = bound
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
                    console.output("Note: \(note.replacingOccurrences(of: "https://file.invalid/", with: ""))")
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
