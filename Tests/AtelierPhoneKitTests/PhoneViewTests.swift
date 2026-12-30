import AtelierCore
import AtelierStudio
import Foundation
import Testing
import simd

@testable import AtelierPhoneKit

struct PhoneViewTests {
    @Test func aPinchKeepsWhatIsUnderIt() {
        var zoom = PlanZoom()
        let size = CGSize(width: 400, height: 600)
        let focus = CGPoint(x: 300, y: 200)
        // The point of the unzoomed plan under the fingers.
        func under(_ zoom: PlanZoom) -> CGPoint {
            CGPoint(
                x: (focus.x - size.width / 2 - zoom.pan.width) / zoom.zoom,
                y: (focus.y - size.height / 2 - zoom.pan.height) / zoom.zoom)
        }
        let before = under(zoom)
        zoom.zoom(by: 2, about: focus, in: size)
        #expect(zoom.zoom == 2)
        #expect(abs(under(zoom).x - before.x) < 1e-9 && abs(under(zoom).y - before.y) < 1e-9)
    }

    @Test func thePlanStaysInReach() {
        var zoom = PlanZoom()
        let size = CGSize(width: 400, height: 600)
        zoom.move(x: 500, y: 500, in: size)
        #expect(zoom == PlanZoom())
        zoom.zoom(by: 100, about: .zero, in: size)
        #expect(zoom.zoom == 10)
        zoom.zoom(by: 0.0001, about: CGPoint(x: 10, y: 10), in: size)
        #expect(zoom == PlanZoom())
    }

    /// Every corner of the room, floor and ceiling, lies inside the camera's view, tall or wide.
    @Test(arguments: [0.46, 1.0, 2.1]) func theCameraFramesTheRoom(aspect: Double) throws {
        let room = try FixtureCatalog().room("living-rect")
        let camera = OrbitCamera(framing: room, aspect: aspect)
        let forward = simd_normalize(camera.target - camera.position)
        let right = simd_normalize(simd_cross(forward, SIMD3(0, 1, 0)))
        let up = simd_cross(right, forward)
        let vertical = tan(Float(OrbitCamera.fieldOfView) * .pi / 360)
        for corner in room.outline {
            for height in [0, room.ceilingHeight] {
                let toward = SIMD3(Float(corner.x), Float(height), Float(corner.z)) - camera.position
                let depth = simd_dot(toward, forward)
                #expect(depth > 0)
                #expect(abs(simd_dot(toward, up)) / depth <= vertical)
                #expect(abs(simd_dot(toward, right)) / depth <= vertical * Float(aspect))
            }
        }
    }

    @Test func fingersMoveTheCamera() throws {
        let start = OrbitCamera(framing: try FixtureCatalog().room("living-rect"), aspect: 1)
        var camera = start
        camera.orbit(x: 0, y: 10_000)
        #expect(camera.pitch == 89)
        camera.orbit(x: 0, y: -10_000)
        #expect(camera.pitch == 5)
        camera = start
        camera.zoom(by: 2)
        #expect(abs(camera.distance - start.distance / 2) < 1e-9)
        camera.zoom(by: 1e9)
        #expect(camera.distance == 0.5)
        // Two fingers to the right bring what is at the left into the middle: the target moves to the camera's left.
        camera = start
        camera.yaw = 0
        camera.pan(x: 50, y: 0, viewHeight: 500)
        #expect(camera.target.x < start.target.x)
        #expect(camera.target.y == start.target.y && camera.target.z == start.target.z)
    }

    /// A touch before the first scene moves nothing, so the room is still framed when the view then changes size
    /// (decision 1512).
    @Test func aTouchBeforeTheFirstSceneIsForgotten() throws {
        let room = try FixtureCatalog().room("living-rect")
        var view = RoomCamera()
        view.resize(aspect: 1)
        view.move { $0.orbit(x: 30, y: 0) }
        #expect(view.orbit == nil)
        view.show(room)
        view.resize(aspect: 0.5)
        #expect(view.orbit == OrbitCamera(framing: room, aspect: 0.5))
        // Once moved, it stays through a new size and an edit, until a double tap or another room.
        view.move { $0.orbit(x: 30, y: 0) }
        let moved = view.orbit
        view.resize(aspect: 2)
        view.show(room)
        #expect(view.orbit == moved)
        view.frame()
        #expect(view.orbit == OrbitCamera(framing: room, aspect: 2))
        view.move { $0.zoom(by: 2) }
        view.clear()
        view.show(room)
        #expect(view.orbit == OrbitCamera(framing: room, aspect: 2))
    }

