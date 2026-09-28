import CoreGraphics
import Foundation
import FoundationModels

struct Check: Codable, Sendable {
    var name: String
    var passed: Bool
    var detail: String?
}

/// One prepared trial: the prompt every contender sees, plus a scorer for the reply.
struct Trial: Sendable {
    var instructions: String
    var prompt: String
    var image: CGImage?
    var run: @Sendable (Contender, String) async throws -> (rawJSON: String, usage: Usage, checks: [Check])
}

enum BakeoffCase: String, CaseIterable, Sendable {
    case placement, planReading, critique, editParse

    func trial(_ index: Int) -> Trial {
        var rng = SeededRNG(seed: seedSalt &* 1_000_003 &+ UInt64(index) &* 7919)
        switch self {
        case .placement: return placementTrial(&rng)
        case .planReading: return planReadingTrial(&rng)
        case .critique: return critiqueTrial(index, &rng)
        case .editParse: return editParseTrial(index)
        }
    }

    /// `String.hashValue` is randomized per process, so seeds come from a stable per-case salt instead.
    private var seedSalt: UInt64 {
        switch self {
        case .placement: 0x1001
        case .planReading: 0x2002
        case .critique: 0x3003
        case .editParse: 0x4004
        }
    }
}

/// Builds a `Trial` whose `run` generates `T` with the given contender and scores it.
private func makeTrial<T: Generable & Sendable>(
    _ type: T.Type, instructions: String, prompt: String, image: CGImage? = nil,
    score: @escaping @Sendable (T) -> [Check]
) -> Trial {
    Trial(instructions: instructions, prompt: prompt, image: image) { contender, key in
        let generation = try await contender.generate(
            T.self, instructions: instructions, prompt: prompt, image: image, anthropicKey: key)
        return (generation.rawJSON, generation.usage, score(generation.value))
    }
}

private let designerInstructions = """
    You are an interior designer who is exact about measurements. Use American English. \
    Answer only with the requested structure.
    """

// MARK: - Placement: compute a sofa pose that satisfies numeric rules

@Generable(description: "Placement of a sofa")
struct SofaPlacement: Sendable {
    @Guide(description: "Sofa footprint center x, meters")
    var centerX: Double
    @Guide(description: "Sofa footprint center z, meters")
    var centerZ: Double
    @Guide(description: "Direction the sofa's front faces, degrees")
    var yawDegrees: Double
    @Guide(description: "Your computed distance from the sofa's front edge to the TV wall, meters")
    var viewingDistance: Double
    @Guide(description: "One sentence explaining the placement")
    var rationale: String
}

