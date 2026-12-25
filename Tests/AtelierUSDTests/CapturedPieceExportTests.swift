import AtelierCore
import Foundation
import ImageIO
import Testing
import USDKit
import UniformTypeIdentifiers

@testable import AtelierUSD

/// A captured piece in a room's export, two levels of packages deep: the room's package holds the normalized model's,
/// which holds the textured source's (decision 423). Everything outside the export is deleted first, so the room's
/// file has to carry it all.
@Suite(.usesUSD)
final class CapturedPieceExportTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A made-up 2 by 2 pixel PNG.
    private func writeImage(to url: URL) throws {
        let pixels: [UInt8] = [200, 40, 40, 255, 40, 200, 40, 255, 40, 40, 200, 255, 220, 220, 220, 255]
        let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
        let image = try #require(
            CGImage(
                width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// Every `UsdUVTexture`'s file under `root` in the composed stage, as resolved.
    private func textureFiles(in stage: USDStage, under root: USDLayer.Path) -> [USDLayer.AssetPath] {
        var files: [USDLayer.AssetPath] = []
        var prims = [stage.prim(at: root)]
        while let prim = prims.popLast() {
            prims += prim.children
            guard let id: USDToken = prim.attribute(named: USDToken("info:id")).value(), id == USDToken("UsdUVTexture"),
                let file: USDLayer.AssetPath = prim.attribute(named: USDToken("inputs:file")).value()
            else { continue }
            files.append(file)
        }
        return files
    }

    @Test func aNormalizedTexturedModelTravelsTwoPackagesDeep() throws {
        // The capture: a textured chair, turned and off center, beside its image.
        let source = directory.appending(path: "capture", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let image = source.appending(path: "texture.png")
        try writeImage(to: image)
        let captured = source.appending(path: "chair.usdz")
        try SyntheticPieceModel.write(
            SyntheticPieceModel.chair, turnedBy: 90, movedBy: SIMD3(0.35, 0.04, -0.2), texture: image, to: captured)
        #expect(PieceModelCheck.outsideReferences(of: captured).isEmpty)

        // Normalized in a work folder, copied into the house's models, then the capture and the work folder deleted.
        let work = directory.appending(path: "work", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let normalized = work.appending(path: "piece.usdz")
        _ = try PieceModelNormalizer.write(modelAt: captured, turnedBy: 270, to: normalized)
        let models = directory.appending(path: "house/pieces/models", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        let model = models.appending(path: "made-up-chair.usdz")
        try FileManager.default.copyItem(at: normalized, to: model)
        try FileManager.default.removeItem(at: source)
        try FileManager.default.removeItem(at: work)
        let measured = try PieceModelCheck.measurement(modelAt: model).bounds
        #expect(abs(measured.width - 0.6) < 0.002 && abs(measured.depth - 0.65) < 0.002)
        #expect(abs(measured.height - 0.8) < 0.002)

        // The room, with the armchair drawn as the model; then the house's model deleted too.
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[index].pieceID = "made-up-chair"
        layout.items[index].size = ItemSize(width: 0.6, depth: 0.65, height: 0.8)
        let exported = directory.appending(path: "room.usdz")
        let result = try USDExporter.export(
            room: room, layout: layout, to: exported,
            options: USDExportOptions(pieceModels: ["made-up-chair": model]))
        #expect(result.notes.isEmpty, "\(result.notes)")
        try FileManager.default.removeItem(at: directory.appending(path: "house"))

        #expect(PieceModelCheck.outsideReferences(of: exported).isEmpty)
        let item = USDLayer.Path("/Room/Items/armchair_1")
        let stage = try USDStage.open(exported)
        #expect(stage.prim(at: item.appending(child: USDToken("Model"))).isValid)
        // The model's faces fill the item's box.
        let bounds = try StageGeometry(url: exported).bounds(under: item)
        let chair = try #require(layout.item("armchair-1"))
        var expected = Bounds3()
        for corner in chair.footprint.corners {
            expected.add(Point3(x: corner.x, y: 0, z: corner.z))
            expected.add(Point3(x: corner.x, y: chair.size.height, z: corner.z))
        }
        #expect(bounds.matches(expected, within: 0.01))
        // Every texture resolves inside the room's package, through the normalized model's and the capture's.
        let files = textureFiles(in: stage, under: item)
        #expect(files.count == SyntheticPieceModel.chair.count)
        for file in files {
            let resolved = try #require(file.resolvedPath, "\(file.authoredPath) does not resolve")
            #expect(resolved.hasPrefix(exported.path + "["), "\(resolved)")
            // Three packages deep: the room's, the normalized model's and the capture's.
            #expect(resolved.hasSuffix(".png]]]"), "\(resolved)")
        }
    }
}
