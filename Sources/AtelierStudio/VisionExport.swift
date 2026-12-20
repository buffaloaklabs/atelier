import AtelierCore
import Foundation

/// What Send to Vision Pro and File > Export USDZ… write (decision 392): the file's place under the house, the export's
/// options, the model of each piece the layout names, and what to tell the person first.
///
/// - The file is `<house>/exports/<room-slug>/<variant>.usdz`, replaced on each send.
/// - A ceiling by default, and opaque walls; "See-through walls" draws them at 0.4, the opacity
///   `docs/quick-look-checkpoint.md` uses.
/// - Each item's `pieceID` is looked up in the house's catalog; a piece found with a model whose file passes
///   `PieceCatalog.modelURL(for:)` is mapped to it, and the exporter draws the model in the item's place. A piece with
///   no model is drawn as its box without a word; a `pieceID` the catalog does not hold, a model file the catalog's
///   checks refuse, or a catalog that cannot be read is noted, and those items are drawn as boxes.
/// - Each image the room's or layout's wall finishes name, and each rug piece's image, is looked up in the house's
///   `images/` (decision 825): a file there is mapped by its name, and a rug's image by its piece; a file not there yet
///   is left out, so the exporter draws that surface in its color and says so. A rug piece with a model shows the
///   model, so its image is left out.
/// - A layout that fails a hard rule is never sent as if it were finished (ruling 15): `invalidSummary` names the
///   failing rules for the question asked first.
public struct VisionExport: Sendable, Equatable {
    /// Where the export is written: `<house>/exports/<room-slug>/<variant>.usdz`.
    public var file: URL
    /// Whether the room is closed with a ceiling; true by default.
    public var includeCeiling: Bool
    /// Whether the walls are drawn translucent, at `seeThroughOpacity`; false by default.
    public var seeThroughWalls: Bool
    /// The model file of each piece the layout's items name that has one, by piece ID.
    public var pieceModels: [String: URL]
    /// What the person should know about the pieces: one line for each drawn as a box for want of a usable model.
    public var notes: [String]
    /// The image files the export draws, by `SurfaceImage.fileName` (decision 825).
    public var imageFiles: [String: URL]
    /// Rug pieces' images, by piece ID.
    public var rugImages: [String: SurfaceImage]
    /// "fails 1 hard rule (Door swing clear)" when the layout fails a hard rule, else `nil`.
    public var invalidSummary: String?

    /// The walls' opacity with See-through walls on.
    public static let seeThroughOpacity = 0.4

    /// The walls' opacity: 1, or `seeThroughOpacity`.
    public var wallOpacity: Double { seeThroughWalls ? VisionExport.seeThroughOpacity : 1 }

    public init(
        file: URL, includeCeiling: Bool, seeThroughWalls: Bool, pieceModels: [String: URL], notes: [String],
        invalidSummary: String?, imageFiles: [String: URL] = [:], rugImages: [String: SurfaceImage] = [:]
    ) {
        self.file = file
        self.includeCeiling = includeCeiling
        self.seeThroughWalls = seeThroughWalls
        self.pieceModels = pieceModels
        self.notes = notes
        self.invalidSummary = invalidSummary
        self.imageFiles = imageFiles
        self.rugImages = rugImages
    }

    /// The export of `layout`, the variant `variant` of the house's room `roomSlug`, as it stands, judged by `report`;
    /// with `room`, the images its walls and the layout's rugs show, from the house's `images/`.
    public static func plan(
        house: House, roomSlug: String, variant: String, layout: Layout, report: RuleReport, catalog: PieceCatalog,
        room: Room? = nil, includeCeiling: Bool = true, seeThroughWalls: Bool = false
    ) -> VisionExport {
        let file = exportsURL(of: house).appending(path: roomSlug).appending(path: "\(variant).usdz")
        let (models, notes) = pieceModels(for: layout, in: catalog)
        var images: (files: [String: URL], rugImages: [String: SurfaceImage]) = ([:], [:])
        if let room {
            let pieces = layout.items.contains { $0.pieceID != nil } ? ((try? catalog.pieces()) ?? []) : []
            images = surfaceImages(
                room: room, layout: layout, pieces: pieces, library: SurfaceImageLibrary(house: house))
        }
        return VisionExport(
            file: file, includeCeiling: includeCeiling, seeThroughWalls: seeThroughWalls, pieceModels: models,
            notes: notes, invalidSummary: invalidSummary(report), imageFiles: images.files,
            rugImages: images.rugImages)
    }

    /// Every image the room's and layout's floor and walls and the layout's rug pieces name (decisions 825 and 1185):
    /// the floor's and the walls' from `RoomSurfaces.effective(room:layout:)`, the rugs' from the pieces the layout's
    /// rug items name, a rug piece with a model left out. `files` holds each whose file `library` has, by its name
    /// (none without a library); `rugImages` each rug piece's image, by piece ID, file or not, so the exporter can say
    /// which surface it drew in its color.
    public static func surfaceImages(
        room: Room, layout: Layout?, pieces: [Piece], library: SurfaceImageLibrary?
    ) -> (files: [String: URL], rugImages: [String: SurfaceImage]) {
        let surfaces = RoomSurfaces.effective(room: room, layout: layout)
        var named: [SurfaceImage] = [surfaces.floor?.image].compactMap { $0 }
        named += surfaces.wallFinishes.compactMap(\.finish.image)
        var rugImages: [String: SurfaceImage] = [:]
        let byID = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in layout?.items ?? [] where item.kind == .rug {
            guard let pieceID = item.pieceID, let piece = byID[pieceID], piece.modelFile == nil,
                let image = piece.surfaceImage
            else { continue }
            rugImages[pieceID] = image
            named.append(image)
        }
        var files: [String: URL] = [:]
        for image in named where files[image.fileName] == nil {
            if case .success(let url) = library?.fileURL(for: image) { files[image.fileName] = url }
        }
        return (files, rugImages)
    }

