import AtelierCore
import AtelierDesigner
import CryptoKit
import Foundation

/// The prompt a pass over a run used, recorded in `run.json` so that runs made with different prompts are never mixed
/// or compared unawares. The texts themselves are stored beside it in the run's `prompts/` directory. The prompt is the
/// run's path's: `DirectLayoutPrompt` on the direct path, `IntentPrompt` on the intent path.
public struct PromptRecord: Codable, Sendable, Equatable {
    /// SHA-256 of the path's template text (`DirectLayoutPrompt.templateText` or `IntentPrompt.templateText`): the
    /// instructions, the sections every case shares, the image note and the answer format's schema.
    public var templateDigest: String
    /// SHA-256 of each case's text on the path (`DirectLayoutPrompt.caseText` or `IntentPrompt.caseText`), which also
    /// covers the room's description and the brief, by case ID.
    public var caseDigests: [String: String]
    /// The commit the CLI was built from, when that is known (`SourceCommit`).
    public var commit: String?
    public var recordedAt: Date

    public init(templateDigest: String, caseDigests: [String: String], commit: String?, recordedAt: Date) {
        self.templateDigest = templateDigest
        self.caseDigests = caseDigests
        self.commit = commit
        self.recordedAt = recordedAt
    }

    /// The SHA-256 of `text`'s UTF-8 bytes, as 64 lowercase hex digits.
    public static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The first 12 hex digits of a digest, enough to tell prompts apart in a message or a file name.
    public static func short(_ digest: String) -> String {
        String(digest.prefix(12))
    }

    /// The IDs of the cases both records hold whose prompts differ, sorted.
    func casesDiffering(from other: PromptRecord) -> [String] {
        caseDigests.keys.filter { id in other.caseDigests[id].map { $0 != caseDigests[id] } ?? false }.sorted()
    }
}
