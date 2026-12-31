import AtelierCore
import AtelierStudio
import AtelierUSD
import Foundation

/// A room exported for the 3D view: the Mac's own USDZ export (decision 1469), without a ceiling, in a temporary file.
public struct RoomScene: Sendable, Equatable {
    public var file: URL
    /// What is drawn plainly, and why: a line each.
    public var notes: [String]
    /// Whether some furniture is drawn as boxes only until its models arrive from iCloud (decision 1514).
    public var awaitsModels: Bool
    /// The room as exported, which frames the camera.
    public var room: Room
    /// The house, room and layout shown, so a change to a layout keeps the camera and another room does not.
    public var key: String

    /// The scene's name for each wall, in the room's order.
    public var wallNames: [String] { USDExporter.wallNames(of: room) }
    /// The scene's names for what covers each wall's windows, in the room's order: hidden with the wall (decision 2134).
    public var coveringNames: [[String]]

    /// Writes `open` to a new file in `folder`, its models and images those that are on this device; `missing` holds
    /// the files that could not be fetched, whose surfaces and pieces are drawn plainly.
    static func write(_ open: OpenRoom, missing: [URL], in folder: URL) throws -> RoomScene {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let house = try House.open(at: open.house)
        let absent = Set(missing.map(\.lastPathComponent))
        // A model iCloud has not listed yet is not there to be looked up, so these are left out of the lookup.
        let arriving = open.pieces.filter { $0.drawsModel && $0.modelFile.map(absent.contains) == true }
        let arrivingIDs = Set(arriving.map(\.id))
        var looked = open.layout
        looked.items.removeAll { $0.pieceID.map(arrivingIDs.contains) == true }
        // The pieces as the room was opened with: reading a catalog that has not arrived would wait for iCloud.
        let noPieces =
            open.hasCatalog
            ? open.catalogProblem : "The house's pieces have not arrived from iCloud, so every piece is drawn as a box."
        var (models, modelNotes): ([String: URL], [String]) = ([:], [])
        if let noPieces {
            modelNotes = [noPieces]
        } else {
            (models, modelNotes) = VisionExport.pieceModels(
                for: looked, pieces: open.pieces, in: PieceCatalog(house: house))
        }
        let images = VisionExport.surfaceImages(
            room: open.room, layout: open.layout, pieces: open.pieces, library: SurfaceImageLibrary(house: house))
        // An image iCloud has not delivered may still be listed, and reading it would block until it arrives.
        let options = USDExportOptions(
            includeCeiling: false, wallOpacity: 1, pieceModels: models,
            imageFiles: images.files.filter { !absent.contains($0.key) }, pieceImages: images.pieceImages)
        let file = folder.appending(path: "room-\(UUID().uuidString).usdz")
        let result = try USDExporter.export(room: open.room, layout: open.layout, to: file, options: options)
        let boxes = arriving.map {
            "\($0.name) is drawn as a box: its model has not arrived from iCloud."
        }
        return RoomScene(
            file: file, notes: boxes + modelNotes + result.notes,
            awaitsModels: !boxes.isEmpty || !open.hasCatalog && open.layout.items.contains { $0.pieceID != nil },
            room: open.room,
            key: open.sceneKey,
            coveringNames: USDExporter.coveringNames(of: open.room, layout: open.layout))
    }
}
