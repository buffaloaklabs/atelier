import AtelierCore
import AtelierVisionKit
import Foundation
import ImageIO
import RealityKit
import UIKit

/// The scene's paint as entities in the room's frame (decision 847): each painted wall's faces on its panel, a paint
/// depth in front of the real wall, and each rug's image on the floor, all under one root the system hides behind the
/// real furniture in front of it.
@MainActor
enum PaintEntities {
    /// One entity per painted wall with a panel, and one per painted rug at its piece's pose, under one root carrying
    /// `EnvironmentBlendingComponent(preferredBlendingMode: .occluded(by: .surroundings))`.
    static func make(
        _ paint: ScenePaint, panels: [WallPanel], room: Room, pieces: [PlacedPiece], textures: TextureStore
    ) async -> Entity {
        let root = Entity()
        root.components.set(EnvironmentBlendingComponent(preferredBlendingMode: .occluded(by: .surroundings)))
        let files = paint.walls.compactMap(\.imageFile) + paint.rugs.map(\.imageFile)
        textures.prepare(files)
        let byWall = Dictionary(panels.map { ($0.wallID, $0) }, uniquingKeysWith: { first, _ in first })
        for wall in paint.walls {
            guard let panel = byWall[wall.wallID],
                let entity = await walls(wall, panel: panel, room: room, textures: textures)
            else { continue }
            root.addChild(entity)
        }
        let byItem = Dictionary(pieces.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
        for rug in paint.rugs {
            guard let piece = byItem[rug.itemID], let entity = await self.rug(rug, piece: piece, textures: textures)
            else { continue }
            root.addChild(entity)
        }
        return root
    }

    /// A painted wall's faces around its openings, on its panel, facing into the room.
    static func walls(_ wall: PaintedWall, panel: WallPanel, room: Room, textures: TextureStore) async -> Entity? {
        guard let planWall = room.wall(wall.wallID) else { return nil }
        let faces = WallFaces.rectangles(
            of: planWall, in: room, height: room.ceilingHeight, margin: ScenePaint.openingMargin, extent: panel.along)
        guard !faces.isEmpty else { return nil }
        let turns = wall.image?.quarterTurns ?? 0
        let normal = SIMD3<Float>(Float(panel.inward.x), 0, Float(panel.inward.z))
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var coordinates: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        for face in faces {
            let corners = [
                (face.along.lowerBound, face.height.lowerBound), (face.along.upperBound, face.height.lowerBound),
                (face.along.upperBound, face.height.upperBound), (face.along.lowerBound, face.height.upperBound),
            ]
            let first = UInt32(positions.count)
            for (along, height) in corners {
                let point = panel.origin + panel.direction * along
                positions.append(SIMD3<Float>(Float(point.x), Float(height), Float(point.z)))
                normals.append(normal)
                let st = WallFaces.st(
                    along: along, height: height, length: planWall.length, wallHeight: room.ceilingHeight,
                    quarterTurns: turns)
                coordinates.append(SIMD2<Float>(Float(st.s), Float(st.t)))
            }
            // Wound so the front faces into the room, along the panel's inward normal.
            indices += [first, first + 2, first + 1, first, first + 3, first + 2]
        }
        var descriptor = MeshDescriptor(name: "paint-\(wall.wallID)")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(coordinates)
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? await MeshResource(from: [descriptor]) else { return nil }
        let material = await material(
            color: wall.color, roughness: wall.roughness, imageFile: wall.imageFile, textures: textures)
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.name = "paint-\(wall.wallID)"
        return entity
    }

    /// A rug's image on a quad `ScenePaint.rugLift` above the floor at its item's pose: the image's top at the rug's
    /// back (local −z), its left at local −x, turned by its quarter turns.
    static func rug(_ rug: PaintedRug, piece: PlacedPiece, textures: TextureStore) async -> Entity? {
        let width = piece.size.width
        let depth = piece.size.depth
        let lift = Float(ScenePaint.rugLift)
        // Front left, front right, back right, back left, with (u, v) as the image reads from above.
        let corners: [(x: Double, z: Double, u: Double, v: Double)] = [
            (-width / 2, depth / 2, 0, 0), (width / 2, depth / 2, 1, 0), (width / 2, -depth / 2, 1, 1),
            (-width / 2, -depth / 2, 0, 1),
        ]
        var descriptor = MeshDescriptor(name: "rug-\(rug.itemID)")
        descriptor.positions = MeshBuffers.Positions(corners.map { SIMD3<Float>(Float($0.x), lift, Float($0.z)) })
        descriptor.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: 4))
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(
            corners.map {
                let st = WallFaces.coordinate(u: $0.u, v: $0.v, quarterTurns: rug.image.quarterTurns)
                return SIMD2<Float>(Float(st.s), Float(st.t))
            })
        descriptor.primitives = .triangles([0, 1, 2, 0, 2, 3])
        guard let mesh = try? await MeshResource(from: [descriptor]) else { return nil }
        let material = await material(
            color: nil, roughness: SurfaceKind.carpet.roughness, imageFile: rug.imageFile, textures: textures)
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.name = "rug-\(rug.itemID)"
        entity.position = SIMD3<Float>(Float(piece.pose.translation.x), 0, Float(piece.pose.translation.z))
        entity.orientation = simd_quatf(angle: Float(piece.pose.yawDegrees * .pi / 180), axis: [0, 1, 0])
        return entity
    }

    /// A lit, matte material: the finish's color as the tint, or white under the image; metallic 0.
    private static func material(color: LabColor?, roughness: Double, imageFile: URL?, textures: TextureStore) async
        -> PhysicallyBasedMaterial
    {
        var material = PhysicallyBasedMaterial()
        var texture: TextureResource?
        if let imageFile { texture = await textures.texture(for: imageFile) }
        if let texture {
            material.baseColor = .init(tint: .white, texture: .init(texture))
        } else {
            let srgb = (color ?? SurfaceKind.paint.defaultColor).srgb
            material.baseColor = .init(
                tint: UIColor(red: CGFloat(srgb.red), green: CGFloat(srgb.green), blue: CGFloat(srgb.blue), alpha: 1))
        }
        material.roughness = .init(floatLiteral: Float(roughness))
        material.metallic = .init(floatLiteral: 0)
        return material
    }
}

/// The paint's textures, kept by file for the life of the view so an edit does not load them again, each decoded at
/// most `ScenePaint.maximumTextureSide` on its long side when the scene's images would pass the budget together.
@MainActor
final class TextureStore {
    private var textures: [URL: TextureResource] = [:]
    private var side: Int?

    /// Reads the images' sizes and sets the side every texture is loaded at; textures loaded at another side are
    /// loaded again.
    func prepare(_ files: [URL]) {
        let sizes = files.compactMap(Self.pixelSize(of:))
        let wanted = ScenePaint.maximumTextureSide(pixelSizes: sizes)
        if wanted != side {
            side = wanted
            textures = [:]
        }
        let kept = Set(files)
        textures = textures.filter { kept.contains($0.key) }
    }

    func texture(for file: URL) async -> TextureResource? {
        if let texture = textures[file] { return texture }
        guard let image = Self.image(at: file, side: side),
            let texture = try? await TextureResource(image: image, options: .init(semantic: .color))
        else { return nil }
        textures[file] = texture
        return texture
    }

    private static func pixelSize(of file: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (width, height)
    }

    /// The image decoded, reduced to `side` on its long side when given.
    private static func image(at file: URL, side: Int?) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        guard let side else { return CGImageSourceCreateImageAtIndex(source, 0, nil) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
