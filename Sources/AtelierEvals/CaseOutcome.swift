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
    /// Proposed items the conversion left out.
    public var droppedItems: Int
    public var meetsThreshold: Bool
    /// Generated, hard valid, zones covered, kinds present and the soft score at or above the case's minimum.
    public var passed: Bool
    public var record: GenerationRecord
    /// The layout's rule report without overlay geometry, which only the plan drawing needs.
    public var report: RuleReport?
    /// The layout's rationale as the model wrote it.
    public var rationale: String?
    /// Which attempt at this case and model this is: 1, or 2 for the one retry a transport failure gets.
    public var attempt: Int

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
        droppedItems: Int,
        meetsThreshold: Bool,
        passed: Bool,
        record: GenerationRecord,
        report: RuleReport?,
        rationale: String?,
        attempt: Int = 1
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
        self.droppedItems = droppedItems
        self.meetsThreshold = meetsThreshold
        self.passed = passed
        self.record = record
        self.report = report
        self.rationale = rationale
        self.attempt = attempt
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
            missingKinds: missingKinds, droppedItems: result.droppedItemIDs.count, meetsThreshold: meetsThreshold,
            passed: hardValid && missingZones.isEmpty && missingKinds.isEmpty && meetsThreshold,
            record: result.record, report: report?.withoutOverlays, rationale: layout?.rationale, attempt: attempt)
    }

    /// Whether the call itself failed (not the model's answer), so a rerun may try it again.
    public var transportFailed: Bool {
        record.failure?.kind == .transport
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
    /// What identifies an outcome within a run: its case, model and path.
    public var key: String {
        CaseOutcome.key(caseID: caseID, model: model, path: path)
    }

    /// The outcome's file name without extension: `<case>--<model>`, plus `--<path>` for paths other than `direct`,
    /// with every character but letters, digits, dots and dashes in the model name turned into `_`.
    public var fileStem: String {
        let safeModel = String(
            model.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") ? $0 : "_" })
        return path == "direct" ? "\(caseID)--\(safeModel)" : "\(caseID)--\(safeModel)--\(path)"
    }

    /// The `key` of an outcome for `caseID`, `model` and `path`.
    static func key(caseID: String, model: String, path: String) -> String {
        "\(caseID)|\(model)|\(path)"
    }
}
