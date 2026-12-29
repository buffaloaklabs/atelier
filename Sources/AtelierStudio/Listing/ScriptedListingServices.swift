import AtelierCore
import Foundation

/// A made-up listing, replayed for tests and `--listing-script` (decision 451): the page (a fixture page, or a
/// failure), whether the page's model is used, the generator's behavior, the photos' statistics and the month's spend.
/// No page, download, key or generation is real.
public struct ListingScript: Codable, Sendable, Equatable {
    public enum PageFailure: String, Codable, Sendable {
        case blocked
        case unreachable
        /// The page never loads, until the listing is canceled: the sheet stays on "Reading the page…".
        case hangs
    }

    public enum Generator: String, Codable, Sendable {
        case done
        case running
        case failing
        case none
    }

    /// A fixture page, relative to `Fixtures/`; ignored when `pageFailure` is set.
    public var page: String?
    public var pageFailure: PageFailure?
    /// Leave the page's own models out, so the search goes on to a generation.
    public var withoutPageModels: Bool
    public var generator: Generator
    /// Each photo's statistics, in the page's order; a photo past the list reads as a room scene.
    public var photoStats: [PhotoStats]
    public var spentUSD: Decimal
    public var capUSD: Decimal
    /// The page's product is in the catalog before the listing starts, so the search finds it there.
    public var cataloged: Bool
    /// The models are the assets' textured ones, their materials naming their textures as a generated model's do
    /// (`Assets.textured`; decision 680), when the assets have them.
    public var texturedModels: Bool
    /// Each made-up host's `robots.txt`, by host, which the stand-in network answers; a host not listed answers
    /// nothing, so a read on its own skips its pages (decision 1131).
    public var robots: [String: String]
    /// The kind a made-up extraction proposes for the page, through `ScriptedKindExtractor`, so a page whose name
    /// says nothing of its kind is read as that kind with no model call (decision 1200); none, no extraction.
    public var kind: FurnitureKind?
    /// The page photo, counted from 0, served as the assets' made-up framed print (`Assets.artPhoto`), for a wall art
    /// page (decision 1200).
    public var artPhoto: Int?
    /// Each photo's made-up parts, in the page's order as `photoStats` is, which `StandInSubjectFinder` answers with,
    /// so the sheet shows the box for instructions (decision 1336). A photo with two or more is served as the assets'
    /// made-up busy photo; `nil`, the default, finds no parts and hides the box.
    public var subjects: [[PhotoSubject]]?
    /// What `StandInPhotoInstructor` reads for every photo in `subjects`, under the one model name `stand-in`; none,
    /// no model, so only the template fills the box (decision 1336).
    public var reading: ScriptedReading?
    /// Whether the photo's paid edit is offered, through `StandInPhotoEditor`, whose every edit is the assets' made-up
    /// one; none by default, as in the app (decision 1339). Shown only with `subjects`, which bring the box.
    public var editor: Bool?
    /// Whether every edit is paid for and its image cannot be downloaded (decision 1791).
    public var losesEdit: Bool?
    /// Whether the page's own model fails to download every time, so the offer has Try Again (decision 1867).
    public var failsPageModel: Bool?
    /// How each product goes, by the last part of its page's address: with it every address is a product of its own, made
    /// from `page` (decision 1906).
    public var products: [String: ScriptedOutcome]?

    /// A made-up reading of a photo's instruction (decision 1336).
    public struct ScriptedReading: Codable, Sendable, Equatable {
        /// The instruction the made-up model writes.
        public var instruction: String
        /// The numbers of the parts it keeps.
        public var keep: [Int]
        /// Whether the instruction asks for what a cut-out cannot do.
        public var needsEdit: Bool

        public init(instruction: String, keep: [Int], needsEdit: Bool = false) {
            self.instruction = instruction
            self.keep = keep
            self.needsEdit = needsEdit
        }
    }

