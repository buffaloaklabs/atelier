import AtelierCore
import AtelierDesigner
import Foundation

/// A run made from another run's recorded layouts, with no model call: each layout rescored by this build on the
/// `direct` path, and repaired by `LayoutRepairer` and scored on the `direct-repaired` path.
public enum RepairedRun {
    /// The path a repaired outcome is recorded on.
    public static let path = "direct-repaired"

    /// What `make` wrote.
    public struct Result: Sendable {
        /// Every outcome written, in the source's order, each case and model's `direct` outcome before its
        /// `direct-repaired` one.
        public var outcomes: [CaseOutcome]
        /// The source outcomes whose rescored `direct` verdict differs from the recorded one.
        public var verdictChanges: [VerdictChange]
    }

    /// A recorded verdict that this build's rescoring changed.
    public struct VerdictChange: Codable, Sendable, Equatable {
        public var caseID: String
        public var model: String
        /// The verdict as recorded (`RepairedRun.verdict(of:)`).
        public var recorded: String
        /// The verdict of the same layout rescored by this build.
        public var rescored: String

        public init(caseID: String, model: String, recorded: String, rescored: String) {
            self.caseID = caseID
            self.model = model
            self.recorded = recorded
            self.rescored = rescored
        }
    }

    /// Why a recorded run cannot be repaired.
    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    /// Rescores and repairs every latest `direct` outcome of `source` into `destination`, a new, empty run directory,
    /// and writes its `run.json`, `results.jsonl`, layouts, plans (when `planSVG` is given) and `report.html`.
    ///
    /// Every outcome is judged against its case as the source's `run.json` records it, so the checks are the ones its
    /// recorded verdict was made with. An outcome with a layout yields two: `direct`, the recorded layout rescored by
    /// this build, and `direct-repaired`, the layout `LayoutRepairer` returns, scored, with a `RepairSummary`; a
    /// rejected repair is recorded there with the recorded layout and its report, so it fails as the source did. An
    /// outcome with no layout is copied to both paths unchanged but for the path, so both have the same denominators.
    /// A repaired outcome's latency is the source's plus the repair's; its tokens are the source's. The new run's
    /// `startedAt` is the source's, since its samples are the source's; its directory's name carries the repair's time.
    /// Nothing in the
    /// source directory is written, and no model is called.
    ///
    /// An outcome made under a profile (`CaseOutcome.profileID`) is rescored and repaired under it, so its deferrals
    /// hold: repair reads the profile, leaves a rug's turn where the profile allows rugs off the room's directions
    /// (`RepairOptions.snapsRugs`), snaps furniture to the profile's yaws where it allows angled furniture
    /// (`extraYaws`), and both outcomes keep the profile and the layout's fit to it. Every such profile must be in
    /// `playbook`. Repair never re-aims a seat it moved toward its focal point, and a rug under such a profile stays
    /// at whatever yaw it has.
    public static func make(
        from source: EvalRunStore, into destination: EvalRunStore, fixtures: FixtureCatalog,
        options: RepairOptions = .standard, planSVG: (any PlanSVGProviding)?, name: String? = nil,
        playbook: Playbook? = nil
    ) throws -> Result {
        let info = try source.runInfo()
        let cases = Dictionary(info.cases.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        try destination.writeRunInfo(
            RunInfo(
                name: name ?? "\(info.name)-repaired", startedAt: info.startedAt, models: info.models,
                cases: info.cases,
                attachPlanImage: info.attachPlanImage, status: .completed, prompts: info.prompts,
                derivedFrom: source.root.lastPathComponent, path: info.path, playbook: info.playbook,
                profiles: info.profiles, includeCoverings: info.includeCoverings,
                includeAppearance: info.includeAppearance, includeFinishes: info.includeFinishes))
        var prepared: [String: PreparedRoom] = [:]
        var outcomes: [CaseOutcome] = []
        var changes: [VerdictChange] = []
        for recorded in source.outcomes() where recorded.path == "direct" {
            guard recorded.generated else {
                for path in ["direct", Self.path] {
                    var copy = recorded
                    copy.path = path
                    copy.record.path = path
                    try destination.append(copy)
                    outcomes.append(copy)
                }
                continue
            }
            guard let evalCase = cases[recorded.caseID] else {
                throw Failure(
                    description: "\(source.root.path) has an outcome for \(recorded.caseID), not in its run.json.")
            }
            let room: PreparedRoom
            if let known = prepared[evalCase.room] {
                room = known
            } else {
                room = try PreparedRoom(fixtures.room(evalCase.room))
                prepared[evalCase.room] = room
            }
            let data = try Data(contentsOf: source.layoutURL(for: recorded))
            let layout = try ContractCoding.decoder.decode(Layout.self, from: data).validated(in: room.room)

            var profile: DesignProfile?
            if let profileID = recorded.profileID {
                guard let found = playbook?.profile(id: profileID) else {
                    throw Failure(
                        description: "\(recorded.caseID) by \(recorded.model) was made under profile '\(profileID)', "
                            + "which \(playbook == nil ? "needs a playbook" : "the playbook does not hold").")
                }
                profile = found
            }
            var profileOptions = options
            if let profile {
                profileOptions.snapsRugs = !profile.allowsRugsOffDirections
                profileOptions.extraYaws = profile.allowsAngledFurniture
            }

            let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
            var direct = CaseOutcome(
                evalCase: evalCase, generated: GeneratedLayout(layout: layout, report: report, record: recorded.record),
                attempt: recorded.attempt)
            direct.path = "direct"
            direct.droppedItems = recorded.droppedItems
            direct.rationale = recorded.rationale
            direct.profileID = recorded.profileID
            if recorded.fit != nil { direct.fit = ProfileFit.measure(layout, in: room, profile: profile) }
            if verdict(of: direct) != verdict(of: recorded) {
                changes.append(
                    VerdictChange(
                        caseID: recorded.caseID, model: recorded.model, recorded: verdict(of: recorded),
                        rescored: verdict(of: direct)))
            }

            let clock = ContinuousClock()
            let start = clock.now
            let result = LayoutRepairer.repair(layout, in: room, options: profileOptions, profile: profile)
            let elapsed = clock.now - start
            let seconds =
                Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            let repairedLayout = result.layout ?? layout
            let repairedReport = result.layout == nil ? report : result.report
            var record = recorded.record
            record.path = Self.path
            record.latencySeconds += seconds
            var repaired = CaseOutcome(
                evalCase: evalCase,
                generated: GeneratedLayout(layout: repairedLayout, report: repairedReport, record: record),
                attempt: recorded.attempt)
            repaired.droppedItems = recorded.droppedItems
            repaired.rationale = recorded.rationale
            repaired.profileID = recorded.profileID
            if recorded.fit != nil { repaired.fit = ProfileFit.measure(repairedLayout, in: room, profile: profile) }
            repaired.repair = RepairSummary(
                itemsMoved: result.itemsMoved, itemsSnapped: result.itemsSnapped,
                totalDisplacement: result.totalDisplacement, largestRotation: result.largestRotation,
                softScoreBefore: result.softScoreBefore, softScoreAfter: result.softScoreAfter,
                rejection: result.rejection.map { "\($0.reason.rawValue): \($0.message)" }, seconds: seconds,
                snapsRefusedForScore: result.snapsRefusedForScore,
                softLosses: result.softLosses.map(\.description))

            for (outcome, layout, report) in [(direct, layout, report), (repaired, repairedLayout, repairedReport)] {
                let svg = planSVG?.svg(room: room.room, layout: layout, report: report)
                try destination.write(layout: layout, svg: svg, for: outcome)
                try destination.append(outcome)
                outcomes.append(outcome)
            }
        }
        try destination.writeReport()
        return Result(outcomes: outcomes, verdictChanges: changes)
    }

    /// An outcome's verdict in a few words: `passed`; `invalid: <failing hard rules>`; `valid, failed: <checks>`; or
    /// `no layout (<failure kind>)`.
    public static func verdict(of outcome: CaseOutcome) -> String {
        if outcome.passed { return "passed" }
        guard outcome.generated else { return "no layout (\(outcome.record.failure?.kind.rawValue ?? "none"))" }
        if !outcome.hardValid {
            return "invalid: " + outcome.hardFailuresByRule.keys.sorted().joined(separator: ", ")
        }
        var checks: [String] = []
        if !outcome.missingZones.isEmpty { checks.append("zones") }
        if !outcome.missingKinds.isEmpty { checks.append("kinds") }
        if !outcome.missingRules.isEmpty { checks.append("expected rules") }
        if !outcome.missingFocalPoints.isEmpty { checks.append("focal points") }
        if !outcome.meetsThreshold { checks.append("soft score") }
        return "valid, failed: " + checks.joined(separator: ", ")
    }
}
