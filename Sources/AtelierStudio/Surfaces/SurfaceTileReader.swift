import AtelierCore
import Foundation

/// What a swatch candidate showed (decision 1189): a repeating lattice, counted planks, or neither, with the reason
/// in the sheet's words.
public enum SwatchFinding: Sendable, Equatable {
    case lattice(RepeatFinding)
    case planks(PlankFinding)
    case none(String)

    /// The finding's score, the finder's own; 0 when nothing was found. Candidates from one page compare by it.
    public var score: Double {
        switch self {
        case .lattice(let finding): finding.score
        case .planks(let finding): finding.score
        case .none: 0
        }
    }
}

/// One downloaded swatch: its address (none for a dropped file), the file its bytes were kept in, its pixels and what
/// was found in them. The bytes stay on disk, not in memory, so a page's candidates hold only a preview each; the
/// chosen one's file is what the house stores, and its pixels are decoded again from the stored file (decision 1189).
public struct SwatchCandidate: Sendable, Equatable {
    public var url: URL?
    /// The downloaded bytes, in the reader's work folder; `nil` for bytes handed to `analyze`, which the caller
    /// keeps.
    public var file: URL?
    /// With a `file`, a preview for the sheet's thumbnails: the decoded swatch scaled to fit
    /// `SurfaceTileReader.maximumPreviewSide`, so a page's dozen candidates do not hold up to 256 MB each. Nothing
    /// measures it, and its pixels are not the original's: the tile is proposed from the file, decoded again.
    /// Without a `file` (bytes handed to `analyze`), the full decoded image, since it is the only copy and is what is
    /// stored. `finding` is always in the full image's pixels.
    public var image: SwatchImage
    /// What the finder found in the full decoded image, its crop and periods in that image's pixels, never the
    /// preview's.
    public var finding: SwatchFinding

    /// Whether `image` is a scaled preview rather than the decoded original: true when the bytes are in `file`.
    public var holdsPreview: Bool { file != nil }

    public init(url: URL?, file: URL?, image: SwatchImage, finding: SwatchFinding) {
        self.url = url
        self.file = file
        self.image = image
        self.finding = finding
    }
}

/// Downloads a surface page's swatch candidates and ranks them (decision 1189; the tiled-surfaces spec's "Finding the
/// tiling", step 2): each through the transport, capped, decoded through the coder and read by the repeat finder, or
/// the plank finder for a plank floor. Nothing is requested but the candidates.
public struct SurfaceTileReader: Sendable {
    /// The most bytes one candidate may hold, by its declared length and by the bytes received. Changeable.
    public static let maximumImageBytes: Int64 = 20 * 1024 * 1024
    /// The most pixels a swatch may decode to, 64 megapixels (64,000,000): the coder refuses more from the image's
    /// header, so a small file cannot decode to gigabytes. Changeable.
    public static let maximumDecodedPixels = 64_000_000
    /// The smallest short side, in pixels, of a decoded swatch worth reading: a 1 × 1 pixel or a tracking image is
    /// skipped, as an undecodable file is. Changeable.
    public static let minimumDecodedSide = 32
    /// The long side, in pixels, of the preview a downloaded candidate keeps once the finder has read its full image
    /// (`SwatchCandidate.image`). Changeable.
    public static let maximumPreviewSide = 1024

    private let transport: any HTTPTransport
    private let coder: any SwatchImageCoding
    private let workFolder: URL

    /// `workFolder` holds each download; it is created when missing. A candidate's file stays there, and every other
    /// download is removed once read; the caller removes the folder when it is done with the candidates.
    public init(transport: any HTTPTransport, coder: any SwatchImageCoding, workFolder: URL) {
        self.transport = transport
        self.coder = coder
        self.workFolder = workFolder
    }

    /// Downloads each candidate (≤ maximumCount, ≤ maximumImageBytes), decodes, analyzes as `reading.product` asks
    /// (plank → PlankFinder, otherwise RepeatFinder), and orders best score first, ties in page order. Skips what does
    /// not download or decode; never throws.
    public func candidates(for page: ProductPage, reading: SurfacePageReading) async -> [SwatchCandidate] {
        try? FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        var found: [(index: Int, candidate: SwatchCandidate)] = []
        for (index, url) in SwatchCandidates.collect(page).enumerated() {
            if Task.isCancelled { break }
            let file = workFolder.appending(path: "swatch-\(UUID().uuidString)")
            do {
                try await transport.download(url, to: file, maximumBytes: Self.maximumImageBytes) { _ in }
            } catch {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            // The bytes live only inside this closure, so they are released once decoded or skipped: only the decoded
            // image is held.
            let analyzed: SwatchCandidate? = {
                guard let bytes = try? Data(contentsOf: file), Int64(bytes.count) <= Self.maximumImageBytes else {
                    return nil
                }
                return analyze(bytes, url: url, reading: reading)
            }()
            guard var candidate = analyzed else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            // The finder has read the full image; the candidate keeps a preview, and its file the original.
            candidate.file = file
            candidate.image = candidate.image.scaled(toFit: Self.maximumPreviewSide)
            found.append((index, candidate))
        }
        return found.sorted {
            $0.candidate.finding.score != $1.candidate.finding.score
                ? $0.candidate.finding.score > $1.candidate.finding.score : $0.index < $1.index
        }.map(\.candidate)
    }

    /// One swatch's bytes, downloaded or dropped, decoded and read as `reading.product` asks; `nil` when the bytes do
    /// not decode or the image is smaller than `minimumDecodedSide`. The candidate holds the full decoded image and no
    /// file: `candidates(for:reading:)` swaps it for a preview once it has kept the bytes in a file.
    public func analyze(_ bytes: Data, url: URL?, reading: SurfacePageReading) -> SwatchCandidate? {
        guard !bytes.isEmpty, let image = coder.decode(bytes), min(image.width, image.height) >= Self.minimumDecodedSide
        else { return nil }
        let finding: SwatchFinding
        if reading.product == .plank {
            switch PlankFinder.find(in: image) {
            case .success(let planks): finding = .planks(planks)
            case .failure(let refusal): finding = .none(TileText.noPlanks(refusal))
            }
        } else {
            switch RepeatFinder.find(in: image) {
            case .success(let lattice): finding = .lattice(lattice)
            case .failure(let refusal): finding = .none(TileText.noRepeat(refusal))
            }
        }
        return SwatchCandidate(url: url, file: nil, image: image, finding: finding)
    }
}
