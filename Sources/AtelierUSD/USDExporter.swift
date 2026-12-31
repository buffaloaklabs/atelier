import AtelierCore
import Foundation
import USDKit

/// Writes a room, and optionally a layout, as a USDZ file that Quick Look opens at true scale.
///
/// The file is in the room's own frame, unchanged: meters (`metersPerUnit` 1), Y up, floor at y = 0, +x and +z as in
/// plan. Under the default prim `/Room`:
///
/// - `Floor`: the outline as a polygon mesh at y = 0, facing up, with an `ImageFaces` subset of every face when the
///   floor's finish has an image (decision 1185). `Ceiling`, with `includeCeiling`: the same at the ceiling height,
///   facing down.
/// - `Walls/<wall>`: one mesh per wall, boxes `wallThickness` deep on the outside of the wall line and as high as the
///   wall, with a gap for each opening (`ShellGeometry.wallPieces`). So the room's inside measures what the room does.
///   In front of a closet a wall is as deep as the gap between the two (`ClosetGeometry.thickenings`, decision 1437).
///   No two pieces of wall share any space (`WallSolids`, decision 1510).
/// - `Features/<feature>`: each fixed feature as a box from its elevation, else the floor, to its top, in its
///   `bodyFinish`'s color (`FeatureFinish`, `FeatureFinish_2`, …, one per look), else the neutral `Feature`. A
///   finish's image and a `counterFinish` are not drawn (decision 1369).
/// - `Items/<item>`: one transform per item, at its position and elevation and turned by its yaw about +Y (USD's
///   `rotateY`, which turns +z toward +x as `yawDegrees` does), holding a `Body` box at the item's size and, for a
///   kind with a front (`FurnitureKind.hasFront`), a darker `Front` strip across the top of its front face. A rug is `rugHeight` high.
///   An item whose piece has a model in `USDExportOptions.pieceModels` holds `Model` instead: a transform that scales
///   and moves the model so its bounds fill the item's size from y = 0 up, centered on the item (turning a Z-up model
///   to Y up), over `Asset`, which references the model's `defaultPrim`, or its first root prim with a mesh, with a note. A model
///   that cannot be measured is drawn as the box, with a note (decision 312). Wall art whose piece has an image in
///   `USDExportOptions.pieceImages`, its file given, is a `Body` panel at its size with the image over its front face
///   and no `Front` strip, its model not drawn (decision 1194).
/// - `Closets/<closet>`, only in a room with closets (decision 1437): `Floor`, the closet's outline at y = 0, carrying
///   the room's floor image when it is tiled; `Threshold_<n>`, the same floor through its `n`th doorway, from the room's
///   wall line to the closet, when the doorway has no sill; `Walls/Wall_<n>`, boxes up to `wallThickness` deep outside each edge of
///   its outline that no wall of the room stands in front of, as high as its own ceiling
///   (`ClosetGeometry.wallPieces`), in the look of the room's walls as a whole and never with an image; `Ceiling`,
///   with `includeCeiling`, at its own height.
/// - `Coverings/<opening>`: each window's or glazed door's effective covering (`OpeningCovering.effective`) in the
///   shape of its type and its color (`CoveringGeometry`, decisions 884 and 2129), bound to `Covering`, `Covering_2`, …,
///   one per look; a sheer covering's solid parts are `<opening>_solid` and a drapery's rod `<opening>_rod`.
/// - `Looks/<material>`: matte `UsdPreviewSurface` materials, neutral for the shell and one color per group of kinds
///   (`Palette`); and the images' materials, a stretched image's clamped, `Image`, `Image_2`, …, a tiled one's
///   repeated, `TiledImage`, `TiledImage_2`, …, the floor's first, then the walls', the rugs' and wall art's
///   (decisions 824, 1185 and 1194).
///
/// A wall, feature, closet or item prim is named by its ID made a valid USD name (`USDNames`: `sofa-1` becomes `sofa_1`), and
/// carries the ID itself as its `displayName`. The same input always gives the same stage.
public enum USDExporter {
    /// How thick every wall is drawn, outside the wall line.
    public static let wallThickness = 0.10

    /// How high a rug is drawn, whatever its `size.height`: `ItemPose.rugHeight`, kept under its old name.
    public static let rugHeight = ItemPose.rugHeight

