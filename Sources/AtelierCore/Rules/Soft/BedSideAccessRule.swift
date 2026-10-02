import Foundation

/// Each accessed side of a bed has at least 0.61 m of clear floor beside it, and its foot at least 0.76 m.
///
/// The accessed sides are the bed's access points: both long sides of a bed at least 1.3 m wide, the more open side
/// of a narrower one. A side is measured along the half of its length toward the foot, where a person gets in; the
/// head half is where nightstands belong. The finding scores the worst side.
public struct BedSideAccessRule: DesignRule {
    public let id: RuleID = "bedSideAccess"
    public let name = "Bed side access"
    public let severity = Severity.soft(weight: 3)
    public let rationale = "Getting in and out of bed, and making it, needs room along each side used and at the foot."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let beds = context.layout.items.filter { $0.kind == .bed && $0.mount == .floor }
        guard !beds.isEmpty else { return [notApplicable("No bed.")] }
        return beds.map { bed in
            let box = bed.footprint
            let sides = context.accessPoints.filter { $0.itemID == bed.id }.map(\.side).sorted()
            var measurements = sides.compactMap { side -> RuleMeasurement? in
                let footHalf: Segment
                let direction: Vec2
                switch side {
                case .left:
                    footHalf = box.leftFootHalf
                    direction = -box.right
                case .right:
                    footHalf = box.rightFootHalf
                    direction = box.right
                case .front, .back:
                    return nil
                }
                return RuleMeasurement(
                    key: "sideClearance", name: "clear beside the \(side.rawValue) side",
                    value: context.clearDistance(from: footHalf, direction: direction, ignoring: [bed.id]),
                    unit: .meters, ideal: constants.bedSideIdeal, acceptable: constants.bedSideAcceptable)
            }
            measurements.append(
                RuleMeasurement(
                    key: "footClearance", name: "clear at the foot",
                    value: context.clearDistance(from: box.frontEdge, direction: box.forward, ignoring: [bed.id]),
                    unit: .meters, ideal: constants.bedFootIdeal, acceptable: constants.bedFootAcceptable))
            let summary = measurements.map { "\($0.name) \($0.described)" }.joined(separator: "; ")
            return scored("\(bed.name): \(summary).", itemIDs: [bed.id], measurements: measurements)
        }
    }
}

extension BedSideAccessRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "sideClearance", unit: .meters, ideal: c.bedSideIdeal, acceptable: c.bedSideAcceptable,
                constants: ["bedSideIdeal", "bedSideAcceptable"]),
            RuleThreshold(
                key: "footClearance", unit: .meters, ideal: c.bedFootIdeal, acceptable: c.bedFootAcceptable,
                constants: ["bedFootIdeal", "bedFootAcceptable"]),
        ]
    }

    public var constantsRead: [String] {
        ["bedSideIdeal", "bedSideAcceptable", "bedFootIdeal", "bedFootAcceptable"] + ContextConstants.accessPoints
            + ContextConstants.sweeps
    }
}
