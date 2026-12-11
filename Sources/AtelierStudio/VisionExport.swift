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
    /// "fails 1 hard rule (Door swing clear)" when the layout fails a hard rule, else `nil`.
    public var invalidSummary: String?

    /// The walls' opacity with See-through walls on.
    public static let seeThroughOpacity = 0.4

    /// The walls' opacity: 1, or `seeThroughOpacity`.
    public var wallOpacity: Double { seeThroughWalls ? VisionExport.seeThroughOpacity : 1 }

    public init(
        file: URL, includeCeiling: Bool, seeThroughWalls: Bool, pieceModels: [String: URL], notes: [String],
        invalidSummary: String?
    ) {
        self.file = file
        self.includeCeiling = includeCeiling
        self.seeThroughWalls = seeThroughWalls
        self.pieceModels = pieceModels
        self.notes = notes
        self.invalidSummary = invalidSummary
    }

    /// The export of `layout`, the variant `variant` of the house's room `roomSlug`, as it stands, judged by `report`.
    public static func plan(
        house: House, roomSlug: String, variant: String, layout: Layout, report: RuleReport, catalog: PieceCatalog,
        includeCeiling: Bool = true, seeThroughWalls: Bool = false
    ) -> VisionExport {
        let file = exportsURL(of: house).appending(path: roomSlug).appending(path: "\(variant).usdz")
        let (models, notes) = pieceModels(for: layout, in: catalog)
        return VisionExport(
            file: file, includeCeiling: includeCeiling, seeThroughWalls: seeThroughWalls, pieceModels: models,
            notes: notes, invalidSummary: invalidSummary(report))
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
