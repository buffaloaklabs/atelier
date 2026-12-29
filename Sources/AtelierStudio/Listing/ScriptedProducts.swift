import AtelierCore
import Foundation
import Synchronization

/// How one product of a script goes, by the last part of its page's address, so a picture shows See the Room with
/// These in every state at once (decision 1906).
public enum ScriptedOutcome: String, Codable, Sendable {
    /// The page has a model of its own.
    case pageModel
    /// Its generation finishes, runs without end, is refused as busy, ends without a model, is not downloaded in time,
    /// or has its answer lost.
    case done, running, busy, failing, timingOut, losingAnswer
    /// Another job is making its model, and never ends.
    case elsewhere
}

/// A page for every address, each its own product: the script's page with its address, numbers and photos renamed after
/// the last part of the address asked for.
final class ScriptedProductPages: ProductPageLoading {
    private let page: ProductPage
    private let outcomes: [String: ScriptedOutcome]
    private let transport: StandInTransport
    private let photo: URL
    private let generations = Mutex<GenerationsUnderWay?>(nil)

    init(page: ProductPage, outcomes: [String: ScriptedOutcome], transport: StandInTransport, photo: URL) {
        self.page = page
        self.outcomes = outcomes
        self.transport = transport
        self.photo = photo
    }

    /// Where a product made elsewhere is claimed when its page is read.
    func claim(in generations: GenerationsUnderWay) {
        self.generations.withLock { $0 = generations }
    }

    func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
        -> ProductPage
    {
        progress(.reading)
        let slug = url.lastPathComponent
        let outcome = outcomes[slug]
        guard let data = try? JSONEncoder().encode(page), let text = String(data: data, encoding: .utf8) else {
            throw .unreachable("the made-up page did not encode")
        }
        // JSON may escape its slashes, so only the parts between them are replaced.
        var renamed =
            text
            .replacingOccurrences(of: "made-up-lounge-chair", with: slug)
            .replacingOccurrences(of: "HP-1234.A", with: "HP-\(slug)")
            .replacingOccurrences(of: "40012345", with: "sku-\(slug)")
        for number in 1...3 {
            renamed = renamed.replacingOccurrences(of: "\(number).jpg", with: "\(slug)-\(number).jpg")
        }
        if outcome != .pageModel { renamed = renamed.replacingOccurrences(of: "3DModel", with: "MadeUpNothing") }
        guard let made = try? JSONDecoder().decode(ProductPage.self, from: Data(renamed.utf8)) else {
            throw .unreachable("the made-up page did not decode")
        }
        let listing = ListingParser.parse(made)
        for address in listing.photos { transport.stub(address.absoluteString, .file(photo)) }
        if outcome == .elsewhere { _ = generations.withLock { $0?.claim(listing.identifiers) } }
        return made
    }
}

/// A generator whose generations go as the script says of each photo's product, `done` for the rest.
final class ScriptedProductGenerator: ModelGenerating {
    private let outcomes: [String: ScriptedOutcome]
    private let model: URL
    private let tasks = Mutex<[String: StandInGenerator]>([:])

    init(outcomes: [String: ScriptedOutcome], model: URL) {
        self.outcomes = outcomes
        self.model = model
    }

    var service: String { StandInGenerator(.running).service }
    func estimate(_ options: GenerationOptions) -> Money { StandInGenerator(.running).estimate(options) }

    func submit(photo: URL, options: GenerationOptions) async throws(GenerationError) -> SubmittedGeneration {
        let outcome = outcomes.first { photo.lastPathComponent.contains($0.key) }?.value
        let mode: StandInGenerator.Mode =
            switch outcome {
            case .running: .running
            case .busy: .busy
            case .failing: .failing
            case .timingOut: .timingOut
            case .losingAnswer: .losingAnswer
            case .pageModel, .done, .elsewhere, nil: .done(model: model)
            }
        let generator = StandInGenerator(mode)
        let task = try await generator.submit(photo: photo, options: options)
        tasks.withLock { $0[task.taskID] = generator }
        return task
    }

    func wait(
        for task: SubmittedGeneration, into folder: URL, progress: @escaping @Sendable (GenerationProgress) -> Void
    ) async throws(GenerationError) -> GeneratedModel {
        let generator = tasks.withLock { $0[task.taskID] } ?? StandInGenerator(.done(model: model))
        return try await generator.wait(for: task, into: folder, progress: progress)
    }
}