    public init(
        page: String?, pageFailure: PageFailure? = nil, withoutPageModels: Bool = false, generator: Generator = .done,
        photoStats: [PhotoStats] = [], spentUSD: Decimal = 0, capUSD: Decimal = 10, cataloged: Bool = false,
        texturedModels: Bool = false, robots: [String: String] = [:], kind: FurnitureKind? = nil, artPhoto: Int? = nil,
        subjects: [[PhotoSubject]]? = nil, reading: ScriptedReading? = nil, editor: Bool? = nil, losesEdit: Bool? = nil,
        failsPageModel: Bool? = nil, products: [String: ScriptedOutcome]? = nil
    ) {
        self.products = products
        self.failsPageModel = failsPageModel
        self.editor = editor
        self.losesEdit = losesEdit
        self.subjects = subjects
        self.reading = reading
        self.robots = robots
        self.kind = kind
        self.artPhoto = artPhoto
        self.page = page
        self.pageFailure = pageFailure
        self.withoutPageModels = withoutPageModels
        self.generator = generator
        self.photoStats = photoStats
        self.spentUSD = spentUSD
        self.capUSD = capUSD
        self.cataloged = cataloged
        self.texturedModels = texturedModels
    }

    private enum CodingKeys: String, CodingKey {
        case page, pageFailure, withoutPageModels, generator, photoStats, spentUSD, capUSD, cataloged, texturedModels
        case robots, kind, artPhoto, subjects, reading, editor, losesEdit, failsPageModel, products
    }

    /// Every key but `page` or `pageFailure` may be left out, for its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        page = try container.decodeIfPresent(String.self, forKey: .page)
        pageFailure = try container.decodeIfPresent(PageFailure.self, forKey: .pageFailure)
        withoutPageModels = try container.decodeIfPresent(Bool.self, forKey: .withoutPageModels) ?? false
        generator = try container.decodeIfPresent(Generator.self, forKey: .generator) ?? .done
        photoStats = try container.decodeIfPresent([PhotoStats].self, forKey: .photoStats) ?? []
        spentUSD = try container.decodeIfPresent(Decimal.self, forKey: .spentUSD) ?? 0
        capUSD = try container.decodeIfPresent(Decimal.self, forKey: .capUSD) ?? 10
        cataloged = try container.decodeIfPresent(Bool.self, forKey: .cataloged) ?? false
        texturedModels = try container.decodeIfPresent(Bool.self, forKey: .texturedModels) ?? false
        robots = try container.decodeIfPresent([String: String].self, forKey: .robots) ?? [:]
        kind = try container.decodeIfPresent(FurnitureKind.self, forKey: .kind)
        artPhoto = try container.decodeIfPresent(Int.self, forKey: .artPhoto)
        subjects = try container.decodeIfPresent([[PhotoSubject]].self, forKey: .subjects)
        reading = try container.decodeIfPresent(ScriptedReading.self, forKey: .reading)
        editor = try container.decodeIfPresent(Bool.self, forKey: .editor)
        losesEdit = try container.decodeIfPresent(Bool.self, forKey: .losesEdit)
        failsPageModel = try container.decodeIfPresent(Bool.self, forKey: .failsPageModel)
        products = try container.decodeIfPresent([String: ScriptedOutcome].self, forKey: .products)
    }
}

/// Listing services over a `ListingScript`: the stand-in loader, network, preparer, generator, spending and photo
/// statistics, and a real `LocalProductCatalog` at `catalogURL`.
public struct ScriptedListingServices: Sendable {
    /// The one model name a script's readings are made under (decision 1336).
    public static let modelName = "stand-in"

