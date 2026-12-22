import AtelierCore
import AtelierDesigner
import Foundation

/// What one model made of one case, and whether it passed (spec section 9's automated checks).
public struct CaseOutcome: Codable, Sendable, Equatable {
    public var caseID: String
    public var model: String
    public var path: String
    /// Whether the call produced a layout.
    public var generated: Bool
    /// Whether no hard rule failed.
    public var hardValid: Bool
    /// Failing hard findings, by rule ID.
    public var hardFailuresByRule: [String: Int]
    public var softScore: Double?
    public var requiredZonesCovered: Bool
    public var requiredKindsPresent: Bool
    /// The required zone purposes that no zone with at least one item assigned to it has.
    public var missingZones: [String]
    /// The required item kinds the layout lacks.
    public var missingKinds: [String]
    /// The case's expected rules (`EvalCase.expectedRules`) that have no applicable finding: relations the layout does
    /// not declare, so the rules that judge them did not run. A deferred finding is not applicable here: a rule whose
    /// every finding the profile defers is missing.
    public var missingRules: [String]
    /// The required item kinds the layout has, but with no item of the kind assigned to a zone, so no rule that reads
    /// zones judges them. Information only: the prompt allows an item in no zone, so it does not fail the case.
    public var unzonedKinds: [String]
    /// The case's required focal points (`EvalCase.requiredFocalPoints`) that no zone of the purpose, with an item in
    /// it, names.
    public var missingFocalPoints: [String]
    /// Proposed items the conversion left out.
    public var droppedItems: Int
    /// On the intent path, the proposal's relations the conversion left out; `nil` on the direct path.
    public var droppedRelations: Int?
    /// On the intent path, the intent's optional items the solver left out of the layout so the rest would fit; `nil`
    /// on the direct path or when no solver placed a layout.
    public var solverDroppedItems: Int?
    public var meetsThreshold: Bool
    /// Generated, hard valid, zones covered, kinds present, every expected rule applied, every required focal point
    /// named, and the soft score at or above the case's minimum.
    public var passed: Bool
    public var record: GenerationRecord
    /// The layout's rule report without overlay geometry, which only the plan drawing needs.
    public var report: RuleReport?
    /// The layout's rationale as the model wrote it.
    public var rationale: String?
    /// Which attempt at this case and model this is: 1, or 2 for the one retry a transport failure gets.
    public var attempt: Int
    /// For an outcome on the `direct-repaired` path, what `LayoutRepairer` did to the recorded layout; `nil` otherwise.
    public var repair: RepairSummary?
    /// The design profile the case was run under (`atelier eval run --profile`); `nil`, and absent from the file, for
    /// no profile. It joins the outcome's key and file stem only when set, so every outcome recorded before profiles
    /// keeps its key.
    public var profileID: String?
    /// The layout's fit to its own profile (`ProfileFit`), or its readings alone under no profile, in a run made with
    /// profiles; `nil`, and absent from the file, otherwise. On the `critiqued` path, the fit to the chosen candidate's
    /// profile.
    public var fit: ProfileFit?
    /// On the `critiqued` path, every round of the critique loop's reviews; `nil`, and absent from the file, otherwise.
    public var critique: [CritiqueRound]?
    /// On the `critiqued` path, why the case was not critiqued (fewer than two valid candidates), starting with
    /// `CritiquedRun.notCritiquedPrefix`; such an outcome has no layout and no failure and counts in no rate. `nil`,
    /// and absent from the file, otherwise.
    public var notCritiqued: String?

