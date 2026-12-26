import Foundation

/// A page's own model, prepared: the working model, the full one when there is more detail, the link it came from,
/// and a sentence for each candidate tried before it (decision 440).
public struct PreparedPageModel: Sendable, Equatable {
    public var working: URL
    public var full: URL?
    public var source: PageModelLink
    public var workingTriangles: Int
    public var fullTriangles: Int?
    /// One sentence per candidate that was tried and refused.
    public var notes: [String]

    public init(
        working: URL, full: URL?, source: PageModelLink, workingTriangles: Int, fullTriangles: Int?, notes: [String]
    ) {
        self.working = working
        self.full = full
        self.source = source
        self.workingTriangles = workingTriangles
        self.fullTriangles = fullTriangles
        self.notes = notes
    }
}

/// Why no page model could be prepared.
public enum ModelPreparationError: Error, Sendable, Equatable, CustomStringConvertible {
    /// One sentence per candidate tried; empty when the page had none.
    case noUsableModel([String])
    /// As `noUsableModel`, where a candidate's download failed in a way that may pass (`TransportError.mayPass`), so
    /// trying again may find it (decision 1867).
    case notDownloaded([String])
    case canceled

    public var description: String {
        switch self {
        case .noUsableModel(let sentences) where sentences.isEmpty: ListingNotes.noPageModel
        case .noUsableModel(let sentences), .notDownloaded(let sentences):
            "None of the page's models could be used. " + sentences.joined(separator: " ")
        case .canceled: "Preparing the model was canceled."
        }
    }
}

/// One model file prepared: the working model, and the full one when it has more detail (decision 438).
public struct PreparedModelFile: Sendable, Equatable {
    public var working: URL
    public var full: URL?
    public var workingTriangles: Int
    public var fullTriangles: Int?

    public init(working: URL, full: URL?, workingTriangles: Int, fullTriangles: Int?) {
        self.working = working
        self.full = full
        self.workingTriangles = workingTriangles
        self.fullTriangles = fullTriangles
    }
}

/// Fetches and prepares a page's own model, or prepares a model file already here such as a generated one (decision
/// 440): `ListingModelPreparer` in the app and the CLI.
public protocol ModelPreparing: Sendable {
    func prepare(
        _ links: [PageModelLink], workFolder: URL, progress: @escaping @Sendable (String) -> Void
    ) async throws(ModelPreparationError) -> PreparedPageModel

    /// `file`, a GLB or USDZ, converted, checked and prepared as levels of detail.
    func prepare(file: URL, workFolder: URL) async throws(ModelPreparationError) -> PreparedModelFile
}

extension PageModelLink {
    /// P11's order: USDZ before GLB; a USDZ from `<a rel="ar">`, then `<model-viewer ios-src>`; a GLB from JSON-LD's
    /// `3DModel`, then `<model-viewer src>`; a file the page downloaded itself after the page's own links of its format
    /// (decision 800), and a Cylindo viewer's model after those (decision 857).
    public var preferenceRank: Int {
        switch (format, source) {
        case (.usdz, .arLink): 0
        case (.usdz, .modelViewer): 1
        case (.usdz, .jsonLD3DModel): 2
        case (.usdz, .loadedByPage): 3
        case (.usdz, .cylindoViewer): 4
        case (.glb, .jsonLD3DModel): 5
        case (.glb, .modelViewer): 6
        case (.glb, .loadedByPage): 7
        case (.glb, .cylindoViewer): 8
        case (.glb, .arLink): 9
        case (.usdz, .ikeaViewer): 10
        case (.glb, .ikeaViewer): 11
        }
    }

    /// `links` in P11's order, each URL once, the page's own order kept among equals.
    public static func preferred(_ links: [PageModelLink]) -> [PageModelLink] {
        var seen: Set<String> = []
        let unique = links.filter { seen.insert($0.url).inserted }
        return unique.enumerated().sorted { a, b in
            (a.element.preferenceRank, a.offset) < (b.element.preferenceRank, b.offset)
        }.map(\.element)
    }
}
