import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// Each window's covering drawn as thin panels in its color (decision 884).
@Suite(.usesUSD)
final class USDExporterCoveringTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    static let honeycomb = WindowCovering(
        type: .honeycomb, mount: .inside, color: LabColor(l: 90, a: 0, b: 5), source: .lab)
    static let roller = WindowCovering(
        type: .roller, mount: .outside, color: LabColor(l: 40, a: 10, b: -20), source: .hex)
    static let drapery = WindowCovering(type: .drapery, material: "linen", length: .floor, source: .designer)

    private func export(_ room: Room, _ layout: Layout?) throws -> (URL, StageGeometry) {
        let url = directory.appendingPathComponent("\(UUID().uuidString).usdz")
        try USDExporter.export(room: room, layout: layout, to: url)
        return (url, try StageGeometry(url: url))
    }

    private func livingRect() throws -> (Room, Layout) {
        (try catalog.room("living-rect"), try catalog.layout(room: "living-rect", variant: "good"))
    }

    private func bounds(_ geometry: StageGeometry, _ prim: String) -> Bounds3 {
        geometry.bounds(under: USDLayer.Path("/Room/Coverings/\(prim)"))
    }

    private func expect(_ bounds: Bounds3, x: ClosedRange<Double>, y: ClosedRange<Double>, z: ClosedRange<Double>) {
        let expected = Bounds3(
            min: Point3(x: x.lowerBound, y: y.lowerBound, z: z.lowerBound),
            max: Point3(x: x.upperBound, y: y.upperBound, z: z.upperBound))
        #expect(bounds.matches(expected, within: 1e-4), "\(bounds) is not \(expected)")
    }

    @Test func noCoveringsWritesNoCoveringPrimOrMaterial() throws {
        let (room, layout) = try livingRect()
        let (_, geometry) = try export(room, layout)
        #expect(!geometry.stage.prim(at: USDLayer.Path("/Room/Coverings")).isValid)
        #expect(!geometry.stage.prim(at: USDLayer.Path("/Room/Looks/Covering")).isValid)
    }

    @Test func anInsideShadeFillsTheFrameLoweredByHalf() throws {
        var (room, layout) = try livingRect()
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.honeycomb)]
        let (_, geometry) = try export(room, layout)
        // window-1: wall-1 runs along +z at x = 0, the room at +x; offset 1.5, width 1.2, sill 0.76, top 2.13.
        expect(bounds(geometry, "window_1"), x: -0.05...(-0.03), y: 1.44...2.12, z: 1.51...2.69)
        let prim = geometry.stage.prim(at: USDLayer.Path("/Room/Coverings/window_1"))
        #expect(
            prim.relationship(named: USDToken("material:binding")).targets.first.map { "\($0)" }
                == "/Room/Looks/Covering")
    }

    @Test func anOutsideShadeTakesTheAllowancesAndItsColor() throws {
        var (room, layout) = try livingRect()
        layout.proposedCoverings = [OpeningCovering(openingID: "window-2", covering: Self.roller)]
        let (_, geometry) = try export(room, layout)
        // window-2: wall-3 runs along −z at x = 4.27, the room at −x; it spans z 2.08 to 3.08.
        let top = 2.13 + 0.1016
        expect(
            bounds(geometry, "window_2"), x: (4.27 - 0.03)...(4.27 - 0.01), y: (top - 0.5 * (top - 0.76))...top,
            z: (2.08 - 0.0762)...(3.08 + 0.0762))
        let color: USDValue.Vec3f = try #require(
            geometry.stage.prim(at: USDLayer.Path("/Room/Looks/Covering/Surface"))
                .attribute(named: USDToken("inputs:diffuseColor")).value())
        let linear = Self.roller.color!.linearSRGB
        #expect(abs(Double(color.x) - linear.red) < 1e-6)
        #expect(abs(Double(color.z) - linear.blue) < 1e-6)
        let roughness: Float = try #require(
            geometry.stage.prim(at: USDLayer.Path("/Room/Looks/Covering/Surface"))
                .attribute(named: USDToken("inputs:roughness")).value())
        #expect(abs(roughness - 0.9) < 1e-6)
    }

    @Test func anOutsideExtentStaysOnItsWallAndUnderTheCeiling() throws {
        var (room, layout) = try livingRect()
        room.openings[1].offset = 0
        room.openings[1].height = 1.64
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.roller)]
        let (_, geometry) = try export(try room.validated(), layout)
        let box = bounds(geometry, "window_1")
        #expect(abs(box.min.z) < 1e-6)
        #expect(abs(box.max.y - 2.44) < 1e-6)
    }

    @Test func aDraperyIsTwoPanelsBesideTheOpening() throws {
        var (room, layout) = try livingRect()
        room.coverings = [
            OpeningCovering(openingID: "window-1", covering: Self.drapery),
            OpeningCovering(openingID: "window-2", covering: WindowCovering(type: .none, source: .lab)),
        ]
        let (_, geometry) = try export(room, layout)
        let faces = geometry.meshFaces(under: USDLayer.Path("/Room/Coverings/window_1")).flatMap(\.faces)
        #expect(faces.count == 12)
        expect(bounds(geometry, "window_1"), x: 0.01...0.06, y: 0.01...(2.13 + 0.1016), z: 1.2...3.0)
        // The opening itself stays clear between the panels.
        #expect(faces.allSatisfy { face in face.points.allSatisfy { $0.z <= 1.5 + 1e-6 || $0.z >= 2.7 - 1e-6 } })
        // `none` draws nothing.
        #expect(!geometry.stage.prim(at: USDLayer.Path("/Room/Coverings/window_2")).isValid)
    }

    @Test func aDraperyOverAShadeIsDrawnInFrontOfIt() throws {
        var (room, layout) = try livingRect()
        let over = WindowCovering(
            type: .drapery, color: LabColor(l: 60, a: 5, b: 5), length: .floor, source: .lab)
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.honeycomb, over: over)]
        let (_, geometry) = try export(room, layout)
        // The shade is where it was; the drapery's two panels start past the layered offset from the wall.
        expect(bounds(geometry, "window_1"), x: -0.05...(-0.03), y: 1.44...2.12, z: 1.51...2.69)
        let drapery = bounds(geometry, "window_1_over")
        expect(drapery, x: 0.07...0.12, y: 0.01...(2.13 + 0.1016), z: 1.2...3.0)
        #expect(drapery.min.x > bounds(geometry, "window_1").max.x)
        let prim = geometry.stage.prim(at: USDLayer.Path("/Room/Coverings/window_1_over"))
        #expect(
            prim.relationship(named: USDToken("material:binding")).targets.first.map { "\($0)" }
                == "/Room/Looks/Covering_2")
    }

    @Test func aLayerOverNoneOrWithoutOneDrawsNoSecondPrim() throws {
        var (room, layout) = try livingRect()
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.honeycomb)]
        let (_, geometry) = try export(room, layout)
        #expect(!geometry.stage.prim(at: USDLayer.Path("/Room/Coverings/window_1_over")).isValid)
    }

    @Test func theExportWithCoveringsPassesUSDChecker() throws {
        var (room, layout) = try livingRect()
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.drapery)]
        layout.proposedCoverings = [OpeningCovering(openingID: "window-2", covering: Self.roller)]
        let (url, _) = try export(room, layout)
        let result = try ModelConverter.run(
            "usdchecker", ["--arkit", url.path], in: directory, names: [url], allowFailure: true)
        #expect(result.status == 0, "\(result.output)")
    }
}
