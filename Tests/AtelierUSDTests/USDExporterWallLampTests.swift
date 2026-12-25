import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// A wall lamp (decision 930) is exported as a box on its wall at its own height, in the lighting group's color.
@Suite(.usesUSD)
final class USDExporterWallLampTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func aWallLampIsABoxOnItsWallInTheLightingColor() throws {
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "no-lamps")
        let size = ItemSize(width: 0.2, depth: 0.15, height: 0.3)
        let pose = MountedPlacement.onWall(
            room.walls[0], near: Vec2(x: 0, z: 0.95), size: size, kind: .wallLamp, constants: RuleConstants.standard,
            in: room)
        let lamp = PlacedItem(
            id: "wall-lamp-1", kind: .wallLamp, name: "Wall lamp", size: size, position: pose.position,
            yawDegrees: pose.yawDegrees, elevation: pose.elevation, mount: .wall, locked: false, placedBy: .user,
            zoneID: nil, rationale: nil)
        layout.items.append(lamp)
        let url = directory.appendingPathComponent("lamp.usdz")
        try USDExporter.export(room: room, layout: layout, to: url, options: .standard)
        let geometry = try StageGeometry(url: url)
        let name = try #require(USDNames.primNames(for: layout.items.map(\.id)).last)
        let path = USDLayer.Path("/Room/Items/\(name)")
        let prim = geometry.stage.prim(at: path)
        #expect(prim.isValid && prim.displayName == "wall-lamp-1")
        var expected = Bounds3()
        for corner in lamp.footprint.corners {
            expected.add(Point3(x: corner.x, y: lamp.elevation, z: corner.z))
            expected.add(Point3(x: corner.x, y: lamp.elevation + size.height, z: corner.z))
        }
        #expect(geometry.bounds(under: path).matches(expected, within: 0.001))
        // No front strip: a lamp has no front.
        #expect(geometry.bounds(under: path.appending(child: USDToken("Front"))).min.x == .infinity)
        #expect(Palette.group(of: .wallLamp) == Palette.group(of: .tableLamp))
    }
}
