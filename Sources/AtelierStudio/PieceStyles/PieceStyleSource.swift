import AtelierCore
import Foundation

/// What a piece is judged on (decision 1062): its catalog entry's main photo, else its model, each with the digest its
/// reading records.
public struct PieceStyleSourceFound: Sendable, Equatable {
    /// The photo, or the piece's working model.
    public var file: URL
    /// `photo` or `modelRender`.
    public var origin: PieceStyle.Origin
    /// The SHA-256 of the file's bytes: for a model, the model file's, since a picture SceneKit draws of it is not the
    /// same bytes on every Mac.
    public var sha256: String

    public init(file: URL, origin: PieceStyle.Origin, sha256: String) {
        self.file = file
        self.origin = origin
        self.sha256 = sha256
    }
}

/// Finds what a piece is judged on, and whether its reading is still current.
public enum PieceStyleSource {
    /// The largest photo read: 20 MB.
    public static let maximumPhotoBytes = 20_000_000

    /// The first photo of the piece's catalog entry on this Mac, else its working model, else `nil` (a bare MagicPlan
    /// piece, or a piece whose photos live on another Mac and which has no model). `skippingPhoto` looks at the model
    /// alone, after the photo did not decode (decision 1072).
    public static func find(
        for piece: Piece, catalog: (any ProductCatalogStoring)?, pieces: PieceCatalog, skippingPhoto: Bool = false
    ) -> PieceStyleSourceFound? {
        if !skippingPhoto, let entryID = piece.catalogEntryID, let catalog,
            let entry = (try? catalog.entries())?.first(where: { $0.id == entryID }),
            let photo = catalog.photoURLs(for: entry).first,
            let data = try? Data(contentsOf: photo, options: .mappedIfSafe), data.count <= maximumPhotoBytes
        {
            return PieceStyleSourceFound(file: photo, origin: .photo, sha256: SHA256Digest.hex(of: data))
        }
        if piece.modelFile != nil, case .success(let model) = pieces.modelURL(for: piece),
            let data = try? Data(contentsOf: model, options: .mappedIfSafe)
        {
            return PieceStyleSourceFound(file: model, origin: .modelRender, sha256: SHA256Digest.hex(of: data))
        }
        return nil
    }

    /// Whether `piece` should be judged on `found` under `promptVersion`: it has no judged reading, or one of another
    /// source digest or prompt version. A Mac whose source differs judges again; one with no source never calls this. A
    /// reading made before a profile shipped stays current: only Judge Style or `judge-styles --force` judges it again
    /// (decision 1070).
    public static func needsJudging(_ piece: Piece, found: PieceStyleSourceFound, promptVersion: Int) -> Bool {
        guard let judged = piece.style?.judged else { return true }
        return judged.sourceSHA256 != found.sha256 || judged.promptVersion != promptVersion
    }
}

extension PieceCatalog {
    /// Sets the owner's style choice, or clears it with `nil`, keeping any judged reading (decision 1060). A catalog
    /// edit with no undo; refused for an unknown piece and through validation for a choice that is not valid.
    public func setStyleChoice(_ choice: PieceStyle.Choice?, of id: String) throws(PieceCatalogError) {
        try withLock { () throws(PieceCatalogError) in
            var list = try list()
            guard let index = list.pieces.firstIndex(where: { $0.id == id }) else { throw .unknownPiece(id) }
            let judged = list.pieces[index].style?.judged
            list.pieces[index].style =
                choice == nil && judged == nil ? nil : PieceStyle(choice: choice, judged: judged)
            try write(list)
        }
    }

    /// Sets the judge's reading, keeping the owner's choice: a judge never overwrites it (decision 1060).
    public func setJudgedStyle(_ judged: PieceStyle.Judged, of id: String) throws(PieceCatalogError) {
        try withLock { () throws(PieceCatalogError) in
            var list = try list()
            guard let index = list.pieces.firstIndex(where: { $0.id == id }) else { throw .unknownPiece(id) }
            list.pieces[index].style = PieceStyle(choice: list.pieces[index].style?.choice, judged: judged)
            try write(list)
        }
    }
}
