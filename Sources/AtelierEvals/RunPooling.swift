import AtelierCore
import Foundation

/// Why runs cannot be pooled.
public enum RunPoolingError: Error, Equatable, CustomStringConvertible {
    /// The runs' latest prompts differ, in the template or in a shared case's prompt, or one recorded its prompt and
    /// another did not.
    case promptsDiffer(first: String, second: String, detail: String)
    /// A case both runs hold has different checks (`expectedRules`, `requiredFocalPoints`).
    case checksDiffer(caseID: String, runs: [String])
    /// A directory is not a run: it has no readable `run.json`.
    case notARun(String)

    public var description: String {
        switch self {
        case .promptsDiffer(let first, let second, let detail):
            "\(first) and \(second) were not run on the same prompt (\(detail)), so their outcomes cannot be pooled."
        case .checksDiffer(let caseID, let runs):
            "\(runs.joined(separator: " and ")) judge \(caseID) by different checks, so their verdicts cannot be pooled."
        case .notARun(let path):
            "\(path) is not an eval run directory (it has no run.json)."
        }
    }
}

/// The latest outcomes of several runs together, for a table over samples.
public enum RunPooling {
    /// Each run's `run.json` and all their latest outcomes, in the order given. Refuses runs whose latest prompt
    /// records differ (the template digest, or a shared case's digest), including a run that recorded no prompt with
    /// one that did, and runs whose shared cases differ in `expectedRules` or `requiredFocalPoints`. Runs that recorded
    /// no prompt pool only with each other, and the summary says so. A run derived from another (`RunInfo.derivedFrom`)
    /// copies its source's prompts and cases, so it pools as its source would.
    public static func pool(_ stores: [EvalRunStore]) throws(RunPoolingError) -> (
        runs: [RunInfo], outcomes: [CaseOutcome]
    ) {
        var runs: [RunInfo] = []
        for store in stores {
            guard let info = try? store.runInfo() else { throw .notARun(store.root.path) }
            runs.append(info)
        }
        let names = stores.map(\.root.lastPathComponent)
        // Every pair, so two later runs sharing a case the first lacks are compared too.
        for (i, first) in runs.enumerated() {
            for (j, run) in runs.enumerated() where j > i {
                if let detail = promptDifference(first.prompts.last, run.prompts.last) {
                    throw .promptsDiffer(first: names[i], second: names[j], detail: detail)
                }
                let checks = Dictionary(first.cases.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for evalCase in run.cases {
                    guard let other = checks[evalCase.id] else { continue }
                    if other.expectedRules != evalCase.expectedRules
                        || other.requiredFocalPoints != evalCase.requiredFocalPoints
                    {
                        throw .checksDiffer(caseID: evalCase.id, runs: [names[i], names[j]])
                    }
                }
            }
        }
        return (runs, stores.flatMap { $0.outcomes() })
    }

    /// How two latest prompt records differ, or `nil` when they agree: both absent, or the same template and the same
    /// prompt for every case both hold.
    static func promptDifference(_ first: PromptRecord?, _ second: PromptRecord?) -> String? {
        switch (first, second) {
        case (nil, nil):
            return nil
        case (nil, _), (_, nil):
            return "one recorded its prompt and the other did not"
        case (let first?, let second?):
            if first.templateDigest != second.templateDigest {
                return "templates \(PromptRecord.short(first.templateDigest)) and "
                    + "\(PromptRecord.short(second.templateDigest))"
            }
            let differing = first.casesDiffering(from: second)
            return differing.isEmpty ? nil : "the prompts of \(differing.joined(separator: ", "))"
        }
    }
}
