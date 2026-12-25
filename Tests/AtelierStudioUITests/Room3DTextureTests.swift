#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierUSD
    import Foundation
    import SceneKit
    import Testing

    @testable import AtelierStudioUI

    /// The 3D view's textures (decision 854): a generated model's texture, named on its material, reaches SceneKit only
    /// through the model's copy, and a wall's and a rug's images reach it as the export writes them. The scene is read
    /// with `SCNScene(url:)`, as the view reads it; nothing is rendered.
    struct Room3DTextureTests {
        /// The diffuse contents of each material SceneKit reads from `url`, by the material's name.
        private static func diffuseContents(of url: URL) throws -> [(name: String, contents: Any?)] {
            let scene = try USDWork.exclusively { () throws in try SCNScene(url: url, options: nil) }
            var found: [(name: String, contents: Any?)] = []
            scene.rootNode.enumerateHierarchy { node, _ in
                for material in node.geometry?.materials ?? [] {
                    found.append((material.name ?? "", material.diffuse.contents))
                }
            }
            return found
        }

        private static func isTexture(_ contents: Any?) -> Bool {
            guard let contents, !(contents is NSColor) else { return false }
            return CFGetTypeID(contents as CFTypeRef) != CGColor.typeID
        }

        @Test func aGeneratedModelAndAWallAndRugImageDrawTheirTextures() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            // A made-up chair whose texture is named on its material, as a generated model's is (decision 680).
            let texture = folder.appending(path: "texture.png")
            try SyntheticGLB.png(red: 120, green: 80, blue: 60).write(to: texture)
            let chair = folder.appending(path: "chair.usdz")
            try SyntheticPieceModel.write(
                SyntheticPieceModel.chair, texture: texture, textureOnMaterial: true, to: chair)
            // A made-up image, under its digest's name, as the house's `images/` holds it.
            let bytes = SyntheticGLB.png(red: 40, green: 90, blue: 200)
            let image = SurfaceImage(digest: SHA256Digest.hex(of: bytes), fileExtension: .png, quarterTurns: 0)
            let imageFile = folder.appending(path: image.fileName)
            try bytes.write(to: imageFile)

            var room = try fixtureCatalog.room("living-rect")
            room.surfaces = RoomSurfaces(wallFinishes: [
                WallFinish(
                    wallID: "wall-2",
                    finish: SurfaceFinish(
                        kind: .paint, color: LabColor(l: 60, a: 10, b: 10), source: .lab, image: image))
            ])
            var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            let armchair = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
            layout.items[armchair].pieceID = "made-up-chair"
            let rug = try #require(layout.items.firstIndex { $0.id == "rug-1" })
            layout.items[rug].pieceID = "made-up-rug"
            var options = USDExportOptions(
                pieceModels: ["made-up-chair": chair], imageFiles: [image.fileName: imageFile],
                pieceImages: ["made-up-rug": image])

            // As the house's model is, SceneKit draws the chair a plain color.
            let plain = folder.appending(path: "plain.usdz")
            try USDExporter.export(room: room, layout: layout, to: plain, options: options)
            let before = try Self.diffuseContents(of: plain).filter { $0.name.hasPrefix("Color") }
            #expect(!before.isEmpty && !before.contains { Self.isTexture($0.contents) })

            let views = folder.appending(path: "3d", directoryHint: .isDirectory)
            options.pieceModels = Room3DModels.previewCopies(of: options.pieceModels, in: views)
            let copy = try #require(options.pieceModels["made-up-chair"])
            #expect(copy.deletingLastPathComponent().lastPathComponent == Room3DModels.folderName)
            let drawn = folder.appending(path: "drawn.usdz")
            try USDExporter.export(room: room, layout: layout, to: drawn, options: options)
            let after = try Self.diffuseContents(of: drawn)
            let chairs = after.filter { $0.name.hasPrefix("Color") }
            #expect(!chairs.isEmpty && chairs.allSatisfy { Self.isTexture($0.contents) })
            // The wall's and the rug's images.
            // `Image` and `Image_2`: the wall's and the rug's roughness differ.
            let images = after.filter { $0.name.hasPrefix("Image") }
            #expect(images.count == 2 && images.allSatisfy { Self.isTexture($0.contents) })

            // The model unchanged, the copy is reused; a changed model gets a new one.
            func modified(_ url: URL) throws -> Date? {
                try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
            }
            let written = try #require(try modified(copy))
            #expect(Room3DModels.previewCopies(of: ["made-up-chair": chair], in: views)["made-up-chair"] == copy)
            #expect(try modified(copy) == written)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: chair.path)
            #expect(Room3DModels.previewCopies(of: ["made-up-chair": chair], in: views)["made-up-chair"] != copy)
        }

        /// A tiled wall's and floor's materials keep `repeat` as SceneKit loads them (decisions 1182 and 1185), so the
        /// view needs no fix of its own.
        @Test func aTiledWallAndFloorKeepTheirWrapInSceneKit() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let bytes = SyntheticGLB.png(red: 140, green: 100, blue: 60)
            let tile = SurfaceTile(
                width: 0.3, height: 0.6, match: .straight, repeatWidth: 0.3, repeatHeight: 0.6, widthSource: .owner,
                heightSource: .owner,
                original: SurfaceTile.Original(
                    digest: String(repeating: "ab", count: 32), fileExtension: .png, pixelWidth: 40, pixelHeight: 30),
                crop: SurfaceTile.PixelRect(x: 0, y: 0, width: 20, height: 15))
            let wallImage = SurfaceImage(digest: SHA256Digest.hex(of: bytes), fileExtension: .png, tile: tile)
            var floorTile = tile
            floorTile.directionDegrees = 30
            let floorImage = SurfaceImage(digest: wallImage.digest, fileExtension: .png, tile: floorTile)
            let imageFile = folder.appending(path: wallImage.fileName)
            try bytes.write(to: imageFile)
            var room = try fixtureCatalog.room("living-rect")
            room.surfaces = RoomSurfaces(
                floor: SurfaceFinish(kind: .wood, source: .image, image: floorImage),
                walls: SurfaceFinish(kind: .paint, source: .image, image: wallImage))
            let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            let url = folder.appending(path: "tiled.usdz")
            try USDExporter.export(
                room: room, layout: layout, to: url,
                options: USDExportOptions(imageFiles: [wallImage.fileName: imageFile]))
            let scene = try USDWork.exclusively { () throws in try SCNScene(url: url, options: nil) }
            var tiled: [SCNMaterial] = []
            scene.rootNode.enumerateHierarchy { node, _ in
                tiled += (node.geometry?.materials ?? []).filter { $0.name?.hasPrefix("TiledImage") == true }
            }
            // The floor's and the walls' roughness differ, so two materials, each on several meshes.
            #expect(Set(tiled.compactMap(\.name)) == ["TiledImage", "TiledImage_2"])
            for material in tiled {
                #expect(Self.isTexture(material.diffuse.contents), "\(material.name ?? "")")
                #expect(material.diffuse.wrapS == .repeat && material.diffuse.wrapT == .repeat)
            }
        }

        /// Wall art's picture (decision 1194) reaches SceneKit as the export writes it: the panel's image material
        /// carries a texture.
        @Test func wallArtsPictureHasATextureInSceneKit() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let bytes = SyntheticGLB.png(red: 200, green: 60, blue: 40)
            let image = SurfaceImage(digest: SHA256Digest.hex(of: bytes), fileExtension: .png, quarterTurns: 0)
            let imageFile = folder.appending(path: image.fileName)
            try bytes.write(to: imageFile)
            let room = try fixtureCatalog.room("living-rect")
            var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            let size = ItemSize(width: 0.9, depth: 0.04, height: 0.6)
            let wall = try #require(room.walls.first { $0.id == "wall-4" })
            let pose = MountedPlacement.onWall(
                wall, near: (wall.start + wall.end) * 0.5, size: size, kind: .wallArt,
                constants: RuleConstants.standard, in: room)
            var art = PlacedItem(
                id: "wall-art-1", kind: .wallArt, name: "Wall art", size: size, position: pose.position,
                yawDegrees: pose.yawDegrees, elevation: pose.elevation, mount: .wall, locked: false, placedBy: .user,
                zoneID: nil, rationale: nil)
            art.pieceID = "made-up-art"
            layout.items.append(art)
            let url = folder.appending(path: "art.usdz")
            try USDExporter.export(
                room: room, layout: layout, to: url,
                options: USDExportOptions(
                    imageFiles: [image.fileName: imageFile], pieceImages: ["made-up-art": image]))
            let images = try Self.diffuseContents(of: url).filter { $0.name.hasPrefix("Image") }
            #expect(images.count == 1 && images.allSatisfy { Self.isTexture($0.contents) })
        }

        @Test func aModelThatCannotBeCopiedIsReferencedAsItIs() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let missing = folder.appending(path: "missing.usdz")
            #expect(Room3DModels.previewCopies(of: ["piece": missing], in: folder)["piece"] == missing)
        }
    }
#endif
