import AtelierCore
import Foundation

/// Why a file of the house could not be read, in words a person can act on, with the error's own words kept apart
/// (decision 1853). The window shows `words`; `detail`, which can hold a decoding error, is its tooltip and is logged.
public struct HouseFileProblem: Sendable, Equatable {
    public var words: String
    /// The error's description, when `words` leave something of it out.
    public var detail: String?

    public init(words: String, detail: String? = nil) {
        self.words = words
        self.detail = detail
    }

    public init(_ error: any Error) {
        let words: String?
        switch error {
        case let error as ProjectStoreError: words = Self.words(error)
        case let error as HouseError: words = Self.words(error)
        case let error as PieceCatalogError: words = Self.words(error)
        case let error as ImportLibraryError:
            words =
                switch error {
                case .unreadable: Self.unreadable(ImportLibrary.recordFile)
                case .house(let error): Self.words(error)
                default: nil
                }
        case let error as EditSessionError:
            if case .store(let error) = error { words = Self.words(error) } else { words = nil }
        default: words = nil
        }
        let own = String(describing: error)
        self.init(words: words ?? own, detail: words == nil ? nil : own)
    }

    /// Why a save failed (decision 1864): a file that could not be written says what to try, one that could not be read
    /// first says what reading it says, and a refusal of what was typed keeps its own words.
    public init(saving error: any Error) {
        let path: String?
        switch error {
        case ProjectStoreError.unwritable(let target, _), HouseError.unwritable(let target, _),
            PieceCatalogError.unwritable(let target, _), HouseError.store(.unwritable(let target, _)):
            path = target
        case PieceCatalogError.invalid:
            self.init(words: String(describing: error))
            return
        default: path = nil
        }
        guard let path else {
            self.init(error)
            return
        }
        self.init(
            words: "\(URL(fileURLWithPath: path).lastPathComponent) could not be written, so nothing was saved. Check "
                + "that this Mac has free space and that you can change files in the house's folder, then try again.",
            detail: String(describing: error))
    }

    private static func words(_ error: ProjectStoreError) -> String? {
        switch error {
        // A layout that reads and does not fit its room (decision 1958).
        case .invalid(let file, let reason) where file.hasPrefix("designs/"): misfit(file, reason)
        case .unreadable(let file, _), .invalid(let file, _): unreadable(file)
        case .missingFile(let file, _): missing(file)
        case .newerSchemaVersion(let file, _, _): newer(file)
        default: nil
        }
    }

    private static func words(_ error: HouseError) -> String? {
        switch error {
        case .unreadable(let file, _), .invalid(let file, _): unreadable(file)
        case .store(let error): words(error)
        default: nil
        }
    }

    private static func words(_ error: PieceCatalogError) -> String? {
        switch error {
        case .unreadable, .invalid: "The pieces catalog could not be read (\(PieceCatalog.catalogFile)). \(wayOn)"
        case .newerSchemaVersion: newer(PieceCatalog.catalogFile)
        default: nil
        }
    }

    private static let wayOn =
        "If the house is shared through iCloud Drive, the file may still be arriving: try again in a minute. If that does "
        + "not help, put an earlier copy of the file back from a backup."

    static func unreadable(_ file: String) -> String { "\(file) could not be read. \(wayOn)" }
    static func misfit(_ file: String, _ reason: String) -> String {
        let why = reason.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: " ")
        return "\(file) does not fit its room as the room is now (\(ProblemText.inFeet(why))). \(wayOn)"
    }
    static func missing(_ file: String) -> String { "\(file) is missing. \(wayOn)" }
    static func newer(_ file: String) -> String {
        "\(file) was written by a newer version of Drawing Room. Update Drawing Room on this Mac to open it."
    }
}
