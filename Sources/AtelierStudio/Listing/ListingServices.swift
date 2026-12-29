import Foundation

/// Every service a listing job uses (decision 446): the live ones in the app (`StudioAppSupport`), scripted ones
/// in tests and screenshots (`ScriptedListingServices`).
public struct ListingServices: Sendable {
    public var pageLoader: any ProductPageLoading
    public var transport: any HTTPTransport
    public var catalog: any ProductCatalogStoring
    public var preparer: any ModelPreparing
    public var generator: (any ModelGenerating)?
    public var spending: (any GenerationSpending)?
    public var library: (any LibrarySearching)?
    public var photos: any PhotoSampling
    public var extractor: (any PieceExtracting)?
    /// The dataset lookup each read product goes through, measurement only (decision 452); `nil` looks up nothing.
    public var datasets: (any DatasetLooking)?
    /// What each downloaded photo shows besides the product, words or several pieces (decision 544); `nil` checks
    /// nothing.
    public var photoContent: (any PhotoContentChecking)?
    /// What finishes a found or generated model to the page's selection, mirroring it to the hand chosen (decision
    /// 545); `nil` leaves the model as found.
    public var finisher: (any ModelFinishing)?
    /// What retextures a piece's original model when the owner retries its finish with a paid service (decision 568);
    /// `nil` offers no retry.
    public var retexturer: (any ModelRetexturing)?
    /// What finds a photo's objects and cuts chosen ones out, for preparing a generation's photo (decision 1334);
    /// `nil` hides the instruction box.
    public var subjects: (any PhotoSubjectFinding)?
    /// What reads or writes a photo's instruction with a model (decision 1333); `nil` leaves the template.
    public var instructor: (any PhotoInstructing)?
    /// What edits a photo from the owner's words, paid (decision 1337); `nil` offers no edit.
    public var editor: (any PhotoEditing)?
    /// The products being generated, shared by every copy of these services, so no two jobs pay for one (decision 1900).
    public let generations = GenerationsUnderWay()

    public init(
        pageLoader: any ProductPageLoading, transport: any HTTPTransport, catalog: any ProductCatalogStoring,
        preparer: any ModelPreparing, generator: (any ModelGenerating)?, spending: (any GenerationSpending)?,
        library: (any LibrarySearching)? = nil, photos: any PhotoSampling, extractor: (any PieceExtracting)?,
        datasets: (any DatasetLooking)? = nil, photoContent: (any PhotoContentChecking)? = nil,
        finisher: (any ModelFinishing)? = nil, retexturer: (any ModelRetexturing)? = nil,
        subjects: (any PhotoSubjectFinding)? = nil, instructor: (any PhotoInstructing)? = nil,
        editor: (any PhotoEditing)? = nil
    ) {
        self.pageLoader = pageLoader
        self.transport = transport
        self.catalog = catalog
        self.preparer = preparer
        self.generator = generator
        self.spending = spending
        self.library = library
        self.photos = photos
        self.extractor = extractor
        self.datasets = datasets
        self.photoContent = photoContent
        self.finisher = finisher
        self.retexturer = retexturer
        self.subjects = subjects
        self.instructor = instructor
        self.editor = editor
    }
}

/// A preparer that copies made-up files in place of converting, for tests and screenshots: a page's models give
/// `working` (and `full` when set), and a file is taken as it is, as already-prepared USDZ files.
public struct StandInPreparer: ModelPreparing {
    public var working: URL
    public var full: URL?
    public var workingTriangles: Int
    public var fullTriangles: Int?
    /// Whether every page's model fails to download, as with no network (decision 1867).
    public var failsDownload = false

    public init(working: URL, full: URL? = nil, workingTriangles: Int = 12_000, fullTriangles: Int? = nil) {
        self.working = working
        self.full = full
        self.workingTriangles = workingTriangles
        self.fullTriangles = fullTriangles
    }

    private func copies(into folder: URL, working source: URL? = nil) throws(ModelPreparationError) -> (URL, URL?) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let workingCopy = folder.appending(path: "working.usdz")
            try? FileManager.default.removeItem(at: workingCopy)
            try FileManager.default.copyItem(at: source ?? working, to: workingCopy)
            guard let full else { return (workingCopy, nil) }
            let fullCopy = folder.appending(path: "full.usdz")
            try? FileManager.default.removeItem(at: fullCopy)
            try FileManager.default.copyItem(at: full, to: fullCopy)
            return (workingCopy, fullCopy)
        } catch {
            throw .noUsableModel(["The stand-in model could not be copied: \(error.localizedDescription)"])
        }
    }

    public func prepare(
        _ links: [PageModelLink], workFolder: URL, progress: @escaping @Sendable (String) -> Void
    ) async throws(ModelPreparationError) -> PreparedPageModel {
        guard let first = PageModelLink.preferred(links).first else { throw .noUsableModel([]) }
        guard !failsDownload else {
            throw .notDownloaded(["The page's model could not be downloaded: \(TransportError.timedOut.description)"])
        }
        let (workingCopy, fullCopy) = try copies(into: workFolder)
        return PreparedPageModel(
            working: workingCopy, full: fullCopy, source: first, workingTriangles: workingTriangles,
            fullTriangles: fullCopy == nil ? nil : fullTriangles, notes: [])
    }

    /// `file` itself, already a USDZ in tests and scripts, as the working model.
    public func prepare(file: URL, workFolder: URL) async throws(ModelPreparationError) -> PreparedModelFile {
        let (workingCopy, fullCopy) = try copies(into: workFolder, working: file)
        return PreparedModelFile(
            working: workingCopy, full: fullCopy, workingTriangles: workingTriangles,
            fullTriangles: fullCopy == nil ? nil : fullTriangles)
    }
}

/// Photo statistics by the end of a file's name (a downloaded photo keeps its page's name after a number), for tests
/// and screenshots; a name it was not given reads as unreadable.
public struct StandInPhotoSampler: PhotoSampling {
    public var statsByName: [String: PhotoStats]

    public init(_ statsByName: [String: PhotoStats]) {
        self.statsByName = statsByName
    }

    public func stats(of url: URL) async -> PhotoStats? {
        statsByName.sorted { $0.key.count > $1.key.count }.first { url.lastPathComponent.hasSuffix($0.key) }?.value
    }
}
