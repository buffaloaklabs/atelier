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
        RouteAvoidsSeatingRule(),
        GroupOpensToEntryRule(),
        DoorwayUncrowdedRule(),
        DoorClearDepthRule(),
        CoffeeTableGapRule(),
        ConversationDistanceRule(),
        TVViewingDistanceRule(),
        SeatingFacesFocalRule(),
        SeatFacesRoomRule(),
        FocalPointDefinedRule(),
        BedSideAccessRule(),
        NightstandPairingRule(),
        RugSizingRule(),
        FurnitureScaleRule(),
        WallAnchoringRule(),
        FrontIsOpenRule(),
        AlignmentRule(),
        BalanceRule(),
        DeadZoneRule(),
        WindowBlockingRule(),
        DeskChairClearanceRule(),
        DeskGlareRule(),
        DeskChairAtDeskRule(),
        DiningClearanceRule(),
        LightingLayersRule(),
    ])

    /// Runs every rule, in catalog order, on `layout` in `room`. Both must already be validated
    /// (`Room.validated()`, `Layout.validated(in:)`). The same input always gives the same report.
    ///
    /// A layout with no items gets one `notApplicable` finding per rule, and a rule that returns no findings gets one
    /// too, so every rule appears in the report. `mode` is as in `evaluate(prepared:layout:mode:)`.
    public func evaluate(
        room: Room, layout: Layout, constants: RuleConstants = .standard, mode: EvaluationMode = .full
    ) -> RuleReport {
        evaluate(prepared: PreparedRoom(validated: room, constants: constants), layout: layout, mode: mode)
    }

    /// Runs the rules `mode` asks for on a validated `layout` in the room `prepared` holds. In `.full` the report is
    /// byte for byte what `evaluate(room:layout:constants:)` gives. See `EvaluationMode` for the others; in
    /// `.hardOnly` and `.firstHardFailure` the report's `softScore` is 0 and its `summaries` hold the hard rules run.
    public func evaluate(prepared: PreparedRoom, layout: Layout, mode: EvaluationMode = .full) -> RuleReport {
        guard !layout.items.isEmpty else { return emptyReport(mode: mode) }
        let context = RuleContext(
            prepared: prepared, layout: layout, buildsDetail: mode.buildsDetail, runsSoftRules: mode.runsSoftRules)
        return run(context, mode: mode)
    }

    /// Runs the rules `mode` asks for on `context`. A context built with `RuleContext.init(prepared:layout:)` builds
    /// messages and overlays; `.scores` removes them from the report.
    public func evaluate(context: RuleContext, mode: EvaluationMode = .full) -> RuleReport {
        guard !context.layout.items.isEmpty else { return emptyReport(mode: mode) }
        return run(context, mode: mode)
    }

    /// The report on a layout with no items: one `notApplicable` finding per rule the mode runs.
    private func emptyReport(mode: EvaluationMode) -> RuleReport {
        let run = rules.filter { mode.runsSoftRules || $0.severity == .hard }
        let empty = run.map { rule in [rule.notApplicable(mode.buildsDetail ? "The layout has no items." : "")] }
        return RuleReport(rules: run, findings: empty, scoresSoftRules: mode.runsSoftRules)
    }

    private func run(_ context: RuleContext, mode: EvaluationMode) -> RuleReport {
        var run: [any DesignRule] = []
        var findings: [[RuleFinding]] = []
        for rule in rules where mode.runsSoftRules || rule.severity == .hard {
            var found = rule.evaluate(context)
            if found.isEmpty { found = [rule.notApplicable("Nothing to check.")] }
            if !mode.buildsDetail {
                found = found.map { finding in
                    var finding = finding
                    finding.message = ""
                    finding.overlays = []
                    return finding
                }
            }
            run.append(rule)
            if mode == .firstHardFailure, let failure = found.firstIndex(where: { $0.status == .fail }) {
                findings.append(Array(found[...failure]))
                break
            }
            findings.append(found)
        }
        return RuleReport(rules: run, findings: findings, scoresSoftRules: mode.runsSoftRules)
    }
}