    /// Writes `room` and `layout` to `url`, which must end in `.usdz`. Both are validated first, which throws
    /// `AtelierCore.ValidationError`; a path that is not `.usdz`, or a failed write, throws `USDExportError`. The file
    /// is written beside `url` and renamed into place, so a failed export leaves no partial file.
    @discardableResult
    public static func export(
        room: Room, layout: Layout?, to url: URL, options: USDExportOptions = .standard
    ) throws -> USDExportResult {
        guard url.pathExtension.lowercased() == "usdz" else { throw USDExportError.notUSDZ(url.path) }
        guard options.wallOpacity.isFinite, options.wallOpacity > 0, options.wallOpacity <= 1 else {
            throw USDExportError.wallOpacityOutOfRange(options.wallOpacity)
        }
        let room = try room.validated()
        let layout = try layout?.validated(in: room)
        USDWork.begin()
        defer { USDWork.end() }
        var notes: [String] = []
        let stage = try makeStage(room: room, layout: layout, options: options, notes: &notes)

        // Checked first, so an unwritable folder is reported in our words, naming the output rather than the
        // temporary file, and before USD prints its own error.
        let folder = url.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue
        else {
            throw USDExportError.writeFailed(url.path, "the folder \(folder.path) does not exist")
        }
        guard FileManager.default.isWritableFile(atPath: folder.path) else {
            throw USDExportError.writeFailed(url.path, "the folder \(folder.path) is not writable")
        }

        let temporary = folder.appendingPathComponent(
            ".\(url.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).usdz")
        do {
            try stage.exportPackage(to: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            // USD's own text names the temporary file; name the output instead.
            let text = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            let reason = text.replacingOccurrences(of: temporary.path, with: url.path)
            throw USDExportError.writeFailed(url.path, "USD could not write the package (\(reason))")
        }
        guard rename(temporary.path, url.path) == 0 else {
            let reason = String(cString: strerror(errno))
            try? FileManager.default.removeItem(at: temporary)
            throw USDExportError.writeFailed(url.path, reason)
        }
        return USDExportResult(notes: notes)
    }

    /// The stage for a validated room and layout.
    static func makeStage(room: Room, layout: Layout?, options: USDExportOptions) throws -> USDStage {
        var notes: [String] = []
        return try makeStage(room: room, layout: layout, options: options, notes: &notes)
    }

    /// The stage, noting each model drawn as a box and why, and each referenced through its first root prim with a mesh.
    /// Each model file is read once in `models`, however many items it fills (decision 2039).
    static func makeStage(
        room: Room, layout: Layout?, options: USDExportOptions, notes: inout [String],
        models: ExportedModels = ExportedModels()
    ) throws -> USDStage {
        let stage = USDStage()
        stage.upAxis = USDToken("Y")
        stage.metersPerUnit = 1
        let writer = StageWriter(stage: stage)

        let root = writer.define("/Room", type: "Xform", displayName: room.name)
        stage.defaultPrim = root

        // Materials first, in a fixed order. The floor's is always its own and opaque; the walls get one per look, in
        // wall order of first use, `Wall`, `Wall_2`, …, each with `wallOpacity` (decision 764). With no finishes this
        // is the one `Floor` and the one `Wall` every export had before finishes.
        let surfaces = RoomSurfaces.effective(room: room, layout: layout)
        let floorLook = Palette.Look(surfaces.floor, fallback: Palette.floor)
        var wallLooks = LookMaterials(base: "Wall")
        let wallMaterials = room.walls.map { wall in
            wallLooks.name(of: Palette.Look(surfaces.finish(ofWall: wall.id), fallback: Palette.wall))
        }
        // A closet's walls take the finish the walls share, counted after the room's own (decisions 1437 and 1600);
        // `effective` gives each wall's finish alone.
        let sharedFinish = layout?.proposedSurfaces?.walls ?? room.surfaces?.walls
        let closets = room.closets ?? []
        let closetMaterial =
            closets.isEmpty ? "Wall" : wallLooks.name(of: Palette.Look(sharedFinish, fallback: Palette.wall))
        if wallLooks.looks.isEmpty { _ = wallLooks.name(of: Palette.Look(nil, fallback: Palette.wall)) }
        writer.define("/Room/Looks", type: "Scope")
        writer.material("Floor", color: floorLook.color, roughness: floorLook.roughness)
        writer.materials(wallLooks, opacity: options.wallOpacity)
        // The features' (decision 1369): `Feature` when one has no finish, then one per distinct look, in feature order,
        // the closets' after the room's (decision 1812).
        if room.allFixedFeatures.contains(where: { $0.bodyFinish == nil }) {
            writer.material("Feature", color: Palette.feature)
        }
        var featureLooks = LookMaterials(base: "FeatureFinish")
        func featureMaterial(_ feature: FixedFeature) -> String {
            guard let finish = feature.bodyFinish else { return "Feature" }
            if finish.image != nil { notes.append("\(feature.id): its image is not drawn on a built-in yet.") }
            return featureLooks.name(of: Palette.Look(finish, fallback: Palette.feature))
        }
        let featureMaterials = room.fixedFeatures.map(featureMaterial)
        let closetFeatureMaterials = closets.map { ($0.fixedFeatures ?? []).map(featureMaterial) }
        writer.materials(featureLooks)
        if options.includeCeiling { writer.material("Ceiling", color: Palette.ceiling) }
        let items = layout?.items ?? []
        for group in Palette.Group.allCases {
            let members = items.filter { Palette.group(of: $0.kind) == group }
            guard !members.isEmpty else { continue }
            writer.material(group.materialName, color: group.color)
            if members.contains(where: { $0.kind.hasFront }) {
                writer.material(group.materialName + "Front", color: group.color.darker)
            }
        }

        // Coverings next (decision 884): one material per distinct look, `Covering`, `Covering_2`, …, in opening order.
        // A room without coverings writes none, so its file is the same as before.
        let coverings = OpeningCovering.effective(room: room, layout: layout).filter { $0.covering.type != .none }
        var coveringLooks = LookMaterials(base: "Covering")
        let coveringMaterials = coverings.map { coveringLooks.name(of: Palette.Look($0.covering)) }
        // A drapery over a covering (decision 902) is its own mesh, in its own look.
        let overMaterials = coverings.map { entry -> String? in
            guard let over = entry.over, over.type == .drapery else { return nil }
            return coveringLooks.name(of: Palette.Look(over))
        }
        // Then what is not in a covering's own look (decision 2129): a sheer covering's solid parts and a drapery's rod.
        let solidMaterials = coverings.map { entry -> String? in
            guard Palette.Look(entry.covering).opacity < 1 else { return nil }
            return coveringLooks.name(of: Palette.Look(entry.covering, isSolid: true))
        }
        let rodMaterial =
            coverings.contains { $0.covering.type == .drapery || $0.over?.type == .drapery }
            ? coveringLooks.name(of: Palette.rod) : nil
        let shapes = coverings.map {
            (own: CoveringGeometry.shape(for: $0, in: room), over: CoveringGeometry.overShape(for: $0, in: room))
        }
        let fasciaMaterial =
            shapes.contains { $0.own?.fascia.isEmpty == false } ? coveringLooks.name(of: Palette.fascia) : nil
        writer.materials(coveringLooks)

        // Images last (decision 824): one material per distinct file, roughness, opacity and wrap, in the floor's,
        // then wall order, then the rugs' and then wall art's, each in item order (decision 1194). A stretched image's
        // is clamped and named `Image`, `Image_2`, …; a tiled one's repeats and is named `TiledImage`, `TiledImage_2`,
        // …, each counted apart (decision 1185), so an export without tiles names its materials as before. An image
        // whose file is not given is drawn in the surface's color, noted.
        var imageKeys: [ImageMaterialKey] = []
        func imageMaterial(_ key: ImageMaterialKey) -> String {
            if !imageKeys.contains(key) { imageKeys.append(key) }
            let ordinal = imageKeys.prefix { $0 != key }.filter { $0.wrap == key.wrap }.count + 1
            return key.wrap.materialName(ordinal)
        }
        func missing(_ subject: String, _ image: SurfaceImage) {
            notes.append(
                "\(subject): its image \(image.fileName) is not on \(ThisDevice.name), so it is drawn in its color.")
        }
        var floorImage: (material: String, coordinates: (Vec2) -> Vec2)?
        if let finish = surfaces.floor, let image = finish.image {
            if let file = options.imageFiles[image.fileName] {
                let key = ImageMaterialKey(
                    file: file, roughness: Palette.roughness(of: finish.kind), opacity: 1,
                    wrap: image.tile == nil ? .clamp : .repeat)
                let coordinates: (Vec2) -> Vec2
                if let tile = image.tile {
                    let degrees = tile.directionDegrees ?? SurfaceTile.floorDirection(of: room)
                    coordinates = { point in
                        let st = SurfaceTexture.tiledFloor(point, tile: tile, directionDegrees: degrees)
                        return Vec2(x: st.s, z: st.t)
                    }
                } else {
                    let box = room.outlinePolygon.boundingBox
                    let bounds = (min: box.min, max: box.max)
                    coordinates = { point in
                        let st = SurfaceTexture.stretchedFloor(
                            point, bounds: bounds, quarterTurns: image.quarterTurns)
                        return Vec2(x: st.s, z: st.t)
                    }
                }
                floorImage = (imageMaterial(key), coordinates)
            } else {
                missing("floor", image)
            }
        }
        var before = 0.0
        let wallImages: [SurfaceImageUse?] = room.walls.map { wall in
            defer { before += wall.length }
            guard let finish = surfaces.finish(ofWall: wall.id), let image = finish.image else { return nil }
            guard let file = options.imageFiles[image.fileName] else {
                missing(wall.id, image)
                return nil
            }
            let key = ImageMaterialKey(
                file: file, roughness: Palette.roughness(of: finish.kind), opacity: options.wallOpacity,
                wrap: image.tile == nil ? .clamp : .repeat)
            // A tiled repeat shared by the walls runs on around the room from the first wall's start; one on a wall
            // with its own finish starts at that wall's start.
            let own = RoomSurfaces.wallHasOwnFinish(wall.id, room: room, layout: layout)
            return SurfaceImageUse(
                material: imageMaterial(key),
                wall: WallImage(
                    quarterTurns: image.quarterTurns, tile: image.tile, before: own ? 0 : before,
                    ceilingHeight: room.ceilingHeight))
        }
        var pieceImages: [String: SurfaceImageUse] = [:]
        func addPieceImage(_ item: PlacedItem, _ image: SurfaceImage) {
            guard let file = options.imageFiles[image.fileName] else {
                missing(item.id, image)
                return
            }
            let key = ImageMaterialKey(file: file, roughness: 1, opacity: 1, wrap: .clamp)
            pieceImages[item.id] = SurfaceImageUse(
                material: imageMaterial(key), wall: WallImage(quarterTurns: image.quarterTurns))
        }
        for item in items where item.kind == .rug {
            guard let pieceID = item.pieceID, options.pieceModels[pieceID] == nil,
                let image = options.pieceImages[pieceID]
            else { continue }
            addPieceImage(item, image)
        }
        // Wall art's after the rugs', so an export without them names its materials as before; on wall art the image
        // wins over a model (decision 1194).
        for item in items where item.kind == .wallArt {
            guard let pieceID = item.pieceID, let image = options.pieceImages[pieceID] else { continue }
            addPieceImage(item, image)
        }
        // The coverings' last of all (decision 2130): the covering's, a sheer blind's vanes', then the drapery's over it.
        func coveringImage(_ covering: WindowCovering?, _ id: String, isSolid: Bool = false) -> String? {
            guard let covering, let image = covering.texture?.image else { return nil }
            guard let file = options.imageFiles[image.fileName] else {
                if !isSolid { missing(id, image) }
                return nil
            }
            let look = Palette.Look(covering, isSolid: isSolid)
            return imageMaterial(
                ImageMaterialKey(file: file, roughness: look.roughness, opacity: look.opacity, wrap: .repeat))
        }
        let coveringImages = coverings.map { entry in
            (
                own: coveringImage(entry.covering, entry.openingID),
                solid: Palette.Look(entry.covering).opacity < 1
                    ? coveringImage(entry.covering, entry.openingID, isSolid: true) : nil,
                over: coveringImage(entry.over, "\(entry.openingID) (drapery over)")
            )
        }
        for key in imageKeys {
            writer.imageMaterial(
                imageMaterial(key), file: key.file, roughness: key.roughness, opacity: key.opacity, wrap: key.wrap)
        }

        var floor = MeshData()
        floor.addPolygon(room.outline, y: 0, facingUp: true, textureCoordinates: floorImage?.coordinates)
        try writer.mesh("/Room/Floor", floor, material: "Floor", imageMaterial: floorImage?.material)
        if options.includeCeiling {
            var ceiling = MeshData()
            ceiling.addPolygon(room.outline, y: room.ceilingHeight, facingUp: false)
            try writer.mesh("/Room/Ceiling", ceiling, material: "Ceiling")
        }

        let solids = WallSolids(room: room, closets: closets, thickness: wallThickness)
        writer.define("/Room/Walls", type: "Xform")
        for (index, name) in USDNames.primNames(for: room.walls.map(\.id)).enumerated() {
            var mesh = MeshData()
            ShellGeometry.addWall(
                index, in: room, pieces: solids.room[index], image: wallImages[index]?.wall, to: &mesh)
            try writer.mesh(
                "/Room/Walls/\(name)", mesh, material: wallMaterials[index], displayName: room.walls[index].id,
                imageMaterial: wallImages[index]?.material)
        }

        func addFeatures(_ features: [FixedFeature], under parent: String, materials: [String]) throws {
            guard !features.isEmpty else { return }
            writer.define("\(parent)/Features", type: "Xform")
            for (index, name) in USDNames.primNames(for: features.map(\.id)).enumerated() {
                let feature = features[index]
                var mesh = MeshData()
                mesh.addPrism(Prism(feature.footprint, bottom: feature.bottom, top: feature.top))
                try writer.mesh(
                    "\(parent)/Features/\(name)", mesh, material: materials[index], displayName: feature.id)
            }
        }
        try addFeatures(room.fixedFeatures, under: "/Room", materials: featureMaterials)

        if !closets.isEmpty {
            // A tiled floor runs on into a closet; a stretched image covers the room's floor alone.
            let closetFloorImage = surfaces.floor?.image?.tile == nil ? nil : floorImage
            writer.define("/Room/Closets", type: "Xform")
            for (index, name) in USDNames.primNames(for: closets.map(\.id)).enumerated() {
                let closet = closets[index]
                let path = "/Room/Closets/\(name)"
                writer.define(path, type: "Xform", displayName: closet.id)
                var floor = MeshData()
                floor.addPolygon(
                    closet.outline, y: 0, facingUp: true, textureCoordinates: closetFloorImage?.coordinates)
                try writer.mesh("\(path)/Floor", floor, material: "Floor", imageMaterial: closetFloorImage?.material)
                for threshold in ClosetGeometry.thresholds(of: closet, in: room) {
                    var floor = MeshData()
                    floor.addPolygon(
                        threshold.outline, y: 0, facingUp: true, textureCoordinates: closetFloorImage?.coordinates)
                    try writer.mesh(
                        "\(path)/Threshold_\(threshold.doorway)", floor, material: "Floor",
                        imageMaterial: closetFloorImage?.material)
                }
                if options.includeCeiling {
                    var ceiling = MeshData()
                    ceiling.addPolygon(closet.outline, y: closet.ceilingHeight, facingUp: false)
                    try writer.mesh("\(path)/Ceiling", ceiling, material: "Ceiling")
                }
                writer.define("\(path)/Walls", type: "Xform")
                for wall in solids.closets[index] {
                    var mesh = MeshData()
                    for piece in wall.pieces { mesh.addPrism(piece) }
                    try writer.mesh("\(path)/Walls/Wall_\(wall.edge)", mesh, material: closetMaterial)
                }
                try addFeatures(closet.fixedFeatures ?? [], under: path, materials: closetFeatureMaterials[index])
            }
        }

        if !coverings.isEmpty {
            writer.define("/Room/Coverings", type: "Xform")
            // Every part's name is made in one call, so a drapery's `<opening>_over` never collides with an opening's.
            let ids = coverings.map(\.openingID)
            let names = USDNames.primNames(
                for: ids + ["_over", "_solid", "_rod", "_fascia"].flatMap { end in ids.map { $0 + end } })
            func add(
                _ mesh: MeshData?, _ part: Int, of index: Int, material: String?, displayName: String,
                image: String? = nil
            ) throws {
                guard let mesh, !mesh.isEmpty, let material else { return }
                try writer.mesh(
                    "/Room/Coverings/\(names[part * ids.count + index])", mesh, material: material,
                    displayName: displayName, imageMaterial: image)
            }
            for (index, covering) in coverings.enumerated() {
                let id = covering.openingID
                let (shape, over) = shapes[index]
                let images = coveringImages[index]
                try add(
                    shape?.body, 0, of: index, material: coveringMaterials[index], displayName: id, image: images.own)
                try add(
                    over?.body, 1, of: index, material: overMaterials[index], displayName: "\(id) (drapery over)",
                    image: images.over)
                try add(
                    shape?.solids, 2, of: index, material: solidMaterials[index], displayName: "\(id) (solid parts)",
                    image: images.solid)
                // A drapery over a drapery hangs from a rod of its own.
                var rod = shape?.rod ?? MeshData()
                if let over { rod.append(over.rod) }
                try add(rod, 3, of: index, material: rodMaterial, displayName: "\(id) (rod)")
                try add(shape?.fascia, 4, of: index, material: fasciaMaterial, displayName: "\(id) (fascia)")
            }
        }

        if let layout {
            writer.define("/Room/Items", type: "Xform")
            // A rug over another lies on it (decision 1601).
            let rugLifts = RugStack.lifts(of: layout.items) { rug in
                rug.pieceID.flatMap { options.pieceModels[$0] } == nil ? ItemPose.rugHeight : rug.size.height
            }
            for (item, name) in zip(layout.items, USDNames.primNames(for: layout.items.map(\.id))) {
                // Wall art with an image never draws its model, even when the image's file is missing and the art
                // is drawn as its plain box (decision 1194).
                let imageWins = item.kind == .wallArt && item.pieceID.flatMap { options.pieceImages[$0] } != nil
                try addItem(
                    item, at: "/Room/Items/\(name)", lift: rugLifts[item.id] ?? 0, writer: writer,
                    models: imageWins ? [:] : options.pieceModels, read: models,
                    image: pieceImages[item.id], notes: &notes)
            }
        }
        return stage
    }

    /// An item's transform and its boxes, in its own frame: centered on the origin, front toward +z, from y = 0 up.
    /// `lift` raises a rug that lies over another. Neither floats where it reaches past the rug under it: a box is made
    /// taller, its bottom on the floor (decision 1607), and a model is moved up over a second copy of itself, `Underlay`,
    /// that fills the gap (decision 1783).
    private static func addItem(
        _ item: PlacedItem, at path: String, lift: Double, writer: StageWriter, models: [String: URL],
        read: ExportedModels, image: SurfaceImageUse?, notes: inout [String]
    ) throws {
        let pose = ItemPose(item: item)
        let prim = writer.define(path, type: "Xform", displayName: item.id)
        prim.addTransformOperation(type: .translate)
        prim.addTransformOperation(type: .rotateY)
        func place(raisedBy lift: Double) {
            prim.attribute(named: USDToken("xformOp:translate"))
                .setValue(USDValue.Vec3d(pose.translation.x, pose.translation.y + lift, pose.translation.z))
        }
        place(raisedBy: lift)
        prim.attribute(named: USDToken("xformOp:rotateY")).setValue(pose.yawDegrees)
        if let pieceID = item.pieceID, let model = models[pieceID] {
            switch addModel(model, of: item, at: path, writer: writer, read: read) {
            case .success(let note):
                if let note { notes.append(note) }
                if lift > 0 {
                    // The same file as the model just read, so it cannot fail alone and says nothing twice.
                    _ = addModel(
                        model, of: item, at: path, named: "Underlay",
                        size: RugStack.underlay(of: item.size, lift: lift),
                        loweredBy: lift, writer: writer, read: read)
                }
                return
            case .failure(let error):
                notes.append("\(item.id): its model is drawn as a box: \(error.description)")
            }
        }
        if lift > 0 { place(raisedBy: 0) }

        let width = item.size.width
        let depth = item.size.depth
        let height = pose.boxHeight + lift
        let group = Palette.group(of: item.kind)
        var body = MeshData()
        if item.kind == .wallArt, let image {
            // Wall art's image covers its front, the face toward local +z: its top at the art's top, its left at
            // local −x, as seen from its front (decision 1194). The other faces keep the decor color.
            let front: (_ corners: [Vec3], _ normal: Vec3) -> [Vec2]? = { corners, normal in
                guard normal.z > 0.5 else { return nil }
                return corners.map { corner in
                    let st = SurfaceTexture.coordinate(
                        u: corner.x / width + 0.5, v: corner.y / height, quarterTurns: image.quarterTurns)
                    return Vec2(x: st.s, z: st.t)
                }
            }
            body.addPrism(Prism(box(width: width, depth: depth, centerZ: 0), bottom: 0, top: height), image: front)
            try writer.mesh("\(path)/Body", body, material: group.materialName, imageMaterial: image.material)
            return
        }
        guard item.kind.hasFront else {
            // A rug's image covers its top: its top at the rug's back (local −z), its left at local −x, as seen from
            // its front (decision 824).
            let top: ((_ corners: [Vec3], _ normal: Vec3) -> [Vec2]?)? = image.map { image in
                { corners, normal in
                    guard normal.y > 0.5 else { return nil }
                    return corners.map { corner in
                        let st = SurfaceTexture.coordinate(
                            u: corner.x / width + 0.5, v: 0.5 - corner.z / depth, quarterTurns: image.quarterTurns)
                        return Vec2(x: st.s, z: st.t)
                    }
                }
            }
            body.addPrism(Prism(box(width: width, depth: depth, centerZ: 0), bottom: 0, top: height), image: top)
            try writer.mesh("\(path)/Body", body, material: group.materialName, imageMaterial: image?.material)
            return
        }
        // The front slab, `strip` deep, is the body's color below a band across the top and the darker color in it,
        // so the strip shows from the front and from above without a face lying on another.
        let strip = min(0.05, depth / 4)
        let band = min(0.10, height / 3)
        let front = box(width: width, depth: strip, centerZ: (depth - strip) / 2)
        if let seat = item.seatHeight, seat < height - 0.05 {
            // A seat or bed things stand on is drawn as one, its back or headboard at the rear, so what stands on it
            // shows (decision 1877). The front band is the seat's.
            let back = Stacking.defaultBackDepth(of: item)
            let seatBand = min(band, seat / 3)
            body.addPrism(
                Prism(box(width: width, depth: back, centerZ: (back - depth) / 2), bottom: 0, top: height))
            body.addPrism(
                Prism(
                    box(width: width, depth: depth - strip - back, centerZ: (back - strip) / 2), bottom: 0, top: seat))
            body.addPrism(Prism(front, bottom: 0, top: seat - seatBand))
            try writer.mesh("\(path)/Body", body, material: group.materialName)
            var marker = MeshData()
            marker.addPrism(Prism(front, bottom: seat - seatBand, top: seat))
            try writer.mesh("\(path)/Front", marker, material: group.materialName + "Front")
            return
        }
        body.addPrism(Prism(box(width: width, depth: depth - strip, centerZ: -strip / 2), bottom: 0, top: height))
        body.addPrism(Prism(front, bottom: 0, top: height - band))
        try writer.mesh("\(path)/Body", body, material: group.materialName)
        var marker = MeshData()
        marker.addPrism(Prism(front, bottom: height - band, top: height))
        try writer.mesh("\(path)/Front", marker, material: group.materialName + "Front")
    }

    /// `name` under the item: the model's bounds scaled to `size`, the item's by default, standing `drop` below y = 0
    /// and centered, over `Asset`, which references the model. A note when the model has no `defaultPrim`.
    private static func addModel(
        _ url: URL, of item: PlacedItem, at path: String, named name: String = "Model", size: ItemSize? = nil,
        loweredBy drop: Double = 0, writer: StageWriter, read: ExportedModels
    ) -> Result<String?, PieceModelError> {
        let measured: ExportedModels.Model
        switch read.model(at: url) {
        case .success(let model): measured = model
        case .failure(let error): return .failure(error)
        }
        let target = measured.root
        let usedRoot = measured.usedFirstRoot
        guard let fit = ModelFit.fill(size: size ?? item.size, min: measured.min, max: measured.max) else {
            return .failure(.noMeshes)
        }
        let metersPerUnit = measured.metersPerUnit
        let scale = fit.scale
        let translate = fit.translation
        let model = writer.define("\(path)/\(name)", type: "Xform")
        model.addTransformOperation(type: .translate)
        model.addTransformOperation(type: .scale)
        model.attribute(named: USDToken("xformOp:translate")).setValue(
            USDValue.Vec3d(translate.x, translate.y - drop, translate.z))
        model.attribute(named: USDToken("xformOp:scale")).setValue(
            USDValue.Vec3d(scale.x * metersPerUnit, scale.y * metersPerUnit, scale.z * metersPerUnit))
        if measured.zUp {
            model.addTransformOperation(type: .rotateX)
            model.attribute(named: USDToken("xformOp:rotateX")).setValue(-90.0)
        }
        let asset = writer.define("\(path)/\(name)/Asset", type: "Xform")
        do {
            try asset.references.add(USDPrim.Reference(assetPath: url.path, primPath: target))
        } catch {
            // Take the half-made model out again, so the item is drawn as its box alone.
            _ = writer.stage.removePrim(at: USDLayer.Path("\(path)/\(name)"))
            return .failure(.unreadable(String(describing: error)))
        }
        return .success(
            usedRoot
                ? "\(item.id): its model has no default prim, so its first root prim with a mesh, \(target.description), is used"
                : nil)
    }

    private static func box(width: Double, depth: Double, centerZ: Double) -> OrientedBox {
        OrientedBox(center: Vec2(x: 0, z: centerZ), width: width, depth: depth, yawDegrees: 0)
    }
}

/// The model files one export has read, each once: its bounds and turn, its unit and the prim to reference, or why it
/// cannot be drawn (decision 2039). It lives as long as one stage is being made, so a file changed since is read again.
final class ExportedModels {
    struct Model {
        var min: SIMD3<Double>
        var max: SIMD3<Double>
        var zUp: Bool
        var root: USDLayer.Path
        var usedFirstRoot: Bool
        var metersPerUnit: Double
    }

