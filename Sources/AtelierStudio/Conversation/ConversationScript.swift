import AtelierCore
import Foundation

/// Made-up requests with what each reads as, for `ScriptedEditParser`.
public struct ConversationScript: Codable, Sendable {
    public struct Entry: Codable, Sendable {
        public var words: String
        public var parsed: ParsedRequest

        public init(words: String, parsed: ParsedRequest) {
            self.words = words
            self.parsed = parsed
        }
    }

    public var entries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries
    }

    public static func load(from url: URL) throws -> ConversationScript {
        try ContractCoding.decoder.decode(ConversationScript.self, from: Data(contentsOf: url))
    }
}