    /// Every image the room's or layout's floor or walls, or a rug piece without a model the layout names, show, each
    /// once: what a send asks iCloud Drive for by name before it exports (decisions 825 and 1185).
    public static func namedImages(room: Room, layout: Layout, pieces: [Piece]) -> [SurfaceImage] {
        let surfaces = RoomSurfaces.effective(room: room, layout: layout)
        var named: [SurfaceImage] = [surfaces.floor?.image].compactMap { $0 }
        named += surfaces.wallFinishes.compactMap(\.finish.image)
        let byID = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in layout.items where item.kind == .rug {
            if let piece = item.pieceID.flatMap({ byID[$0] }), piece.modelFile == nil, let image = piece.surfaceImage {
                named.append(image)
            }
        }
        var seen: Set<String> = []
        return named.filter { seen.insert($0.fileName).inserted }
    }

    /// What an anchored send draws (decision 846): the files of the layout's proposed wall images and of its rug
    /// pieces' images (a piece with a model left out), by file name, each whose file `library` has; the rug pieces'
    /// images by piece ID; and every image named, each once, file or not, for iCloud Drive to be asked for. Never the
    /// room's recorded finishes' images, which the headset does not draw (decision 844), and never the floor's image or
    /// a tiled image, which the scene's stripped copy does not name (`HeadsetSurfaces`, decision 1186), so iCloud Drive
    /// is not asked for files the headset will not draw.
    public static func anchoredImages(
        room: Room, layout: Layout, pieces: [Piece], library: SurfaceImageLibrary?
    ) -> (files: [String: URL], rugImages: [String: SurfaceImage], named: [SurfaceImage]) {
        var named = RoomSurfaces.proposedWallFinishes(room: room, layout: layout).compactMap(\.finish.image)
            .filter { $0.tile == nil }
        var rugImages: [String: SurfaceImage] = [:]
        let byID = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in layout.items where item.kind == .rug {
            guard let pieceID = item.pieceID, let piece = byID[pieceID], piece.modelFile == nil,
                let image = piece.surfaceImage, image.tile == nil
            else { continue }
            rugImages[pieceID] = image
            named.append(image)
        }
        var seen: Set<String> = []
        named = named.filter { seen.insert($0.fileName).inserted }
        var files: [String: URL] = [:]
        for image in named {
            if case .success(let url) = library?.fileURL(for: image) { files[image.fileName] = url }
        }
        return (files, rugImages, named)
    }

    /// Whether the headset would paint anything of the layout: a proposed wall finish with a color or an image, or a
    /// rug piece's image (decision 844).
    public static func hasAnchoredPaint(room: Room, layout: Layout, pieces: [Piece]) -> Bool {
        RoomSurfaces.proposedWallFinishes(room: room, layout: layout).contains { $0.finish.isPainted }
            || !anchoredImages(room: room, layout: layout, pieces: pieces, library: nil).rugImages.isEmpty
    }

    /// Whether the export shows any image.
    public static func namesImages(room: Room, layout: Layout, pieces: [Piece]) -> Bool {
        !namedImages(room: room, layout: layout, pieces: pieces).isEmpty
    }

    /// `<house>/exports`.
    public static func exportsURL(of house: House) -> URL {
        house.url.appending(path: "exports")
    }

    /// `<room-slug>-<variant>.usdz`, the save panel's name for File > Export USDZ….
    public static func suggestedFileName(roomSlug: String, variant: String) -> String {
        "\(roomSlug)-\(variant).usdz"
    }

    /// The model of each piece the layout names, and a note for each that is drawn as a box though it was meant not to
    /// be.
    public static func pieceModels(for layout: Layout, in catalog: PieceCatalog) -> (
        models: [String: URL], notes: [String]
    ) {
        let named = layout.items.filter { $0.pieceID != nil }
        guard !named.isEmpty else { return ([:], []) }
        let pieces: [Piece]
        do {
            pieces = try catalog.pieces()
        } catch {
            let note = "The piece catalog could not be read (\(error.description)), so every piece is drawn as a box."
            return ([:], [note])
        }
        let byID = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var models: [String: URL] = [:]
        var notes: [String] = []
        var noted: Set<String> = []
        for item in named {
            guard let pieceID = item.pieceID else { continue }
            guard let piece = byID[pieceID] else {
                notes.append(
                    "\(item.id) names the piece \(pieceID), which the catalog does not hold; it is drawn as a box.")
                continue
            }
            guard piece.modelFile != nil, models[pieceID] == nil, !noted.contains(pieceID) else { continue }
            switch catalog.modelURL(for: piece) {
            case .success(let url): models[pieceID] = url
            case .failure(let problem):
                noted.insert(pieceID)
                notes.append("\(piece.name) is drawn as a box: \(problem.description)")
            }
        }
        return (models, notes)
    }

    /// "fails 2 hard rules (Door swing clear, No overlap)", each failing hard rule once in the catalog's order, named
    /// from Core's one table; `nil` when the report is valid.
    public static func invalidSummary(_ report: RuleReport) -> String? {
        guard !report.isValid else { return nil }
        var rules: [RuleID] = []
        for finding in report.findings where finding.severity == .hard && finding.status == .fail {
            if !rules.contains(finding.ruleID) { rules.append(finding.ruleID) }
        }
        guard !rules.isEmpty else { return "fails a hard rule" }
        let names = rules.map(RuleCatalog.displayName(of:)).joined(separator: ", ")
        return "fails \(rules.count) hard \(rules.count == 1 ? "rule" : "rules") (\(names))"
    }
}