    /// The files the script's services hand out: a made-up USDZ model facing +z (the page's), the same facing +x
    /// (a generation's, as Tripo's face), a photo of the product alone on white and a room scene. The app writes them
    /// (`ListingScriptAssets`); tests write their own.
    public struct Assets: Sendable {
        public var model: URL
        public var generatedModel: URL
        public var productPhoto: URL
        public var roomPhoto: URL
        /// A made-up swatch, served for every page image that is not a photo, so a selection's swatch downloads.
        public var swatch: URL?
        /// The stand-in finisher's made-up tint (decision 547); without one it copies the model as it is.
        public var paint: StandInFinisher.Paint?
        /// The stand-in retexturer's made-up result (decision 568); without one Retexture with Tripo… is not offered.
        public var retexturedModel: URL?
        /// The same models textured, for a script with `texturedModels` (decision 680).
        public var textured: Textured?
        /// A made-up photo of a framed print on a wall, served for a script's `artPhoto` (decision 1200).
        public var artPhoto: URL?
        /// The made-up photo with several things in it, for a script's `subjects` (decision 1336); without it a photo
        /// is served by its statistics and every cut-out is `productPhoto`.
        public var busy: Busy?

        /// A made-up photo with several things in it, and the product cut out of it on white, which stands in for
        /// every cut-out whatever parts are kept, and the same photo as a paid edit would return it.
        public struct Busy: Sendable {
            public var photo: URL
            public var cutOut: URL
            public var edited: URL

            public init(photo: URL, cutOut: URL, edited: URL) {
                self.photo = photo
                self.cutOut = cutOut
                self.edited = edited
            }
        }

        /// Textured models in place of `model`, `generatedModel` and `retexturedModel`, and the stand-in finisher's
        /// paint for them.
        public struct Textured: Sendable {
            public var model: URL
            public var generatedModel: URL
            public var retexturedModel: URL
            public var paint: StandInFinisher.Paint

            public init(model: URL, generatedModel: URL, retexturedModel: URL, paint: @escaping StandInFinisher.Paint) {
                self.model = model
                self.generatedModel = generatedModel
                self.retexturedModel = retexturedModel
                self.paint = paint
            }
        }

        /// These assets with the textured models in place of the others, when there are any.
        public var texturedInPlace: Assets {
            guard let textured else { return self }
            var assets = self
            assets.model = textured.model
            assets.generatedModel = textured.generatedModel
            assets.retexturedModel = textured.retexturedModel
            assets.paint = textured.paint
            return assets
        }

        public init(
            model: URL, generatedModel: URL, productPhoto: URL, roomPhoto: URL, swatch: URL? = nil,
            paint: StandInFinisher.Paint? = nil, retexturedModel: URL? = nil
        ) {
            self.retexturedModel = retexturedModel
            self.model = model
            self.generatedModel = generatedModel
            self.productPhoto = productPhoto
            self.roomPhoto = roomPhoto
            self.swatch = swatch
            self.paint = paint
        }
    }

    public let script: ListingScript
    public let services: ListingServices
    public let generator: StandInGenerator?
    public let spending: StandInSpending
    private let busy: URL?
    private let busyPhotoName: String?

