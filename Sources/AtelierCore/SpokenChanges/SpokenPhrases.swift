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

    private static let likes: Set<String> = [
        "i like it", "i like this", "i like this one", "i like that", "i like them", "i love it", "i love this",
        "i love this one", "thumbs up",
    ]
    private static let dislikes: Set<String> = [
        "i don t like it", "i don t like this", "i don t like this one", "i don t like that", "i don t like them",
        "i do not like it", "i do not like this", "i hate it", "i hate this", "thumbs down",
    ]

    /// What `words` ask for when they are one of the phrases and nothing more.
    public static func action(in words: String) -> ChangeAction.Kind? {
        let said = plain(words)
        return phrases.first { $0.value.contains(said) }?.key
    }

    /// Whether `words` say the owner likes the piece, or does not, and nothing more (decision 2121).
    public static func isLiked(in words: String) -> Bool? {
        let said = plain(words).replacingOccurrences(of: "dont ", with: "don t ")
        return likes.contains(said) ? true : dislikes.contains(said) ? false : nil
    }

    /// `words` in lower case without punctuation or the polite words around them.
    private static func plain(_ words: String) -> String {
        var parts = words.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let polite: Set<String> = ["please", "ok", "okay", "um", "uh"]
        while let first = parts.first, polite.contains(first) { parts.removeFirst() }
        while let last = parts.last, polite.contains(last) { parts.removeLast() }
        return parts.joined(separator: " ")
    }
}
