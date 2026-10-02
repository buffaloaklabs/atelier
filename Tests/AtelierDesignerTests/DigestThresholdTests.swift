import AtelierCore
import Foundation
import Testing

@testable import AtelierDesigner

/// The prompt's rule digest keeps its hand-written sentences through M2 (so the solver is compared with the M0.5
/// baseline on the same prompt), and switches to the rules' declared thresholds in M3. Until then this lists every
/// declared threshold bound that a rule's digest sentence does not state, for M3. It reports; it does not fail.
struct DigestThresholdTests {
    /// The ways the digest writes a number.
    private func spellings(of value: Double) -> [String] {
        [
            PromptFormat.meters(value), PromptFormat.preciseMeters(value), PromptFormat.degrees(value),
            PromptFormat.percent(value), PromptFormat.number(value),
        ]
    }

    @Test func digestQuotesEveryDeclaredThreshold() {
        let constants = RuleConstants.standard
        let text = RuleDigest.text(catalog: .standard, constants: constants)
        let lines = text.split(separator: "\n").map(String.init)
        var missing: [String] = []
        for rule in RuleCatalog.standard.rules {
            let line = lines.first { $0.hasPrefix("- \(rule.id) (") } ?? ""
            #expect(!line.isEmpty, "\(rule.id) has no digest line")
            for threshold in rule.thresholds(constants) {
                for (label, range) in [("ideal", threshold.ideal), ("acceptable", threshold.acceptable)] {
                    guard let range else { continue }
                    for bound in [range.lowerBound, range.upperBound] where bound.isFinite && bound != 0 {
                        if !spellings(of: bound).contains(where: line.contains) {
                            missing.append("\(rule.id)/\(threshold.key) \(label) \(bound)")
                        }
                    }
                }
            }
        }
        print(
            "digestQuotesEveryDeclaredThreshold: \(missing.count) bounds not stated: \(missing.joined(separator: "; "))"
        )
    }
}