    /// The walls on the camera's side are left out, all four from the middle of the room stay, and so do all from above.
    @Test func onlyTheWallsInTheWayAreLeftOut() throws {
        let room = try FixtureCatalog().room("living-rect")
        var camera = OrbitCamera(framing: room, aspect: 1)
        camera.yaw = 0
        let center = camera.target
        let south = room.walls.map { Float(($0.start.z + $0.end.z) / 2) > center.z && $0.start.z == $0.end.z }
        #expect(south.filter { $0 }.count == 1)
        #expect(camera.isOutside(wallsOf: room) == south)
        camera.yaw = 45
        #expect(camera.isOutside(wallsOf: room).filter { $0 }.count == 2)
        camera.zoom(by: 1e9)
        #expect(!camera.isOutside(wallsOf: room).contains(true))
    }

    /// A file still in iCloud and the folder it is in are spelled two ways, and are the same.
    @Test func aPathIsComparedWithoutPrivate() {
        let long = URL(filePath: "/private/var/mobile/Made-up/house.json")
        #expect(PathKey.of(long) == "/var/mobile/Made-up/house.json")
        #expect(PathKey.of(URL(filePath: "/var/mobile/Made-up/", directoryHint: .isDirectory)) == "/var/mobile/Made-up")
        #expect(HouseIndex.needed(among: [long], of: URL(filePath: "/var/mobile/Made-up")) == [long])
    }

    @Test func onlyWhatThePhoneReadsIsFetched() {
        let house = URL(filePath: "/made-up")
        let read = [
            "house.json", "den.atelier/project.json", "den.atelier/room.json", "den.atelier/designs/good.json",
            "pieces/catalog.json", "imports/a/import.json",
        ]
        let left = [
            "house 2.json", "den.atelier/room-before-a.json", "designer/run.json", "imports/a/capture.json",
            "den.atelier/captures/scan.json", "pieces/models/chair.usdz",
        ]
        let files = (read + left).map { house.appending(path: $0) }
        #expect(HouseIndex.needed(among: files, of: house) == Array(files.prefix(read.count)))
        #expect(HouseIndex.houses(among: [house.appending(path: ".Trash/Old/house.json")]).isEmpty)
    }

    @Test func aRoomIsSummedUpForVoiceOver() throws {
        let catalog = try FixtureCatalog()
        var open = OpenRoom(
            house: URL(filePath: "/made-up"), slug: "living-rect", name: "Living", variant: "good", variants: ["good"],
            activeVariant: "good", room: try catalog.room("living-rect"),
            layout: try catalog.layout(room: "living-rect", variant: "good"), pieces: [])
        let count = open.layout.items.count
        let box = open.room.outlinePolygon.boundingBox
        let size = "\(SpokenText.length(box.max.x - box.min.x)) by \(SpokenText.length(box.max.z - box.min.z))"
        #expect(count > 1)
        #expect(open.spokenSummary == "\(size), \(count) pieces of furniture")
        open.layout.items = [open.layout.items[0]]
        #expect(open.spokenSummary == "\(size), 1 piece of furniture")
        open.layout.items = []
        #expect(open.spokenSummary == "\(size), no furniture")
        #expect(SpokenText.length(12.5 * 0.3048) == "12 feet 6 inches")
        #expect(SpokenText.length(3.0479) == "10 feet")
        #expect(SpokenText.length(13 * 0.0254) == "1 foot 1 inch")
    }

    @Test func aStepZoomsAboutTheMiddleAndTurnsTheRoom() throws {
        var zoom = PlanZoom()
        let size = CGSize(width: 400, height: 600)
        zoom.step(closer: true, in: size)
        #expect(zoom.zoom == PlanZoom.stepScale && zoom.pan == .zero)
        zoom.step(closer: false, in: size)
        #expect(abs(zoom.zoom - 1) < 1e-9)
        var camera = OrbitCamera(framing: try FixtureCatalog().room("living-rect"), aspect: 1)
        let start = camera
        camera.step(right: true)
        var dragged = start
        dragged.orbit(x: 10, y: 0)
        #expect((camera.yaw < start.yaw) == (dragged.yaw < start.yaw))
        camera.step(right: false)
        #expect(abs(camera.yaw - start.yaw) < 1e-9)
    }