    public init(script: ListingScript, fixtures: FixtureCatalog, assets given: Assets, catalogURL: URL) throws {
        self.script = script
        let assets = script.texturedModels ? given.texturedInPlace : given
        var page: Result<ProductPage, PageLoadError>
        switch script.pageFailure {
        case .blocked: page = .failure(.blocked(site: "shop.example.com", status: 403))
        case .unreachable: page = .failure(.unreachable("the made-up site is down"))
        case .hangs: page = .failure(.timedOut)
        case nil:
            guard let name = script.page else { throw ListingScriptError.noPage }
            var decoded = try JSONDecoder().decode(
                ProductPage.self, from: Data(contentsOf: fixtures.root.appending(path: name)))
            if script.withoutPageModels {
                decoded.arLinks = []
                decoded.modelViewers = []
                decoded.jsonLD = decoded.jsonLD.map { $0.replacingOccurrences(of: "3DModel", with: "MadeUpNothing") }
            }
            page = .success(decoded)
        }
        let transport = StandInTransport()
        for (host, body) in script.robots { transport.stub("https://\(host)/robots.txt", .body(Data(body.utf8))) }
        var stats: [String: PhotoStats] = [:]
        // The photos' made-up parts and the reading of each, by file name (decision 1336).
        var parts: [String: PhotoSubjects] = [:]
        var readings: [String: PhotoReading] = [:]
        var busyName: String?
        if case .success(let loaded) = page {
            if let swatch = assets.swatch {
                for image in loaded.images { transport.stub(image.url, .file(swatch)) }
            }
            for (index, photo) in ListingParser.parse(loaded).photos.enumerated() {
                let value =
                    index < script.photoStats.count
                    ? script.photoStats[index]
                    : PhotoStats(pixelWidth: 1600, pixelHeight: 1000, borderWhiteness: 0.2, coverage: 0.95)
                let clean = ProductPhotoRanking.isClean(value)
                var isBusy = false
                if let subjects = script.subjects, subjects.indices.contains(index) {
                    let found = PhotoSubjects(subjects[index])
                    isBusy = found.subjects.count >= 2
                    if isBusy, busyName == nil { busyName = photo.lastPathComponent }
                    parts[photo.lastPathComponent] = found
                    readings[photo.lastPathComponent] = script.reading.map {
                        PhotoReading(
                            instruction: $0.instruction, keep: Set($0.keep), needsEdit: $0.needsEdit,
                            model: Self.modelName)
                    }
                }
                if index == script.artPhoto, let art = assets.artPhoto {
                    transport.stub(photo.absoluteString, .file(art))
                } else if isBusy, let busy = assets.busy {
                    transport.stub(photo.absoluteString, .file(busy.photo))
                } else {
                    transport.stub(photo.absoluteString, .file(clean ? assets.productPhoto : assets.roomPhoto))
                }
                stats[photo.lastPathComponent] = value
            }
        }
        // The owner's made-up photos, which are PNGs, sample as room scenes; the page's photos keep their own
        // (decision 1280).
        stats["png"] = PhotoStats(pixelWidth: 1600, pixelHeight: 1000, borderWhiteness: 0.2, coverage: 0.95)
        let generator: StandInGenerator? =
            switch script.generator {
            case .done: StandInGenerator(.done(model: assets.generatedModel))
            case .running: StandInGenerator(.running)
            case .failing: StandInGenerator(.failing)
            case .none: nil
            }
        self.generator = generator
        let retexturer = assets.retexturedModel.map { StandInRetexturer(.done(model: $0)) }
        spending = StandInSpending(capUSD: script.capUSD, spentUSD: script.spentUSD)
        var preparer = StandInPreparer(working: assets.model, workingTriangles: 12_000)
        preparer.failsDownload = script.failsPageModel ?? false
        var services = ListingServices(
            pageLoader: script.pageFailure == .hangs ? HangingPageLoader() : StandInPageLoader(result: page),
            transport: transport,
            catalog: LocalProductCatalog(url: catalogURL),
            preparer: preparer, generator: generator,
            spending: generator == nil && retexturer == nil ? nil : spending, photos: StandInPhotoSampler(stats),
            extractor: script.kind.map { ScriptedKindExtractor(kind: $0) },
            finisher: StandInFinisher(paint: assets.paint), retexturer: retexturer,
            subjects: script.subjects.map { _ in
                StandInSubjectFinder(parts, cutOut: assets.busy?.cutOut ?? assets.productPhoto)
            },
            instructor: script.subjects == nil || script.reading == nil
                ? nil : StandInPhotoInstructor(readings, modelNames: [Self.modelName]),
            editor: script.editor == true
                ? StandInPhotoEditor(
                    script.losesEdit == true
                        ? .losesTheImage : .done(assets.busy?.edited ?? assets.productPhoto)) : nil)
        if let products = script.products, case .success(let template) = page {
            let pages = ScriptedProductPages(
                page: template, outcomes: products, transport: transport, photo: assets.productPhoto)
            pages.claim(in: services.generations)
            services.pageLoader = pages
            services.generator = ScriptedProductGenerator(outcomes: products, model: assets.generatedModel)
        }
        self.services = services
        busy = assets.busy?.photo
        busyPhotoName = busyName
    }