    private var models: [URL: Result<Model, PieceModelError>] = [:]
    /// How many files have been read, for tests.
    private(set) var readCount = 0

    func model(at url: URL) -> Result<Model, PieceModelError> {
        if let known = models[url] { return known }
        readCount += 1
        let read: Result<Model, PieceModelError>
        do throws(PieceModelError) {
            let measured = try PieceModelCheck.measure(modelAt: url)
            let unit = (try? USDStage.open(url).metersPerUnit).flatMap { $0 > 0 && $0.isFinite ? $0 : nil } ?? 1
            read = .success(
                Model(
                    min: measured.min, max: measured.max, zUp: measured.zUp, root: measured.root,
                    usedFirstRoot: measured.usedFirstRoot, metersPerUnit: unit))
        } catch {
            read = .failure(error)
        }
        models[url] = read
        return read
    }
}

/// A wall's, rug's or wall art's image as the stage draws it: its material's name, its turns and, on a wall, its tile.
private struct SurfaceImageUse {
    var material: String
    var wall: WallImage
    var quarterTurns: Int { wall.quarterTurns }
}

/// The flat materials of one sort of surface, one per distinct look in order of first use: `Wall`, `Wall_2`, ….
private struct LookMaterials {
    let base: String
    private(set) var looks: [Palette.Look] = []

