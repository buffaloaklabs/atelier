import AtelierCore
import Foundation
import Synchronization

/// A finished edit's image, downloaded.
public struct EditedPhoto: Sendable, Equatable {
    /// The edited image, a PNG, in the folder `waitForEdit` was given.
    public var file: URL
    public var taskID: String
    public var cost: Money
    public var costSource: CostSource

    /// Where an edit's cost comes from.
    public enum CostSource: Sendable, Equatable {
        /// The service named the amount.
        case amount
        /// The service named only the credits it used, turned into dollars at its published rate.
        case credits
        /// The service named neither, so the cost is its estimate.
        case estimate
    }

    public init(file: URL, taskID: String, cost: Money, costSource: CostSource = .amount) {
        self.file = file
        self.taskID = taskID
        self.cost = cost
        self.costSource = costSource
    }
}

/// A paid service that edits a photo from words (decision 1337), for an instruction a cut-out cannot carry out:
/// `TripoClient` (decision 1338), and `StandInPhotoEditor` in tests and screenshots.
public protocol PhotoEditing: Sendable {
    /// The service's name in the ledger and the catalog: "tripo".
    var service: String { get }
    /// The service's model that edits, recorded with the edit.
    var model: String { get }
    /// What one edit costs.
    func estimate() -> Money
    /// Uploads the photo and starts the edit; from here it is charged. Throws `.outcomeUnknown` when the answer to the
    /// create request was lost, and any other error only when nothing was charged.
    func submit(photo: URL, instruction: String) async throws(GenerationError) -> SubmittedGeneration
    /// Waits for the task, then writes its image into `folder` as a PNG. Throws `.ended` when the task ended without an
    /// image, which is not charged.
    func waitForEdit(_ task: SubmittedGeneration, into folder: URL) async throws(GenerationError) -> EditedPhoto
}

/// A made-up editor for tests and screenshots: no service is reached. Records what it was sent.
public struct StandInPhotoEditor: PhotoEditing {
    public enum Mode: Sendable {
        /// Every edit finishes with a copy of the image.
        case done(URL)
        /// The service refuses every request.
        case refuses
        /// The service is busy with another task and refuses every request (decision 1341).
        case busy
        /// Every create request's answer is lost (decision 453).
        case losesItsAnswer
        /// Every edit ends without an image.
        case endsWithoutAnImage
        /// Every edit is done and its image cannot be downloaded.
        case losesTheImage
    }

    /// A photo and the words sent with it.
    public struct Submission: Sendable, Equatable {
        public var photo: URL
        public var instruction: String
    }

    private final class Log: Sendable {
        let submissions = Mutex<[Submission]>([])
    }

    public let service = "tripo"
    public let model = "made-up-edit"
    public let mode: Mode
    private let price: Money
    private let cost: Money
    private let log = Log()

    /// An editor whose edits are offered at `estimate`, $0.05 by default, and cost `cost`, the estimate by default.
    public init(
        _ mode: Mode, estimate: Money = Money(amount: Decimal(string: "0.05")!, currency: "USD"), cost: Money? = nil
    ) {
        self.mode = mode
        self.price = estimate
        self.cost = cost ?? estimate
    }

    /// What was sent, in order.
    public var submissions: [Submission] { log.submissions.withLock { $0 } }

    public func estimate() -> Money { price }

    public func submit(photo: URL, instruction: String) async throws(GenerationError) -> SubmittedGeneration {
        let number = log.submissions.withLock {
            $0.append(Submission(photo: photo, instruction: instruction))
            return $0.count
        }
        switch mode {
        case .refuses: throw .rejected(code: 2010, message: "made-up refusal")
        case .busy: throw .busy
        case .losesItsAnswer: throw .outcomeUnknown("made-up dropped connection")
        case .done, .endsWithoutAnImage, .losesTheImage:
            return SubmittedGeneration(taskID: "made-up-edit-\(number)", submittedAt: Date())
        }
    }

    public func waitForEdit(_ task: SubmittedGeneration, into folder: URL) async throws(GenerationError) -> EditedPhoto
    {
        switch mode {
        case .done(let image):
            let file = folder.appending(path: "edited.png")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: file)
                try FileManager.default.copyItem(at: image, to: file)
            } catch {
                throw .downloadFailed(error.localizedDescription)
            }
            return EditedPhoto(file: file, taskID: task.taskID, cost: cost)
        case .endsWithoutAnImage: throw .ended(status: "failed")
        case .losesTheImage: throw .downloadFailed("the connection was lost")
        case .refuses: throw .rejected(code: 2010, message: "made-up refusal")
        case .busy: throw .busy
        case .losesItsAnswer: throw .outcomeUnknown("made-up dropped connection")
        }
    }
}
