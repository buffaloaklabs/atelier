import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Downloading a page's swatch candidates through the stand-in transport, decoding them with the stand-in coder and
/// ranking them by their repeat finding (decision 1189). No test reaches the network.
struct SurfaceTileReaderTests {
    private let coder = StandInSwatchImageCoder()
    private let folder = FileManager.default.temporaryDirectory.appending(path: "surface-tile-reader-\(UUID())")

    private static let lattice = MadeUpSwatches.lattice(cell: (width: 40, height: 50), shear: 1, across: 6, down: 5)
    private static let flat = SwatchImage(
        width: 120, height: 120, rgba: [UInt8](repeating: 200, count: 120 * 120 * 4))

    /// A page whose product record names `names` in order, each at `https://images.example.com/<name>.png`.
    private func page(_ names: [String]) -> ProductPage {
        let images = names.map { "\"https://images.example.com/\($0).png\"" }.joined(separator: ", ")
        return ProductPage(
            finalURL: "https://www.example.com/made-up-wallpaper",
            jsonLD: [#"{"@type": "Product", "name": "Made-Up Wallpaper", "image": [\#(images)]}"#])
    }

    private func url(_ name: String) -> String { "https://images.example.com/\(name).png" }

    private func reader(_ transport: StandInTransport) -> SurfaceTileReader {
        SurfaceTileReader(transport: transport, coder: coder, workFolder: folder)
    }

    private func bytes(_ image: SwatchImage) throws -> Data { try #require(coder.png(image)) }

    @Test func theStandInCoderRoundTrips() throws {
        let image = MadeUpSwatches.lattice(cell: (width: 4, height: 3), shear: 1, across: 2, down: 2)
        #expect(coder.decode(try bytes(image)) == image)
        #expect(coder.decode(Data("<html></html>".utf8)) == nil)
        #expect(coder.decode(Data()) == nil)
    }

    /// The pixel cap is checked from the header: a coder with a lower cap refuses an image it would otherwise read.
    @Test func theStandInCoderRefusesTooManyPixels() throws {
        let image = MadeUpSwatches.lattice(cell: (width: 10, height: 10), shear: 1, across: 2, down: 2)
        #expect(StandInSwatchImageCoder(maximumPixels: 400).decode(try bytes(image)) == image)
        #expect(StandInSwatchImageCoder(maximumPixels: 399).decode(try bytes(image)) == nil)
    }

    /// The reader's coder refuses a swatch over its pixel cap: a good 120 × 120 swatch is skipped under a cap one
    /// pixel short of it, and kept at its size. The default cap is below 10,000 × 10,000.
    @Test func anImageOverThePixelCapIsSkipped() async throws {
        #expect(10_000 * 10_000 > SurfaceTileReader.maximumDecodedPixels)
        let transport = StandInTransport([url("good"): .body(try bytes(Self.flat))])
        let pixels = Self.flat.width * Self.flat.height
        let capped = SurfaceTileReader(
            transport: transport, coder: StandInSwatchImageCoder(maximumPixels: pixels - 1), workFolder: folder)
        #expect(await capped.candidates(for: page(["good"]), reading: SurfacePageReading(product: .wallpaper)).isEmpty)
        let fitting = SurfaceTileReader(
            transport: transport, coder: StandInSwatchImageCoder(maximumPixels: pixels), workFolder: folder)
        let found = await fitting.candidates(for: page(["good"]), reading: SurfacePageReading(product: .wallpaper))
        #expect(found.map(\.url?.lastPathComponent) == ["good.png"])
    }

    @Test func theBestScoringCandidateComesFirst() async throws {
        let transport = StandInTransport([
            url("flat"): .body(try bytes(Self.flat)), url("lattice"): .body(try bytes(Self.lattice)),
        ])
        let found = await reader(transport).candidates(
            for: page(["flat", "lattice"]), reading: SurfacePageReading(product: .wallpaper))
        #expect(found.map(\.url?.lastPathComponent) == ["lattice.png", "flat.png"])
        guard case .lattice = found[0].finding else {
            Issue.record("expected a lattice, found \(found[0].finding)")
            return
        }
        #expect(found[0].finding.score > 0)
        #expect(found[1].finding.score == 0)
    }

    @Test func tiesKeepPageOrder() async throws {
        let lattice = try bytes(Self.lattice)
        let flat = try bytes(Self.flat)
        let transport = StandInTransport([
            url("flat-b"): .body(flat), url("lattice-b"): .body(lattice), url("flat-a"): .body(flat),
            url("lattice-a"): .body(lattice),
        ])
        let found = await reader(transport).candidates(
            for: page(["flat-b", "lattice-b", "flat-a", "lattice-a"]), reading: SurfacePageReading(product: .tile))
        #expect(found.map(\.url?.lastPathComponent) == ["lattice-b.png", "lattice-a.png", "flat-b.png", "flat-a.png"])
    }

    /// Review Focus 5: an HTML page served as an image, a body over the cap, an empty file and a 1 × 1 pixel are each
    /// skipped, and the good swatch is still ranked.
    @Test func unusableCandidatesAreSkipped() async throws {
        let transport = StandInTransport([
            url("html"): .body(
                Data("<!DOCTYPE html><html><body>Not found</body></html>".utf8),
                headers: ["Content-Type": "image/jpeg"]),
            url("huge"): .declaring(length: SurfaceTileReader.maximumImageBytes + 1),
            url("empty"): .body(Data()),
            url("pixel"): .body(try bytes(SwatchImage(width: 1, height: 1, rgba: [10, 20, 30, 255]))),
            url("good"): .body(try bytes(Self.lattice)),
        ])
        let found = await reader(transport).candidates(
            for: page(["html", "huge", "empty", "pixel", "good"]), reading: SurfacePageReading(product: .wallpaper))
        #expect(found.map(\.url?.lastPathComponent) == ["good.png"])
        // Only the kept candidate's bytes stay, on disk.
        let file = try #require(found.first?.file)
        #expect(coder.decode(try Data(contentsOf: file)) == Self.lattice)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [file.lastPathComponent])
    }

    @Test func noCandidateDownloadedGivesNone() async throws {
        let transport = StandInTransport([
            url("a"): .failure(.status(403)), url("b"): .failure(.unreachable("made up")),
        ])
        let found = await reader(transport).candidates(
            for: page(["a", "b"]), reading: SurfacePageReading(product: .wallpaper))
        #expect(found.isEmpty)
        #expect(TileText.noSwatch == "No swatch image downloaded. Drop the swatch file here.")
    }

    @Test func nothingIsRequestedButTheCandidates() async throws {
        let transport = StandInTransport([url("a"): .body(try bytes(Self.flat))])
        let page = page(["a", "b", "c"])
        _ = await reader(transport).candidates(for: page, reading: SurfacePageReading(product: .wallpaper))
        #expect(transport.requests.map(\.url) == SwatchCandidates.collect(page))
        #expect(transport.requests.count == 3)
    }

    @Test func aPlankReadingCountsPlanks() throws {
        let image = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: false, seamStrength: 0.6,
            streakStrength: 0.3)
        let candidate = try #require(
            reader(StandInTransport()).analyze(
                try bytes(image), url: nil, reading: SurfacePageReading(product: .plank, plankFaceWidth: 0.127)))
        guard case .planks(let finding) = candidate.finding else {
            Issue.record("expected planks, found \(candidate.finding)")
            return
        }
        #expect(finding.count == 6)
    }
}