    public init(
        caseID: String,
        model: String,
        path: String,
        generated: Bool,
        hardValid: Bool,
        hardFailuresByRule: [String: Int],
        softScore: Double?,
        requiredZonesCovered: Bool,
        requiredKindsPresent: Bool,
        missingZones: [String],
        missingKinds: [String],
        missingRules: [String] = [],
        unzonedKinds: [String] = [],
        missingFocalPoints: [String] = [],
        droppedItems: Int,
        droppedRelations: Int? = nil,
        solverDroppedItems: Int? = nil,
        meetsThreshold: Bool,
        passed: Bool,
        record: GenerationRecord,
        report: RuleReport?,
        rationale: String?,
        attempt: Int = 1,
        repair: RepairSummary? = nil,
        profileID: String? = nil,
        fit: ProfileFit? = nil,
        critique: [CritiqueRound]? = nil,
        notCritiqued: String? = nil
    ) {
        self.caseID = caseID
        self.model = model
        self.path = path
        self.generated = generated
        self.hardValid = hardValid
        self.hardFailuresByRule = hardFailuresByRule
        self.softScore = softScore
        self.requiredZonesCovered = requiredZonesCovered
        self.requiredKindsPresent = requiredKindsPresent
        self.missingZones = missingZones
        self.missingKinds = missingKinds
        self.missingRules = missingRules
        self.unzonedKinds = unzonedKinds
        self.missingFocalPoints = missingFocalPoints
        self.droppedItems = droppedItems
        self.droppedRelations = droppedRelations
        self.solverDroppedItems = solverDroppedItems
        self.meetsThreshold = meetsThreshold
        self.passed = passed
        self.record = record
        self.report = report
        self.rationale = rationale
        self.attempt = attempt
        self.repair = repair
        self.profileID = profileID
        self.fit = fit
        self.critique = critique
        self.notCritiqued = notCritiqued
    }

    /// The checks of spec section 9 applied to what a generator returned for `evalCase`.
    public init(evalCase: EvalCase, generated result: GeneratedLayout, attempt: Int = 1) {
        let layout = result.layout
        let report = result.report
        // A zone covers its purpose only when at least one item is assigned to it.
        let usedZoneIDs = Set(layout?.items.compactMap(\.zoneID) ?? [])
        let purposes = Set(layout?.zones.filter { usedZoneIDs.contains($0.id) }.map(\.purpose) ?? [])
        let kinds = Set(layout?.items.map(\.kind) ?? [])
        let missingZones = evalCase.brief.requiredZones.filter { !purposes.contains($0) }.map(\.rawValue)
        let missingKinds = evalCase.brief.requiredKinds.filter { !kinds.contains($0) }.map(\.rawValue)
        let zoneIDs = Set(layout?.zones.map(\.id) ?? [])
        let zonedKinds = Set(layout?.items.filter { $0.zoneID.map(zoneIDs.contains) == true }.map(\.kind) ?? [])
        let unzonedKinds = evalCase.brief.requiredKinds.filter { kinds.contains($0) && !zonedKinds.contains($0) }
            .map(\.rawValue)
        // A deferred finding is the profile's to judge and an ignored one is accepted as it is, so neither shows that its
        // rule judged the layout.
        let applied = Set(
            report?.findings.filter { $0.status != .notApplicable && $0.status != .deferred && $0.status != .ignored }
                .map(\.ruleID) ?? [])
        let missingRules = evalCase.expectedRules.filter { !applied.contains($0) }.map(\.rawValue)
        let usedZones = layout?.zones.filter { usedZoneIDs.contains($0.id) } ?? []
        let missingFocalPoints = evalCase.requiredFocalPoints.filter { required in
            !usedZones.contains { $0.purpose == required.purpose && $0.focalPoint == required.focalPoint }
        }.map(\.description)
        var failures: [String: Int] = [:]
        for finding in report?.findings ?? [] where finding.severity == .hard && finding.status == .fail {
            failures[finding.ruleID.rawValue, default: 0] += 1
        }
        let generated = layout != nil && report != nil
        let hardValid = generated && report?.isValid == true
        let meetsThreshold = generated && (report?.softScore ?? 0) >= evalCase.minimumSoftScore
        self.init(
            caseID: evalCase.id, model: result.record.model, path: result.record.path, generated: generated,
            hardValid: hardValid, hardFailuresByRule: failures, softScore: generated ? report?.softScore : nil,
            requiredZonesCovered: generated && missingZones.isEmpty,
            requiredKindsPresent: generated && missingKinds.isEmpty, missingZones: missingZones,
            missingKinds: missingKinds, missingRules: missingRules, unzonedKinds: unzonedKinds,
            missingFocalPoints: missingFocalPoints,
            droppedItems: result.droppedItemIDs.count, droppedRelations: result.droppedRelations?.count,
            solverDroppedItems: result.solverDroppedItemIDs?.count, meetsThreshold: meetsThreshold,
            passed: hardValid && missingZones.isEmpty && missingKinds.isEmpty && missingRules.isEmpty
                && missingFocalPoints.isEmpty && meetsThreshold,
            record: result.record, report: report?.withoutOverlays, rationale: layout?.rationale, attempt: attempt)
    }

