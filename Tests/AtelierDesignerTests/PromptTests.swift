import AtelierCore
import Foundation
import Testing

@testable import AtelierDesigner

struct PromptTests {
    private let catalog = FixtureCatalog(root: fixturesRoot)

    private func brief(keptItems: [PlacedItem] = []) -> DesignBrief {
        DesignBrief(
            text: "A cozy place to watch movies with friends, with room to walk through.", roomType: .livingRoom,
            requiredZones: [.media, .conversation], requiredKinds: [.sofa, .tv, .coffeeTable], keptItems: keptItems)
    }

    /// Every `(x, z)` pair in `text`, in order.
    private func points(in text: Substring) -> [Vec2] {
        let pattern = /\((-?\d+\.\d+), (-?\d+\.\d+)\)/
        return text.matches(of: pattern).map { Vec2(x: Double($0.1)!, z: Double($0.2)!) }
    }

    // MARK: Room description

    @Test func descriptionListsEveryWallOpeningAndFeature() throws {
        let room = try catalog.room("living-l-shaped")
        let text = RoomDescriber.describe(room)
        for wall in room.walls {
            let line = try #require(text.split(separator: "\n").first { $0.hasPrefix("- \(wall.id): ") })
            let expected = String(
                format: "- %@: from (%.2f, %.2f) to (%.2f, %.2f), length %.2f m", wall.id, wall.start.x, wall.start.z,
                wall.end.x, wall.end.z, wall.length)
            #expect(line.hasPrefix(expected), "\(line)")
        }
        for opening in room.openings {
            #expect(text.contains("- \(opening.id), "), "\(opening.id)")
        }
        for feature in room.fixedFeatures {
            let line = try #require(text.split(separator: "\n").first { $0.hasPrefix("- \(feature.id), ") })
            #expect(points(in: line).count >= 4, "\(line)")
        }
        #expect(text.contains(String(format: "floor area %.2f square meters", room.outlinePolygon.area)))
        #expect(text.contains(String(format: "ceiling %.2f m", room.ceilingHeight)))
        for vertex in room.outline {
            #expect(text.contains(String(format: "(%.2f, %.2f)", vertex.x, vertex.z)))
        }
    }

    @Test(arguments: ["living-rect", "living-l-shaped", "bedroom-bay", "dining-rect"])
    func openingEndpointsMatchGeometry(roomName: String) throws {
        let room = try catalog.room(roomName)
        let lines = RoomDescriber.describe(room).split(separator: "\n")
        for opening in room.openings {
            let line = try #require(lines.first { $0.hasPrefix("- \(opening.id), ") })
            let span = try #require(opening.segment(in: room))
            let found = points(in: line)
            try #require(found.count >= 2, "\(line)")
            // Two decimals put a point on a slanted wall up to 0.005 * sqrt(2) m from the exact one.
            #expect(found[0].distance(to: span.a) < 0.0075, "\(line)")
            #expect(found[1].distance(to: span.b) < 0.0075, "\(line)")
            if opening.swing?.style == .hinged, opening.swing?.direction == .inward {
                let hinge = opening.swing?.hinge == .nearStart ? span.a : span.b
                #expect(line.contains(String(format: "hinged at (%.2f, %.2f)", hinge.x, hinge.z)), "\(line)")
                #expect(line.contains(String(format: "radius %.2f m", opening.width)), "\(line)")
            }
        }
    }