    @Test func aPlanFillsAPhonesView() throws {
        let catalog = try FixtureCatalog()
        let open = OpenRoom(
            house: URL(filePath: "/made-up"), slug: "living-rect", name: "Living", variant: "good", variants: ["good"],
            activeVariant: "good", room: try catalog.room("living-rect"),
            layout: try catalog.layout(room: "living-rect", variant: "good"), pieces: [])
        let plan = try #require(DrawnPlan(open, in: CGSize(width: 390, height: 640)))
        let region = try #require(plan.region)
        #expect(plan.scene.textScale > 1)
        #expect(region.maxX - region.minX > 100)
        // A view not laid out yet builds a plan at the plain size rather than failing.
        #expect(DrawnPlan(open, in: .zero)?.scene.textScale == 1)
        // A larger text size in iOS draws the labels larger where they fit, as in an empty room, up to twice the usual
        // size (decision 1713).
        var empty = open
        empty.layout.items = []
        func textScale(_ labelPoints: Double) throws -> Double {
            try #require(DrawnPlan(empty, in: CGSize(width: 390, height: 640), labelPoints: labelPoints))
                .scene.textScale
        }
        #expect(try textScale(22) > textScale(11))
        #expect(try textScale(60) == textScale(22))
    }

    /// The phone's plan calls an item by its piece's name, as the Mac's does (decision 1886).
    @Test func thePlanCallsAnItemByItsPiecesName() throws {
        let catalog = try FixtureCatalog()
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[index].pieceID = "harbor-sofa"
        let pieces = try catalog.pieces().pieces
        let name = try #require(pieces.first { $0.id == "harbor-sofa" }?.name)
        let open = OpenRoom(
            house: URL(filePath: "/made-up"), slug: "living-rect", name: "Living", variant: "good", variants: ["good"],
            activeVariant: "good", room: try catalog.room("living-rect"), layout: layout, pieces: pieces)
        let plan = try #require(DrawnPlan(open, in: CGSize(width: 390, height: 640)))
        let labels = plan.scene.elements.filter { $0.subject == "sofa-1" }.compactMap { element in
            if case .text(let lines, _, _, _, _) = element.shape { lines.joined(separator: " ") } else { nil }
        }
        #expect(labels == [name])
    }

    /// A plan for a size the view has left stops before its next build (decision 1633).
    @Test func aPlanNoLongerWantedStops() throws {
        let catalog = try FixtureCatalog()
        let open = OpenRoom(
            house: URL(filePath: "/made-up"), slug: "living-rect", name: "Living", variant: "good", variants: ["good"],
            activeVariant: "good", room: try catalog.room("living-rect"),
            layout: try catalog.layout(room: "living-rect", variant: "good"), pieces: [])
        let size = CGSize(width: 390, height: 640)
        for allowed in 0...1 {
            var asked = 0
            let plan = DrawnPlan(open, in: size) {
                asked += 1
                return asked > allowed
            }
            #expect(plan == nil)
            #expect(asked == allowed + 1)
        }
    }

    /// A trackpad's pinch reports no touches, and one finger left of a pinch is not a pinch (decision 1632).
    @Test func aTrackpadsPinchCounts() {
        #expect(TouchRules.countsAsPinch(touches: 0))
        #expect(TouchRules.countsAsPinch(touches: 2))
        #expect(!TouchRules.countsAsPinch(touches: 1))
    }
}

/// The phone only looks: nothing in its sources names a call that writes to the house (decision 1467).
struct PhoneGuardTests {
    @Test func nothingWritesToTheHouse() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let writers = [
            "openOrCreate(", "addRoom(", ".rename(", "moveRoom(", "removeRoom(", ".save(", "addVariant(",
            "setActiveVariant(", "removeVariant(", "restoreVariant(", "replaceRoom(", "updateRoom(", "setRoomType(",
            "HistoryEntry",
            "attachModel(", "setSurfaceImage(", "setStyleChoice(", "setJudgedStyle(", "ProjectStore.create(",
            "coordinateWriting(", "FixtureHouse", "evictUbiquitousItem", "setUbiquitous(",
        ]
        var found: [String] = []
        var read = 0
        for folder in ["Sources/AtelierPhoneKit", "Apps/AtelierPhone/Sources"] {
            let files = FileManager.default.enumerator(
                at: root.appending(path: folder), includingPropertiesForKeys: nil)
            while let url = files?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                read += 1
                let text = try String(contentsOf: url, encoding: .utf8)
                found += writers.filter(text.contains).map { "\(url.lastPathComponent): \($0)" }
            }
        }
        #expect(read > 8)
        #expect(found.isEmpty, "\(found)")
    }
}
