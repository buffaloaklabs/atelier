import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// A GLB whose texture is WebP, named only through the required `EXT_texture_webp`, as IKEA's are (decision 598).
@Suite(.serialized)
struct WebPGLBTests {
    private func webPChair(in folder: URL) throws -> URL {
        let glb = folder.appending(path: "chair.glb")
        try SyntheticGLB.write(SyntheticPieceModel.chair, webPTexture: SyntheticGLB.webP, to: glb)
        return glb
    }

    @Test func rewritesTheImagesAsPNGAndDropsTheExtension() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let glb = try webPChair(in: folder)
        #expect(WebPGLB.declaresWebP(glb))
        let plain = folder.appending(path: "plain.glb")
        #expect(try WebPGLB.rewrite(glb, to: plain) == 1)
        #expect(!WebPGLB.declaresWebP(plain))
        let file = try GLBFile(Data(contentsOf: plain))
        let images = try #require(file.json["images"] as? [[String: Any]])
        #expect(images.first?["mimeType"] as? String == "image/png")
        let textures = try #require(file.json["textures"] as? [[String: Any]])
        #expect(Rewriter.integer(textures.first?["source"]) == 0)
        #expect(textures.first?["extensions"] == nil)
        let view = try #require(Rewriter.integer(images.first?["bufferView"]))
        let views = try #require(file.json["bufferViews"] as? [[String: Any]])
        let offset = try #require(Rewriter.integer(views[view]["byteOffset"]))
        #expect(file.binary.subdata(in: offset..<(offset + 4)) == Data([0x89, 0x50, 0x4E, 0x47]))
    }

    #if os(macOS)
        /// Apple's tools convert the rewritten GLB, its texture carried as a PNG.
        @Test func theRewrittenModelConverts() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let plain = folder.appending(path: "plain.glb")
            try WebPGLB.rewrite(try webPChair(in: folder), to: plain)
            let usdz = folder.appending(path: "chair.usdz")
            try ModelConverter.convert(plain, to: usdz)
            let measured = try PieceModelCheck.measurement(modelAt: usdz).bounds
            #expect(abs(measured.width - 0.60) < 0.001)
            #expect(abs(measured.height - 0.80) < 0.001)
            let text = try String(decoding: Data(contentsOf: usdz), as: UTF8.self)
            #expect(text.contains(".png"))
        }
    #endif
}
