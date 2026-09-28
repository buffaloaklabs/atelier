import Foundation

/// An ordered set of design rules and the one way to run them.
public struct RuleCatalog: Sendable {
    public let rules: [any DesignRule]

    public init(rules: [any DesignRule]) {
        self.rules = rules
    }

    /// The rules of spec section 6: the seven hard rules, then the soft rules, in the spec's order.
    public static let standard = RuleCatalog(rules: [
        ContainmentRule(),
        NoOverlapRule(),
        FixedFeatureClearRule(),
        DoorSwingClearRule(),
        DoorApproachClearRule(),
        FireplaceClearRule(),
        PassageConnectivityRule(),
        PrimaryWalkwayRule(),
        CoffeeTableGapRule(),
        ConversationDistanceRule(),
        TVViewingDistanceRule(),
        SeatingFacesFocalRule(),
        FocalPointDefinedRule(),
        BedSideAccessRule(),
        NightstandPairingRule(),
        RugSizingRule(),
        FurnitureScaleRule(),
        WallAnchoringRule(),
        AlignmentRule(),
        BalanceRule(),
        DeadZoneRule(),
        WindowBlockingRule(),
        DeskChairClearanceRule(),
        DeskGlareRule(),
        DiningClearanceRule(),
        LightingLayersRule(),
    ])

    /// Runs every rule, in catalog order, on `layout` in `room`. Both must already be validated
    /// (`Room.validated()`, `Layout.validated(in:)`). The same input always gives the same report.
    ///
    /// A layout with no items gets one `notApplicable` finding per rule, and a rule that returns no findings gets one
    /// too, so every rule appears in the report.
    public func evaluate(room: Room, layout: Layout, constants: RuleConstants = .standard) -> RuleReport {
        guard !layout.items.isEmpty else {
            let empty = rules.map { rule in [rule.notApplicable("The layout has no items.")] }
            return RuleReport(rules: rules, findings: empty)
        }
        let context = RuleContext(room: room, layout: layout, constants: constants)
        let findings = rules.map { rule in
            let found = rule.evaluate(context)
            return found.isEmpty ? [rule.notApplicable("Nothing to check.")] : found
        }
        return RuleReport(rules: rules, findings: findings)
    }
}
