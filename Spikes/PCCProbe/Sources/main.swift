// Probes Private Cloud Compute through FoundationModels: availability, context size,
// capabilities, quota, one guided-generation round trip, and one image-attachment call.
// Run the binary inside the built .app from a terminal; results go to stdout.

import CoreGraphics
import CoreText
import Foundation
import FoundationModels

@Generable(description: "Placement of a sofa in a rectangular living room, in meters")
struct SofaPlacement {
    @Guide(description: "Sofa center x, from the west wall", .range(0.0...4.27))
    var centerX: Double
    @Guide(description: "Sofa center z, from the south wall", .range(0.0...4.88))
    var centerZ: Double
    @Guide(description: "Yaw in degrees; 0 means the sofa faces north", .range(0...359))
    var yawDegrees: Int
    @Guide(description: "Distance from the sofa front to the TV wall")
    var viewingDistance: Double
    @Guide(description: "One sentence explaining the choice")
    var rationale: String
}

@Generable(description: "What a top-down floor plan image shows")
struct PlanReading {
    @Guide(description: "Which wall has the door gap", .anyOf(["north", "south", "east", "west"]))
    var doorWall: String
    @Guide(description: "Every text label visible inside the room")
    var labels: [String]
    @Guide(description: "Which wall the item labeled SOFA is against", .anyOf(["north", "south", "east", "west", "none"]))
    var sofaWall: String
}

let roomPrompt = """
    Living room, 4.27 m wide (west to east, x) by 4.88 m deep (south to north, z), ceiling 2.44 m.
    Door: south wall, x from 0.3 to 1.2. Windows: east wall z 1.5 to 2.7, north wall x 1.4 to 2.9.
    The TV is centered on the north wall. Place a 2.2 m wide, 0.95 m deep sofa facing the TV,
    keeping a 0.9 m walkway from the door, and viewing distance between 2.4 and 3.0 m.
    """

func log(_ line: String) {
    print(line)
    fflush(stdout)
}

func timed<T>(_ label: String, _ body: () async throws -> T) async -> T? {
    let clock = ContinuousClock()
    let start = clock.now
    do {
        let value = try await body()
        log("  [\(label)] ok in \(clock.now - start)")
        return value
    } catch {
        log("  [\(label)] FAILED after \(clock.now - start): \(String(reflecting: error))")
        return nil
    }
}

/// Draws a 14×16 ft plan: door gap on the west wall, a SOFA box against the east wall, a TV label on the north wall.
func testPlanImage() -> CGImage? {
    let scale = 120.0, margin = 60.0
    let roomW = 4.27 * scale, roomD = 4.88 * scale
    let width = Int(roomW + 2 * margin), height = Int(roomD + 2 * margin)
    guard
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    // CG origin is bottom-left, so north is up.
    let west = margin, east = margin + roomW, south = margin, north = margin + roomD
    ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
    ctx.setLineWidth(8)
    let doorLow = south + 1.0 * scale, doorHigh = south + 1.9 * scale
    ctx.strokeLineSegments(between: [
        CGPoint(x: west, y: south), CGPoint(x: east, y: south),
        CGPoint(x: east, y: south), CGPoint(x: east, y: north),
        CGPoint(x: east, y: north), CGPoint(x: west, y: north),
        CGPoint(x: west, y: north), CGPoint(x: west, y: doorHigh),
        CGPoint(x: west, y: doorLow), CGPoint(x: west, y: south),
    ])
    ctx.setLineWidth(3)
    let sofa = CGRect(x: east - 0.95 * scale, y: south + 1.3 * scale, width: 0.95 * scale, height: 2.2 * scale)
    ctx.stroke(sofa)
    func label(_ text: String, at point: CGPoint) {
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 28, nil)
        let attributed = NSAttributedString(
            string: text,
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(attributed)
        let bounds = CTLineGetBoundsWithOptions(line, [])
        ctx.textPosition = CGPoint(x: point.x - bounds.width / 2, y: point.y - bounds.height / 2)
        CTLineDraw(line, ctx)
    }
    label("SOFA", at: CGPoint(x: sofa.midX, y: sofa.midY))
    label("TV", at: CGPoint(x: (west + east) / 2, y: north - 30))
    label("RUG", at: CGPoint(x: (west + east) / 2 - 40, y: (south + north) / 2))
    return ctx.makeImage()
}

