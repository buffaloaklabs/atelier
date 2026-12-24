import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// What the image tests share (decisions 824 and 1185): a made-up stored image and tile, and a stage read back.

/// A made-up 4 × 2 PNG, written under its digest's name in `<directory>/images/`, as the house's `images/` holds it.
func storedSurfaceImage(
    in directory: URL, quarterTurns: Int = 0, seed: UInt8 = 40, tile: SurfaceTile? = nil
) throws -> (SurfaceImage, URL) {
    let rgba = (0..<8).flatMap { index -> [UInt8] in [seed &+ UInt8(index * 20), 90, 200, 255] }
    let drawn = directory.appending(path: "drawn-\(UUID().uuidString).png")
    #expect(FinishImage.writePNG(rgba, width: 4, height: 2, to: drawn))
    let bytes = try Data(contentsOf: drawn)
    let image = SurfaceImage(
        digest: SHA256Digest.hex(of: bytes), fileExtension: .png, quarterTurns: quarterTurns, tile: tile)
    let folder = directory.appending(path: "images")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: image.fileName)
    try? FileManager.default.removeItem(at: url)
    try FileManager.default.moveItem(at: drawn, to: url)
    return (image, url)
}

/// A made-up straight tile `width` × `height` meters, cut from a made-up original.
func madeUpTile(width: Double, height: Double, directionDegrees: Double? = nil) -> SurfaceTile {
    SurfaceTile(
        width: width, height: height, match: .straight, repeatWidth: width, repeatHeight: height,
        widthSource: .owner, heightSource: .owner,
        original: SurfaceTile.Original(
            digest: String(repeating: "ab", count: 32), fileExtension: .png, pixelWidth: 400, pixelHeight: 300),
        crop: SurfaceTile.PixelRect(x: 0, y: 0, width: 200, height: 150), directionDegrees: directionDegrees)
}

/// The material a prim is bound to, as a path.
func binding(_ stage: USDStage, _ path: String) -> String? {
    let prim = stage.prim(at: USDLayer.Path(path))
    // USDKit traps when a prim that is not there is read, which would end every other test's run.
    guard prim.isValid else { return nil }
    return prim.relationship(named: USDToken("material:binding")).targets.first.map { "\($0)" }
}

/// A mesh's faces in its own frame: corners, their texture coordinates and the first corner's normal, by face.
struct MeshFaces {
    var points: [[SIMD3<Double>]]
    var coordinates: [[SIMD2<Double>]]
    var normals: [SIMD3<Double>]
}

func faces(_ stage: USDStage, _ path: String) throws -> MeshFaces {
    let prim = stage.prim(at: USDLayer.Path(path))
    try #require(prim.isValid, "there is no prim at \(path)")
    let points: USDArray<USDValue.Vec3f> = try #require(prim.attribute(named: USDToken("points")).value())
    let normals: USDArray<USDValue.Vec3f> = try #require(prim.attribute(named: USDToken("normals")).value())
    let counts: USDArray<Int32> = try #require(prim.attribute(named: USDToken("faceVertexCounts")).value())
    let indices: USDArray<Int32> = try #require(prim.attribute(named: USDToken("faceVertexIndices")).value())
    let st: USDArray<USDValue.Vec2f>? = prim.attribute(named: USDToken("primvars:st")).value()
    var result = MeshFaces(points: [], coordinates: [], normals: [])
    var cursor = 0
    for count in counts {
        let corners = (0..<Int(count)).map { Int(indices[cursor + $0]) }
        cursor += Int(count)
        result.points.append(
            corners.map { SIMD3(Double(points[$0].x), Double(points[$0].y), Double(points[$0].z)) })
        result.coordinates.append(
            corners.map { index in st.map { SIMD2(Double($0[index].x), Double($0[index].y)) } ?? .zero })
        let normal = normals[corners[0]]
        result.normals.append(SIMD3(Double(normal.x), Double(normal.y), Double(normal.z)))
    }
    return result
}

/// The face indices of the `GeomSubset` at `path`, or `nil` when there is none.
func subsetIndices(_ stage: USDStage, _ path: String) -> [Int]? {
    let subset = stage.prim(at: USDLayer.Path(path))
    guard subset.isValid else { return nil }
    let indices: USDArray<Int32>? = subset.attribute(named: USDToken("indices")).value()
    return indices.map { $0.map(Int.init) }
}

/// The stage flattened to text, without the line naming its root layer, which differs per file.
func flattenedText(_ stage: USDStage, in directory: URL) throws -> String {
    let flat = directory.appending(path: "flat-\(UUID().uuidString).usda")
    try stage.exportFlattened(to: flat)
    return try String(contentsOf: flat, encoding: .utf8)
        .split(separator: "\n", omittingEmptySubsequences: false)
        .filter { !$0.contains("Generated from Composed Stage of root layer") }
        .joined(separator: "\n")
}

/// After an intended change to the exported geometry, `ATELIER_UPDATE_GOLDENS=1` writes the saved export `name` again
/// from this text; the bundled copy is compared on the next build.
func updateSavedExport(_ name: String, to text: String) throws {
    guard ProcessInfo.processInfo.environment["ATELIER_UPDATE_GOLDENS"] == "1" else { return }
    let file = fixturesRoot.deletingLastPathComponent().appending(path: "Tests/AtelierUSDTests/Resources/\(name).usda")
    try Data(text.utf8).write(to: file)
}