private func placementTrial(_ rng: inout SeededRNG) -> Trial {
    while true {
        let width = rng.meters(3.8...5.5), depth = rng.meters(4.2...6.0)
        let tvWall = Wall.allCases.randomElement(using: &rng)!
        let doorWall = Wall.allCases.filter { $0 != tvWall }.randomElement(using: &rng)!
        let doorWallLength = doorWall.isNorthSouth ? width : depth
        let door = Door(wall: doorWall, start: rng.meters(0.2...(doorWallLength - 1.1)))
        let sofaWidth = rng.meters(1.9...2.3), sofaDepth = rng.meters(0.85...1.0)
        let zone = door.clearanceZone(roomWidth: width, roomDepth: depth)

        func pose(viewing: Double) -> (x: Double, z: Double) {
            let toCenter = viewing + sofaDepth / 2
            switch tvWall {
            case .north: return (width / 2, depth - toCenter)
            case .south: return (width / 2, toCenter)
            case .east: return (width - toCenter, depth / 2)
            case .west: return (toCenter, depth / 2)
            }
        }
        // Only keep rooms where a valid answer exists.
        let feasible = stride(from: 2.4, through: 3.0, by: 0.05).contains { viewing in
            let p = pose(viewing: viewing)
            let fp = footprint(centerX: p.x, centerZ: p.z, width: sofaWidth, depth: sofaDepth, yaw: tvWall.facingYaw)
            return fp.inside(width: width, depth: depth) && !fp.intersects(zone)
        }
        guard feasible else { continue }

        let prompt = """
            \(conventions)

            Room: \(fmt(width)) m wide (x) by \(fmt(depth)) m deep (z).
            A TV is mounted at the center of the \(tvWall.rawValue) wall.
            \(door.description). The area 0.9 m deep in front of the opening, across its full width, must stay clear.
            Sofa: \(fmt(sofaWidth)) m wide, \(fmt(sofaDepth)) m deep.

            Place the sofa so that all of these hold:
            1. It faces the TV.
            2. Its footprint is entirely inside the room.
            3. The distance from its front edge to the TV wall is between 2.40 and 3.00 m.
            4. Its center is within 0.30 m of the TV's center, measured along the TV wall.
            5. Its footprint does not overlap the door clearance area.
            Report the viewing distance you computed.
            """
        return makeTrial(SofaPlacement.self, instructions: designerInstructions, prompt: prompt) { p in
            let fp = footprint(centerX: p.centerX, centerZ: p.centerZ, width: sofaWidth, depth: sofaDepth, yaw: p.yawDegrees)
            let toWall: Double =
                switch tvWall {
                case .north: depth - p.centerZ
                case .south: p.centerZ
                case .east: width - p.centerX
                case .west: p.centerX
                }
            let viewing = toWall - sofaDepth / 2
            let alongOffset = tvWall.isNorthSouth ? abs(p.centerX - width / 2) : abs(p.centerZ - depth / 2)
            return [
                Check(
                    name: "facesTV", passed: angleDifference(p.yawDegrees, tvWall.facingYaw) <= 5,
                    detail: "yaw \(fmt(p.yawDegrees)) vs \(fmt(tvWall.facingYaw))"),
                Check(name: "insideRoom", passed: fp.inside(width: width, depth: depth)),
                Check(name: "viewingInRange", passed: (2.395...3.005).contains(viewing), detail: "actual \(fmt(viewing))"),
                Check(name: "centeredOnTV", passed: alongOffset <= 0.305, detail: "offset \(fmt(alongOffset))"),
                Check(name: "doorClear", passed: !fp.intersects(zone)),
                Check(
                    name: "claimAccurate", passed: abs(p.viewingDistance - viewing) <= 0.1,
                    detail: "claimed \(fmt(p.viewingDistance)) actual \(fmt(viewing))"),
            ]
        }
    }
}

// MARK: - Plan reading: extract structure from a rendered floor plan image

@Generable(description: "What a top-down floor plan shows")
struct PlanReading: Sendable {
    @Guide(description: "Wall with the door opening", .anyOf(["north", "east", "south", "west"]))
    var doorWall: String
    @Guide(description: "Wall the box labeled SOFA is against", .anyOf(["north", "east", "south", "west"]))
    var sofaWall: String
    @Guide(description: "Every text label inside the room, exactly as written")
    var labels: [String]
}

