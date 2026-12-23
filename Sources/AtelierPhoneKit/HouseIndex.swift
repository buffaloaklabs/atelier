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

    /// The folders among `files` that hold a `house.json`, by path.
    static func houses(among files: [URL]) -> [URL] {
        files.filter { $0.lastPathComponent == "house.json" }
            .map { $0.deletingLastPathComponent() }
            .sorted { $0.path < $1.path }
    }

    /// Reads the house at `url`, whose files are here.
    static func read(at url: URL) throws(HouseError) -> HouseIndex {
        let house = try House.open(at: url)
        let rooms = try house.rooms().map { Room(id: $0.slug, name: $0.name, problem: $0.problem) }
        let byID = Dictionary(rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let groups = SidebarGroups.floors(
            roomSlugs: rooms.map(\.id), imports: ImportLibrary(house: house).records().records)
        let floors =
            groups.isEmpty
            ? [Floor(title: "", rooms: rooms)]
            : groups.map { Floor(title: $0.title, rooms: $0.slugs.compactMap { byID[$0] }) }
        return HouseIndex(url: url, name: try house.manifest().name, floors: floors)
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
    /// The layout the Mac has open.
    public var activeVariant: String
    public var room: Room
    public var layout: Layout
    /// The catalog's pieces the layout names.
    public var pieces: [Piece]

    /// Reads the room `slug` with the layout `variant`, or its active one when `variant` is `nil` or gone.
    static func read(house url: URL, slug: String, variant: String?) throws -> OpenRoom {
        let house = try House.open(at: url)
        let store = try house.store(forRoom: slug)
        let manifest = try store.manifest()
        let variants = manifest.variants.map(\.name)
        let shown = variant.flatMap { variants.contains($0) ? $0 : nil } ?? manifest.activeVariant
        let layout = try store.layout(variant: shown)
        let named = Set(layout.items.compactMap(\.pieceID))
        // A catalog that cannot be read costs the pieces' looks, not the plan.
        let pieces = named.isEmpty ? [] : ((try? PieceCatalog(house: house).pieces()) ?? [])
        return OpenRoom(
            house: url, slug: slug, name: manifest.name, variant: shown, variants: variants,
            activeVariant: manifest.activeVariant, room: try store.room(), layout: layout,
            pieces: pieces.filter { named.contains($0.id) })
    }

    /// The models and images the 3D view draws, on this device or not.
    var drawnFiles: [URL] {
        let models = pieces.filter(\.drawsModel).compactMap(\.modelFile)
            .map { house.appending(path: "pieces/models").appending(path: $0) }
        return models + imageFiles
    }

    /// The images of the floor, the walls, the rugs and the wall art.
    var imageFiles: [URL] {
        VisionExport.namedImages(room: room, layout: layout, pieces: pieces)
            .map { house.appending(path: "images").appending(path: $0.fileName) }
    }
}
