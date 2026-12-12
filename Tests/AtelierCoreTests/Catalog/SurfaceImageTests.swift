import Foundation
import Testing

@testable import AtelierCore

/// An image stretched over a wall or a rug's top, named by its digest (decision 820).
struct SurfaceImageTests {
    static let digest = String(repeating: "0123456789abcdef", count: 4)

    @Test func surfaceImageRoundTrips() throws {
        let image = SurfaceImage(digest: Self.digest, fileExtension: .png)
        let data = try ContractCoding.encoder.encode(image)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"quarterTurns\" : 0"))
        #expect(try ContractCoding.decoder.decode(SurfaceImage.self, from: data) == image)
        let turned = SurfaceImage(digest: Self.digest, fileExtension: .jpg, quarterTurns: 3)
        #expect(
            try ContractCoding.decoder.decode(SurfaceImage.self, from: ContractCoding.encoder.encode(turned)) == turned)
    }

    @Test func surfaceImageValidation() {
        func paths(_ image: SurfaceImage) -> [String] {
            var issues = IssueList()
            image.check(at: "", into: &issues)
            return issues.items.map(\.path)
        }
        #expect(paths(SurfaceImage(digest: Self.digest, fileExtension: .png)).isEmpty)
        #expect(paths(SurfaceImage(digest: String(Self.digest.dropLast()), fileExtension: .png)) == ["/digest"])
        #expect(paths(SurfaceImage(digest: Self.digest.uppercased(), fileExtension: .png)) == ["/digest"])
        #expect(paths(SurfaceImage(digest: Self.digest, fileExtension: .png, quarterTurns: 4)) == ["/quarterTurns"])
        #expect(paths(SurfaceImage(digest: Self.digest, fileExtension: .png, quarterTurns: -1)) == ["/quarterTurns"])
    }

    @Test func turnedWrapsAfterThree() {
        var image = SurfaceImage(digest: Self.digest, fileExtension: .png)
        var turns: [Int] = []
        for _ in 0..<5 {
            image = image.turned()
            turns.append(image.quarterTurns)
        }
        #expect(turns == [1, 2, 3, 0, 1])
    }

    @Test func fileNameJoinsDigestAndExtension() {
        #expect(SurfaceImage(digest: Self.digest, fileExtension: .jpg).fileName == "\(Self.digest).jpg")
        #expect(SurfaceImage(digest: Self.digest, fileExtension: .png).fileName == "\(Self.digest).png")
    }

    @Test func anImageSourceNeedsAnImage() {
        var issues = IssueList()
        SurfaceFinish(kind: .paint, source: .image).check(at: "", into: &issues)
        #expect(issues.items.map(\.path) == ["/source"])
        var none = IssueList()
        SurfaceFinish(
            kind: .paint, source: .image, image: SurfaceImage(digest: Self.digest, fileExtension: .png)
        ).check(at: "", into: &none)
        #expect(none.isEmpty)
    }

    @Test func anImageSourceRoundTrips() throws {
        let data = try ContractCoding.encoder.encode(FinishSource.image)
        #expect(String(decoding: data, as: UTF8.self).contains("\"image\""))
        #expect(try ContractCoding.decoder.decode(FinishSource.self, from: data) == .image)
    }
}
