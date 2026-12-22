import Foundation

/// Whether an evaluation reads the layout's ignored findings (decision 1407).
public enum IgnorePolicy: Sendable {
    /// A finding the layout ignores is reported as ignored while it is no worse.
    case layout
    /// The layout's ignores are not read: the report is the one the layout would have without them.
    case none
}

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
    /// too, so every rule appears in the report. `mode`, `profile` and `ignores` are as in
    /// `evaluate(prepared:layout:mode:profile:ignores:)`.
    public func evaluate(
        room: Room, layout: Layout, constants: RuleConstants = .standard, mode: EvaluationMode = .full,
        profile: DesignProfile? = nil, ignores: IgnorePolicy = .layout
    ) -> RuleReport {
        evaluate(
            prepared: PreparedRoom(validated: room, constants: constants), layout: layout, mode: mode, profile: profile,
            ignores: ignores)
    }

    /// Runs the rules `mode` asks for on a validated `layout` in the room `prepared` holds. In `.full` the report is
    /// byte for byte what `evaluate(room:layout:constants:)` gives. See `EvaluationMode` for the others; in
    /// `.hardOnly` and `.firstHardFailure` the report's `softScore` is 0 and its `summaries` hold the hard rules run.
    ///
    /// Under `profile`, the soft findings it defers (`Deferral`) are reported as deferred and leave the soft score, and
    /// the report carries the profile's ID, the deferrals and the score without them; every other finding is as with
    /// no profile. With `nil` the report is the one this method gave before profiles existed, byte for byte.
    ///
    /// The layout's `ignoredFindings` are read in every mode, after the profile's deferrals: a finding one covers is
    /// `ignored`, neither a failure nor scored, and does not stop `.firstHardFailure`; one that got worse is judged as
    /// written, and its message says so. The report then carries `ignores`, `softScoreWithoutIgnores` and
    /// `isValidWithoutIgnores`. With no ignores, or with `ignores` `.none`, the report is the one without them, byte for
    /// byte (decisions 1405 and 1407).
    public func evaluate(
        prepared: PreparedRoom, layout: Layout, mode: EvaluationMode = .full, profile: DesignProfile? = nil,
        ignores: IgnorePolicy = .layout
    ) -> RuleReport {
        let ignored = Self.ignoredFindings(of: layout, policy: ignores)
        guard !layout.items.isEmpty else { return emptyReport(mode: mode, profile: profile, ignored: ignored) }
        // A room with closets evaluates each closet's items against the closet as a small room (decision 1315); a
        // layout with nothing in a closet takes the path below, byte for byte.
        if !prepared.closets.isEmpty,
            let report = ClosetEvaluation.evaluate(
                self, prepared: prepared, layout: layout, mode: mode, profile: profile, ignored: ignored)
        {
            return report
        }
        let context = RuleContext(
            prepared: prepared, layout: layout, buildsDetail: mode.buildsDetail, runsSoftRules: mode.runsSoftRules)
        return report(
            run(context, mode: mode, ignored: ignored), context: context, mode: mode, profile: profile,
            ignored: ignored)
    }

    /// Runs the rules `mode` asks for on `context`. A context built with `RuleContext.init(prepared:layout:)` builds
    /// messages and overlays; `.scores` removes them from the report. `profile` and `ignores` are as in
    /// `evaluate(prepared:layout:mode:profile:ignores:)`.
    ///
    /// A context checks every item against the room, so an item in a closet fails here as outside it. When one may
    /// stand in a closet, call `evaluate(prepared:layout:mode:profile:ignores:)`, which checks it in its closet.
    public func evaluate(
        context: RuleContext, mode: EvaluationMode = .full, profile: DesignProfile? = nil,
        ignores: IgnorePolicy = .layout
    ) -> RuleReport {
        let ignored = Self.ignoredFindings(of: context.layout, policy: ignores)
        guard !context.layout.items.isEmpty else { return emptyReport(mode: mode, profile: profile, ignored: ignored) }
        return report(
            run(context, mode: mode, ignored: ignored), context: context, mode: mode, profile: profile,
            ignored: ignored)
    }

    /// The ignores an evaluation of `layout` reads under `policy`.
    private static func ignoredFindings(of layout: Layout, policy: IgnorePolicy) -> [IgnoredFinding] {
        switch policy {
        case .layout: layout.ignoredFindings ?? []
        case .none: []
        }
    }

    /// The report on a layout with no items: one `notApplicable` finding per rule the mode runs, so nothing defers
    /// and nothing ignored matches.
    private func emptyReport(mode: EvaluationMode, profile: DesignProfile?, ignored: [IgnoredFinding]) -> RuleReport {
        let empty = emptyRun(mode: mode)
        var report = RuleReport(
            rules: empty.rules, findings: empty.findings, scoresSoftRules: mode.runsSoftRules, profile: profile)
        if !ignored.isEmpty {
            report.ignores = []
            report.softScoreWithoutIgnores = report.softScore
            report.isValidWithoutIgnores = report.isValid
        }
        return report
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
    /// `notApplicable`; in `.firstHardFailure`, up to the first failing finding none of `ignored` covers.
    func run(_ context: RuleContext, mode: EvaluationMode, ignored: [IgnoredFinding]) -> RuleRun {
        var run: [any DesignRule] = []
        var findings: [[RuleFinding]] = []
        let parts = ClosetParts(undivided: context.layout, in: context.prepared)
        for rule in rules where mode.runsSoftRules || rule.severity == .hard {
            var found = rule.evaluate(context)
            if found.isEmpty { found = [rule.notApplicable("Nothing to check.")] }
            if !mode.buildsDetail { found = found.map(Self.withoutDetail) }
            run.append(rule)
            if mode == .firstHardFailure,
                let failure = IgnoredFindings.firstUncoveredFailure(
                    in: found, ignores: ignored, parts: parts)
            {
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
        _ run: consuming RuleRun, context: RuleContext, mode: EvaluationMode, profile: DesignProfile?,
        ignored: [IgnoredFinding]
    ) -> RuleReport {
        var run = run
        let deferrals = Self.defer(&run, layout: context.layout, room: context.prepared, mode: mode, profile: profile)
        return report(
            run, mode: mode, profile: profile, deferrals: deferrals, ignored: ignored,
            parts: ClosetParts(undivided: context.layout, in: context.prepared))
    }

    /// Defers `run`'s soft findings under `profile` (`Deferral`); none with no profile or no soft rule run.
    static func `defer`(
        _ run: inout RuleRun, layout: Layout, room: PreparedRoom, mode: EvaluationMode, profile: DesignProfile?
    ) -> [RuleDeferral] {
        guard let profile, mode.runsSoftRules else { return [] }
        return Deferral.apply(to: &run.findings, profile: profile, layout: layout, room: room)
    }

    /// The report built from `run`, a closet's findings joined: the one place a report is made from findings, and the
    /// one place `ignored` is applied to them, each in its region of `parts`. `softScoreWithoutIgnores` and
    /// `isValidWithoutIgnores` are the joined findings' before it, closets included.
    func report(
        _ run: RuleRun, mode: EvaluationMode, profile: DesignProfile?, deferrals: [RuleDeferral],
        ignored: [IgnoredFinding], parts: ClosetParts
    ) -> RuleReport {
        var findings = run.findings
        let plain = RuleReport(
            rules: run.rules, findings: findings, scoresSoftRules: mode.runsSoftRules, profile: profile,
            deferrals: deferrals)
        guard !ignored.isEmpty else { return plain }
        // `deferrals` holds one record per deferred finding, in order; an ignore wins over a deferral, so the record of
        // each finding ignored now is dropped.
        let deferred = findings.indices.flatMap { rule in
            findings[rule].indices.filter { findings[rule][$0].status == .deferred }.map { (rule: rule, index: $0) }
        }
        let ignores = IgnoredFindings.apply(ignored, to: &findings, in: parts)
        let kept = zip(deferrals, deferred).filter { findings[$0.1.rule][$0.1.index].status == .deferred }.map(\.0)
        var report = RuleReport(
            rules: run.rules, findings: findings, scoresSoftRules: mode.runsSoftRules, profile: profile,
            deferrals: kept)
        report.ignores = ignores
        report.softScoreWithoutIgnores = plain.softScore
        report.isValidWithoutIgnores = plain.isValid
        return report
    }
}
