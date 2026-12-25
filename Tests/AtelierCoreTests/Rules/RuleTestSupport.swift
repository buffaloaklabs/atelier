import Foundation
import Synchronization

@testable import AtelierCore

let fixtureCatalog = FixtureCatalog(root: fixturesRoot)

/// Every fixture room but `bedroom-closets` and `bedroom-closet-shelves`, the two with closets (decisions 1319 and
/// 1812).
let fixtureRoomsWithoutClosets = fixtureCatalog.rooms().filter { !$0.hasPrefix("bedroom-closet") }

/// Every fixture room but `dining-cabinets`, the one with cabinetry (decision 1367).
let fixtureRoomsWithoutCabinetry = fixtureCatalog.rooms().filter { $0 != "dining-cabinets" }

/// The standard catalog's report on a fixture layout, evaluated once per test run.
func fixtureReport(_ room: String, _ variant: String) throws -> RuleReport {
    let key = "\(room)/\(variant)"
    if let cached = reportCache.withLock({ $0[key] }) { return cached }
    let validRoom = try fixtureCatalog.room(room)
    let layout = try fixtureCatalog.layout(room: room, variant: variant)
    let report = RuleCatalog.standard.evaluate(room: validRoom, layout: layout)
    reportCache.withLock { $0[key] = report }
    return report
}

private let reportCache = Mutex<[String: RuleReport]>([:])

/// The rule context for a fixture layout.
func fixtureContext(_ room: String, _ variant: String) throws -> RuleContext {
    let validRoom = try fixtureCatalog.room(room)
    let layout = try fixtureCatalog.layout(room: room, variant: variant)
    return RuleContext(room: validRoom, layout: layout)
}

extension RuleReport {
    func findings(_ id: RuleID) -> [RuleFinding] {
        findings.filter { $0.ruleID == id }
    }

    func failures(_ id: RuleID) -> [RuleFinding] {
        findings(id).filter { $0.status == .fail }
    }

    /// The IDs of the hard rules with at least one failing finding, sorted.
    var failingHardRules: [String] {
        Set(findings.filter { $0.severity == .hard && $0.status == .fail }.map(\.ruleID.rawValue)).sorted()
    }

    func summary(_ id: RuleID) -> RuleSummary? {
        summaries.first { $0.ruleID == id }
    }

    /// The rule's contribution to the soft score: the mean of its applicable findings' scores.
    func score(_ id: RuleID) -> Double? {
        summary(id)?.score
    }
}

/// A floor item with a given height and elevation, for collision tests.
func makeItem(
    id: String,
    kind: FurnitureKind,
    size: ItemSize,
    position: Vec2,
    yawDegrees: Double = 0,
    elevation: Double = 0,
    mount: Mount = .floor,
    zoneID: String? = nil
) -> PlacedItem {
    PlacedItem(
        id: id, kind: kind, name: id, size: size, position: position, yawDegrees: yawDegrees, elevation: elevation,
        mount: mount, placedBy: .designer, zoneID: zoneID)
}

/// A rule report reduced for a golden file: the header, one line per rule summary (the rule's ID, status, score and
/// counts; its name and severity come from the catalog), and one line per finding that did not pass, with its
/// measurements and without overlays. Full reports come from `atelier check --json`.
func goldenText(_ report: RuleReport) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    func line(_ object: some Encodable) throws -> String {
        String(decoding: try encoder.encode(object), as: UTF8.self)
    }
    struct Finding: Encodable {
        var ruleID: RuleID
        var status: RuleFinding.Status
        var score: Double?
        var itemIDs: [String]?
        var openingIDs: [String]?
        var featureIDs: [String]?
        var message: String
        var measurements: [RuleMeasurement]?
    }
    // One short string per rule (decision 295): "frontIsOpen: fail 0.125, 4 findings, 2 failing", the count of findings
    // only when it is not 1 and of failures only when there are any. A summary as a JSON object took two thirds of the
    // goldens' bytes.
    let summaries = try report.summaries.map { summary in
        var text = "\(summary.ruleID.rawValue): \(summary.status.rawValue)"
        if let score = summary.score { text += " " + (try line(score)) }
        if summary.findingCount != 1 { text += ", \(summary.findingCount) findings" }
        if summary.failureCount > 0 { text += ", \(summary.failureCount) failing" }
        return try line(text)
    }
    let findings = try report.findings.filter { $0.status != .pass }.map { finding in
        try line(
            Finding(
                ruleID: finding.ruleID, status: finding.status, score: finding.score,
                itemIDs: finding.itemIDs.isEmpty ? nil : finding.itemIDs,
                openingIDs: finding.openingIDs.isEmpty ? nil : finding.openingIDs,
                featureIDs: finding.featureIDs.isEmpty ? nil : finding.featureIDs, message: finding.message,
                measurements: finding.measurements.isEmpty ? nil : finding.measurements))
    }
    func list(_ lines: [String]) -> String {
        lines.isEmpty ? "[]" : "[\n    " + lines.joined(separator: ",\n    ") + "\n  ]"
    }
    return """
        {
          "hardFailureCount" : \(report.hardFailureCount),
          "isValid" : \(report.isValid),
          "softScore" : \(try line(report.softScore)),
          "summaries" : \(list(summaries)),
          "findings" : \(list(findings))
        }

        """
}
