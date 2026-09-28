import Foundation

@testable import AtelierCore

let fixtureCatalog = FixtureCatalog(root: fixturesRoot)

/// The standard catalog's report on a fixture layout.
func fixtureReport(_ room: String, _ variant: String) throws -> RuleReport {
    let validRoom = try fixtureCatalog.room(room)
    let layout = try fixtureCatalog.layout(room: room, variant: variant)
    return RuleCatalog.standard.evaluate(room: validRoom, layout: layout)
}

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
