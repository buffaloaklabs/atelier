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
    /// The task's model was downloaded and could not be prepared, so it is not downloaded again; its cost was settled,
    /// so discarding the record charges nothing more. Absent otherwise.
    public var settled: Bool?
    /// What the task cost, once the ledger's reservation was settled with it: a second download and a discard settle
    /// nothing more. Kept apart from `settled`, since a model paid for can still be downloaded again (decision 1610).
    /// Absent before, and in a record an earlier build wrote.
    public var chargedCost: Money?
    /// The hand the photo's words named, which the generated model shows; absent when they named none (decision 543).
    public var photoHand: Handedness?
    /// What was paid for: absent for a generation from a photo, `retexture` for a catalog entry's model retextured
    /// (decision 568), which no import of the product ever takes for its model, and `photoEdit` for a photo edited
    /// (decision 1791), which gives a picture and never a model.
    public var purpose: Purpose?
    /// The catalog entry whose model a retexture paints; absent for a generation.
    public var entryID: String?
    /// The words a retexture or a photo's edit was given, so trying the same again downloads it rather than paying
    /// twice. An edit's are the owner's, cleaned, without the sentence sent after them.
    public var prompt: String?
    /// How the photo sent was prepared, when it was (decision 1331); its image is kept as
    /// `catalog/pending/inputs/<preparedSHA256>.png` until the last record naming it is removed. Absent otherwise.
    public var input: GenerationInput?
    /// The service's model an edit asked for (decision 1791); absent for anything else.
    public var editModel: String?
    /// The SHA-256 of the photo an edit was sent, the original, which is kept as a prepared photo is until the last
    /// record naming it is removed; absent for anything else.
    public var photoSHA256: String?
    /// The edited photo's address on the product's page; absent for the owner's own photo and for anything else.
    public var photoSourceURL: String?

    /// An earlier build does not know `photoEdit`, so it leaves such a record alone rather than wait for a model.
    public enum Purpose: String, Codable, Sendable, Equatable {
        case retexture
        case photoEdit
    }

    /// Whether the record is a retexture's.
    public var isRetexture: Bool { purpose == .retexture }

    /// Whether the record is a photo's edit's (decision 1791).
    public var isPhotoEdit: Bool { purpose == .photoEdit }

    /// Whether the record is a generation's from a photo, whose model is the product's.
    public var isGeneration: Bool { purpose == nil }

    /// Whether the record is an edit's whose picture was never downloaded and still may be: the same edit is not paid
    /// for again while it stands (decision 1791).
    public var isUnfinishedEdit: Bool { isPhotoEdit && canRetry && !isCostSettled }

    /// The digests of the photos kept while the record stands.
    var keptDigests: [String] { [input?.preparedSHA256, photoSHA256].compactMap(\.self) }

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

    /// Whether the ledger holds what the task cost, so nothing more is settled for it (decision 1610).
    public var isCostSettled: Bool { chargedCost != nil || settled == true }

    /// Whether `taskID` can name a file: 1 to 128 letters, digits, `-` and `_`.
    public static func isValidTaskID(_ taskID: String) -> Bool {
        (1...128).contains(taskID.count)
            && taskID.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}