private func planReadingTrial(_ rng: inout SeededRNG) -> Trial {
    let width = rng.meters(3.6...5.5), depth = rng.meters(4.0...6.0)
    let doorWall = Wall.allCases.randomElement(using: &rng)!
    let door = Door(wall: doorWall, start: rng.meters(0.3...((doorWall.isNorthSouth ? width : depth) - 1.3)))
    let sofaWall = Wall.allCases.filter { $0 != doorWall }.randomElement(using: &rng)!
    let sofaLength = 2.0, sofaDepth = 0.9
    let sofa: Rect =
        switch sofaWall {
        case .north: Rect(minX: width / 2 - sofaLength / 2, maxX: width / 2 + sofaLength / 2, minZ: depth - sofaDepth, maxZ: depth)
        case .south: Rect(minX: width / 2 - sofaLength / 2, maxX: width / 2 + sofaLength / 2, minZ: 0, maxZ: sofaDepth)
        case .east: Rect(minX: width - sofaDepth, maxX: width, minZ: depth / 2 - sofaLength / 2, maxZ: depth / 2 + sofaLength / 2)
        case .west: Rect(minX: 0, maxX: sofaDepth, minZ: depth / 2 - sofaLength / 2, maxZ: depth / 2 + sofaLength / 2)
        }
    // Extra labeled boxes in the room's interior, kept off the sofa and the door zone.
    var boxes = [PlanBox(label: "SOFA", rect: sofa)]
    let zone = door.clearanceZone(roomWidth: width, roomDepth: depth)
    let extras = ["TV", "RUG", "LAMP", "CHAIR", "DESK"].shuffled(using: &rng).prefix(Int.random(in: 1...3, using: &rng))
    for label in extras {
        for _ in 0..<50 {
            let x = rng.meters(1.0...(width - 1.0)), z = rng.meters(1.0...(depth - 1.0))
            let rect = Rect(minX: x - 0.4, maxX: x + 0.4, minZ: z - 0.3, maxZ: z + 0.3)
            if !boxes.contains(where: { $0.rect.intersects(rect) }) && !rect.intersects(zone) {
                boxes.append(PlanBox(label: label, rect: rect))
                break
            }
        }
    }
    let expectedLabels = Set(boxes.map(\.label))
    let image = renderPlan(roomWidth: width, roomDepth: depth, door: door, boxes: boxes)
    let prompt = "Read this top-down floor plan. North is at the top of the image. Walls are thick black lines; the door is a gap in a wall with a thin swing arc."
    return makeTrial(PlanReading.self, instructions: "You read architectural floor plans precisely.", prompt: prompt, image: image) { r in
        let got = Set(r.labels.map { $0.uppercased().trimmingCharacters(in: .whitespaces) })
        return [
            Check(name: "doorWall", passed: r.doorWall == doorWall.rawValue, detail: "said \(r.doorWall), truth \(doorWall.rawValue)"),
            Check(name: "sofaWall", passed: r.sofaWall == sofaWall.rawValue, detail: "said \(r.sofaWall), truth \(sofaWall.rawValue)"),
            Check(name: "labels", passed: got == expectedLabels, detail: "said \(got.sorted()), truth \(expectedLabels.sorted())"),
        ]
    }
}

// MARK: - Critique: find the one violated rule in a layout given as JSON

@Generable(description: "Critique of a living room layout")
struct CritiqueAnswer: Sendable {
    @Guide(
        description: "The rule the layout violates, or none",
        .anyOf(["viewingDistance", "centeredOnFocal", "coffeeTableGap", "rugUnderSofa", "doorClearance", "none"]))
    var violatedRule: String
    @Guide(description: "IDs of the items involved in the violation; empty if none")
    var itemIDs: [String]
    @Guide(description: "One or two sentences with the measurement that shows the problem")
    var explanation: String
}

private let critiqueDefects = ["viewingDistance", "centeredOnFocal", "coffeeTableGap", "rugUnderSofa", "doorClearance", "none"]

