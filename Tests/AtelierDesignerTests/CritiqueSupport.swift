import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import Synchronization

@testable import AtelierDesigner

/// Candidate layouts for the critique loop's tests, made from the `living-rect` fixtures: every candidate is valid
/// and keeps the person's sofa, locked.
struct CritiqueFixture {
    var room: PreparedRoom
    var brief: DesignBrief
    var candidates: [CritiqueCandidate]
    /// The kept sofa's ID.
    var keptItemID = "sofa-1"

    var ids: [String] { candidates.map(\.id) }

    /// The valid `living-rect` variants the candidates are made from, in order.
    static let variants = ["good", "plant-beside-door", "armchair-askew", "legroom-38-cm", "no-lamps"]

    /// `candidates` of the variants, each with its sofa kept and locked, and IDs `candidate-a`, `candidate-b`, …;
    /// with `keepsSofa` false, nothing is kept.
    static func livingRect(candidates count: Int, keepsSofa: Bool = true) throws -> CritiqueFixture {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try PreparedRoom(catalog.room("living-rect"))
        var kept: [PlacedItem] = []
        let candidates = try variants.prefix(count).enumerated().map { index, variant in
            var layout = try catalog.layout(room: "living-rect", variant: variant)
            if keepsSofa, let sofa = layout.items.firstIndex(where: { $0.id == "sofa-1" }) {
                layout.items[sofa].locked = true
                layout.items[sofa].placedBy = .user
                if kept.isEmpty { kept = [layout.items[sofa]] }
            }
            let id = "candidate-\(Character(UnicodeScalar(UInt8(97 + index))))"
            return CritiqueCandidate(id: id, layout: try layout.validated(in: room.room), profile: nil)
        }
        let brief = DesignBrief(
            text: "Movies every night, and a corner to read in. We keep our sofa.", roomType: .livingRoom,
            requiredZones: [.media], requiredKinds: [.sofa, .tv], keptItems: kept)
        return CritiqueFixture(room: room, brief: brief, candidates: candidates)
    }
}

extension CritiqueLoop {
    /// A loop on `model`, named `scripted`, billed to nothing, attaching no plan.
    static func scripted(
        _ model: ScriptedLanguageModel, accounting: CallAccounting = .uncounted,
        planImages: (any PlanImageProviding)? = nil
    ) -> CritiqueLoop {
        CritiqueLoop(
            modelName: "scripted", model: model, billing: .none, attachPlanImages: planImages != nil,
            planImages: planImages, accounting: accounting)
    }
}

/// Answers for the critique loop's tests.
enum CritiqueAnswers {
    /// A review that keeps the candidate as it is.
    static let keep = #"{"keep": true, "rationale": "It works as it is.", "revisions": []}"#

    /// A review proposing `revisions`, each a JSON object.
    static func revise(_ revisions: String..., rationale: String = "Revise it.") -> String {
        #"{"keep": false, "rationale": "\#(rationale)", "revisions": [\#(revisions.joined(separator: ", "))]}"#
    }

    static func move(_ itemID: String, _ x: Double, _ z: Double) -> String {
        #"{"operation": "move", "itemID": "\#(itemID)", "x": \#(x), "z": \#(z)}"#
    }

    static func rotate(_ itemID: String, _ yaw: Double) -> String {
        #"{"operation": "rotate", "itemID": "\#(itemID)", "yawDegrees": \#(yaw)}"#
    }

    static func remove(_ itemID: String) -> String {
        #"{"operation": "remove", "itemID": "\#(itemID)"}"#
    }

    static func choose(_ id: String, rationale: String = "Balanced.") -> String {
        #"{"candidateID": "\#(id)", "rationale": "\#(rationale)"}"#
    }
}

/// A value behind a lock that an escaping closure may capture.
final class Locked<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>

    init(_ value: Value) {
        mutex = Mutex(value)
    }

    func withLock<Result: Sendable>(_ body: (inout Value) -> Result) -> Result {
        mutex.withLock { value in body(&value) }
    }
}