    /// Whether the call itself failed (not the model's answer), so a rerun may try it again.
    public var transportFailed: Bool {
        record.failure?.kind == .transport
    }

    /// Whether the harness or the request was at fault (a `setup` failure), which does not count against the model.
    public var setupFailed: Bool {
        record.failure?.kind == .setup
    }

    /// Whether the call ran to the harness's time limit (a `timeout` failure), which counts against the model.
    public var timedOut: Bool {
        record.failure?.kind == .timeout
    }

    /// Whether the vendor's usage limit stopped the case (a `limit` failure): the call that hit it, or a case the run
    /// then did not run. A resume runs it again as the same attempt.
    public var limitStopped: Bool {
        record.failure?.kind == .limit
    }

    /// Whether the outcome is the model's doing and so counts in its rates: a layout, an unusable answer or a call
    /// that ran to the time limit. Transport, setup and usage-limit failures say nothing about the model, and nor
    /// does a case that was not critiqued.
    public var countsForModel: Bool {
        !transportFailed && !setupFailed && !limitStopped && notCritiqued == nil
    }

    /// The most attempts a case and model get in one run directory: the first, and one retry after a transport
    /// failure.
    public static let maximumAttempts = 2

    /// Whether a rerun of the run should try this case and model again: only after a transport failure, and only once.
    public var needsRetry: Bool {
        transportFailed && attempt < CaseOutcome.maximumAttempts
    }
}

extension RuleReport {
    /// This report with every finding's overlays removed: a fraction of the size, for storing with an outcome.
    public var withoutOverlays: RuleReport {
        var report = self
        for index in report.findings.indices {
            report.findings[index].overlays = []
        }
        return report
    }
}

extension CaseOutcome {
    /// What identifies an outcome within a run: its case, model and path, and its profile when it has one.
    public var key: String {
        CaseOutcome.key(caseID: caseID, model: model, path: path, profileID: profileID)
    }

    /// The outcome's file name without extension: `<case>--<model>`, plus `--<path>` for paths other than `direct`,
    /// plus `--<profile>` when it has a profile, with every character but letters, digits, dots and dashes in the
    /// model name turned into `_`.
    public var fileStem: String {
        let safeModel = String(
            model.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") ? $0 : "_" })
        let stem = path == "direct" ? "\(caseID)--\(safeModel)" : "\(caseID)--\(safeModel)--\(path)"
        return profileID.map { "\(stem)--\($0)" } ?? stem
    }

    /// The `key` of an outcome for `caseID`, `model` and `path`, and `profileID` when it is set.
    public static func key(caseID: String, model: String, path: String, profileID: String? = nil) -> String {
        let key = "\(caseID)|\(model)|\(path)"
        return profileID.map { "\(key)|\($0)" } ?? key
    }
}

extension CaseOutcome {
    /// Decodes every field as written, except that a line without `attempt`, written before retries were recorded,
    /// reads as the first attempt rather than being run again, and a line without `missingRules` or `unzonedKinds`,
    /// written before those checks existed, reads as missing none (its `passed` is kept as recorded). One without
    /// `profileID`, `fit` or `critique` has none.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            caseID: try container.decode(String.self, forKey: .caseID),
            model: try container.decode(String.self, forKey: .model),
            path: try container.decode(String.self, forKey: .path),
            generated: try container.decode(Bool.self, forKey: .generated),
            hardValid: try container.decode(Bool.self, forKey: .hardValid),
            hardFailuresByRule: try container.decode([String: Int].self, forKey: .hardFailuresByRule),
            softScore: try container.decodeIfPresent(Double.self, forKey: .softScore),
            requiredZonesCovered: try container.decode(Bool.self, forKey: .requiredZonesCovered),
            requiredKindsPresent: try container.decode(Bool.self, forKey: .requiredKindsPresent),
            missingZones: try container.decode([String].self, forKey: .missingZones),
            missingKinds: try container.decode([String].self, forKey: .missingKinds),
            missingRules: try container.decodeIfPresent([String].self, forKey: .missingRules) ?? [],
            unzonedKinds: try container.decodeIfPresent([String].self, forKey: .unzonedKinds) ?? [],
            missingFocalPoints: try container.decodeIfPresent([String].self, forKey: .missingFocalPoints) ?? [],
            droppedItems: try container.decode(Int.self, forKey: .droppedItems),
            droppedRelations: try container.decodeIfPresent(Int.self, forKey: .droppedRelations),
            solverDroppedItems: try container.decodeIfPresent(Int.self, forKey: .solverDroppedItems),
            meetsThreshold: try container.decode(Bool.self, forKey: .meetsThreshold),
            passed: try container.decode(Bool.self, forKey: .passed),
            record: try container.decode(GenerationRecord.self, forKey: .record),
            report: try container.decodeIfPresent(RuleReport.self, forKey: .report),
            rationale: try container.decodeIfPresent(String.self, forKey: .rationale),
            attempt: try container.decodeIfPresent(Int.self, forKey: .attempt) ?? 1,
            repair: try container.decodeIfPresent(RepairSummary.self, forKey: .repair),
            profileID: try container.decodeIfPresent(String.self, forKey: .profileID),
            fit: try container.decodeIfPresent(ProfileFit.self, forKey: .fit),
            critique: try container.decodeIfPresent([CritiqueRound].self, forKey: .critique),
            notCritiqued: try container.decodeIfPresent(String.self, forKey: .notCritiqued))
    }
}

