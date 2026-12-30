import AtelierCore
import Foundation

/// One line of `feedback.jsonl`: a product the owner dismissed, or asked to be shown again, under one style (decisions
/// 871 and 2100).
///
/// A line that shows a product again keeps version 1 and every field a dismissal has. A build that does not know
/// `shownAgain` reads it as the same dismissal made twice, so the product stays hidden there and every other line holds;
/// a newer version would have made that build refuse the whole file.
public struct SuggestionFeedbackLine: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    /// The profile word for a layout with no profile.
    public static let noProfile = "none"

    public var schemaVersion: Int
    public var productID: String
    /// The layout's profile when dismissed, or `none`.
    public var profileID: String
    public var date: Date
    /// `true` when the line takes the product's earlier dismissals under this style back; absent on a dismissal.
    public var shownAgain: Bool?

    public init(productID: String, profileID: String?, date: Date, shownAgain: Bool = false) {
        self.schemaVersion = Self.currentSchemaVersion
        self.productID = productID
        self.profileID = profileID ?? Self.noProfile
        self.date = date
        self.shownAgain = shownAgain ? true : nil
    }
}

extension SuggestionStore {
    /// Appends a dismissal under an `flock`, since the studio and the CLI may both write.
    public func dismiss(productID: String, profileID: String?, date: Date = Date()) throws(SuggestionStoreError) {
        try withLock { () throws(SuggestionStoreError) in
            try JSONLines.append(
                SuggestionFeedbackLine(productID: productID, profileID: profileID, date: date), to: feedbackFile)
        }
    }

    /// Appends a line that shows a dismissed product again under the style alone (decision 2100); nothing is rewritten.
    public func showAgain(productID: String, profileID: String?, date: Date = Date()) throws(SuggestionStoreError) {
        try withLock { () throws(SuggestionStoreError) in
            try JSONLines.append(
                SuggestionFeedbackLine(productID: productID, profileID: profileID, date: date, shownAgain: true),
                to: feedbackFile)
        }
    }

    /// The products dismissed under `profileID` (nil for no profile): those whose last line, in the file's order, is a
    /// dismissal.
    public func dismissed(profileID: String?) throws(SuggestionStoreError) -> Set<String> {
        let word = profileID ?? SuggestionFeedbackLine.noProfile
        let lines = try JSONLines.read(SuggestionFeedbackLine.self, from: feedbackFile)
        return lines.reduce(into: []) { dismissed, line in
            guard line.profileID == word else { return }
            if line.shownAgain == true {
                dismissed.remove(line.productID)
            } else {
                dismissed.insert(line.productID)
            }
        }
    }

    /// Runs `body` holding an exclusive `flock` on `suggestions/.lock`.
    func withLock<Value>(_ body: () throws(SuggestionStoreError) -> Value) throws(SuggestionStoreError) -> Value {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            throw .unwritable(path: root.path, reason: error.localizedDescription)
        }
        let path = root.appending(path: ".lock").path
        let descriptor = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw .unwritable(path: path, reason: String(cString: strerror(errno))) }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            let code = errno
            guard code == EINTR else { throw .unwritable(path: path, reason: String(cString: strerror(code))) }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }
}