log("== Drawing Room PCC probe — \(Date.now.formatted(.iso8601))")
log("   macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")

let onDevice = SystemLanguageModel.default
log("\n-- On-device model (for comparison)")
log("  availability: \(onDevice.availability)")
do {
    let size = onDevice.contextSize
    log("  contextSize: \(size)")
}

let pcc = PrivateCloudComputeLanguageModel()
log("\n-- Private Cloud Compute model")
log("  availability: \(pcc.availability)")
log("  quotaUsage: \(String(reflecting: pcc.quotaUsage))")
let capabilities: [(String, LanguageModelCapabilities.Capability)] = [
    ("vision", .vision), ("guidedGeneration", .guidedGeneration),
    ("reasoning", .reasoning), ("toolCalling", .toolCalling),
]
for (name, capability) in capabilities {
    log("  capability \(name): \(pcc.capabilities.contains(capability))")
}
if let size = await timed("contextSize", { try await pcc.contextSize }) {
    log("  contextSize: \(size)")
}
if let languages = await timed("supportedLanguages", { try await pcc.supportedLanguages }) {
    log("  supportedLanguages: \(languages.count) — includes en-US: \(languages.contains(Locale.Language(identifier: "en-US")))")
}

guard pcc.isAvailable else {
    log("\nPCC unavailable; skipping generation tests.")
    exit(1)
}

log("\n-- Plain text round trip")
let textSession = LanguageModelSession(model: pcc, instructions: "Answer in one short sentence.")
if let reply = await timed("respond(text)", { try await textSession.respond(to: "What is 17 × 23?") }) {
    log("  reply: \(reply.content)")
    log("  usage: \(String(reflecting: reply.usage))")
}

log("\n-- Guided generation (@Generable SofaPlacement)")
let designSession = LanguageModelSession(
    model: pcc,
    instructions: "You are an interior designer. Use American English. Coordinates are meters.")
if let placement = await timed("respond(SofaPlacement)", {
    try await designSession.respond(to: roomPrompt, generating: SofaPlacement.self)
}) {
    let p = placement.content
    log("  centerX=\(p.centerX) centerZ=\(p.centerZ) yaw=\(p.yawDegrees) viewing=\(p.viewingDistance)")
    log("  rationale: \(p.rationale)")
    // Sanity: sofa facing north (yaw 0) with its front toward z = 4.88 means viewing ≈ 4.88 - (centerZ + 0.475).
    let impliedViewing = 4.88 - (p.centerZ + 0.475)
    log("  implied viewing distance if facing north: \(String(format: "%.2f", impliedViewing)) m")
    log("  usage: \(String(reflecting: placement.usage))")
}

log("\n-- Image attachment (expected: door west, sofa east, labels SOFA/TV/RUG)")
if let image = testPlanImage() {
    let visionSession = LanguageModelSession(
        model: pcc, instructions: "You read architectural floor plans. North is at the top of the image.")
    if let reading = await timed("respond(PlanReading)", {
        try await visionSession.respond(generating: PlanReading.self) {
            "Read this top-down floor plan."
            Attachment(image)
        }
    }) {
        let r = reading.content
        log("  doorWall=\(r.doorWall) sofaWall=\(r.sofaWall) labels=\(r.labels)")
        log("  correct: door=\(r.doorWall == "west") sofa=\(r.sofaWall == "east")")
    }
} else {
    log("  could not render test image")
}

log("\n  quotaUsage after: \(String(reflecting: pcc.quotaUsage))")
log("== done")
