import Foundation

/// A desk has at least 0.91 m of clear floor behind its chair side, measured from its front edge to the nearest wall
/// or item other than the desk and its chair.
public struct DeskChairClearanceRule: DesignRule {
    public let id: RuleID = "deskChairClearance"
    public let name = "Desk chair clearance"
    public let severity = Severity.soft(weight: 2)
    public let rationale = "A desk chair needs room to roll back and for a person to stand up and step away."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let desks = context.layout.items.filter { $0.kind == .desk && $0.mount == .floor }
        guard !desks.isEmpty else { return [notApplicable("No desk.")] }
        return desks.map { desk in
            let box = desk.footprint
            let chair = AccessPoint.chair(at: desk, among: context.layout.items)
            let ignoring = Set([desk.id] + (chair.map { [$0.id] } ?? []))
            let clear = context.clearDistance(from: box.frontEdge, direction: box.forward, ignoring: ignoring)
            let measurement = RuleMeasurement(
                key: "clearBehind", name: "clear behind the chair side", value: clear, unit: .meters,
                ideal: constants.deskChairClearanceIdeal, acceptable: constants.deskChairClearanceAcceptable)
            return scored(
                "\(desk.name) has \(measurement.described) clear behind its chair side.",
                itemIDs: [desk.id] + (chair.map { [$0.id] } ?? []), measurements: [measurement],
                overlays: [
                    Overlay(
                        .shape(box.zone(inFront: min(clear, constants.deskChairClearanceIdeal.lowerBound)).shape),
                        kind: .clearance)
                ])
        }
    }
}

extension DeskChairClearanceRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "clearBehind", unit: .meters, ideal: c.deskChairClearanceIdeal,
                acceptable: c.deskChairClearanceAcceptable,
                constants: ["deskChairClearanceIdeal", "deskChairClearanceAcceptable"])
        ]
    }

    public var constantsRead: [String] {
        ["deskChairClearanceIdeal", "deskChairClearanceAcceptable"] + ContextConstants.sweeps
    }
}
