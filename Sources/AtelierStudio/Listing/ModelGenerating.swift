import AtelierCore
import Foundation

/// How a model is generated from a photo.
public struct GenerationOptions: Sendable, Equatable, Codable {
    public enum TextureQuality: String, Sendable, Equatable, Codable {
        case standard
        case detailed
    }

    public var textureQuality: TextureQuality
    /// Remove lighting baked into the photo before texturing.
    public var delight: Bool

    public init(textureQuality: TextureQuality = .standard, delight: Bool = false) {
        self.textureQuality = textureQuality
        self.delight = delight
    }
}

/// A generation the service accepted: from here it will be charged (decision 443).
public struct SubmittedGeneration: Sendable, Equatable, Codable {
    public var taskID: String
    public var submittedAt: Date

    public init(taskID: String, submittedAt: Date) {
        self.taskID = taskID
        self.submittedAt = submittedAt
    }
}

/// How far a generation has come: a fraction from 0 to 1 and the service's status in words.
public struct GenerationProgress: Sendable, Equatable {
    public var fraction: Double
    public var status: String

    public init(fraction: Double, status: String) {
        self.fraction = fraction
        self.status = status
    }
}

/// A finished generation's model, downloaded.
public struct GeneratedModel: Sendable, Equatable {
    /// The GLB, in the folder `wait` was given.
    public var file: URL
    public var taskID: String
    public var cost: Money
    /// The turn about +y, counterclockwise from above, that brings the model's front to +z: 270 for Tripo, whose
    /// models face +x.
    public var frontTurnDegrees: Double

    public init(file: URL, taskID: String, cost: Money, frontTurnDegrees: Double) {
        self.file = file
        self.taskID = taskID
        self.cost = cost
        self.frontTurnDegrees = frontTurnDegrees
    }
}

/// Why a generation did not give a model.
public enum GenerationError: Error, Sendable, Equatable, CustomStringConvertible {
    case noKey(SecretError)
    /// The service refused the request before charging for it, or it could not be sent (-1 with no code of the
    /// service's).
    case rejected(code: Int, message: String)
    /// The service accepted the task, and a later check on it was refused or could not be read (-1 with no code of the
    /// service's). The task may still finish, and is counted as charged (decision 1491).
    case checkFailed(code: Int, message: String)
    /// The service refused to create the task because it is running as many as it allows this account, which it does not
    /// charge for (decision 1341).
    case busy
    /// The task ended without a model, which the service does not charge for.
    case ended(status: String)
    /// The task, which the service accepted, did not finish in the time Drawing Room waits. An upload that takes too
    /// long is `rejected` (decision 1901).
    case timedOut
    /// The service deleted the task's files, seven days after it finished.
    case expired
    case downloadFailed(String)
    case canceled
    /// The photo cannot be sent: not a JPEG or PNG, or over 20 MB.
    case unsuitablePhoto(String)
    /// The request to create the task was sent and its answer was lost (a dropped connection, a timeout or a cancel),
    /// so the service may have accepted and charged for it; it is counted as charged (decision 453).
    case outcomeUnknown(String)

    public var description: String {
        switch self {
        case .noKey(let error): error.description
        case .rejected(-1, let message): "The generation did not start, and nothing was charged: \(message)"
        case .rejected(let code, let message): "The generation was refused before it began (\(code)): \(message)"
        case .checkFailed(let code, let message):
            "Tripo accepted the generation, but Drawing Room could not check on it\(code == -1 ? "" : " (\(code))"): "
                + "\(message) It may still finish. It is counted as charged and kept as pending."
        case .busy: Self.busyLine
        case .ended: "The generation ended without a model. Nothing is charged for it."
        case .timedOut: "The generation took longer than twenty minutes. It may still finish; try again later."
        case .expired: "The generated model's files were deleted after seven days."
        case .downloadFailed(let reason): "The generated model could not be downloaded: \(reason)"
        case .canceled: "The generation was canceled."
        case .unsuitablePhoto(let reason): "The photo cannot be sent: \(reason)"
        case .outcomeUnknown(let reason):
            "Tripo may have accepted the generation, but its answer was lost (\(reason)). It is counted as charged "
                + "and kept as pending."
        }
    }

    /// What `busy` says of a generation, a retexture or an edit.
    public static let busyLine =
        "Tripo is busy with other work on this account, so nothing was started and nothing was charged. Try again in a "
        + "minute."

    /// Whether the service charged for the generation that failed this way.
    public var wasCharged: Bool {
        switch self {
        case .checkFailed, .downloadFailed, .expired, .outcomeUnknown: true
        default: false
        }
    }
}

/// A model generated from one photo (decision 443): `TripoClient` in the app and the CLI, `StandInGenerator` in tests
/// and screenshots.
public protocol ModelGenerating: Sendable {
    /// The service's name in the ledger and the catalog: "tripo".
    var service: String { get }
    /// What one generation with `options` costs.
    func estimate(_ options: GenerationOptions) -> Money
    /// Uploads the photo and starts the generation; from here it is charged.
    func submit(photo: URL, options: GenerationOptions) async throws(GenerationError) -> SubmittedGeneration
    /// Waits for the task, then downloads its model into `folder`.
    func wait(
        for task: SubmittedGeneration, into folder: URL, progress: @escaping @Sendable (GenerationProgress) -> Void
    ) async throws(GenerationError) -> GeneratedModel
}