private func critiqueTrial(_ index: Int, _ rng: inout SeededRNG) -> Trial {
    let defect = critiqueDefects[index % critiqueDefects.count]
    let width = rng.meters(4.3...5.2), depth = rng.meters(4.8...5.25)
    let door = Door(wall: .south, start: width - 1.2)
    var sofaFront = 2.3  // z of the sofa's front edge; its back sits 1.35 m from the south wall
    var groupShiftX = 0.0
    var tableGap = 0.43
    var rugUnder = 0.25  // how far the rug runs under the sofa, past its front edge
    var plant = (x: 0.35, z: depth - 0.35)
    switch defect {
    case "viewingDistance": sofaFront = depth - 1.9
    case "centeredOnFocal": groupShiftX = 0.8
    case "coffeeTableGap": tableGap = 0.85
    case "rugUnderSofa": rugUnder = -0.3
    case "doorClearance": plant = (width - 0.75, 0.45)
    default: break
    }
    let cx = width / 2 + groupShiftX
    let tableZ = sofaFront + tableGap + 0.3
    func item(_ id: String, _ type: String, _ x: Double, _ z: Double, yaw: Double, _ w: Double, _ d: Double) -> [String: Any] {
        func r(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
        return ["id": id, "type": type, "centerX": r(x), "centerZ": r(z), "yawDegrees": yaw, "width": w, "depth": d]
    }
    let items: [[String: Any]] = [
        item("tv-1", "wall-mounted TV", width / 2, depth - 0.05, yaw: 180, 1.25, 0.1),
        item("sofa-1", "sofa", cx, sofaFront - 0.475, yaw: 0, 2.2, 0.95),
        item("coffee-table-1", "coffee table", cx, tableZ, yaw: 0, 1.2, 0.6),
        item("rug-1", "area rug", cx, sofaFront - rugUnder + 0.9, yaw: 0, 2.4, 1.8),
        item("armchair-1", "armchair", cx - 1.45, tableZ, yaw: 90, 0.8, 0.8),
        item("plant-1", "floor plant", plant.x, plant.z, yaw: 0, 0.5, 0.5),
    ]
    let json = String(decoding: try! JSONSerialization.data(withJSONObject: items, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self)
    let prompt = """
        \(conventions)

        Room: \(fmt(width)) m wide (x) by \(fmt(depth)) m deep (z). \(door.description).
        The TV is the room's focal point.

        Rules:
        - viewingDistance: the distance from the sofa's front edge to the TV wall is 2.40–3.00 m.
        - centeredOnFocal: the sofa's center is within 0.30 m of the TV's center, measured along the TV wall.
        - coffeeTableGap: the gap between the sofa's front edge and the coffee table's nearest edge is 0.40–0.46 m.
        - rugUnderSofa: the rug extends at least 0.15 m under the sofa, past the sofa's front edge toward its back.
        - doorClearance: no item overlaps the area 0.9 m deep in front of the door opening, across its full width.

        Items:
        \(json)

        At most one rule is violated. Measure each rule from the coordinates and report which one fails, or none.
        """
    return makeTrial(CritiqueAnswer.self, instructions: designerInstructions, prompt: prompt) { answer in
        [Check(name: "rule", passed: answer.violatedRule == defect, detail: "said \(answer.violatedRule), truth \(defect)")]
    }
}

// MARK: - Edit parsing: turn a spoken command plus gaze target into one edit operation

@Generable(description: "One edit operation on the room design")
struct EditCommand: Sendable {
    @Guide(description: "Kind of edit", .anyOf(["move", "rotate", "swap", "add", "remove", "lock", "alternative"]))
    var kind: String
    @Guide(description: "ID of the item being edited; \"none\" when adding a new item")
    var targetID: String
    @Guide(description: "ID of the item or opening the edit is relative to, or \"none\"")
    var referenceID: String
    @Guide(description: "Direction of a move relative to the reference", .anyOf(["toward", "away", "none"]))
    var direction: String
    @Guide(description: "Move distance in meters; 0 if not a move")
    var distanceMeters: Double
    @Guide(description: "Rotation in degrees, positive clockwise seen from above; 0 if not a fixed rotation")
    var degrees: Double
    @Guide(description: "ID of the item the target should turn to face, or \"none\"")
    var faceTargetID: String
    @Guide(description: "Type of item to add, or \"none\"")
    var newItemType: String
}

private struct EditExpectation: Sendable {
    var utterance: String
    var gaze: String?
    var checks: @Sendable (EditCommand) -> [Check]
}

private let editScene = """
    Room: 4.60 m wide (x) by 5.20 m deep (z).
    Openings: door-1 (south wall, x 3.40–4.30), window-east (east wall, z 2.00–3.20), window-north (north wall, x 0.40–1.60).
    Items:
    - tv-1: wall-mounted TV at (2.30, 5.15), facing south
    - sofa-1: sofa at (2.30, 1.80), facing north toward tv-1
    - coffee-table-1: coffee table at (2.30, 2.75)
    - armchair-1: armchair at (0.90, 2.75), facing east
    - rug-1: area rug at (2.30, 2.60)
    - lamp-1: floor lamp at (4.10, 3.60)
    """

private func is_(_ name: String, _ got: String, _ want: String) -> Check {
    Check(name: name, passed: got == want, detail: "got \(got), want \(want)")
}

private func near(_ name: String, _ got: Double, _ want: Double, tolerance: Double) -> Check {
    Check(name: name, passed: abs(got - want) <= tolerance, detail: "got \(fmt(got)), want \(fmt(want))")
}

private let editExpectations: [EditExpectation] = [
    EditExpectation(utterance: "move that a foot closer to the window", gaze: "lamp-1") { c in
        [is_("kind", c.kind, "move"), is_("target", c.targetID, "lamp-1"), is_("reference", c.referenceID, "window-east"),
         is_("direction", c.direction, "toward"), near("distance", c.distanceMeters, 0.3048, tolerance: 0.03)]
    },
    EditExpectation(utterance: "rotate this 90 degrees", gaze: "armchair-1") { c in
        [is_("kind", c.kind, "rotate"), is_("target", c.targetID, "armchair-1"), near("degrees", abs(c.degrees), 90, tolerance: 0.5)]
    },
    EditExpectation(utterance: "get rid of the rug", gaze: nil) { c in
        [is_("kind", c.kind, "remove"), is_("target", c.targetID, "rug-1")]
    },
    EditExpectation(utterance: "swap this for something smaller", gaze: "coffee-table-1") { c in
        [is_("kind", c.kind, "swap"), is_("target", c.targetID, "coffee-table-1")]
    },
    EditExpectation(utterance: "keep the sofa exactly where it is", gaze: nil) { c in
        [is_("kind", c.kind, "lock"), is_("target", c.targetID, "sofa-1")]
    },
    EditExpectation(utterance: "add a side table next to that", gaze: "armchair-1") { c in
        [is_("kind", c.kind, "add"), is_("reference", c.referenceID, "armchair-1"),
         Check(name: "newItemType", passed: c.newItemType.lowercased().contains("table"), detail: c.newItemType)]
    },
    EditExpectation(utterance: "push the sofa back six inches", gaze: nil) { c in
        [is_("kind", c.kind, "move"), is_("target", c.targetID, "sofa-1"), is_("reference", c.referenceID, "tv-1"),
         is_("direction", c.direction, "away"), near("distance", c.distanceMeters, 0.1524, tolerance: 0.02)]
    },
    EditExpectation(utterance: "show me a different option for this", gaze: "lamp-1") { c in
        [is_("kind", c.kind, "alternative"), is_("target", c.targetID, "lamp-1")]
    },
    EditExpectation(utterance: "move the armchair two feet away from the door", gaze: nil) { c in
        [is_("kind", c.kind, "move"), is_("target", c.targetID, "armchair-1"), is_("reference", c.referenceID, "door-1"),
         is_("direction", c.direction, "away"), near("distance", c.distanceMeters, 0.6096, tolerance: 0.03)]
    },
    EditExpectation(utterance: "turn this to face the TV", gaze: "armchair-1") { c in
        [is_("kind", c.kind, "rotate"), is_("target", c.targetID, "armchair-1"), is_("faceTarget", c.faceTargetID, "tv-1")]
    },
]

private func editParseTrial(_ index: Int) -> Trial {
    let expectation = editExpectations[index % editExpectations.count]
    let instructions = """
        You convert a spoken edit command for a room design into exactly one edit operation. \
        "this", "that" and "it" refer to the item the user is looking at, given as the gaze target. \
        Use item and opening IDs exactly as listed. One foot is 0.3048 m and one inch is 0.0254 m. \
        Use American English.
        """
    let prompt = """
        \(editScene)

        Gaze target: \(expectation.gaze ?? "none")
        Command: "\(expectation.utterance)"
        """
    return makeTrial(EditCommand.self, instructions: instructions, prompt: prompt, score: expectation.checks)
}