    init(base: String) { self.base = base }

    /// The name of the look's material, added when it is new.
    mutating func name(of look: Palette.Look) -> String {
        if !looks.contains(look) { looks.append(look) }
        return name(at: looks.firstIndex(of: look) ?? 0)
    }

    func name(at index: Int) -> String { index == 0 ? base : "\(base)_\(index + 1)" }
}

/// What makes two image materials the same: the file, the surface's roughness and opacity, and whether the image is
/// stretched (clamped) or tiled (repeated; decision 1185).
private struct ImageMaterialKey: Equatable {
    var file: URL
    var roughness: Double
    var opacity: Double
    var wrap: Wrap

    /// How the texture is sampled past its edges, written as `UsdUVTexture`'s `wrapS` and `wrapT`.
    enum Wrap: String {
        case clamp
        case `repeat`

        /// The `ordinal`th material of this wrap's name: `Image`, `Image_2`, … or `TiledImage`, `TiledImage_2`, ….
        func materialName(_ ordinal: Int) -> String {
            let base = self == .clamp ? "Image" : "TiledImage"
            return ordinal == 1 ? base : "\(base)_\(ordinal)"
        }
    }
}

/// What an export noted: a model drawn as a box and why, a feature's image not drawn, a model referenced through its
/// first root prim with a mesh for want of a `defaultPrim`.
public struct USDExportResult: Sendable, Equatable {
    public var notes: [String]

