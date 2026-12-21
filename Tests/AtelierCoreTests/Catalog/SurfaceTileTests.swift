import Foundation
import Testing

@testable import AtelierCore

/// A surface image's tile: the real size of one repeat, its match, where it came from (decision 1183).
struct SurfaceTileTests {
    private func paths(_ tile: SurfaceTile) -> [String] {
        var issues = IssueList()
        tile.check(at: "/tile", into: &issues)
        return issues.items.map(\.path)
    }

    @Test func theSampleTileIsValid() {
        #expect(paths(Samples.tile).isEmpty)
    }

    @Test func aTileRoundTripsThroughContractCoding() throws {
        #expect(Samples.tiledImage.tile?.match == .offset(denominator: 3))
        let data = try ContractCoding.encoder.encode(Samples.tiledImage)
        #expect(try ContractCoding.decoder.decode(SurfaceImage.self, from: data) == Samples.tiledImage)
        let compact = String(decoding: data, as: UTF8.self).filter { !$0.isWhitespace }
        #expect(compact.contains(#""match":{"denominator":3,"type":"offset"}"#))
        for match in [SurfaceTile.Match.straight, .halfDrop, .offset(denominator: 2)] {
            let encoded = try ContractCoding.encoder.encode(match)
            #expect(try ContractCoding.decoder.decode(SurfaceTile.Match.self, from: encoded) == match)
        }
        #expect(
            String(decoding: try ContractCoding.encoder.encode(SurfaceTile.Match.halfDrop), as: UTF8.self)
                .filter { !$0.isWhitespace } == #"{"type":"halfDrop"}"#)
    }

