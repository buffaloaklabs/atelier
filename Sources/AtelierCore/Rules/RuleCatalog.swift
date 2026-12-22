import Foundation

/// An ordered set of design rules and the one way to run them.
public struct RuleCatalog: Sendable {
    public let rules: [any DesignRule]

    public init(rules: [any DesignRule]) {
        self.rules = rules
    }

    /// Each standard rule's name for people ("Door swing clear"), by ID: the one table that the plan's tags and the
    /// studio's inspector and Compare All name rules from (decisions 261 and 294).
    public static let displayNames: [RuleID: String] = Dictionary(
        standard.rules.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })

    /// The rule's name for people; its ID when no standard rule has it.
    public static func displayName(of id: RuleID) -> String {
        displayNames[id] ?? id.rawValue
    }

    /// The rules of spec section 6: the eight hard rules, then the soft rules, in the spec's order.
    public static let standard = RuleCatalog(rules: [
        ContainmentRule(),
        NoOverlapRule(),
        FixedFeatureClearRule(),
        DoorSwingClearRule(),
        DoorApproachClearRule(),
        FireplaceClearRule(),
        SurfaceSupportedRule(),
        PassageConnectivityRule(),
        PrimaryWalkwayRule(),
        RouteAvoidsSeatingRule(),
        GroupOpensToEntryRule(),
        SofaBackToEntryRule(),
        DoorwayUncrowdedRule(),
        DoorClearDepthRule(),
        CoffeeTableGapRule(),
        SeatSidesClearRule(),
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
        CeilingLightCenteredRule(),
        PendantHeadClearanceRule(),
    ])

    /// Runs every rule, in catalog order, on `layout` in `room`. Both must already be validated
    /// (`Room.validated()`, `Layout.validated(in:)`). The same input always gives the same report.
    ///
    /// A layout with no items gets one `notApplicable` finding per rule, and a rule that returns no findings gets one
    /// too, so every rule appears in the report. `mode` and `profile` are as in
    /// `evaluate(prepared:layout:mode:profile:)`.
    public func evaluate(
        room: Room, layout: Layout, constants: RuleConstants = .standard, mode: EvaluationMode = .full,
        profile: DesignProfile? = nil
    ) -> RuleReport {
        evaluate(
            prepared: PreparedRoom(validated: room, constants: constants), layout: layout, mode: mode, profile: profile)
    }

    /// Runs the rules `mode` asks for on a validated `layout` in the room `prepared` holds. In `.full` the report is
    /// byte for byte what `evaluate(room:layout:constants:)` gives. See `EvaluationMode` for the others; in
    /// `.hardOnly` and `.firstHardFailure` the report's `softScore` is 0 and its `summaries` hold the hard rules run.
    ///
    /// Under `profile`, the soft findings it defers (`Deferral`) are reported as deferred and leave the soft score, and
    /// the report carries the profile's ID, the deferrals and the score without them; every other finding is as with
    /// no profile. With `nil` the report is the one this method gave before profiles existed, byte for byte.
    public func evaluate(
        prepared: PreparedRoom, layout: Layout, mode: EvaluationMode = .full, profile: DesignProfile? = nil
    ) -> RuleReport {
        guard !layout.items.isEmpty else { return emptyReport(mode: mode, profile: profile) }
        // A room with closets evaluates each closet's items against the closet as a small room (decision 1315); a
        // layout with nothing in a closet takes the path below, byte for byte.
        if !prepared.closets.isEmpty,
            let report = ClosetEvaluation.evaluate(
                self, prepared: prepared, layout: layout, mode: mode, profile: profile)
        {
            return report
        }
        let context = RuleContext(
            prepared: prepared, layout: layout, buildsDetail: mode.buildsDetail, runsSoftRules: mode.runsSoftRules)
        return report(run(context, mode: mode), context: context, mode: mode, profile: profile)
    }

    /// Runs the rules `mode` asks for on `context`. A context built with `RuleContext.init(prepared:layout:)` builds
    /// messages and overlays; `.scores` removes them from the report. `profile` is as in
    /// `evaluate(prepared:layout:mode:profile:)`.
    ///
    /// A context checks every item against the room, so an item in a closet fails here as outside it. When one may
    /// stand in a closet, call `evaluate(prepared:layout:mode:profile:)`, which checks it in its closet.
    public func evaluate(context: RuleContext, mode: EvaluationMode = .full, profile: DesignProfile? = nil)
        -> RuleReport
    {
        guard !context.layout.items.isEmpty else { return emptyReport(mode: mode, profile: profile) }
        return report(run(context, mode: mode), context: context, mode: mode, profile: profile)
    }

    /// The report on a layout with no items: one `notApplicable` finding per rule the mode runs, so nothing defers.
    private func emptyReport(mode: EvaluationMode, profile: DesignProfile?) -> RuleReport {
        let empty = emptyRun(mode: mode)
        return RuleReport(
            rules: empty.rules, findings: empty.findings, scoresSoftRules: mode.runsSoftRules, profile: profile)
    }

    /// The rules run and what each found, in catalog order; `stopped` when `.firstHardFailure` stopped at a failure.
    struct RuleRun {
        var rules: [any DesignRule]
        var findings: [[RuleFinding]]
        var stopped: Bool
    }

    /// What a layout with no items finds: one `notApplicable` finding per rule the mode runs.
    /// `message` is each finding's when the mode builds detail.
    func emptyRun(mode: EvaluationMode, message: String = "The layout has no items.") -> RuleRun {
        let run = rules.filter { mode.runsSoftRules || $0.severity == .hard }
        let empty = run.map { rule in [rule.notApplicable(mode.buildsDetail ? message : "")] }
        return RuleRun(rules: run, findings: empty, stopped: false)
    }

    /// Runs the rules `mode` asks for on `context`, in catalog order, a rule that finds nothing reporting
    /// `notApplicable`; in `.firstHardFailure`, up to the first failing finding.
    func run(_ context: RuleContext, mode: EvaluationMode) -> RuleRun {
        var run: [any DesignRule] = []
        var findings: [[RuleFinding]] = []
        for rule in rules where mode.runsSoftRules || rule.severity == .hard {
            var found = rule.evaluate(context)
            if found.isEmpty { found = [rule.notApplicable("Nothing to check.")] }
            if !mode.buildsDetail { found = found.map(Self.withoutDetail) }
            run.append(rule)
            if mode == .firstHardFailure, let failure = found.firstIndex(where: { $0.status == .fail }) {
                findings.append(Array(found[...failure]))
                return RuleRun(rules: run, findings: findings, stopped: true)
            }
            findings.append(found)
        }
        return RuleRun(rules: run, findings: findings, stopped: false)
    }

    /// `finding` without its message and overlays, as `.scores` reports it.
    static func withoutDetail(_ finding: RuleFinding) -> RuleFinding {
        var finding = finding
        finding.message = ""
        finding.overlays = []
        return finding
    }

    /// The report on `run`, its soft findings deferred under `profile` (with `context`'s layout and room) first.
    private func report(
        _ run: consuming RuleRun, context: RuleContext, mode: EvaluationMode, profile: DesignProfile?
    ) -> RuleReport {
        var run = run
        let deferrals = Self.defer(&run, layout: context.layout, room: context.prepared, mode: mode, profile: profile)
        return report(run, mode: mode, profile: profile, deferrals: deferrals)
    }

    /// Defers `run`'s soft findings under `profile` (`Deferral`); none with no profile or no soft rule run.
    static func `defer`(
        _ run: inout RuleRun, layout: Layout, room: PreparedRoom, mode: EvaluationMode, profile: DesignProfile?
    ) -> [RuleDeferral] {
        guard let profile, mode.runsSoftRules else { return [] }
        return Deferral.apply(to: &run.findings, profile: profile, layout: layout, room: room)
    }

    /// The report built from `run`: the one place a report is made from findings.
    func report(_ run: RuleRun, mode: EvaluationMode, profile: DesignProfile?, deferrals: [RuleDeferral])
        -> RuleReport
    {
        RuleReport(
            rules: run.rules, findings: run.findings, scoresSoftRules: mode.runsSoftRules, profile: profile,
            deferrals: deferrals)
    }
}
