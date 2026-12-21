import AtelierCore
import Foundation
import Synchronization

/// What the model that reads a photo's instruction is shown (decision 1333): the product's name, kind and the page's
/// selection in words, the photo, the photo marked with each object's number, those numbers, and the owner's
/// instruction when there is one.
public struct PhotoInstructionRequest: Sendable, Equatable {
    /// The product's name, cleaned as data by the caller (`QuotedName.clean`, decision 1071).
    public var productName: String
    /// The proposed kind, in words.
    public var kind: String?
    /// The page's selection in words, cleaned as data by the caller.
    public var selectionLines: [String]
    /// The photo.
    public var photo: URL
    /// The photo with each object outlined and numbered (`PhotoSubjectFinding.markedPhoto`).
    public var markedPhoto: URL
    /// The objects' numbers, as `PhotoSubjects.numbers` gives them.
    public var numbers: [Int]
    /// The owner's instruction; `nil` for the model to write one.
    public var instruction: String?

    public init(
        productName: String, kind: String?, selectionLines: [String], photo: URL, markedPhoto: URL, numbers: [Int],
        instruction: String?
    ) {
        self.productName = productName
        self.kind = kind
        self.selectionLines = selectionLines
        self.photo = photo
        self.markedPhoto = markedPhoto
        self.numbers = numbers
        self.instruction = instruction
    }
}

/// A photo's instruction read or written, and the objects it keeps.
public struct PhotoReading: Sendable, Equatable {
    /// The owner's instruction as given, cleaned, or the model's, one line.
    public var instruction: String
    /// The objects to keep, only numbers the request named; empty when the model named none of them.
    public var keep: Set<Int>
    /// Whether the instruction asks to remove something on or in front of the product, which a cut-out cannot do.
    public var needsEdit: Bool
    /// The registry name of the model that read it.
    public var model: String

    public init(instruction: String, keep: Set<Int>, needsEdit: Bool, model: String) {
        self.instruction = instruction
        self.keep = keep
        self.needsEdit = needsEdit
        self.model = model
    }
}

/// One reading's result: the reading, or `nil` with the refusal when no call was made.
public struct PhotoReadingOutcome: Sendable, Equatable {
    public var reading: PhotoReading?
    /// Why no call was made: the launch's cap, the ledger, or a model that cannot see. `nil` when a call was made and
    /// failed, or when the photo did not decode.
    public var refusal: String?

    public init(reading: PhotoReading?, refusal: String? = nil) {
        self.reading = reading
        self.refusal = refusal
    }
}

/// Reads or writes a marked photo's instruction and names the objects to keep, in one counted call (decision 1333):
/// the app's `StudioPhotoInstructor` over the launch's budget, `StandInPhotoInstructor` in tests and screenshots.
public protocol PhotoInstructing: Sendable {
    /// The models the owner may pick, by registry name: only those that can see.
    var modelNames: [String] { get }
    func read(_ request: PhotoInstructionRequest, modelName: String) async -> PhotoReadingOutcome
}

/// Answers from a table keyed by the photo's file-name suffix, as `StandInSubjectFinder` does, and counts its calls. As
/// the live reader does, an owner's instruction comes back as given, cleaned, and only the request's numbers are kept;
/// a photo not in the table has no reading.
public struct StandInPhotoInstructor: PhotoInstructing {
    private final class Calls: Sendable {
        let requests = Mutex<[PhotoInstructionRequest]>([])
    }

    public var table: [String: PhotoReading]
    public let modelNames: [String]
    private let refusal: String?
    private let log = Calls()

    public init(_ table: [String: PhotoReading], modelNames: [String] = ["stand-in"], refusal: String? = nil) {
        self.table = table
        self.modelNames = modelNames
        self.refusal = refusal
    }

    /// The calls made, refused ones not counted.
    public var calls: Int { log.requests.withLock { $0.count } }

    /// The requests read, in order.
    public var requests: [PhotoInstructionRequest] { log.requests.withLock { $0 } }

    public func read(_ request: PhotoInstructionRequest, modelName: String) async -> PhotoReadingOutcome {
        if let refusal { return PhotoReadingOutcome(reading: nil, refusal: refusal) }
        log.requests.withLock { $0.append(request) }
        let name = request.photo.lastPathComponent
        guard let found = table[name] ?? table.keys.sorted().first(where: { name.hasSuffix($0) }).flatMap({ table[$0] })
        else { return PhotoReadingOutcome(reading: nil) }
        let given = request.instruction.map(PhotoInstructionText.cleaned).flatMap { $0.isEmpty ? nil : $0 }
        return PhotoReadingOutcome(
            reading: PhotoReading(
                instruction: given ?? found.instruction, keep: found.keep.intersection(request.numbers),
                needsEdit: found.needsEdit, model: modelName))
    }
}