    @Test func anImageWithoutATileEncodesAsBefore() throws {
        let image = SurfaceImage(digest: String(repeating: "ab", count: 32), fileExtension: .png, quarterTurns: 1)
        #expect(image.tile == nil && image == Samples.wallImage)
        let text = String(decoding: try ContractCoding.encoder.encode(image), as: UTF8.self)
        #expect(
            text == """
                {
                  "digest" : "\(String(repeating: "ab", count: 32))",
                  "fileExtension" : "png",
                  "quarterTurns" : 1
                }
                """)
        #expect(try ContractCoding.decoder.decode(SurfaceImage.self, from: Data(text.utf8)) == image)
    }

    @Test(arguments: [0.009, 10.01, Double.nan, Double.infinity], ["width", "height", "repeatWidth", "repeatHeight"])
    func sizesOutsideTheBoundsAreRefused(value: Double, field: String) {
        var tile = Samples.tile
        switch field {
        case "width": tile.width = value
        case "height": tile.height = value
        case "repeatWidth": tile.repeatWidth = value
        default: tile.repeatHeight = value
        }
        #expect(paths(tile) == ["/tile/\(field)"])
    }

    @Test(arguments: [1, 5])
    func anOffsetDenominatorOutsideTwoToFourIsRefused(denominator: Int) {
        var tile = Samples.tile
        tile.match = .offset(denominator: denominator)
        #expect(paths(tile) == ["/tile/match/denominator"])
    }

    @Test func theUnitSizeFollowsTheMatch() {
        func tile(_ match: SurfaceTile.Match, _ width: Double, _ height: Double) -> SurfaceTile {
            var tile = Samples.tile
            tile.match = match
            tile.repeatWidth = 0.5
            tile.repeatHeight = 0.4
            tile.width = width
            tile.height = height
            return tile
        }
        #expect(paths(tile(.straight, 0.5, 0.4)).isEmpty)
        #expect(paths(tile(.straight, 0.5 * (1 + 5e-7), 0.4)).isEmpty)
        #expect(paths(tile(.straight, 0.5 * (1 + 2e-6), 0.4)) == ["/tile/width"])
        #expect(paths(tile(.straight, 0.5, 0.8)) == ["/tile/height"])
        #expect(paths(tile(.halfDrop, 1.0, 0.4)).isEmpty)
        #expect(paths(tile(.halfDrop, 0.5, 0.4)) == ["/tile/width"])
        #expect(paths(tile(.halfDrop, 1.0, 0.8)) == ["/tile/height"])
        #expect(paths(tile(.offset(denominator: 2), 0.5, 0.8)).isEmpty)
        #expect(paths(tile(.offset(denominator: 4), 0.5, 1.6)).isEmpty)
        #expect(paths(tile(.offset(denominator: 4), 0.5, 0.8)) == ["/tile/height"])
        #expect(paths(tile(.offset(denominator: 2), 1.0, 0.8)) == ["/tile/width"])
    }

    @Test func aCropOutsideTheOriginalIsRefused() {
        func paths(_ crop: SurfaceTile.PixelRect) -> [String] {
            var tile = Samples.tile
            tile.crop = crop
            return self.paths(tile)
        }
        #expect(paths(.init(x: 0, y: 0, width: 1200, height: 900)).isEmpty)
        #expect(paths(.init(x: -1, y: 0, width: 600, height: 300)) == ["/tile/crop/x"])
        #expect(paths(.init(x: 0, y: -1, width: 600, height: 300)) == ["/tile/crop/y"])
        #expect(paths(.init(x: 0, y: 0, width: 0, height: 300)) == ["/tile/crop/width"])
        #expect(paths(.init(x: 0, y: 0, width: 600, height: 0)) == ["/tile/crop/height"])
        #expect(paths(.init(x: 601, y: 0, width: 600, height: 300)) == ["/tile/crop/width"])
        #expect(paths(.init(x: 0, y: 601, width: 600, height: 300)) == ["/tile/crop/height"])
        #expect(paths(.init(x: .max, y: 0, width: 1, height: 300)) == ["/tile/crop/width"])
        #expect(paths(.init(x: 0, y: .max, width: 600, height: .max)) == ["/tile/crop/height"])
        var tile = Samples.tile
        tile.original.pixelWidth = 0
        #expect(self.paths(tile).contains("/tile/original/pixelWidth"))
        tile = Samples.tile
        tile.original.digest = "ABC"
        #expect(self.paths(tile) == ["/tile/original/digest"])
    }

    @Test func aPageLongerThan2048OrNotAWebAddressIsRefused() {
        var tile = Samples.tile
        tile.page = "https://example.com/" + String(repeating: "a", count: 2_048 - 20)
        #expect(paths(tile).isEmpty)
        tile.page = "https://example.com/" + String(repeating: "a", count: 2_048 - 19)
        #expect(paths(tile) == ["/tile/page"])
        tile.page = "file:///tmp/tile.html"
        #expect(paths(tile) == ["/tile/page"])
        tile.page = nil
        #expect(paths(tile).isEmpty)
    }

    @Test func aPlankNeedsACountOfAtLeastOneAndFiniteSeams() {
        var tile = Samples.tile
        tile.plank?.count = 0
        #expect(paths(tile) == ["/tile/plank/count"])
        tile = Samples.tile
        tile.plank?.seams = [200, .nan, .infinity]
        #expect(paths(tile) == ["/tile/plank/seams/1", "/tile/plank/seams/2"])
        tile = Samples.tile
        tile.plank?.faceWidth = 0
        #expect(paths(tile) == ["/tile/plank/faceWidth"])
        tile.plank = nil
        #expect(paths(tile).isEmpty)
    }

    @Test func aPlankSlopeRoundTripsAndIsEncodedOnlyWhenPresent() throws {
        // The sample's plank has no slope, and its JSON names none.
        let straight = try ContractCoding.encoder.encode(Samples.tile)
        #expect(!String(decoding: straight, as: UTF8.self).contains("slope"))
        var tile = Samples.tile
        tile.plank?.slope = -0.0523
        #expect(paths(tile).isEmpty)
        let data = try ContractCoding.encoder.encode(tile)
        #expect(String(decoding: data, as: UTF8.self).contains(#""slope" : -0.0523"#))
        let decoded = try ContractCoding.decoder.decode(SurfaceTile.self, from: data)
        #expect(decoded == tile && decoded.plank?.slope == -0.0523)
    }

    @Test(arguments: [Double.nan, Double.infinity, 0.13, -0.13])
    func aPlankSlopeOutsideTanSevenDegreesIsRefused(slope: Double) {
        var tile = Samples.tile
        tile.plank?.slope = slope
        #expect(paths(tile) == ["/tile/plank/slope"])
        tile.plank?.slope = SurfaceTile.Plank.maximumSlope
        #expect(paths(tile).isEmpty)
    }

    @Test(arguments: [-1, 180, Double.nan])
    func directionDegreesOutsideZeroTo180IsRefused(degrees: Double) {
        var tile = Samples.tile
        tile.directionDegrees = degrees
        #expect(paths(tile) == ["/tile/directionDegrees"])
        tile.directionDegrees = 179.5
        #expect(paths(tile).isEmpty)
    }

    @Test func onlyACountedSizeIsUnconfirmed() {
        var tile = Samples.tile
        #expect(tile.isUnconfirmed)
        tile.heightSource = .owner
        #expect(!tile.isUnconfirmed)
        tile.widthSource = .counted
        #expect(tile.isUnconfirmed)
        tile.widthSource = .page
        tile.heightSource = .page
        #expect(!tile.isUnconfirmed)
        #expect(SurfaceTile.SizeSource.allCases == [.page, .counted, .owner])
    }

    @Test func floorDirectionPinsBothAxes() {
        let alongX = makeRoom(outline: [Vec2(x: 0, z: 0), Vec2(x: 6, z: 0), Vec2(x: 6, z: 3), Vec2(x: 0, z: 3)])
        #expect(SurfaceTile.floorDirection(of: alongX) == 0)
        let alongZ = makeRoom(outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 6), Vec2(x: 3, z: 6), Vec2(x: 3, z: 0)])
        #expect(SurfaceTile.floorDirection(of: alongZ) == 90)
        let turned = Vec2(x: 1, z: 0).rotated(byDegrees: 90)
        #expect(abs(turned.x) < 1e-12 && abs(turned.z - -1) < 1e-12)
        #expect(SurfaceTile.degrees(alongLineOf: Vec2(x: -1, z: 0)) == 0)
        #expect(SurfaceTile.degrees(alongLineOf: Vec2(x: 0, z: 1)) == 90)
        #expect(abs(SurfaceTile.degrees(alongLineOf: Vec2(x: 1, z: -1)) - 45) < 1e-9)
        #expect(abs(SurfaceTile.degrees(alongLineOf: Vec2(x: 1, z: 1)) - 135) < 1e-9)
        for direction in [Vec2(x: 2, z: -1), Vec2(x: -3, z: -0.5), Vec2(x: 0.2, z: 4)] {
            let degrees = SurfaceTile.degrees(alongLineOf: direction)
            #expect((0..<180).contains(degrees))
            let along = Vec2(x: 1, z: 0).rotated(byDegrees: degrees)
            #expect(abs(along.x * direction.z - along.z * direction.x) < 1e-9)
        }
    }

    @Test func theLongestWallTieGoesToTheFirst() {
        let square = makeRoom(outline: [Vec2(x: 0, z: 0), Vec2(x: 4, z: 0), Vec2(x: 4, z: 4), Vec2(x: 0, z: 4)])
        #expect(SurfaceTile.floorDirection(of: square) == 0)
        let turned = makeRoom(outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)])
        #expect(SurfaceTile.floorDirection(of: turned) == 90)
    }
}
