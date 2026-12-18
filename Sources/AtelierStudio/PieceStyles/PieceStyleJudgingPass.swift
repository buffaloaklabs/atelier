import AtelierCore
import Foundation

/// What one pass over the pieces did.
public struct PieceStyleJudgingSummary: Sendable, Equatable {
    /// Pieces judged and written.
    public var judged: [String] = []
    /// Pieces whose reading is current for their source and the prompt version.
    public var current: [String] = []
    /// Pieces left alone because the owner chose their style.
    public var ownersChoice: [String] = []
    /// Pieces with a model and no photo, left for the app, which draws the model (decision 1062).
    public var modelOnly: [String] = []
    /// Pieces with neither a photo on this Mac nor a model.
    public var noSource: [String] = []
    /// Pieces a dry run would judge.
    public var wouldJudge: [String] = []
    /// Pieces whose call failed, by the failure's kind.
    public var failed: [String: JudgeErrorKind] = [:]
    /// Pieces whose photo did not decode, so no call was made on it (decision 1072).
    public var unreadablePhotos: [String] = []
    /// Pieces whose source changed while they were judged, so the reading was not written.
    public var changedMeanwhile: [String] = []
    /// Why the accounting refused a call, which stops the pass.
    public var refusal: String?
    /// Whether the pass stopped at its limit of calls.
    public var stoppedAtLimit = false
    /// Calls made.
    public var calls = 0

    public init() {}
}

/// Judges the owner's pieces' styles (decisions 1062 to 1064), the CLI's `pieces judge-styles` and the app's Judge
/// Style and judging on add: each piece with a source and no current reading judged once on its main photo, else on a
/// picture of its model when a renderer is given, its reading written beside the owner's choice. Never a model call of
/// its own: the judge is a seam, which counts each call.
public struct PieceStyleJudgingPass: Sendable {
    /// Draws a picture of a piece's model, the model file given, into a PNG file; `nil` when it cannot.
    public typealias Renderer = @Sendable (_ piece: Piece, _ model: URL) async -> URL?

    public var pieces: PieceCatalog
    public var catalog: (any ProductCatalogStoring)?
    public var judge: any PieceStyleJudging
    public var modelName: String
    public var profiles: [DesignProfile]

    public init(
        pieces: PieceCatalog, catalog: (any ProductCatalogStoring)?, judge: any PieceStyleJudging, modelName: String,
        profiles: [DesignProfile]
    ) {
        self.pieces = pieces
        self.catalog = catalog
        self.judge = judge
        self.modelName = modelName
        self.profiles = profiles
    }

    /// Runs over `pieceIDs`, or every piece. `rejudge` judges a piece whose reading is current, such as one judged
    /// before a profile shipped (`judge-styles --force`, Judge Style; decision 1070); `includeOwnersChoice` judges a
    /// piece whose style the owner chose, the choice staying above the reading (Judge Style). `limit` caps the calls. A
    /// photo that does not decode is reported and the piece judged on its model when one can be drawn (decision 1072).
    public func run(
        pieceIDs: [String]? = nil, rejudge: Bool = false, includeOwnersChoice: Bool = false, dryRun: Bool = false,
        limit: Int? = nil, render: Renderer? = nil
    ) async throws(PieceCatalogError) -> PieceStyleJudgingSummary {
        var summary = PieceStyleJudgingSummary()
        let all = try pieces.pieces()
        let chosen = pieceIDs.map { ids in all.filter { ids.contains($0.id) } } ?? all
        for piece in chosen {
            if Task.isCancelled || summary.refusal != nil { break }
            if piece.style?.choice != nil, !includeOwnersChoice {
                summary.ownersChoice.append(piece.id)
                continue
            }
            var skipPhoto = false
            while true {
                guard
                    let found = PieceStyleSource.find(
                        for: piece, catalog: catalog, pieces: pieces, skippingPhoto: skipPhoto)
                else {
                    if !skipPhoto { summary.noSource.append(piece.id) } else { summary.failed[piece.id] = .setup }
                    break
                }
                if found.origin == .modelRender, render == nil {
                    summary.modelOnly.append(piece.id)
                    break
                }
                if !rejudge, !PieceStyleSource.needsJudging(piece, found: found, promptVersion: judge.promptVersion) {
                    summary.current.append(piece.id)
                    break
                }
                if dryRun {
                    summary.wouldJudge.append(piece.id)
                    break
                }
                if let limit, summary.calls >= limit {
                    summary.stoppedAtLimit = true
                    return summary
                }
                var image = found.file
                if found.origin == .modelRender {
                    guard let drawn = await render?(piece, found.file) else {
                        summary.failed[piece.id] = .setup
                        break
                    }
                    image = drawn
                }
                let request = PieceStyleRequest.make(
                    for: piece, imageFile: image, origin: found.origin, sourceSHA256: found.sha256)
                let outcome = await judge.judge(request, profiles: profiles, modelName: modelName)
                // The picture drawn for the judge is the pass's to remove (decision 1076).
                if found.origin == .modelRender { try? FileManager.default.removeItem(at: image) }
                if let refusal = outcome.refusal {
                    summary.refusal = refusal
                    break
                }
                if outcome.imageUnreadable {
                    if found.origin == .photo {
                        summary.unreadablePhotos.append(piece.id)
                        skipPhoto = true
                        continue
                    }
                    summary.failed[piece.id] = .setup
                    break
                }
                summary.calls += 1
                guard let judged = outcome.judged else {
                    summary.failed[piece.id] = outcome.errorKind ?? .other
                    break
                }
                // The source as it is now: a photo or model replaced during the call leaves the reading unwritten.
                guard let stored = try pieces.piece(piece.id),
                    PieceStyleSource.find(for: stored, catalog: catalog, pieces: pieces, skippingPhoto: skipPhoto)?
                        .sha256 == found.sha256
                else {
                    summary.changedMeanwhile.append(piece.id)
                    break
                }
                try pieces.setJudgedStyle(judged, of: piece.id)
                summary.judged.append(piece.id)
                break
            }
        }
        return summary
    }
}
