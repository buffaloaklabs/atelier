import Foundation
import Testing

@testable import AtelierCore

/// `FurnitureKind.wallLamp`: a sconce hung on a wall that counts as a lamp for `lightingLayers` (decision 930). The
/// layouts here are `living-rect/no-lamps` (a reading chair with no lamp beside it, and a ceiling light) with one wall
/// lamp added by the test; no fixture file holds one.
struct WallLampTests {
    static func room() throws -> PreparedRoom {
        try PreparedRoom(fixtureCatalog.room("living-rect"))
    }

    /// A wall lamp on `wall-1` beside the reading chair, hung as the studio hangs one, `z` along the wall.
    static func lamp(z: Double, in room: PreparedRoom, id: String = "wall-lamp-1") -> PlacedItem {
        let size = ItemSize(width: 0.2, depth: 0.15, height: 0.3)
        let wall = room.room.walls[0]
        let pose = MountedPlacement.onWall(
            wall, near: Vec2(x: 0, z: z), size: size, kind: .wallLamp, constants: room.constants, in: room.room)
        return PlacedItem(
            id: id, kind: .wallLamp, name: "Wall lamp", size: size, position: pose.position,
            yawDegrees: pose.yawDegrees,
            elevation: pose.elevation, mount: .wall, locked: false, placedBy: .user, zoneID: nil, rationale: nil)
    }

    static func noLamps() throws -> Layout {
        try fixtureCatalog.layout(room: "living-rect", variant: "no-lamps")
    }

    @Test func itsSizeFlagsAndWords() {
        let kind = FurnitureKind.wallLamp
        #expect(kind.rawValue == "wallLamp")
        #expect(kind.typicalSize.width == 0.1...0.3 && kind.typicalSize.depth == 0.08...0.25)
        #expect(kind.isLamp && FurnitureKind.floorLamp.isLamp && FurnitureKind.tableLamp.isLamp)
        #expect(!FurnitureKind.ceilingLight.isLamp && !FurnitureKind.wallArt.isLamp)
        #expect(!kind.hasFront && kind.isLaterKind && !kind.isSeating && !kind.wantsWallAnchoring)
    }

    @Test func itHangsAtItsOwnHeight() throws {
        let room = try Self.room()
        let lamp = Self.lamp(z: 0.95, in: room)
        #expect(abs(lamp.elevation + lamp.size.height / 2 - room.constants.wallLampCenterHeight) < 1e-9)
        #expect(lamp.yawDegrees == 90)
        // A kind with no height of its own keeps the shared one.
        let art = MountedPlacement.wallElevation(kind: .wallArt, height: 0.4, constants: room.constants)
        #expect(abs(art + 0.2 - room.constants.wallMountCenterHeight) < 1e-9)
    }

    /// A wall lamp beside the reading chair lights it, and a wall lamp far away does not; neither is the ambient
    /// light, so a room without a ceiling light fails either way.
    @Test func aWallLampIsTaskLightAndNeverAmbient() throws {
        let room = try Self.room()
        let base = try Self.noLamps()
        func finding(_ items: [PlacedItem]) throws -> RuleFinding {
            var layout = base
            layout.items = items
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: try layout.validated(in: room.room))
            return try #require(report.findings("lightingLayers").first)
        }
        #expect(try finding(base.items).status == .fail)
        let near = try finding(base.items + [Self.lamp(z: 0.95, in: room)])
        #expect(near.status == .pass, "\(near.message)")
        let far = try finding(base.items + [Self.lamp(z: 4.5, in: room)])
        #expect(far.status == .fail)
        let noCeiling = try finding(base.items.filter { $0.kind != .ceilingLight } + [Self.lamp(z: 0.95, in: room)])
        #expect(noCeiling.status == .fail && noCeiling.message.contains("no ceiling light"))
        #expect(!noCeiling.message.contains("no lamp within"))
    }

    @Test func aWallLampCountsAsALampInTheTendencyReadings() throws {
        let room = try Self.room()
        let base = try Self.noLamps()
        func density(_ items: [PlacedItem]) throws -> Double? {
            var layout = base
            layout.items = items
            return TendencyReadings.measure(try layout.validated(in: room.room), in: room)[.lampsPerTenSquareMeters]
        }
        #expect(try density(base.items) == 0)
        let lit = try density(base.items + [Self.lamp(z: 0.95, in: room)])
        #expect(try #require(lit) > 0)
    }

    @Test func theLayoutWithOneIsValidAndHolds() throws {
        let room = try Self.room()
        var layout = try Self.noLamps()
        layout.items.append(Self.lamp(z: 0.95, in: room))
        let validated = try layout.validated(in: room.room)
        #expect(validated.schemaVersion == 4)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: validated)
        #expect(report.isValid, "\(report.findings.filter { $0.severity == .hard && $0.status == .fail })")
        let data = try ContractCoding.encoder.encode(validated)
        #expect(try ContractCoding.decoder.decode(Layout.self, from: data) == validated)
    }

    /// A wall lamp is drawn as a bar on its wall, in the raised item style, above the walls, and no new style class.
    @Test func thePlanDrawsItAsAWallBar() throws {
        let room = try Self.room()
        var layout = try Self.noLamps()
        let lamp = Self.lamp(z: 0.95, in: room)
        layout.items.append(lamp)
        let scene = PlanSceneBuilder.build(room: room.room, layout: layout, report: nil, options: PlanOptions())
        let bar = try #require(scene.elements.first { $0.subject == lamp.id && $0.style == .raisedItem })
        guard case .polygon(let corners) = bar.shape else {
            Issue.record("the wall lamp is not a polygon")
            return
        }
        // Its depth is at least 4 px, off the wall's face, and the bar lies on the wall at x = 0.
        let xs = corners.map(\.x)
        #expect((xs.max() ?? 0) - (xs.min() ?? 0) >= 4 - 1e-9)
        let wallIndex = try #require(scene.elements.lastIndex { $0.style == .wall })
        let barIndex = try #require(scene.elements.firstIndex { $0 == bar })
        #expect(barIndex > wallIndex)
        #expect(scene.unplacedLabels.isEmpty)
    }
}
