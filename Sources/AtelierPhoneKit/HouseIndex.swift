import AtelierCore
import AtelierStudio
import Foundation

/// The house as the phone lists it: its name and its rooms by floor, read and never written.
public struct HouseIndex: Sendable, Equatable {
    public struct Room: Sendable, Equatable, Identifiable {
        public var id: String
        public var name: String
        /// Why the room cannot be opened; `nil` when it can.
        public var problem: String?
    }

    public struct Floor: Sendable, Equatable, Identifiable {
        /// The floor's name; empty in a house whose floors are unknown.
        public var title: String
        public var rooms: [Room]
        public var id: String { title }
    }

    public var url: URL
    public var name: String
    public var floors: [Floor]

    public var rooms: [Room] { floors.flatMap(\.rooms) }

    /// The folders among `files` that hold a `house.json`, by path, those in the Trash or another hidden folder left out.
    static func houses(among files: [URL]) -> [URL] {
        files.filter { $0.lastPathComponent == "house.json" && !$0.pathComponents.contains { $0.hasPrefix(".") } }
            .map { $0.deletingLastPathComponent() }
            .sorted { $0.path < $1.path }
    }

    /// Those of `files` the phone reads to list the house at `url` and draw its plans. The rest of a house's JSON,
    /// such as captures, run records and iCloud's conflict copies, is never fetched.
    static func needed(among files: [URL], of url: URL) -> [URL] {
        files.filter { file in
            let path = relativePath(of: file, in: url)
            switch path.count {
            case 1: return path[0] == "house.json"
            case 2:
                return path[0].hasSuffix(".atelier") && ["project.json", "room.json"].contains(path[1])
                    || path == ["pieces", "catalog.json"]
            case 3:
                return path[0].hasSuffix(".atelier") && path[1] == "designs" && path[2].hasSuffix(".json")
                    || path[0] == "imports" && path[2] == "import.json"
            default: return false
            }
        }
    }

    private static func relativePath(of file: URL, in url: URL) -> [String] {
        let (path, folder) = (PathKey.of(file), PathKey.of(url) + "/")
        return path.hasPrefix(folder) ? path.dropFirst(folder.count).split(separator: "/").map(String.init) : []
    }

    /// Reads the house at `url`, whose `house.json` is here. `absent` holds the paths of the files that are not, which
    /// are never read: that would wait for iCloud. A file the house names and iCloud has not listed yet is not in it,
    /// and is no more missing than those (decision 1631).
    static func read(at url: URL, absent: Set<String> = []) throws(HouseError) -> HouseIndex {
        let house = try House.open(at: url)
        let manifest = try house.manifest()
        let rooms = try manifest.rooms.map { slug throws(HouseError) -> Room in
            let store = try house.store(forRoom: slug)
            guard hasArrived(store.url.appending(path: "project.json"), absent: absent) else {
                return Room(id: slug, name: slug, problem: NotArrived(what: "This room").description)
            }
            do throws(ProjectStoreError) {
                return Room(id: slug, name: try store.manifest().name, problem: nil)
            } catch {
                return Room(id: slug, name: slug, problem: error.description)
            }
        }
        let byID = Dictionary(rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Imports only name the floors, so the rooms are listed without them until every record is here.
        let hasImports = !absent.contains { $0.hasSuffix("/import.json") }
        let imports = hasImports ? ImportLibrary(house: house).records().records : []
        let groups = SidebarGroups.floors(roomSlugs: rooms.map(\.id), imports: imports)
        let floors =
            groups.isEmpty
            ? [Floor(title: "", rooms: rooms)]
            : groups.map { Floor(title: $0.title, rooms: $0.slugs.compactMap { byID[$0] }) }
        return HouseIndex(url: url, name: manifest.name, floors: floors)
    }
}

/// Whether `file` can be read now: not one of `absent`, and there at all. A file iCloud knows and has not delivered can
/// be there by name, and one it has not listed yet is not (decision 1631).
private func hasArrived(_ file: URL, absent: Set<String>) -> Bool {
    !absent.contains(PathKey.of(file)) && FileManager.default.fileExists(atPath: file.path)
}

/// Something the phone needs is not on it yet; it opens when it arrives.
struct NotArrived: Error, CustomStringConvertible {
    let what: String
    var description: String { "\(what) is still arriving from iCloud. It opens here once it has." }
}

/// A file of the house written by a newer Drawing Room than this one, which no later read gets past, unlike a file read
/// between two of iCloud's writes (decision 1987).
enum NewerDrawingRoom {
    static let update = "Update the app on \(ThisDevice.name)"
    static let house = "This house was changed by a newer Drawing Room, so this list may be out of date. \(update)."
    static let room = "This room was changed by a newer Drawing Room. \(update) to see it as it is now."