/// What repair did to one recorded layout (`CaseOutcome.repair`).
public struct RepairSummary: Codable, Sendable, Equatable {
    /// Items moved or resized.
    public var itemsMoved: Int
    /// Items turned onto the room's directions.
    public var itemsSnapped: Int
    /// The sum of the items' displacements, in meters.
    public var totalDisplacement: Double
    /// The largest turn any item was given, in degrees.
    public var largestRotation: Double
    public var softScoreBefore: Double
    /// The repaired layout's soft score; `nil` when repair rejected the layout.
    public var softScoreAfter: Double?
    /// Why repair rejected the layout, as `<reason>: <message>`; `nil` when it repaired it.
    public var rejection: String?
    /// How long the repair took, in seconds.
    public var seconds: Double
    /// Snaps repair did not make because the soft score would have fallen (`RepairResult.snapsRefusedForScore`).
    public var snapsRefusedForScore: Int
    /// Each soft finding the repair scored lower than the input did, as "rule (items) a → b"
    /// (`RepairResult.softLosses`); empty when it rejected the layout.
    public var softLosses: [String]

    public init(
        itemsMoved: Int, itemsSnapped: Int, totalDisplacement: Double, largestRotation: Double,
        softScoreBefore: Double, softScoreAfter: Double?, rejection: String?, seconds: Double,
        snapsRefusedForScore: Int = 0, softLosses: [String] = []
    ) {
        self.itemsMoved = itemsMoved
        self.itemsSnapped = itemsSnapped
        self.totalDisplacement = totalDisplacement
        self.largestRotation = largestRotation
        self.softScoreBefore = softScoreBefore
        self.softScoreAfter = softScoreAfter
        self.rejection = rejection
        self.seconds = seconds
        self.snapsRefusedForScore = snapsRefusedForScore
        self.softLosses = softLosses
    }

    /// Decodes every field as written; a summary without `snapsRefusedForScore` refused none, and one without
    /// `softLosses` lowered none it named.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            itemsMoved: try container.decode(Int.self, forKey: .itemsMoved),
            itemsSnapped: try container.decode(Int.self, forKey: .itemsSnapped),
            totalDisplacement: try container.decode(Double.self, forKey: .totalDisplacement),
            largestRotation: try container.decode(Double.self, forKey: .largestRotation),
            softScoreBefore: try container.decode(Double.self, forKey: .softScoreBefore),
            softScoreAfter: try container.decodeIfPresent(Double.self, forKey: .softScoreAfter),
            rejection: try container.decodeIfPresent(String.self, forKey: .rejection),
            seconds: try container.decode(Double.self, forKey: .seconds),
            snapsRefusedForScore: try container.decodeIfPresent(Int.self, forKey: .snapsRefusedForScore) ?? 0,
            softLosses: try container.decodeIfPresent([String].self, forKey: .softLosses) ?? [])
    }
}
