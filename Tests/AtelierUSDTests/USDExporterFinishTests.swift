import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// Each wall and the floor drawn in its finish's flat color (decision 764).
@Suite(.usesUSD)
final class USDExporterFinishTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    static let white = SurfaceFinish(kind: .paint, color: LabColor(l: 95, a: 0, b: 2), source: .lab)
    static let green = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex)

    private func export(_ room: Room, _ layout: Layout?, wallOpacity: Double = 1) throws -> (URL, USDStage) {
        let url = directory.appendingPathComponent("\(UUID().uuidString).usdz")
        try USDExporter.export(
            room: room, layout: layout, to: url, options: USDExportOptions(wallOpacity: wallOpacity))
        return (url, try USDStage.open(url))
    }

    private func binding(_ stage: USDStage, _ path: String) -> String? {
        stage.prim(at: USDLayer.Path(path)).relationship(named: USDToken("material:binding")).targets.first
            .map { "\($0)" }
    }

    private func input<Value: USDPrim.Attribute.Value>(_ stage: USDStage, _ material: String, _ name: String) -> Value?
    {
        stage.prim(at: USDLayer.Path("/Room/Looks/\(material)/Surface")).attribute(named: USDToken("inputs:\(name)"))
            .value()
    }

    private func livingRect() throws -> (Room, Layout) {
        (try catalog.room("living-rect"), try catalog.layout(room: "living-rect", variant: "good"))
    }

    @Test func eachWallIsBoundToItsFinish() throws {
        var (room, layout) = try livingRect()
        room.surfaces = RoomSurfaces(walls: Self.white)
        layout.proposedSurfaces = RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-2", finish: Self.green)])
        let (_, stage) = try export(room, layout)
        #expect(binding(stage, "/Room/Walls/wall_2") == "/Room/Looks/Wall_2")
        for wall in ["wall_1", "wall_3", "wall_4"] {
            #expect(binding(stage, "/Room/Walls/\(wall)") == "/Room/Looks/Wall")
        }
        let color: USDValue.Vec3f = try #require(input(stage, "Wall_2", "diffuseColor"))
        let linear = Self.green.color!.linearSRGB
        #expect(abs(Double(color.x) - Double(Float(linear.red))) < 1e-6)
        #expect(abs(Double(color.y) - Double(Float(linear.green))) < 1e-6)
        #expect(abs(Double(color.z) - Double(Float(linear.blue))) < 1e-6)
        let roughness: Float = try #require(input(stage, "Wall", "roughness"))
        #expect(abs(roughness - 0.9) < 1e-6)
        #expect(!stage.prim(at: USDLayer.Path("/Room/Looks/Wall_3")).isValid)
        #expect(binding(stage, "/Room/Floor") == "/Room/Looks/Floor")
    }

    @Test func theFloorStaysOpaqueWhenAWallSharesItsFinish() throws {
        var (room, layout) = try livingRect()
        room.surfaces = RoomSurfaces(floor: Self.white, walls: Self.white)
        let (_, stage) = try export(room, layout, wallOpacity: 0.4)
        let floorOpacity: Float = try #require(input(stage, "Floor", "opacity"))
        #expect(floorOpacity == 1)
        let wallOpacity: Float = try #require(input(stage, "Wall", "opacity"))
        #expect(abs(wallOpacity - 0.4) < 1e-6)
        let floorColor: USDValue.Vec3f = try #require(input(stage, "Floor", "diffuseColor"))
        let wallColor: USDValue.Vec3f = try #require(input(stage, "Wall", "diffuseColor"))
        #expect(floorColor == wallColor)
        #expect(binding(stage, "/Room/Floor") == "/Room/Looks/Floor")
    }

    @Test(arguments: [FinishSource.lab, .imported(from: .magicPlan, value: "Hardwood")])
    func aFinishWithoutColorUsesItsKindsDefault(source: FinishSource) throws {
        var (room, layout) = try livingRect()
        room.surfaces = RoomSurfaces(floor: SurfaceFinish(kind: .wood, source: source))
        let (_, stage) = try export(room, layout)
        let color: USDValue.Vec3f = try #require(input(stage, "Floor", "diffuseColor"))
        let linear = SurfaceKind.wood.defaultColor.linearSRGB
        #expect(abs(Double(color.x) - linear.red) < 1e-6)
        #expect(abs(Double(color.y) - linear.green) < 1e-6)
        #expect(abs(Double(color.z) - linear.blue) < 1e-6)
        let roughness: Float = try #require(input(stage, "Floor", "roughness"))
        #expect(abs(roughness - 0.6) < 1e-6)
    }

    @Test func anExtremeColorWritesChannelsInRange() throws {
        var (room, layout) = try livingRect()
        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .paint, color: LabColor(l: 0, a: 0, b: -120), source: .lab),
            walls: SurfaceFinish(kind: .paint, color: LabColor(l: 100, a: 80, b: 0), source: .lab))
        let (_, stage) = try export(room, layout)
        for material in ["Floor", "Wall"] {
            let color: USDValue.Vec3f = try #require(input(stage, material, "diffuseColor"))
            for channel in [color.x, color.y, color.z] {
                #expect(channel.isFinite)
                #expect((0...1).contains(channel))
            }
        }
    }

    @Test func theExportWithFinishesPassesUSDChecker() throws {
        var (room, layout) = try livingRect()
        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, source: .lab),
            walls: SurfaceFinish(kind: .paint, color: LabColor(l: 100, a: 80, b: 0), source: .lab))
        layout.proposedSurfaces = RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-3", finish: Self.green)])
        let (url, _) = try export(room, layout, wallOpacity: 0.5)
        let result = try ModelConverter.run(
            "usdchecker", ["--arkit", url.path], in: directory, names: [url], allowFailure: true)
        #expect(result.status == 0, "\(result.output)")
    }
}
