import AtelierCore
import Foundation

/// The few sentences the headset carries out itself, as its card's buttons do (decision 2115). Anything else is a request
/// for the Mac to read.
public enum SpokenPhrases {
    private static let phrases: [ChangeAction.Kind: Set<String>] = [
        .keep: ["keep it", "keep this", "keep this one", "keep that", "keep them", "i ll keep it", "yes keep it"],
        .undo: ["undo", "undo that", "undo it", "go back"],
        .restore: [
            "put the old one back", "put it back", "put the old ones back", "bring the old one back",
            "go back to the old one", "i liked the old one better",
        ],
        .another: [
            "another", "another one", "show me another", "show me another one", "try another", "try another one",
            "next one", "something else", "show me something else",
        ],
        .turn: ["turn it around", "turn this around", "turn it round", "it s backwards", "it s facing the wrong way"],
        .cancel: ["cancel", "stop", "never mind", "nevermind", "forget it"],
    ]

    /// What `words` ask for when they are one of the phrases and nothing more.
    public static func action(in words: String) -> ChangeAction.Kind? {
        var parts = words.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let polite: Set<String> = ["please", "ok", "okay", "um", "uh"]
        while let first = parts.first, polite.contains(first) { parts.removeFirst() }
        while let last = parts.last, polite.contains(last) { parts.removeLast() }
        let said = parts.joined(separator: " ")
        return phrases.first { $0.value.contains(said) }?.key
    }
}
