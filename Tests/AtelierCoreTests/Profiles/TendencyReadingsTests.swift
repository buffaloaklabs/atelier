import Foundation
import Testing

@testable import AtelierCore

/// The nineteen readings a layout gives on the twelve tendency dimensions (`TendencyReadings`).
struct TendencyReadingsTests {
    /// `living-rect/good`, every reading computed by hand from the fixture files.
    ///
    /// - `openFloor`: the nine floor items cover 0.7875 + 2.09 + 0.72 + 0.7225 + 0.25 + 0.64 + 0.1225 + 0.315 + 0.1225
    ///   = 5.77 m² of the 4.27 × 4.88 = 20.8376 m² room: 1 − 5.77 / 20.8376 = 0.7231.
    /// - `symmetry`: the media zone's axis is x = 1.775 through `tv-1`, which faces +z. Mismatches: `tv-stand-1` 0,
    ///   `sofa-1` and `coffee-table-1` 0.05 each (their mirrors stand 0.05 m from themselves), `armchair-1` and
    ///   `side-table-1` 1 (nothing within 1 m of their mirrors at x = 0.225 and 0.35): 1 − 2.1 / 5 = 0.58.
    /// - `focalAxisOffset`: the same group and axis; its pieces are `sofa-1` (2.09 m², 0.025 m off the axis),
    ///   `coffee-table-1` (0.72 m², 0.025 m) and `armchair-1` (0.7225 m², 1.55 m), all on the same side:
    ///   (0.05225 + 0.018 + 1.119875) / 3.5325 = 0.3369 m.
    /// - `floated`: `armchair-1` stands 0.52 m from `wall-3`; `sofa-1` touches `wall-2` and `reading-chair-1` stands
    ///   0.15 m from `wall-1`: 1 / 3.
    /// - `seatingGroups`: `sofa-1` and `armchair-1` are 1.81 m apart, within 2.7 m; `reading-chair-1` is 3.67 m from the
    ///   sofa: 2.
    /// - `seatsServed`: the sofa has the coffee table 0.43 m away and the table lamp 0.15 m; the armchair the side table
    ///   0.48 m and the lamp 0.58 m; the reading chair no table within 0.60 m: 2 / 3.
    /// - `lowness`: the sofa 0.85 in 0.75…0.9 (0.6667), the coffee table 0.43 in 0.40…0.46 (0.5), each armchair 0.85 in
    ///   0.75…1.0 (0.4), the side table 0.6 in 0.5…0.66 (0.625): 1 − 2.5917 / 5 = 0.4817.
    /// - `tallPieces`: the 1.8 m bookshelf (the 1.6 m floor lamp has no front), against `wall-1`.
    /// - `lampsPerTenSquareMeters`: two lamps, 2 / 20.8376 × 10 = 0.9598; `ceilingLightShare` 1 / 3.
    /// - `storageWalls`: `tv-stand-1` against `wall-2` and `bookshelf-1` against `wall-1`: 2. `casesUnderWindows`: the
    ///   bookshelf stands on `window-1`'s wall but its 1.8 m top is above the 0.76 m sill, and `wall-2` has no window: 0.
    /// - `naturalFocalZones`: the reading zone holds `reading-chair-1` and names no focal point, and the media zone is
    ///   not read: 0. `diningGap`: no dining piece, so `nil`.
    @Test func livingRectGoodReadsAsComputedByHand() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let r = TendencyReadings.measure(try fixtureCatalog.layout(room: "living-rect", variant: "good"), in: room)
        let expected: [(TendencyMeasure, Double)] = [
            (.openFloor, 0.7231), (.symmetry, 0.58), (.focalAxisOffset, 0.3369), (.floated, 1.0 / 3),
            (.seatingGroups, 2),
            (.seatsServed, 2.0 / 3), (.lowness, 0.4817), (.tallPieces, 1), (.tallPiecesAgainstWalls, 1),
            (.lampsPerTenSquareMeters, 0.9598), (.ceilingLightShare, 1.0 / 3), (.rugs, 1),
            (.rugsOffDirections, 0), (.plants, 1), (.angledPieces, 0), (.storageWalls, 2), (.casesUnderWindows, 0),
            (.naturalFocalZones, 0),
        ]
        for (measure, value) in expected {
            #expect(abs(try #require(r[measure]) - value) < 0.0005, "\(measure)")
        }
        #expect(r[.diningGap] == nil)
    }

    /// `living-l-shaped/good`'s one conversation zone faces `fireplace-1`: 1. Turned to face `sofa-1`'s own coffee
    /// table instead, nothing natural: 0. `bedroom-rect/good` has no conversation or reading zone with a lounge seat.
    @Test func naturalFocalZonesCountsZonesFacingAFireplaceOrWindow() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-l-shaped"))
        var layout = try fixtureCatalog.layout(room: "living-l-shaped", variant: "good")
        #expect(TendencyReadings.measure(layout, in: room)[.naturalFocalZones] == 1)
        layout.zones[0].focalPoint = .item(id: "side-table-1")
        #expect(TendencyReadings.measure(layout, in: room)[.naturalFocalZones] == 0)
        layout.zones[0].focalPoint = nil
        #expect(TendencyReadings.measure(layout, in: room)[.naturalFocalZones] == 0)
        let bedroom = try PreparedRoom(fixtureCatalog.room("bedroom-rect"))
        let bed = try fixtureCatalog.layout(room: "bedroom-rect", variant: "good")
        #expect(TendencyReadings.measure(bed, in: bedroom)[.naturalFocalZones] == nil)
    }

    /// A reading zone in `living-rect` facing `window-1` counts; one facing the door does not; a media zone facing the
    /// window is not read.
    @Test func aReadingZoneFacingAWindowCounts() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let chair = makeItem(id: "armchair-1", position: Vec2(x: 1.5, z: 2.1), yawDegrees: 270, zoneID: "z")
        func reading(_ purpose: ZonePurpose, _ focal: FocalPoint) -> Double? {
            let layout = makeLayout(
                items: [chair], zones: [Zone(id: "z", purpose: purpose, focalPoint: focal)], roomID: "living-rect")
            return TendencyReadings.measure(layout, in: room)[.naturalFocalZones]
        }
        #expect(reading(.reading, .opening(id: "window-1")) == 1)
        #expect(reading(.reading, .opening(id: "door-1")) == 0)
        #expect(reading(.media, .opening(id: "window-1")) == nil)
    }

    /// `living-rect`'s `window-1` spans 1.5 to 2.7 m along `wall-1` with a 0.76 m sill. A 1.2 m sideboard backed onto
    /// `wall-1` at z 2.1 counts when its top is at or below the sill, and a 0.5 m TV stand on `wall-2` keeps it company
    /// on a wall with no window: two walls. At 0.80 m the sideboard rises above the sill and does not count; moved along
    /// the wall to z 0.7, clear of the window, it does not either. One case piece alone leaves `storageWalls` unmeasured.
    @Test func aCaseUnderAWindowCountsOnlyBelowTheSill() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        var sideboard = makeItem(
            id: "sideboard-1", kind: .sideboard, width: 1.2, depth: 0.45, position: Vec2(x: 0.225, z: 2.1),
            yawDegrees: 90)
        sideboard.size.height = 0.76
        var stand = makeItem(
            id: "tv-stand-1", kind: .tvStand, width: 1.6, depth: 0.45, position: Vec2(x: 2.1, z: 4.655),
            yawDegrees: 180)
        stand.size.height = 0.5
        func readings(_ items: [PlacedItem]) -> TendencyReadings {
            TendencyReadings.measure(makeLayout(items: items, roomID: "living-rect"), in: room)
        }
        #expect(readings([sideboard, stand])[.casesUnderWindows] == 1)
        #expect(readings([sideboard, stand])[.storageWalls] == 2)
        #expect(readings([sideboard])[.storageWalls] == nil)
        var tall = sideboard
        tall.size.height = 0.80
        #expect(readings([tall, stand])[.casesUnderWindows] == 0)
        // A lamp on the sideboard raises its stack above the sill, as `windowBlocking` reads it; a lamp low enough to
        // stay under the sill does not.
        var lamp = makeItem(
            id: "table-lamp-1", kind: .tableLamp, width: 0.3, depth: 0.3, position: Vec2(x: 0.225, z: 2.1))
        lamp.mount = .surface
        lamp.elevation = 0.76
        lamp.size.height = 0.45
        #expect(readings([sideboard, stand, lamp])[.casesUnderWindows] == 0)
        var lowSideboard = sideboard
        lowSideboard.size.height = 0.5
        var lowLamp = lamp
        lowLamp.elevation = 0.5
        lowLamp.size.height = 0.25
        #expect(readings([lowSideboard, stand, lowLamp])[.casesUnderWindows] == 1)
        var aside = sideboard
        aside.position = Vec2(x: 0.225, z: 0.7)
        #expect(readings([aside, stand])[.casesUnderWindows] == 0)
        // Both on `wall-1`, one wall; the stand pulled 0.5 m off its wall counts as a wall of its own.
        var beside = stand
        beside.position = Vec2(x: 0.225, z: 3.8)
        beside.yawDegrees = 90
        #expect(readings([sideboard, beside])[.storageWalls] == 1)
        var loose = stand
        loose.position = Vec2(x: 2.1, z: 4.155)
        #expect(readings([sideboard, loose])[.storageWalls] == 2)
        #expect(readings([sideboard, beside, loose])[.storageWalls] == 2)
    }

    /// `living-dining-open/good`'s dining group stands about 1.56 m from `sofa-1` (measured from the fixture's
    /// footprints, the sofa's back edge to the nearest dining chair). A layout with dining and no lounge seat, or the
    /// other way round, is not measured. A chair moved onto the sofa reads 0.
    @Test func diningGapIsTheLeastFootprintDistance() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-dining-open"))
        var layout = try fixtureCatalog.layout(room: "living-dining-open", variant: "good")
        let gap = try #require(TendencyReadings.measure(layout, in: room)[.diningGap])
        #expect(abs(gap - 1.555) < 0.001, "\(gap)")
        let sofa = try #require(layout.item("sofa-1"))
        let chair = try #require(layout.items.firstIndex { $0.id == "dining-chair-1" })
        layout.items[chair].position = sofa.position
        #expect(TendencyReadings.measure(layout, in: room)[.diningGap] == 0)
        let dining = try PreparedRoom(fixtureCatalog.room("dining-rect"))
        let table = try fixtureCatalog.layout(room: "dining-rect", variant: "good")
        #expect(TendencyReadings.measure(table, in: dining)[.diningGap] == nil)
    }

    /// A TV on a stand at x = 1.775, a sofa centered on its axis and two armchairs mirrored across it.
    @Test func aMirroredGroupReadsOne() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let axis = 1.775
        var tv = makeItem(id: "tv-1", kind: .tv, width: 1.5, depth: 0.08, position: Vec2(x: axis, z: 0.25))
        tv.mount = .surface
        tv.elevation = 0.55
        let items = [
            makeItem(id: "tv-stand-1", kind: .tvStand, width: 1.6, depth: 0.45, position: Vec2(x: axis, z: 0.225)),
            tv,
            makeItem(
                id: "sofa-1", kind: .sofa, width: 2.2, depth: 0.95, position: Vec2(x: axis, z: 4.4), yawDegrees: 180),
            makeItem(id: "armchair-1", kind: .armchair, position: Vec2(x: axis - 1.4, z: 3), yawDegrees: 90),
            makeItem(id: "armchair-2", kind: .armchair, position: Vec2(x: axis + 1.4, z: 3), yawDegrees: 270),
        ].map { item -> PlacedItem in
            var item = item
            item.zoneID = "media"
            return item
        }
        let layout = makeLayout(
            items: items, zones: [Zone(id: "media", purpose: .media, focalPoint: .item(id: "tv-1"))],
            roomID: "living-rect")
        let symmetry = try #require(TendencyReadings.measure(layout, in: room)[.symmetry])
        #expect(abs(symmetry - 1) < 1e-9, "\(symmetry)")
    }

    /// A TV on a stand at x = 1.775 facing +z: the media zone's axis. Two 0.8 m armchairs mirrored across it cancel,
    /// a 1.0 × 0.5 m coffee table stands on it, and a side table beside one chair is not read, so a sofa on the axis
    /// reads 0. The 2.2 × 0.95 m sofa moved 0.5 m toward +x reads 0.5 × 2.09 / (2.09 + 0.64 + 0.64 + 0.5) = 0.2700 m,
    /// and 0.5 m toward −x the same. With the lounge seats gone the group holds a coffee table alone and reads `nil`;
    /// with no zone, there is no main group.
    @Test func focalAxisOffsetIsTheGroupsAreaWeightedCenterOffTheAxis() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let axis = 1.775
        func layout(sofaX: Double?, chairs: Bool = true, zones: Bool = true) -> Layout {
            var items = [
                makeItem(id: "tv-stand-1", kind: .tvStand, width: 1.6, depth: 0.45, position: Vec2(x: axis, z: 0.225)),
                makeItem(
                    id: "coffee-table-1", kind: .coffeeTable, width: 1.0, depth: 0.5, position: Vec2(x: axis, z: 3.3)),
            ]
            if let sofaX {
                items.append(
                    makeItem(
                        id: "sofa-1", kind: .sofa, width: 2.2, depth: 0.95, position: Vec2(x: sofaX, z: 4.4),
                        yawDegrees: 180))
            }
            if chairs {
                items += [
                    makeItem(id: "armchair-1", position: Vec2(x: axis - 1.4, z: 3), yawDegrees: 90),
                    makeItem(id: "armchair-2", position: Vec2(x: axis + 1.4, z: 3), yawDegrees: 270),
                    makeItem(
                        id: "side-table-1", kind: .sideTable, width: 0.5, depth: 0.5,
                        position: Vec2(x: axis + 1.4, z: 3.8)),
                ]
            }
            items = items.map { item in
                var item = item
                item.zoneID = "media"
                return item
            }
            return makeLayout(
                items: items,
                zones: zones ? [Zone(id: "media", purpose: .media, focalPoint: .item(id: "tv-stand-1"))] : [],
                roomID: "living-rect")
        }
        func reading(_ layout: Layout) -> Double? { TendencyReadings.measure(layout, in: room)[.focalAxisOffset] }
        let centered = try #require(reading(layout(sofaX: axis)))
        #expect(abs(centered) < 1e-9, "\(centered)")
        for sofaX in [axis + 0.5, axis - 0.5] {
            let off = try #require(reading(layout(sofaX: sofaX)))
            #expect(abs(off - 0.5 * 2.09 / 3.87) < 1e-9, "\(off)")
        }
        #expect(reading(layout(sofaX: nil, chairs: false)) == nil)
        #expect(reading(layout(sofaX: axis, zones: false)) == nil)
    }

    /// `living-l-shaped`'s fireplace, its front edge's middle at (3.0, 4.5) facing −z: a sofa on its axis and two
    /// armchairs mirrored across it read 1. An axis along the hearth's wall would mirror the sofa out of the room.
    @Test func aGroupFacingAFireplaceMirrorsAcrossItsFrontNormal() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-l-shaped"))
        let items = [
            makeItem(id: "sofa-1", kind: .sofa, width: 2.0, depth: 0.9, position: Vec2(x: 3.0, z: 2.8), zoneID: "talk"),
            makeItem(id: "armchair-1", position: Vec2(x: 1.9, z: 3.6), yawDegrees: 90, zoneID: "talk"),
            makeItem(id: "armchair-2", position: Vec2(x: 4.1, z: 3.6), yawDegrees: 270, zoneID: "talk"),
        ]
        let layout = makeLayout(
            items: items, zones: [Zone(id: "talk", purpose: .conversation, focalPoint: .feature(id: "fireplace-1"))],
            roomID: "living-l-shaped")
        let symmetry = try #require(TendencyReadings.measure(layout, in: room)[.symmetry])
        #expect(abs(symmetry - 1) < 1e-9, "\(symmetry)")
    }

    /// `living-rect`'s `window-1` and a wall point at its middle: the axis runs along the wall's inward normal, so a
    /// sofa on it and two armchairs mirrored across it read 1, where an axis along the wall would read them unmatched.
    @Test(arguments: ["opening", "wallPoint"])
    func aGroupFacingAWallMirrorsAcrossItsNormal(kind: String) throws {
        let validRoom = try fixtureCatalog.room("living-rect")
        let room = try PreparedRoom(validRoom)
        let window = try #require(validRoom.opening("window-1"))
        let wall = try #require(validRoom.wall(window.wallID))
        let origin = try #require(window.segment(in: validRoom)).midpoint
        let normal = wall.inwardNormal
        let along = wall.segment.direction
        let focal: FocalPoint =
            kind == "opening"
            ? .opening(id: "window-1") : .wallPoint(wallID: wall.id, offset: (origin - wall.start).length)
        let items = [
            makeItem(
                id: "sofa-1", kind: .sofa, width: 2.0, depth: 0.9, position: origin + normal * 2.8, zoneID: "talk"),
            makeItem(id: "armchair-1", position: origin + normal * 1.8 + along * 1.2, zoneID: "talk"),
            makeItem(id: "armchair-2", position: origin + normal * 1.8 - along * 1.2, zoneID: "talk"),
        ]
        let layout = makeLayout(
            items: items, zones: [Zone(id: "talk", purpose: .conversation, focalPoint: focal)], roomID: "living-rect")
        let symmetry = try #require(TendencyReadings.measure(layout, in: room)[.symmetry])
        #expect(abs(symmetry - 1) < 1e-9, "\(symmetry)")
    }

    /// Two zones each holding one floor item: the first holds only its focal item, a TV stand, and the second an
    /// armchair on its wall point's axis. The main group is chosen by the pieces it has to mirror, so the second wins
    /// and the reading is 1, where counting the focal item would pick the first and read nothing.
    @Test func theMainGroupIsChosenByThePiecesItMirrors() throws {
        let validRoom = try fixtureCatalog.room("living-rect")
        let room = try PreparedRoom(validRoom)
        let wall = try #require(validRoom.wall("wall-1"))
        let point = wall.segment.point(at: 2.0)
        let items = [
            // Back to `wall-1` at the talk zone's focal point, the wall the stand belongs against.
            makeItem(
                id: "tv-stand-1", kind: .tvStand, width: 1.6, depth: 0.45, position: point + wall.inwardNormal * 0.225,
                yawDegrees: RoomDirections.yaw(backTo: wall), zoneID: "media"),
            makeItem(id: "armchair-1", position: point + wall.inwardNormal * 1.5, zoneID: "talk"),
        ]
        let layout = makeLayout(
            items: items,
            zones: [
                Zone(id: "media", purpose: .media, focalPoint: .item(id: "tv-stand-1")),
                Zone(id: "talk", purpose: .conversation, focalPoint: .wallPoint(wallID: "wall-1", offset: 2.0)),
            ], roomID: "living-rect")
        let symmetry = try #require(TendencyReadings.measure(layout, in: room)[.symmetry])
        #expect(abs(symmetry - 1) < 1e-9, "\(symmetry)")
    }

    /// `living-rect` with one armchair standing free at `yaw`, against no wall.
    static func freeChair(yaw: Double) throws -> (PreparedRoom, Layout) {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let chair = makeItem(id: "armchair-1", kind: .armchair, position: Vec2(x: 2.1, z: 2.4), yawDegrees: yaw)
        return (room, makeLayout(items: [chair], roomID: "living-rect"))
    }

    @Test func aFortyFiveDegreeChairInTheRoomIsAngled() throws {
        let (room, layout) = try Self.freeChair(yaw: 45)
        #expect(TendencyReadings.measure(layout, in: room)[.angledPieces] == 1)
    }

    @Test func aFifteenDegreeChairInTheRoomIsAngled() throws {
        let (room, layout) = try Self.freeChair(yaw: 15)
        #expect(TendencyReadings.measure(layout, in: room)[.angledPieces] == 1)
        let (_, square) = try Self.freeChair(yaw: 90)
        #expect(TendencyReadings.measure(square, in: room)[.angledPieces] == 0)
    }

    /// A chair with its back to `bedroom-bay`'s 45° `wall-5` is square to that wall, so it is not angled; so is one
    /// standing free at the same yaw, square to the bay's walls.
    @Test func aChairOnTheBayWallIsNot() throws {
        let validRoom = try fixtureCatalog.room("bedroom-bay")
        let room = try PreparedRoom(validRoom)
        let wall = try #require(validRoom.wall("wall-5"))
        let yaw = RoomDirections.yaw(backTo: wall)
        let center = wall.segment.midpoint + wall.inwardNormal * 0.4
        let chair = makeItem(id: "armchair-1", kind: .armchair, position: center, yawDegrees: yaw)
        #expect(RoomDirections.isAgainst(chair, wall, constants: room.constants))
        let onWall = makeLayout(items: [chair], roomID: validRoom.id)
        #expect(TendencyReadings.measure(onWall, in: room)[.angledPieces] == 0)

        let free = makeItem(id: "armchair-1", kind: .armchair, position: Vec2(x: 2, z: 2), yawDegrees: yaw)
        #expect(TendencyReadings.measure(makeLayout(items: [free], roomID: validRoom.id), in: room)[.angledPieces] == 0)
    }

    @Test func aRugTurnedTwentyDegreesIsOffDirections() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        func rug(_ id: String, yaw: Double) -> PlacedItem {
            makeItem(id: id, kind: .rug, width: 2.4, depth: 1.7, position: Vec2(x: 2.1, z: 2.4), yawDegrees: yaw)
        }
        let layout = makeLayout(items: [rug("rug-1", yaw: 20), rug("rug-2", yaw: 45)], roomID: "living-rect")
        let readings = TendencyReadings.measure(layout, in: room)
        #expect(readings[.rugs] == 2)
        #expect(readings[.rugsOffDirections] == 1)
    }

    @Test func emptyLayoutReadsNilWhereNothingIsMeasured() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let readings = TendencyReadings.measure(makeLayout(roomID: "living-rect"), in: room)
        let unmeasured: [TendencyMeasure] = [
            .symmetry, .focalAxisOffset, .floated, .seatsServed, .lowness, .tallPiecesAgainstWalls, .ceilingLightShare,
            .angledPieces,
            .storageWalls, .casesUnderWindows, .naturalFocalZones, .diningGap,
        ]
        for measure in TendencyMeasure.allCases {
            if unmeasured.contains(measure) {
                #expect(readings[measure] == nil, "\(measure)")
            } else {
                #expect(readings[measure] == (measure == .openFloor ? 1 : 0), "\(measure)")
            }
        }
    }

    @Test func readingsDoNotDependOnItemOrder() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        var reversed = layout
        reversed.items.reverse()
        #expect(TendencyReadings.measure(reversed, in: room) == TendencyReadings.measure(layout, in: room))
    }

    @Test func readingsRoundTripThroughJSON() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let readings = TendencyReadings.measure(makeLayout(roomID: "living-rect"), in: room)
        let data = try ContractCoding.encoder.encode(readings)
        #expect(try ContractCoding.decoder.decode(TendencyReadings.self, from: data) == readings)
    }
}
