import AtelierCore
import Foundation

/// What VoiceOver is told of something that appears away from its cursor (decision 1709).
public enum SpokenNews {
    /// "The designer run ended: 2 layouts saved, 1 not made." A critique says whether it chose.
    public static func designerRun(saved: Int, notMade: Int) -> String {
        let made = saved == 1 ? "1 layout saved" : "\(saved) layouts saved"
        return "The designer run ended: \(saved == 0 ? "no layout saved" : made)"
            + (notMade > 0 ? ", \(notMade) not made." : ".")
    }

    public static func critique(chose: Bool) -> String {
        chose ? "The critique ended with a choice." : "The critique ended without a choice."
    }

    /// What a request to the designer came to, in the words its card shows.
    public static func answer(_ answer: ConversationTurn.Answer) -> String {
        switch answer {
        case .proposals(let proposals):
            let titles = proposals.map { SpokenText.lengths(in: $0.title) }.joined(separator: "; ")
            return
                "The designer proposes \(proposals.count == 1 ? "a change" : "\(proposals.count) changes"): \(titles)"
        case .question(let words), .refusal(let words), .failed(let words): return SpokenText.lengths(in: words)
        }
    }

    /// An import that now waits on the owner or has stopped; `nil` for any other state.
    public static func importRow(name: String, status: ImportRowStatus) -> String? {
        switch status {
        case .needsYou, .failed: ImportRowText.accessibilityLabel(name: name, status: status, detail: nil)
        default: nil
        }
    }
}