    public init(notes: [String]) {
        self.notes = notes
    }
}

/// Why an export failed.
public enum USDExportError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The output path does not end in `.usdz`.
    case notUSDZ(String)
    /// `wallOpacity` is not in (0, 1].
    case wallOpacityOutOfRange(Double)
    /// The output's folder is missing or not writable, USDKit could not write the package, or it could not be moved
    /// into place: the output's path and the reason.
    case writeFailed(String, String)

    public var description: String {
        switch self {
        case .notUSDZ(let path): "\(path) does not end in .usdz."
        case .wallOpacityOutOfRange(let value): "The wall opacity \(value) is not greater than 0 and at most 1."
        case .writeFailed(let path, let reason): "Could not write \(path): \(reason)"
        }
    }
}

/// Defines prims, meshes and materials on a stage.
private struct StageWriter {
    let stage: USDStage

    @discardableResult
    func define(_ path: String, type: String, displayName: String? = nil) -> USDPrim {
        let prim = stage.definePrim(at: USDLayer.Path(path), type: USDToken(type))
        if let displayName {
            var object = USDStage.Object(prim)
            object.displayName = displayName
        }
        return prim
    }

    /// A matte `UsdPreviewSurface` material at `/Room/Looks/<name>`.
    func material(_ name: String, color: Palette.Color, roughness: Double = 1, opacity: Double = 1) {
        let path = "/Room/Looks/\(name)"
        let material = define(path, type: "Material")
        let shader = define("\(path)/Surface", type: "Shader")
        shader.makeAttribute(named: USDToken("info:id"), as: .token, custom: false, variability: .uniform)
            .setValue(USDToken("UsdPreviewSurface"))
        shader.makeAttribute(named: USDToken("inputs:diffuseColor"), as: .color3f, custom: false)
            .setValue(USDValue.Vec3f(Float(color.red), Float(color.green), Float(color.blue)))
        shader.makeAttribute(named: USDToken("inputs:roughness"), as: .float, custom: false)
            .setValue(Float(roughness))
        shader.makeAttribute(named: USDToken("inputs:metallic"), as: .float, custom: false).setValue(Float(0))
        shader.makeAttribute(named: USDToken("inputs:opacity"), as: .float, custom: false).setValue(Float(opacity))
        shader.makeAttribute(named: USDToken("outputs:surface"), as: .token, custom: false)
        material.makeAttribute(named: USDToken("outputs:surface"), as: .token, custom: false).connections = [
            USDLayer.Path("\(path)/Surface.outputs:surface")
        ]
    }