    static func wrote(_ error: any Error) -> Bool {
        switch error {
        case ProjectStoreError.newerSchemaVersion, HouseError.store(.newerSchemaVersion),
            PieceCatalogError.newerSchemaVersion:
            true
        default: false
        }
    }
}

/// One layout of one room, with everything the plan and the 3D view draw.
public struct OpenRoom: Sendable, Equatable {
    public var house: URL
    public var slug: String
    public var name: String
    /// The layout shown.
    public var variant: String
    /// Every layout of the room, in the manifest's order.
    public var variants: [String]
    /// The names given to the renamed layouts, by the name each is kept under (decision 1865).
    public var titles: [String: String] = [:]
    /// The layout the Mac has open.
    public var activeVariant: String
    public var room: Room
    public var layout: Layout
    /// The catalog's pieces the layout names.
    public var pieces: [Piece]
    /// Whether the catalog had arrived when the room was read, or the layout names no piece; without it `pieces` is
    /// empty.
    public var hasCatalog = true
    /// Why the catalog that is here gave no pieces, in words; `nil` when it was read or not needed (decision 1988).
    var catalogProblem: String?

    /// What to call the layout `variant`.
    public func layoutName(_ variant: String) -> String { titles[variant] ?? variant }

    /// Reads the room `slug` with the layout `variant`, or its active one when `variant` is `nil` or gone. `absent` holds
    /// the paths of the files not on this device, which are never read: that would wait for iCloud.
    static func read(house url: URL, slug: String, variant: String?, absent: Set<String> = []) throws -> OpenRoom {
        let house = try House.open(at: url)
        let store = try house.store(forRoom: slug)
        guard hasArrived(store.url.appending(path: "project.json"), absent: absent) else {
            throw NotArrived(what: "This room")
        }
        let manifest = try store.manifest()
        let variants = manifest.variants.map(\.name)
        let shown = variant.flatMap { variants.contains($0) ? $0 : nil } ?? manifest.activeVariant
        let layoutFile = manifest.variants.first { $0.name == shown }?.file ?? ""
        for name in ["room.json", layoutFile] where !hasArrived(store.url.appending(path: name), absent: absent) {
            throw NotArrived(what: "This layout")
        }
        let layout = try store.layout(variant: shown)
        let named = Set(layout.items.compactMap(\.pieceID))
        // A catalog that cannot be read costs the pieces' looks, not the plan; the 3D view says why.
        let hasCatalog = named.isEmpty || hasArrived(url.appending(path: "pieces/catalog.json"), absent: absent)
        var pieces: [Piece] = []
        var catalogProblem: String?
        if !named.isEmpty, hasCatalog {
            do throws(PieceCatalogError) {
                pieces = try PieceCatalog(house: house).pieces()
            } catch {
                catalogProblem = "The house's pieces cannot be read, so every piece is drawn as a box."
                if NewerDrawingRoom.wrote(error) {
                    catalogProblem? += " They were saved by a newer Drawing Room. \(NewerDrawingRoom.update)."
                }
            }
        }
        return OpenRoom(
            house: url, slug: slug, name: manifest.name, variant: shown, variants: variants, titles: manifest.titles,
            activeVariant: manifest.activeVariant, room: try store.room(), layout: layout,
            pieces: pieces.filter { named.contains($0.id) }, hasCatalog: hasCatalog, catalogProblem: catalogProblem)
    }

    /// The house, room and layout, so a change to a layout keeps the 3D view's camera and another room does not.
    var sceneKey: String { "\(house.path)|\(slug)|\(variant)" }

    /// The models and images the 3D view draws, on this device or not.
    var drawnFiles: [URL] {
        let models = pieces.filter(\.drawsModel).compactMap(\.modelFile)
            .map { house.appending(path: "pieces/models").appending(path: $0) }
        return models + imageFiles
    }

    /// The rugs' images, which the plan draws.
    var rugFiles: [URL] {
        Set(PlanPieces.rugImages(in: layout, pieces: pieces).values.map(\.fileName)).sorted()
            .map { house.appending(path: "images").appending(path: $0) }
    }

    /// The images of the floor, the walls, the rugs and the wall art.
    var imageFiles: [URL] {
        VisionExport.namedImages(room: room, layout: layout, pieces: pieces)
            .map { house.appending(path: "images").appending(path: $0.fileName) }
    }
}
