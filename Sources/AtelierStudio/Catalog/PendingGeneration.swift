import AtelierCore
import Foundation

/// A paid generation submitted to a service and not yet downloaded: `catalog/pending/<taskID>.json` (decision 446).
/// The next import of the same product within `lifetime` downloads it rather than paying again, since a service such
/// as Tripo cannot cancel a task and deletes its output after 7 days.
public struct PendingGeneration: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    /// How long a service keeps a finished model: 7 days.
    public static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    public var schemaVersion: Int
    public var taskID: String
    public var service: String
    /// `ProductIdentifier` keys, strongest first.
    public var identifiers: [String]
    public var name: String
    public var maker: String?
    public var productURL: String
    public var photoURL: String
    public var estimate: Money
    public var ledgerReservationID: UUID?
    public var submittedAt: Date
    public var expiresAt: Date
    /// Written before the task was created, and kept when the service's answer was lost: the task's ID is unknown,
    /// so it cannot be waited for, and its reservation stays counted as charged (decision 453). Absent otherwise.
    public var unconfirmed: Bool?
    /// The reservation was settled with what the task cost, though the model could not be prepared, so discarding
    /// the record charges nothing more. Absent otherwise.
    public var settled: Bool?
    /// The hand the photo's words named, which the generated model shows; absent when they named none (decision 543).
    public var photoHand: Handedness?

    public init(
        taskID: String, service: String, identifiers: [ProductIdentifier], name: String, maker: String?,
        productURL: String, photoURL: String, estimate: Money, ledgerReservationID: UUID?, submittedAt: Date
    ) {
        schemaVersion = PendingGeneration.currentSchemaVersion
        self.taskID = taskID
        self.service = service
        self.identifiers = identifiers.sorted().map(\.key)
        self.name = name
        self.maker = maker
        self.productURL = productURL
        self.photoURL = photoURL
        self.estimate = estimate
        self.ledgerReservationID = ledgerReservationID
        self.submittedAt = submittedAt
        expiresAt = submittedAt.addingTimeInterval(PendingGeneration.lifetime)
    }

    /// The record written before a task is created, named for its reservation, since the task has no ID yet.
    public static func unconfirmed(
        reservation: UUID, service: String, identifiers: [ProductIdentifier], name: String, maker: String?,
        productURL: String, photoURL: String, estimate: Money, at date: Date
    ) -> PendingGeneration {
        var record = PendingGeneration(
            taskID: "unconfirmed-\(reservation.uuidString.lowercased())", service: service, identifiers: identifiers,
            name: name, maker: maker, productURL: productURL, photoURL: photoURL, estimate: estimate,
            ledgerReservationID: reservation, submittedAt: date)
        record.unconfirmed = true
        return record
    }

    /// Whether the task can be waited for: its ID is known.
    public var isConfirmed: Bool { unconfirmed != true }

    /// Whether downloading it again may help: its task is known and its model was not already found unusable.
    public var canRetry: Bool { isConfirmed && settled != true }

    /// Whether `taskID` can name a file: 1 to 128 letters, digits, `-` and `_`.
    public static func isValidTaskID(_ taskID: String) -> Bool {
        (1...128).contains(taskID.count)
            && taskID.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}