    /// A matte material for each of `materials`' looks.
    func materials(_ materials: LookMaterials, opacity: Double = 1) {
        for (index, look) in materials.looks.enumerated() {
            material(
                materials.name(at: index), color: look.color, roughness: look.roughness, opacity: opacity * look.opacity
            )
        }
    }

    /// A material at `/Room/Looks/<name>` whose diffuse color is the image at `file`, placed by the mesh's `st`
    /// coordinates (decision 824): a `UsdUVTexture` in sRGB, reading `st` through a `UsdPrimvarReader_float2`, its
    /// `wrapS` and `wrapT` `clamp` for a stretched image and `repeat` for a tiled one (decision 1185). The texture's
    /// alpha is not read.
    func imageMaterial(_ name: String, file: URL, roughness: Double, opacity: Double, wrap: ImageMaterialKey.Wrap) {
        let path = "/Room/Looks/\(name)"
        let material = define(path, type: "Material")
        let reader = define("\(path)/Coordinates", type: "Shader")
        reader.makeAttribute(named: USDToken("info:id"), as: .token, custom: false, variability: .uniform)
            .setValue(USDToken("UsdPrimvarReader_float2"))
        // A string, as the shader's definition declares it, so the package passes `usdchecker --arkit`.
        reader.makeAttribute(named: USDToken("inputs:varname"), as: .string, custom: false).setValue("st")
        reader.makeAttribute(named: USDToken("outputs:result"), as: .float2, custom: false)
        let texture = define("\(path)/Texture", type: "Shader")
        texture.makeAttribute(named: USDToken("info:id"), as: .token, custom: false, variability: .uniform)
            .setValue(USDToken("UsdUVTexture"))
        texture.makeAttribute(named: USDToken("inputs:file"), as: .asset, custom: false)
            .setValue(USDLayer.AssetPath(file.path))
        texture.makeAttribute(named: USDToken("inputs:sourceColorSpace"), as: .token, custom: false)
            .setValue(USDToken("sRGB"))
        texture.makeAttribute(named: USDToken("inputs:wrapS"), as: .token, custom: false)
            .setValue(USDToken(wrap.rawValue))
        texture.makeAttribute(named: USDToken("inputs:wrapT"), as: .token, custom: false)
            .setValue(USDToken(wrap.rawValue))
        texture.makeAttribute(named: USDToken("inputs:st"), as: .float2, custom: false).connections = [
            USDLayer.Path("\(path)/Coordinates.outputs:result")
        ]
        texture.makeAttribute(named: USDToken("outputs:rgb"), as: .float3, custom: false)
        let shader = define("\(path)/Surface", type: "Shader")
        shader.makeAttribute(named: USDToken("info:id"), as: .token, custom: false, variability: .uniform)
            .setValue(USDToken("UsdPreviewSurface"))
        shader.makeAttribute(named: USDToken("inputs:diffuseColor"), as: .color3f, custom: false).connections = [
            USDLayer.Path("\(path)/Texture.outputs:rgb")
        ]
        shader.makeAttribute(named: USDToken("inputs:roughness"), as: .float, custom: false)
            .setValue(Float(roughness))
        shader.makeAttribute(named: USDToken("inputs:metallic"), as: .float, custom: false).setValue(Float(0))
        shader.makeAttribute(named: USDToken("inputs:opacity"), as: .float, custom: false).setValue(Float(opacity))
        shader.makeAttribute(named: USDToken("outputs:surface"), as: .token, custom: false)
        material.makeAttribute(named: USDToken("outputs:surface"), as: .token, custom: false).connections = [
            USDLayer.Path("\(path)/Surface.outputs:surface")
        ]
    }

