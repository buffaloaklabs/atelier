import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// A GLB whose texture is WebP, named only through the required `EXT_texture_webp`, as IKEA's are (decision 598).
@Suite(.serialized, .usesUSD)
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

    /// A WebP whose header declares `width` by `height` pixels, with no image data after it: only its size is read.
    static func declaredWebP(width: Int, height: Int) -> Data {
        var payload = Data([0x2F])
        withUnsafeBytes(of: (UInt32(width - 1) | UInt32(height - 1) << 14).littleEndian) {
            payload.append(contentsOf: $0)
        }
        payload.append(Data(count: 7))
        var chunk = Data("VP8L".utf8)
        withUnsafeBytes(of: UInt32(payload.count).littleEndian) { chunk.append(contentsOf: $0) }
        chunk.append(payload)
        var riff = Data("RIFF".utf8)
        withUnsafeBytes(of: UInt32(4 + chunk.count).littleEndian) { riff.append(contentsOf: $0) }
        return riff + Data("WEBP".utf8) + chunk
    }

    /// A GLB of only images and textures: each image's bytes in the binary chunk, or a `uri`.
    static func glb(images: [(Data?, String?, String?)], textures: [[String: Any]]) throws -> Data {
        var binary = Data()
        var views: [[String: Any]] = []
        var entries: [[String: Any]] = []
        for (bytes, mimeType, uri) in images {
            var entry: [String: Any] = [:]
            if let bytes {
                while binary.count % 4 != 0 { binary.append(0) }
                views.append(["buffer": 0, "byteOffset": binary.count, "byteLength": bytes.count])
                binary.append(bytes)
                entry["bufferView"] = views.count - 1
            }
            if let mimeType { entry["mimeType"] = mimeType }
            if let uri { entry["uri"] = uri }
            entries.append(entry)
        }
        let json: [String: Any] = [
            "asset": ["version": "2.0"], "images": entries, "textures": textures, "bufferViews": views,
            "buffers": [["byteLength": binary.count]], "extensionsUsed": [WebPGLB.extensionName],
            "extensionsRequired": [WebPGLB.extensionName],
        ]
        return try GLBFile(json: json, binary: binary).encoded()
    }

    @Test func anOversizedImageIsRefusedBeforeDecoding() throws {
        let data = try Self.glb(
            images: [(Self.declaredWebP(width: 9000, height: 2), "image/webp", nil)],
            textures: [["extensions": [WebPGLB.extensionName: ["source": 0]]]])
        #expect(throws: DracoGLBError.unsupported("image 0, a WebP image 9000 by 2 pixels, over 8192 pixels on a side"))
        {
            _ = try WebPGLB.rewrite(data)
        }
    }

    /// A PNG beside a WebP is left as it is; only the WebP is rewritten.
    @Test func mixedImagesRewriteOnlyTheWebP() throws {
        let png = SyntheticGLB.png(red: 200, green: 10, blue: 10)
        let data = try Self.glb(
            images: [(png, "image/png", nil), (SyntheticGLB.webP, "image/webp", nil)],
            textures: [["source": 0], ["extensions": [WebPGLB.extensionName: ["source": 1]]]])
        let (output, count) = try WebPGLB.rewrite(data)
        #expect(count == 1)
        let file = try GLBFile(output)
        let images = try #require(file.json["images"] as? [[String: Any]])
        #expect(images.map { $0["mimeType"] as? String } == ["image/png", "image/png"])
        #expect(Rewriter.integer(images[0]["bufferView"]) == 0)
        let textures = try #require(file.json["textures"] as? [[String: Any]])
        #expect(textures.map { Rewriter.integer($0["source"]) } == [0, 1])
        #expect(file.json["extensionsRequired"] == nil)
    }

    @Test func aWebPDataURIIsRefused() throws {
        let data = try Self.glb(
            images: [(nil, nil, "data:image/webp;base64," + SyntheticGLB.webP.base64EncodedString())],
            textures: [["extensions": [WebPGLB.extensionName: ["source": 0]]]])
        #expect(throws: DracoGLBError.unsupported("a WebP image outside the GLB's binary chunk")) {
            _ = try WebPGLB.rewrite(data)
        }
    }

    @Test func aWebPSourceOutOfRangeIsRefused() throws {
        let data = try Self.glb(
            images: [(SyntheticGLB.webP, "image/webp", nil)],
            textures: [["extensions": [WebPGLB.extensionName: ["source": 3]]]])
        #expect(throws: DracoGLBError.malformed("texture 0's WebP source names no image")) {
            _ = try WebPGLB.rewrite(data)
        }
    }
}