    /// The script's made-up busy photo copied into `folder` under the name of the page's photo whose parts and reading
    /// the script gives, so a photo of the owner's gets them too (decision 2105); `nil` for a script that names none.
    public func busyPhoto(into folder: URL) throws -> URL? {
        guard let busyPhotoName, let busy else { return nil }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: "living-room-corner-" + busyPhotoName)
        try FileManager.default.copyItem(at: busy, to: copy)
        return copy
    }

    /// With `cataloged`, reads the page at `url` and takes its own model into the catalog, as a listing would, so the
    /// next listing of it finds the entry there; otherwise does nothing.
    public func primeCatalog(url: URL, workFolder: URL) async throws {
        guard script.cataloged else { return }
        let job = ListingJob(url: url, services: services, workFolder: workFolder)
        _ = try await job.read(extractionModel: nil)
        _ = await job.findModel()
    }

    /// The script at `url`, read with the fixtures found from the current directory.
    public init(scriptAt url: URL, assets: Assets, catalogURL: URL) throws {
        let script = try ContractCoding.decoder.decode(ListingScript.self, from: Data(contentsOf: url))
        try self.init(script: script, fixtures: try FixtureCatalog(), assets: assets, catalogURL: catalogURL)
    }
}

/// A made-up extraction for `ListingScript.kind` (decision 1200): it proposes the kind and nothing else, with no model
/// call, under the one model name `stand-in`.
public struct ScriptedKindExtractor: PieceExtracting {
    public let kind: FurnitureKind

    public init(kind: FurnitureKind) {
        self.kind = kind
    }

    public var modelNames: [String] { ["stand-in"] }

    public func propose(from description: String, modelName: String) async throws(PieceExtractionError)
        -> PieceFormProposal
    {
        PieceFormProposal(kind: kind)
    }
}

public enum ListingScriptError: Error, Sendable, Equatable, CustomStringConvertible {
    case noPage

    public var description: String { "The listing script names no page and no page failure." }
}

/// A page loader that never returns a page: it waits until its task is canceled.
struct HangingPageLoader: ProductPageLoading {
    func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
        -> ProductPage
    {
        progress(.loading)
        while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        throw .timedOut
    }
}

/// Several made-up imports at once, for `--listing-rows` (decision 616): each row a listing script relative to
/// `Fixtures/`, a made-up address and the step it stops at, so one screenshot shows rows in different states.
public struct ListingRowsScript: Codable, Sendable, Equatable {
    public struct Row: Codable, Sendable, Equatable {
        /// A listing script, relative to `Fixtures/`.
        public var script: String
        /// A made-up address under `example.com`.
        public var url: String
        /// `reading`, `review`, `offer`, `generating` or `failed`.
        public var stop: String

        public init(script: String, url: String, stop: String) {
            self.script = script
            self.url = url
            self.stop = stop
        }
    }

    /// Oldest first: the last row is the newest, at the top of the list.
    public var rows: [Row]

    public init(rows: [Row]) {
        self.rows = rows
    }

    /// Each row's scripted services, each over its own catalog in `catalogURL`, so one row's model is never another's
    /// catalog hit, with its address and stop.
    public func services(fixtures: FixtureCatalog, assets: ScriptedListingServices.Assets, catalogURL: URL) throws
        -> [(services: ScriptedListingServices, url: URL, stop: String)]
    {
        try rows.enumerated().map { index, row in
            let script = try ContractCoding.decoder.decode(
                ListingScript.self, from: Data(contentsOf: fixtures.root.appending(path: row.script)))
            guard let url = URL(string: row.url) else { throw ListingScriptError.noPage }
            return (
                try ScriptedListingServices(
                    script: script, fixtures: fixtures, assets: assets,
                    catalogURL: catalogURL.appending(path: "row-\(index)")),
                url, row.stop
            )
        }
    }
}