    /// A mesh at `path`, bound to the material `/Room/Looks/<material>`. With `imageMaterial` and faces that carry
    /// the image, it also holds `primvars:st` and a `GeomSubset`, `ImageFaces`, of those faces bound to
    /// `/Room/Looks/<imageMaterial>` (decision 824).
    func mesh(
        _ path: String, _ data: MeshData, material: String, displayName: String? = nil, imageMaterial: String? = nil
    ) throws {
        let prim = define(path, type: "Mesh", displayName: displayName)
        let points = USDArray(data.points.map { USDValue.Vec3f(Float($0.x), Float($0.y), Float($0.z)) })
        prim.makeAttribute(named: USDToken("points"), as: .point3f.array, custom: false).setValue(points)
        let normals = prim.makeAttribute(named: USDToken("normals"), as: .normal3f.array, custom: false)
        normals.setValue(USDArray(data.normals.map { USDValue.Vec3f(Float($0.x), Float($0.y), Float($0.z)) }))
        try normals.setMetadata(USDToken("interpolation"), value: USDToken("vertex"))
        prim.makeAttribute(named: USDToken("faceVertexCounts"), as: .int32.array, custom: false)
            .setValue(USDArray(data.faceVertexCounts))
        prim.makeAttribute(named: USDToken("faceVertexIndices"), as: .int32.array, custom: false)
            .setValue(USDArray(data.faceVertexIndices))
        prim.makeAttribute(named: USDToken("subdivisionScheme"), as: .token, custom: false, variability: .uniform)
            .setValue(USDToken("none"))
        let extent = data.extent
        prim.makeAttribute(named: USDToken("extent"), as: .float3.array, custom: false)
            .setValue(
                USDArray([
                    USDValue.Vec3f(Float(extent.min.x), Float(extent.min.y), Float(extent.min.z)),
                    USDValue.Vec3f(Float(extent.max.x), Float(extent.max.y), Float(extent.max.z)),
                ]))
        try prim.applyAPISchema(USDToken("MaterialBindingAPI"))
        prim.makeRelationship(named: USDToken("material:binding"), custom: false).targets = [
            USDLayer.Path("/Room/Looks/\(material)")
        ]
        guard let imageMaterial, !data.imageFaces.isEmpty else { return }
        let st = prim.makeAttribute(named: USDToken("primvars:st"), as: .float2.array, custom: false)
        st.setValue(USDArray(data.textureCoordinates.map { USDValue.Vec2f(Float($0.x), Float($0.z)) }))
        try st.setMetadata(USDToken("interpolation"), value: USDToken("vertex"))
        prim.makeAttribute(
            named: USDToken("subsetFamily:materialBind:familyType"), as: .token, custom: false, variability: .uniform
        ).setValue(USDToken("nonOverlapping"))
        let subset = define("\(path)/ImageFaces", type: "GeomSubset")
        subset.makeAttribute(named: USDToken("elementType"), as: .token, custom: false, variability: .uniform)
            .setValue(USDToken("face"))
        subset.makeAttribute(named: USDToken("familyName"), as: .token, custom: false, variability: .uniform)
            .setValue(USDToken("materialBind"))
        subset.makeAttribute(named: USDToken("indices"), as: .int32.array, custom: false)
            .setValue(USDArray(data.imageFaces))
        try subset.applyAPISchema(USDToken("MaterialBindingAPI"))
        subset.makeRelationship(named: USDToken("material:binding"), custom: false).targets = [
            USDLayer.Path("/Room/Looks/\(imageMaterial)")
        ]
    }
}
