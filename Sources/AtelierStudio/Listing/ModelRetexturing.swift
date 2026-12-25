import AtelierCore
import Foundation
import Synchronization

/// What a retexture asks for (decision 568): words for the fabric and the legs chosen, and, when the local finish used
/// one, the page's image of the fabric.
public struct RetexturePrompt: Sendable, Equatable, Codable {
    /// How the image is sent: a swatch is a style to follow, a photo is a view of the product to match.
    public enum ImageRole: String, Sendable, Equatable, Codable {
        case style
        case view
    }

    /// "A sofa upholstered in Made-Up Oatmeal fabric, with walnut legs."
    public var text: String
    /// The image downloaded, when there is one.
    public var image: URL?
    public var imageRole: ImageRole?
    /// The image's address on the page, for the record.
    public var imageSource: String?

    public init(text: String, image: URL? = nil, imageRole: ImageRole? = nil, imageSource: String? = nil) {
        self.text = text
        self.image = image
        // Kept while only the address is known, so the download keeps how it is sent (decision 603).
        self.imageRole = image == nil && imageSource == nil ? nil : imageRole
        self.imageSource = imageSource
    }

    /// The prompt for `finishes`, the finishes chosen, on a piece of `kind`: the fabric's and the legs' option values
    /// in a sentence, and the upholstery's swatch (a style) or photo (a view) as `image`, downloaded to `imageFile`.
    public static func make(finishes: [AppliedFinish], kind: FurnitureKind?, imageFile: URL? = nil) -> RetexturePrompt {
        let noun = kind.map(Self.noun) ?? "piece of furniture"
        let fabric = finishes.first { $0.part == .upholstery }?.optionValue
        let legs = finishes.first { $0.part == .legs }?.optionValue
        var text = ("aeiou".contains(noun.first ?? "x") ? "An " : "A ") + noun
        if let fabric { text += " upholstered in \(fabric) fabric" }
        if let legs { text += "\(fabric == nil ? "" : ",") with \(legs.lowercased()) legs" }
        text += "."
        var role: ImageRole?
        var source: String?
        switch finishes.first(where: { $0.part == .upholstery })?.source {
        case .swatch(let url)?:
            role = .style
            source = url
        case .fabricPhoto(let url)?:
            role = .view
            source = url
        default: break
        }
        return RetexturePrompt(
            text: text, image: source == nil ? nil : imageFile, imageRole: role, imageSource: source)
    }

    /// A kind in the words of a prompt: "sofa", "armchair".
    static func noun(_ kind: FurnitureKind) -> String {
        if kind == .other { return "piece of furniture" }
        var words = ""
        for character in kind.rawValue {
            if character.isUppercase { words += " " }
            words += character.lowercased()
        }
        return words
    }
}

/// One retexture: the original model, as the catalog keeps it, the prompt and the quality.
public struct RetextureRequest: Sendable, Equatable {
    public var model: URL
    public var prompt: RetexturePrompt
    public var quality: GenerationOptions.TextureQuality

    public init(model: URL, prompt: RetexturePrompt, quality: GenerationOptions.TextureQuality = .standard) {
        self.model = model
        self.prompt = prompt
        self.quality = quality
    }
}

/// A paid service that paints new textures onto a model it is given (decision 568): `TripoClient` in the app,
/// `StandInRetexturer` in tests and screenshots. The model it returns keeps the frame of the model sent: its
/// `frontTurnDegrees` is the turn on top of the original's.
public protocol ModelRetexturing: Sendable {
    /// The service's name in the ledger: "tripo".
    var service: String { get }
    /// What one retexture at `quality` costs.
    func estimate(_ quality: GenerationOptions.TextureQuality) -> Money
    /// Refuses, before any money is reserved, a model the service cannot be sent (decision 605).
    func checkUpload(_ model: URL) async throws(GenerationError)
    /// Uploads the model and the image and starts the task; from here it is charged.
    func submit(_ request: RetextureRequest) async throws(GenerationError) -> SubmittedGeneration
    /// Waits for the task, then downloads its model into `folder`.
    func waitForRetexture(
        _ task: SubmittedGeneration, into folder: URL, progress: @escaping @Sendable (GenerationProgress) -> Void
    ) async throws(GenerationError) -> GeneratedModel
}

/// A made-up retexturer for tests and screenshots: no service is reached.
public final class StandInRetexturer: ModelRetexturing {
    public enum Mode: Sendable {
        /// Every retexture finishes with a copy of `model`.
        case done(model: URL)
        /// Every retexture runs until the task is canceled.
        case running
        /// The service refuses every request.
        case rejecting
        /// The service is busy with another task and refuses every request (decision 1341).
        case busy
        /// Every create request's answer is lost (decision 453).
        case losingAnswer
        /// Every task is accepted and waiting for it times out, so it stays pending.
        case timingOut
        /// Every model is too large to send (decision 605).
        case tooLarge
    }

    public let service = "tripo"
    public let mode: Mode
    private let state = Mutex((submits: 0, waits: 0, requests: [RetextureRequest]()))

    public init(_ mode: Mode) {
        self.mode = mode
    }

    public var submitCount: Int { state.withLock { $0.submits } }
    public var waitCount: Int { state.withLock { $0.waits } }
    public var requests: [RetextureRequest] { state.withLock { $0.requests } }

    public func estimate(_ quality: GenerationOptions.TextureQuality) -> Money {
        Money(amount: Decimal(string: quality == .detailed ? "0.20" : "0.10")!, currency: "USD")
    }

    public func checkUpload(_ model: URL) async throws(GenerationError) {
        if case .tooLarge = mode { throw .rejected(code: -1, message: "The made-up model is too large to send.") }
    }

    public func submit(_ request: RetextureRequest) async throws(GenerationError) -> SubmittedGeneration {
        state.withLock {
            $0.submits += 1
            $0.requests.append(request)
        }
        if case .rejecting = mode { throw .rejected(code: 2010, message: "made-up refusal") }
        if case .busy = mode { throw .busy }
        if case .losingAnswer = mode { throw .outcomeUnknown("made-up dropped connection") }
        return SubmittedGeneration(
            taskID: "made-up-texture-\(UUID().uuidString.prefix(8).lowercased())", submittedAt: Date())
    }

    public func waitForRetexture(
        _ task: SubmittedGeneration, into folder: URL, progress: @escaping @Sendable (GenerationProgress) -> Void
    ) async throws(GenerationError) -> GeneratedModel {
        state.withLock { $0.waits += 1 }
        switch mode {
        case .done(let model):
            progress(GenerationProgress(fraction: 0.5, status: "running"))
            let file = folder.appending(path: "retextured.\(model.pathExtension)")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: file)
                try FileManager.default.copyItem(at: model, to: file)
            } catch {
                throw .downloadFailed(error.localizedDescription)
            }
            progress(GenerationProgress(fraction: 1, status: "success"))
            return GeneratedModel(file: file, taskID: task.taskID, cost: estimate(.standard), frontTurnDegrees: 0)
        case .running:
            progress(GenerationProgress(fraction: 0.5, status: "running"))
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
            throw .canceled
        case .busy: throw .busy
        case .rejecting, .tooLarge: throw .rejected(code: 2010, message: "made-up refusal")
        case .losingAnswer: throw .outcomeUnknown("made-up dropped connection")
        case .timingOut: throw .timedOut
        }
    }
}
