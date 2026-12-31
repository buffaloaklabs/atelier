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
/// - Each image the room's or layout's wall finishes name, and each rug or wall art piece's drawn image
///   (`Piece.drawnImage`), is looked up in the house's `images/` (decision 825): a file there is mapped by its name,
///   and a piece's image by its piece; a file not there yet is left out, so the exporter draws that surface in its
///   color and says so. A rug piece with a model shows the model, so its image is left out; wall art with an image
///   shows the image, so its model is left out (decision 1194).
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
    /// Rug and wall art pieces' drawn images, by piece ID (decision 1194).
    public var pieceImages: [String: SurfaceImage]
    /// "fails 1 hard rule (Door swing clear)" when the layout fails a hard rule, else `nil`.
    public var invalidSummary: String?

    /// The walls' opacity with See-through walls on.
    public static let seeThroughOpacity = 0.4

    /// The walls' opacity: 1, or `seeThroughOpacity`.
    public var wallOpacity: Double { seeThroughWalls ? VisionExport.seeThroughOpacity : 1 }

    public init(
        file: URL, includeCeiling: Bool, seeThroughWalls: Bool, pieceModels: [String: URL], notes: [String],
        invalidSummary: String?, imageFiles: [String: URL] = [:], pieceImages: [String: SurfaceImage] = [:]
    ) {
        self.file = file
        self.includeCeiling = includeCeiling
        self.seeThroughWalls = seeThroughWalls
        self.pieceModels = pieceModels
        self.notes = notes
        self.invalidSummary = invalidSummary
        self.imageFiles = imageFiles
        self.pieceImages = pieceImages
    }

    /// The export of `layout`, the variant `variant` of the house's room `roomSlug`, as it stands, judged by `report`;
    /// with `room`, the images its walls and the layout's rugs and wall art show, from the house's `images/`. With
    /// `pieces`, already read from `catalog`, the catalog is not read again (decision 1605).
    public static func plan(
        house: House, roomSlug: String, variant: String, layout: Layout, report: RuleReport, catalog: PieceCatalog,
        pieces: [Piece]? = nil, room: Room? = nil, includeCeiling: Bool = true, seeThroughWalls: Bool = false
    ) -> VisionExport {
        let file = exportsURL(of: house).appending(path: roomSlug).appending(path: "\(variant).usdz")
        let (models, notes) =
            pieces.map { pieceModels(for: layout, pieces: $0, in: catalog) } ?? pieceModels(for: layout, in: catalog)
        var images: (files: [String: URL], pieceImages: [String: SurfaceImage]) = ([:], [:])
        if let room {
            let isNamed = layout.items.contains { $0.pieceID != nil }
            let drawnPieces = isNamed ? (pieces ?? (try? catalog.pieces()) ?? []) : []
            images = surfaceImages(
                room: room, layout: layout, pieces: drawnPieces, library: SurfaceImageLibrary(house: house))
        }
        return VisionExport(
            file: file, includeCeiling: includeCeiling, seeThroughWalls: seeThroughWalls, pieceModels: models,
            notes: notes, invalidSummary: invalidSummary(report), imageFiles: images.files,
            pieceImages: images.pieceImages)
    }

    /// Every image the room's and layout's floor, walls and window coverings and the layout's pieces draw (decisions
    /// 825, 1185, 1194 and 2130): the floor's and the walls' from `RoomSurfaces.effective(room:layout:)`, the pieces' from each piece the
    /// layout's items name, its `drawnImage` (a rug's only without a model, wall art's always). `files` holds each
    /// whose file `library` has, by its name (none without a library); `pieceImages` each such piece's image, by piece
    /// ID, file or not, so the exporter can say which surface it drew in its color.
    public static func surfaceImages(
        room: Room, layout: Layout?, pieces: [Piece], library: SurfaceImageLibrary?
    ) -> (files: [String: URL], pieceImages: [String: SurfaceImage]) {
        let surfaces = RoomSurfaces.effective(room: room, layout: layout)
        var named: [SurfaceImage] = [surfaces.floor?.image].compactMap { $0 }
        named += surfaces.wallFinishes.compactMap(\.finish.image)
        named += coveringImages(room: room, layout: layout)
        var pieceImages: [String: SurfaceImage] = [:]
        let byID = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in layout?.items ?? [] {
            guard let pieceID = item.pieceID, let piece = byID[pieceID], piece.kind == item.kind,
                let image = piece.drawnImage
            else { continue }
            pieceImages[pieceID] = image
            named.append(image)
        }
        var files: [String: URL] = [:]
        for image in named where files[image.fileName] == nil {
            if case .success(let url) = library?.fileURL(for: image) { files[image.fileName] = url }
        }
        return (files, pieceImages)
    }

    /// The images the window coverings are drawn in (decision 2130), a drapery's over a covering after the covering's.
    private static func coveringImages(room: Room, layout: Layout?) -> [SurfaceImage] {
        OpeningCovering.effective(room: room, layout: layout)
            .flatMap { [$0.covering.texture?.image, $0.over?.texture?.image] }.compactMap { $0 }
    }

    /// Every image the room's or layout's floor, walls or window coverings, or a piece the layout names, draw (`Piece.drawnImage`), each
    /// once: what a send asks iCloud Drive for by name before it exports (decisions 825, 1185 and 1194).
    public static func namedImages(room: Room, layout: Layout, pieces: [Piece]) -> [SurfaceImage] {
        let surfaces = RoomSurfaces.effective(room: room, layout: layout)
        var named: [SurfaceImage] = [surfaces.floor?.image].compactMap { $0 }
        named += surfaces.wallFinishes.compactMap(\.finish.image)
        named += coveringImages(room: room, layout: layout)
        let byID = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in layout.items {
            if let piece = item.pieceID.flatMap({ byID[$0] }), piece.kind == item.kind, let image = piece.drawnImage {
                named.append(image)
            }
        }
        var seen: Set<String> = []
        return named.filter { seen.insert($0.fileName).inserted }
    }

    /// What an anchored send draws (decision 846): the files of the layout's proposed wall images and of its rug
    /// and wall art pieces' images (`Piece.drawnImage`), by file name, each whose file `library` has; those pieces'
    /// images by piece ID; and every image named, each once, file or not, for iCloud Drive to be asked for. Never the
    /// room's recorded finishes' images, which the headset does not draw (decision 844), and never the floor's image or
    /// a tiled image, which the scene's stripped copy does not name (`HeadsetSurfaces`, decision 1186), so iCloud Drive
    /// is not asked for files the headset will not draw.
    public static func anchoredImages(
        room: Room, layout: Layout, pieces: [Piece], library: SurfaceImageLibrary?
    ) -> (files: [String: URL], pieceImages: [String: SurfaceImage], named: [SurfaceImage]) {
        var named = RoomSurfaces.proposedWallFinishes(room: room, layout: layout).compactMap(\.finish.image)
            .filter { $0.tile == nil }
        var pieceImages: [String: SurfaceImage] = [:]
        let byID = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in layout.items where Piece.imageKinds.contains(item.kind) {
            guard let pieceID = item.pieceID, let piece = byID[pieceID], piece.kind == item.kind,
                let image = piece.drawnImage, image.tile == nil
            else { continue }
            pieceImages[pieceID] = image
            named.append(image)
        }
        var seen: Set<String> = []
        named = named.filter { seen.insert($0.fileName).inserted }
        var files: [String: URL] = [:]
        for image in named {
            if case .success(let url) = library?.fileURL(for: image) { files[image.fileName] = url }
        }
        return (files, pieceImages, named)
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

    /// The model of each piece the layout names whose model is drawn (`Piece.drawsModel`: wall art with an image shows
    /// the image instead, decision 1194), and a note for each that is drawn as a box though it was meant not to be.
    public static func pieceModels(for layout: Layout, in catalog: PieceCatalog) -> (
        models: [String: URL], notes: [String]
    ) {
        guard layout.items.contains(where: { $0.pieceID != nil }) else { return ([:], []) }
        do {
            return pieceModels(for: layout, pieces: try catalog.pieces(), in: catalog)
        } catch {
            let note = "\(HouseFileProblem(error).words) Every piece is drawn as a box."
            return ([:], [note])
        }
    }

    /// The same over `pieces`, already read from `catalog`: only whether each model's file is there is looked up.
    public static func pieceModels(for layout: Layout, pieces: [Piece], in catalog: PieceCatalog) -> (
        models: [String: URL], notes: [String]
    ) {
        let named = layout.items.filter { $0.pieceID != nil }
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
            guard piece.drawsModel, models[pieceID] == nil, !noted.contains(pieceID) else { continue }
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
