import AtelierCore
import Foundation

/// A piece's verdict in a layout, in words (decision 311).
public enum PieceFitText {
    /// "Fits · 0.80", "Fits after moving side-table-1 · 0.78" (repair's own moves, riders not named), "Does not fit:
    /// Inside the room 0′ 4″", "Not checked fully: …", "Too tall: 0′ 6½″ above the ceiling",
    /// "Layout already fails", "No sofa in this layout", "sofa-1 is locked". Rule words from
    /// `RuleCatalog.displayName(of:)`, the value from `FindingText`.
    public static func verdict(_ cell: PieceFitCell) -> String {
        switch cell.verdict {
        case .fits(let score):
            "Fits · \(format(score))"
        case .fitsAfterMoving(let moved, let score):
            moved.isEmpty
                ? "Fits after repair · \(format(score))"
                : "Fits after moving \(list(moved)) · \(format(score))"
        case .doesNotFit(let finding):
            "Does not fit: \(failure(finding))"
        case .notCheckedFully(let finding):
            "Not checked fully: \(failure(finding))"
        case .tooTall(let depth):
            "Too tall: \(Length.feetAndInches(depth)) above the ceiling"
        case .layoutAlreadyFails:
            "Layout already fails"
        case .noItem(let kind):
            "No \(ItemFactory.sentenceWords(kind)) in this layout"
        case .itemLocked(let id):
            "\(id) is locked"
        case .cannotPlace:
            "Cannot be placed"
        }
    }

    /// A failing hard finding: the rule in words and its telling value.
    static func failure(_ finding: RuleFinding) -> String {
        let words = RuleCatalog.displayName(of: finding.ruleID)
        guard let measurement = FindingText.tellingMeasurement(of: finding) else { return words }
        return "\(words) \(FindingText.value(measurement))"
    }

    private static func format(_ score: Double) -> String {
        String(format: "%.2f", score)
    }

    /// Item IDs in a sentence: "sofa-1", "sofa-1 and sofa-2", "a, b and c".
    public static func list(_ ids: [String]) -> String {
        switch ids.count {
        case 1: ids[0]
        case 2: "\(ids[0]) and \(ids[1])"
        default: ids.dropLast().joined(separator: ", ") + " and " + ids.last!
        }
    }
}