    @Test func unannotatedDoorIsDescribedAsSwingingFromEitherEnd() throws {
        var room = try catalog.room("living-rect")
        let index = try #require(room.openings.firstIndex { $0.kind == .door })
        room.openings[index].swing = nil
        let line = try #require(
            RoomDescriber.describe(room).split(separator: "\n").first {
                $0.hasPrefix("- \(room.openings[index].id), ")
            })
        #expect(line.contains("either end"))
    }

    /// A passage set above the floor is described as a pass-through, not a way in, and has no approach to keep clear
    /// (decision 631). The room is made up.
    @Test func aRaisedPassageIsDescribedAsAPassThrough() throws {
        var room = try catalog.room("living-rect")
        room.openings.append(
            Opening(
                id: "passage-1", kind: .passage, wallID: "wall-2", offset: 0.4, width: 1.48, sillHeight: 0.871,
                height: 1.281))
        let text = RoomDescriber.describe(try room.validated())
        let line = try #require(text.split(separator: "\n").first { $0.hasPrefix("- passage-1, ") })
        #expect(line.contains("a pass-through"), "\(line)")
        #expect(!text.contains("- passage-1 approach"))
        #expect(text.contains("- door-1 approach"))
    }

    /// The line of the "Keep clear" section that starts with `prefix`.
    private func keepClearLine(_ prefix: String, in room: Room) throws -> Substring {
        let text = RoomDescriber.describe(room)
        let section = try #require(text.range(of: "Keep clear"))
        return try #require(text[section.lowerBound...].split(separator: "\n").first { $0.hasPrefix(prefix) })
    }

    /// `vertices` as the description prints them: consecutive repeats and a closing repeat of the first dropped.
    private func printed(_ vertices: [Vec2]) -> [String] {
        var result: [String] = []
        for vertex in vertices {
            let text = PromptFormat.point(vertex)
            if result.last != text { result.append(text) }
        }
        if result.count > 1, result.last == result.first { result.removeLast() }
        return result
    }

    @Test func keepClearListsTheAreasTheRulesKeepClear() throws {
        let constants = RuleConstants.standard
        for name in ["living-rect", "living-l-shaped", "bedroom-rect", "dining-rect"] {
            let room = try catalog.room(name)
            for opening in room.openings where opening.kind != .window {
                let line = try keepClearLine("- \(opening.id) approach", in: room)
                let area = try #require(
                    DoorApproachClearRule.approachArea(of: opening, in: room, depth: constants.doorApproachDepth))
                #expect(line.hasSuffix(printed(area.vertices).joined(separator: ", ")), "\(line)")
                for sector in opening.swingSectors(in: room) ?? [] {
                    let swing = try keepClearLine(
                        String(
                            format: "- %@ swing, hinged at (%.2f, %.2f)", opening.id, sector.center.x, sector.center.z),
                        in: room)
                    #expect(swing.contains(String(format: "radius %.2f m", sector.radius)), "\(swing)")
                    let open =
                        sector.center + Sector.direction(atDegrees: sector.startDegrees + sector.sweepDegrees)
                        * sector.radius
                    #expect(swing.contains(String(format: "(%.2f, %.2f)", open.x, open.z)), "\(swing)")
                }
            }
            for window in room.openings where window.kind == .window {
                let line = try keepClearLine("- \(window.id) ", in: room)
                let zone = try #require(WindowBlockingRule.zone(of: window, in: room, depth: constants.windowZoneDepth))
                #expect(line.contains(String(format: "sill %.2f m", window.sillHeight)), "\(line)")
                #expect(line.hasSuffix(printed(zone.vertices).joined(separator: ", ")), "\(line)")
            }
            for fireplace in room.fixedFeatures where fireplace.kind == .fireplace {
                let line = try keepClearLine("- \(fireplace.id) ", in: room)
                let area = FireplaceClearRule.clearArea(
                    of: fireplace, in: room, clearance: constants.fireplaceClearance)
                #expect(line.hasSuffix(printed(area.vertices).joined(separator: ", ")), "\(line)")
            }
        }
    }

    @Test func swingLinesGiveTheirYawsAndSquare() throws {
        // living-rect's door-1 is in wall-4, which runs along x: hinged at its near-start end, it closes toward -x
        // (yaw 270) and opens into the room toward +z (yaw 0).
        var room = try catalog.room("living-rect")
        #expect(
            try keepClearLine("- door-1 swing", in: room)
                == "- door-1 swing, hinged at (3.97, 0.00), radius 0.91 m, sweeping from yaw 270° (closed) to yaw 0° "
                + "(open); the quarter circle lies inside the square (3.97, 0.00), (3.06, 0.00), (3.06, 0.91), "
                + "(3.97, 0.91)")

        // The same door moved to wall-1, which runs along z from (0, 0) to (0, 4.88): it closes toward +z (yaw 0) and
        // opens toward +x (yaw 90).
        let index = try #require(room.openings.firstIndex { $0.id == "door-1" })
        room.openings[index].wallID = "wall-1"
        #expect(
            try keepClearLine("- door-1 swing", in: room)
                == "- door-1 swing, hinged at (0.00, 0.30), radius 0.91 m, sweeping from yaw 0° (closed) to yaw 90° "
                + "(open); the quarter circle lies inside the square (0.00, 0.30), (0.00, 1.21), (0.91, 1.21), "
                + "(0.91, 0.30)")
    }

    @Test func keepClearDefinesFloorItemsAndExemptsRugs() throws {
        let text = RoomDescriber.describe(try catalog.room("living-l-shaped"))
        let heading = try #require(text.split(separator: "\n").first { $0.hasPrefix("Keep clear.") })
        #expect(heading.contains("A floor item is one with mount floor that is not a rug"))
        #expect(heading.contains("Rugs are exempt from all three"))
        #expect(heading.contains("no floor item standing in a window's area"))
        // The definition comes before its first use.
        let definition = try #require(heading.range(of: "A floor item is"))
        let firstUse = try #require(
            heading.range(of: "floor item", options: [], range: heading.startIndex..<heading.endIndex))
        #expect(definition.lowerBound <= firstUse.lowerBound)
    }

    @Test func unannotatedDoorHasTwoSwings() throws {
        var room = try catalog.room("living-rect")
        let index = try #require(room.openings.firstIndex { $0.kind == .door })
        room.openings[index].swing = nil
        let text = RoomDescriber.describe(room)
        #expect(text.components(separatedBy: "- \(room.openings[index].id) swing, hinged at").count - 1 == 2)
    }

    @Test func openingLinesGiveTheirOffsets() throws {
        let room = try catalog.room("living-rect")
        for opening in room.openings {
            let line = try #require(
                RoomDescriber.describe(room).split(separator: "\n").first { $0.hasPrefix("- \(opening.id), ") })
            #expect(line.contains(String(format: "offset %.2f m from the start of %@", opening.offset, opening.wallID)))
        }
    }

    // MARK: Rule digest

    @Test func digestQuotesThresholdsFromConstants() {
        var constants = RuleConstants.standard
        constants.coffeeTableGapIdeal = 0.43...0.47
        constants.doorApproachDepth = 0.83
        constants.minimumPassageWidth = 0.67
        let text = RuleDigest.text(catalog: .standard, constants: constants)
        #expect(text.contains("0.43–0.47 m"))
        #expect(text.contains("0.83 m"))
        #expect(text.contains("0.67 m"))
        let standard = RuleDigest.text(catalog: .standard, constants: .standard)
        #expect(standard.contains("ideally 0.36–0.46 m and acceptably 0.30–0.51 m"))
        #expect(standard.contains("0.76 m"))
    }

    @Test func digestListsHardRulesFirstThenSoftRulesByWeight() {
        let text = RuleDigest.text(catalog: .standard, constants: .standard)
        let ruleLines = text.split(separator: "\n").filter { $0.hasPrefix("- ") }
        let ids = ruleLines.map { line in String(line.dropFirst(2).prefix { $0 != " " }) }
        let rules = RuleCatalog.standard.rules
        let severities = ids.map { id in rules.first { $0.id.rawValue == id }!.severity }
        let hardCount = severities.prefix { $0 == .hard }.count
        #expect(hardCount == 8)
        #expect(severities.dropFirst(hardCount).allSatisfy { $0 != .hard })
        let weights = severities.dropFirst(hardCount).compactMap(\.weight)
        #expect(weights == weights.sorted(by: >))
        #expect(ids.first == "containment")
    }

    @Test func digestIncludesEveryRuleInTheCatalog() {
        // Core scores every rule whatever the room type, so the digest lists every rule.
        let text = RuleDigest.text(catalog: .standard, constants: .standard)
        let listed = text.split(separator: "\n").filter { $0.hasPrefix("- ") }
        #expect(listed.count == RuleCatalog.standard.rules.count)
        for rule in RuleCatalog.standard.rules {
            #expect(text.contains("- \(rule.id.rawValue) "), "\(rule.id)")
        }
    }

    @Test func digestDescribesRugSizingAsTheRuleMeasuresIt() throws {
        let text = RuleDigest.text(catalog: .standard, constants: .standard)
        let line = try #require(text.split(separator: "\n").first { $0.hasPrefix("- rugSizing ") })
        #expect(line.contains("the nearest wall or fixed feature that blocks the floor"))
        #expect(!line.contains("built-in"))
        #expect(line.contains("overlaps a bed"))
        #expect(line.contains("with no zone, to the lounge seats standing on it"))
        #expect(line.contains("acceptably at least 0.00 m"))
    }

    /// The digest line for `ruleID` under `constants`.
    private func digestLine(_ ruleID: String, constants: RuleConstants = .standard) throws -> Substring {
        let text = RuleDigest.text(catalog: .standard, constants: constants)
        return try #require(text.split(separator: "\n").first { $0.hasPrefix("- \(ruleID) ") })
    }

    @Test func digestDescribesReachingAnItemInTwoStages() throws {
        var constants = RuleConstants.standard
        constants.minimumPassageWidth = 0.64
        constants.accessZoneDepth = 0.57
        constants.sidleWidth = 0.37
        constants.wideBedWidth = 1.33
        let line = try digestLine("passageConnectivity", constants: constants)
        #expect(line.contains("at least 0.64 m wide"), "\(line)")
        // Stage one arrives within half a path's width of the use zone.
        #expect(line.contains("within 0.320 m of"), "\(line)")
        #expect(line.contains("0.57 m deep"), "\(line)")
        #expect(line.contains("as narrow as 0.37 m"), "\(line)")
        #expect(line.contains("only inside"), "\(line)")
        #expect(line.contains("anywhere else"), "\(line)")
        #expect(line.contains("a bed at least 1.33 m wide cannot have a long side against a wall"), "\(line)")
        #expect(line.contains("a doorway's own width does not limit"), "\(line)")
        #expect(line.contains("no door or passage"), "\(line)")
    }

    @Test func digestExplainsHowARuleWithSeveralFindingsScores() throws {
        let text = RuleDigest.text(catalog: .standard, constants: .standard)
        let weight = RuleReport.worstFindingWeight
        #expect(text.contains(String(format: "%.2f × its worst finding + %.2f × the mean", weight, 1 - weight)))
        // Per-window, per-desk and per-zone findings are no longer the whole rule's pass or fail.
        #expect(!text.contains("Pass or fail per"))
        let windows = try digestLine("windowBlocking")
        #expect(windows.contains("Each window scores 1 or 0"), "\(windows)")
    }

    @Test func digestAsksForAMarginAboveEveryRequiredWidth() throws {
        var constants = RuleConstants.standard
        constants.gridCellSize = 0.04
        let text = RuleDigest.text(catalog: .standard, constants: constants)
        #expect(text.contains("to within ±0.020 m"))
        #expect(text.contains("leave at least 0.04 m more than each required width"))
    }

    @Test func digestSaysWalkwaysAreMeasuredInsideTheRoom() throws {
        let walkway = try digestLine("primaryWalkway")
        #expect(walkway.contains("a doorway's own width does not limit"), "\(walkway)")
        #expect(walkway.contains("the main entry the room description names"), "\(walkway)")
    }

    @Test func digestDescribesAlignmentToNearbyWallsAndTheRoom() throws {
        var constants = RuleConstants.standard
        constants.alignmentWallReach = 1.25
        let line = try digestLine("alignment", constants: constants)
        #expect(line.contains("any wall within 1.25 m of its footprint"), "\(line)")
        #expect(line.contains("the room's dominant wall direction"), "\(line)")
        #expect(line.contains("45° steps from the room's main wall direction"), "\(line)")
    }

    @Test func digestSaysAWallItemMayNotCrossAnOpening() throws {
        let line = try digestLine("containment")
        #expect(line.contains("overlap a door, passage or window in that wall"), "\(line)")
    }

    @Test func digestSaysItemsTouchOrStandApartButNeverOverlap() throws {
        var constants = RuleConstants.standard
        constants.containmentTolerance = 0.02
        let line = try digestLine("noOverlap", constants: constants)
        #expect(line.contains("by at most 0.02 m"), "\(line)")
        #expect(line.contains("touching or apart, never overlapping"), "\(line)")
    }

    @Test func digestSaysClosetDoorsAreOpeningsAndClosetFeaturesHaveNoProtectedFront() throws {
        let feature = try digestLine("fixedFeatureClear")
        #expect(feature.contains("closet"), "\(feature)")
        #expect(feature.contains("its front is not kept clear"), "\(feature)")
        let approach = try digestLine("doorApproachClear")
        #expect(approach.contains("closet door"), "\(approach)")
    }

    @Test func digestSaysHowADoorWithoutASwingIsTreated() throws {
        let line = try digestLine("doorSwingClear")
        #expect(line.contains("either end"), "\(line)")
        for style in ["sliding", "pocket", "bifold", "swing outward"] {
            #expect(line.contains(style), "\(style): \(line)")
        }
    }

    @Test func descriptionNamesTheMainEntryWhenTheRoomHasOne() throws {
        var room = try catalog.room("living-rect")
        #expect(!RoomDescriber.describe(room).contains("Main entry"))
        room.mainEntryID = "door-1"
        let text = RoomDescriber.describe(room)
        #expect(text.contains("Main entry: door-1."))
    }

    @Test func digestStatesTheDeskChairThresholds() throws {
        var constants = RuleConstants.standard
        constants.deskChairDistanceIdeal = 0...0.12
        constants.deskChairDistanceAcceptable = 0...0.33
        constants.deskChairAngleIdeal = 0...14
        constants.deskChairAngleAcceptable = 0...44
        let line = try digestLine("deskChairAtDesk", constants: constants)
        for text in [
            "ideally at most 0.12 m", "acceptably at most 0.33 m", "ideally at most 14°", "acceptably at most 44°",
        ] {
            #expect(line.contains(text), "\(text): \(line)")
        }
        #expect(line.contains("seat line"), "\(line)")
        #expect(!line.contains(DeskChairAtDeskRule().rationale), "\(line)")
    }

    @Test func digestStatesTheRouteThroughSeatingThresholds() throws {
        var constants = RuleConstants.standard
        constants.routeInCorridorAcceptable = 0...0.27
        let line = try digestLine("routeAvoidsSeating", constants: constants)
        #expect(line.contains("ideally 0.00 m and acceptably at most 0.27 m"), "\(line)")
        #expect(line.contains("viewing corridor"), "\(line)")
        #expect(line.contains("one entry"), "\(line)")
        #expect(line.contains("a point on a wall are always judged in full"), "\(line)")
        #expect(line.contains("no wider than 0.35 m"), "\(line)")
    }

    @Test func digestStatesTheFrontUseDepths() throws {
        var constants = RuleConstants.standard
        constants.frontUseDepthShelving = 0.78
        constants.frontUseDepthShelvingKnee = 0.63
        constants.frontUseDepthDresser = 1.09
        constants.frontUseDepthDresserKnee = 0.93
        constants.twoTierKneeScore = 0.75
        constants.frontUseDepthSmallTable = 0.42
        constants.frontOpenAcceptableShare = 0.4
        let line = try digestLine("frontIsOpen", constants: constants)
        for text in [
            "0.78 m (scoring 0.75 at 0.63 m and 0 at 0.252 m) for a bookshelf",
            "1.09 m (scoring 0.75 at 0.93 m and 0 at 0.372 m) for a dresser",
            "0.42 m (scoring 0 at 0.168 m) for a side table", "0.60 m (scoring 0 at 0.240 m) for a sofa",
            "at least 40% of it", "coffee tables and ottomans never count", "any other item the seat faces counts",
        ] {
            #expect(line.contains(text), "\(text): \(line)")
        }
    }

    @Test func digestStatesTheSeatFacingTheRoomThresholds() throws {
        var constants = RuleConstants.standard
        constants.seatWallAheadIdeal = 1.3...Double.infinity
        constants.seatWallAheadAcceptable = 0.7...Double.infinity
        constants.seatCenterBehindAcceptable = 0...1.1
        let line = try digestLine("seatFacesRoom", constants: constants)
        #expect(line.contains("ideally at least 1.30 m and acceptably at least 0.70 m"), "\(line)")
        #expect(line.contains("acceptably at most 1.10 m behind it"), "\(line)")
        #expect(line.contains("ideally at most 15° and acceptably at most 30°"), "\(line)")
    }

    @Test func digestStatesTheGroupOpeningThreshold() throws {
        var constants = RuleConstants.standard
        constants.groupClosedShareAcceptable = 0...0.4
        let line = try digestLine("groupOpensToEntry", constants: constants)
        #expect(line.contains("ideally 0% and acceptably at most 40%"), "\(line)")
    }

    /// The sentence quotes `doorClearDepth`'s own two depths and, apart, `doorApproachDepth`: set to differ, each
    /// shows its own value (fix round 2 of Task 6b).
    @Test func digestStatesTheDoorDepthThresholds() throws {
        var constants = RuleConstants.standard
        constants.doorClearDepthIdeal = 1.3...Double.infinity
        constants.doorClearDepthAcceptable = 0.8...Double.infinity
        let line = try digestLine("doorClearDepth", constants: constants)
        #expect(line.contains("ideally at least 1.30 m and acceptably at least 0.80 m"), "\(line)")
        #expect(line.contains("doorApproachClear separately keeps the first 0.76 m clear"), "\(line)")
    }

    @Test func digestStatesTheDoorwayThresholds() throws {
        var constants = RuleConstants.standard
        constants.doorwayClearIdeal = 0.48...Double.infinity
        constants.doorwayClearAcceptable = 0.17...Double.infinity
        let line = try digestLine("doorwayUncrowded", constants: constants)
        #expect(line.contains("ideally at least 0.48 m and acceptably at least 0.17 m away"), "\(line)")
        #expect(line.contains("within 0.76 m of that wall"), "\(line)")
    }

    @Test func digestSaysConversationIsMeasuredBetweenSeatCenters() throws {
        let line = try digestLine("conversationDistance")
        #expect(line.contains("ideally 1.20–2.10 m and acceptably 0.91–2.70 m apart"), "\(line)")
        #expect(line.contains("measured between their centers"), "\(line)")
        #expect(!line.contains("front edges"), "\(line)")
    }

    @Test func digestStatesTheTVViewingRange() throws {
        let line = try digestLine("tvViewingDistance")
        #expect(line.contains("ideally 1.20–1.60 and acceptably 0.73–2.50"), "\(line)")
    }

    @Test func digestSaysTheSidewaysOffsetScalesWithTheSeat() throws {
        let line = try digestLine("seatingFacesFocal")
        #expect(line.contains("ideally at most 25% of the seat's width (at least 0.30 m)"), "\(line)")
        #expect(line.contains("acceptably at most 50% of it (at least 0.60 m)"), "\(line)")
    }

    @Test func digestDescribesEveryStandardRule() {
        let text = RuleDigest.text(catalog: .standard, constants: .standard)
        for rule in RuleCatalog.standard.rules {
            #expect(text.contains("- \(rule.id.rawValue) "), "\(rule.id)")
        }
    }

    // MARK: Furniture table

    @Test func furnitureTableQuotesTypicalSizes() {
        let text = FurnitureTable.text(kinds: [.sofa, .rug])
        let sofa = FurnitureKind.sofa.typicalSize
        #expect(
            text.contains(
                String(
                    format: "- sofa: width %.2f–%.2f m, depth %.2f–%.2f m, height %.2f–%.2f m", sofa.width.lowerBound,
                    sofa.width.upperBound, sofa.depth.lowerBound, sofa.depth.upperBound, sofa.height.lowerBound,
                    sofa.height.upperBound)))
        #expect(text.contains("- rug: "))
        #expect(!text.contains("- bed: "))
    }

    // MARK: Direct layout prompt

    @Test func promptContainsNoImperialUnits() throws {
        for name in catalog.rooms() {
            let room = try catalog.room(name)
            let (instructions, prompt) = DirectLayoutPrompt.build(room: room, brief: brief())
            for text in [instructions, prompt] {
                #expect(!text.contains("′") && !text.contains("″"), "\(name)")
                let imperial = /\d\s*(?:'|"|ft\b|feet\b|foot\b|in\b|inch|inches\b|-inch|-foot)/
                #expect(text.firstMatch(of: imperial) == nil, "\(name): \(text.firstMatch(of: imperial)?.0 ?? "")")
            }
        }
    }

    @Test func promptMentionsEveryKeptItem() throws {
        let room = try catalog.room("living-rect")
        let kept = [
            PlacedItem(
                id: "sofa-kept", kind: .sofa, name: "Gray sofa", size: ItemSize(width: 2.1, depth: 0.92, height: 0.84),
                position: Vec2(x: 2.135, z: 4.42), yawDegrees: 180, placedBy: .user),
            PlacedItem(
                id: "lamp-kept", kind: .floorLamp, name: "Brass lamp",
                size: ItemSize(width: 0.35, depth: 0.35, height: 1.6), position: Vec2(x: 0.4, z: 4.5), yawDegrees: 0,
                placedBy: .user),
        ]
        let (_, prompt) = DirectLayoutPrompt.build(room: room, brief: brief(keptItems: kept))
        #expect(prompt.contains("already placed; do not move or duplicate"))
        for item in kept {
            let line = try #require(prompt.split(separator: "\n").first { $0.contains(item.id) })
            #expect(line.contains(item.name))
            #expect(line.contains(String(format: "(%.2f, %.2f)", item.position.x, item.position.z)))
            #expect(line.contains(String(format: "yaw %.0f", item.yawDegrees)))
            let corners = item.footprint.corners.map(PromptFormat.point)
            #expect(line.contains("footprint corners " + corners.joined(separator: ", ")), "\(line)")
            let front = item.footprint.frontEdge
            #expect(
                line.contains("front edge from \(PromptFormat.point(front.a)) to \(PromptFormat.point(front.b))"),
                "\(line)")
        }
        let (_, none) = DirectLayoutPrompt.build(room: room, brief: brief())
        #expect(!none.contains("sofa-kept"))
    }

    @Test func promptHasItsSectionsInOrder() throws {
        let room = try catalog.room("living-rect")
        let (instructions, prompt) = DirectLayoutPrompt.build(room: room, brief: brief())
        #expect(instructions.contains(Conventions.promptText))
        #expect(instructions.contains("American English"))
        #expect(instructions.contains("they will be measured and checked"))
        let titles = DirectLayoutPrompt.sections(room: room, brief: brief()).map(\.title)
        var cursor = prompt.startIndex
        for title in titles {
            let range = try #require(prompt.range(of: "## \(title)", range: cursor..<prompt.endIndex), "\(title)")
            cursor = range.upperBound
        }
        #expect(prompt.contains(RoomDescriber.describe(room)))
        #expect(prompt.contains(RuleDigest.text(catalog: .standard, constants: .standard)))
        #expect(prompt.contains(brief().text))
        #expect(prompt.contains("media, conversation"))
    }

    @Test func floorItemMeansOneThingThroughoutThePrompt() throws {
        // "Floor item" is mount floor and not a rug; where rugs are meant too, the prompt says so in other words.
        let room = try catalog.room("living-rect")
        let (instructions, prompt) = DirectLayoutPrompt.build(room: room, brief: brief())
        let text = instructions + "\n" + prompt
        #expect(instructions.contains("0 for items that stand or lie on the floor"))
        #expect(!text.contains("0 for floor items"))
        #expect(!text.contains("floor item's footprint, rugs included"))
        let lines = prompt.split(separator: "\n")
        let containment = try #require(lines.first { $0.hasPrefix("- containment ") })
        #expect(containment.contains("every item that stands or lies on the floor (floor items and rugs)"))
        let alignment = try #require(lines.first { $0.hasPrefix("- alignment ") })
        #expect(alignment.contains("every item that stands or lies on the floor (floor items and rugs)"))
        // "Walkway" names only the routes the primaryWalkway rule measures.
        let anchoring = try #require(lines.first { $0.hasPrefix("- wallAnchoring ") })
        #expect(!anchoring.contains("walkway"))
        let deadZone = try #require(lines.first { $0.hasPrefix("- deadZone ") })
        #expect(deadZone.contains("the routes primaryWalkway measures"))
    }

    @Test func passageConnectivitySaysWhatNarrowsAPath() throws {
        let lines = RuleDigest.text(catalog: .standard, constants: .standard).split(separator: "\n")
        let rule = try #require(lines.first { $0.hasPrefix("- passageConnectivity ") })
        #expect(
            rule.contains("walls, fixed features that block the floor and every floor item, however small"), "\(rule)")
        #expect(rule.contains("rugs, wall-mounted items and surface items do not"), "\(rule)")
    }

    @Test func procedureSaysAZoneCannotFaceItsOwnSeat() throws {
        let room = try catalog.room("living-rect")
        let procedure = try #require(
            DirectLayoutPrompt.sections(room: room, brief: brief()).first { $0.id == "procedure" })
        #expect(procedure.body.contains("not one of the zone's own seats"), "\(procedure.body)")
    }

    @Test func goldenPromptMatches() throws {
        let caseURL = repositoryRoot.appending(path: "Evals/cases/living-rect--family-movie-nights.case.json")
        struct CaseFile: Decodable {
            var room: String
            var brief: DesignBrief
        }
        let file = try ContractCoding.decoder.decode(CaseFile.self, from: Data(contentsOf: caseURL))
        let room = try catalog.room(file.room)
        let text =
            DirectLayoutPrompt.caseText(room: room, brief: file.brief) + "=== schema ===\n"
            + "\(DirectLayoutPrompt.schemaText)\n"
        let golden = repositoryRoot.appending(
            path: "Tests/AtelierDesignerTests/Golden/living-rect--family-movie-nights.txt")
        if ProcessInfo.processInfo.environment["ATELIER_UPDATE_GOLDENS"] == "1" {
            try Data(text.utf8).write(to: golden)
        }
        let expected = try String(contentsOf: golden, encoding: .utf8)
        #expect(text == expected, "rewrite with ATELIER_UPDATE_GOLDENS=1 swift test --filter goldenPromptMatches")
    }
}

/// The repository root, found from this file's path.
let repositoryRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()
