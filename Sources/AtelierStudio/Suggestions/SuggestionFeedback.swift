import AtelierCore
import Foundation

/// One line of `feedback.jsonl`: a product the owner dismissed, under one style (decision 871).
public struct SuggestionFeedbackLine: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    /// The profile word for a layout with no profile.
    public static let noProfile = "none"

    public var schemaVersion: Int
    public var productID: String
    /// The layout's profile when dismissed, or `none`.
    public var profileID: String
    public var date: Date

    public init(productID: String, profileID: String?, date: Date) {
        self.schemaVersion = Self.currentSchemaVersion
        self.productID = productID
        self.profileID = profileID ?? Self.noProfile
        self.date = date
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

    /// The products dismissed under `profileID` (nil for no profile).
    public func dismissed(profileID: String?) throws(SuggestionStoreError) -> Set<String> {
        let word = profileID ?? SuggestionFeedbackLine.noProfile
        let lines = try JSONLines.read(SuggestionFeedbackLine.self, from: feedbackFile)
        return Set(lines.filter { $0.profileID == word }.map(\.productID))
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
