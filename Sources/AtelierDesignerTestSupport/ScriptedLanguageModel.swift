import Foundation
import FoundationModels
import Synchronization

/// What a `ScriptedLanguageModel` saw in one request.
public struct ScriptedRequest: Sendable, Equatable {
    /// Every instructions entry's text, joined by blank lines.
    public var instructions: String
    /// The text of the last prompt in the transcript, the one being answered.
    public var prompt: String
    /// Image attachments in that prompt.
    public var imageCount: Int
    /// Whether the request asked for guided generation.
    public var hasSchema: Bool

    public init(instructions: String, prompt: String, imageCount: Int, hasSchema: Bool) {
        self.instructions = instructions
        self.prompt = prompt
        self.imageCount = imageCount
        self.hasSchema = hasSchema
    }
}

public enum ScriptedLanguageModelError: Error, Equatable, CustomStringConvertible {
    /// The model was asked more often than it has replies.
    case exhausted(requestNumber: Int)

    public var description: String {
        switch self {
        case .exhausted(let number): "scripted model has no reply for request \(number)"
        }
    }
}

/// A `LanguageModel` for tests: it answers each request with the next scripted reply and records what it was asked.
///
/// A text reply is sent as the whole response, so for guided generation it must be JSON that decodes to the requested
/// type. Copies share one script and one request log.
public struct ScriptedLanguageModel: LanguageModel, Hashable {
    public enum Reply: Sendable {
        case text(String)
        case failure(any Error)
    }

    private let script: Script

    public init(_ replies: [Reply]) {
        script = Script(replies: replies)
    }

    /// A model that answers with `responses`, in order.
    public init(responses: [String]) {
        self.init(responses.map(Reply.text))
    }

    /// Every request received so far, in order.
    public var requests: [ScriptedRequest] {
        script.state.withLock { $0.requests }
    }

    public var capabilities: LanguageModelCapabilities {
        LanguageModelCapabilities([.vision, .guidedGeneration])
    }

    public var executorConfiguration: ScriptedLanguageModel { self }

    public static func == (lhs: ScriptedLanguageModel, rhs: ScriptedLanguageModel) -> Bool {
        lhs.script === rhs.script
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(script))
    }

    public struct Executor: LanguageModelExecutor {
        public init(configuration: ScriptedLanguageModel) throws {}

        public func respond(
            to request: LanguageModelExecutorGenerationRequest,
            model: ScriptedLanguageModel,
            streamingInto channel: LanguageModelExecutorGenerationChannel
        ) async throws {
            switch model.script.next(recording: ScriptedRequest(request)) {
            case .text(let text):
                await channel.send(.response(action: .appendText(text, tokenCount: 0)))
            case .failure(let error):
                throw error
            }
        }
    }
}

/// The replies still to give and the requests seen, shared by every copy of one model.
private final class Script: Sendable {
    struct State {
        var replies: [ScriptedLanguageModel.Reply]
        var requests: [ScriptedRequest] = []
    }

    let state: Mutex<State>

    init(replies: [ScriptedLanguageModel.Reply]) {
        state = Mutex(State(replies: replies))
    }

    func next(recording request: ScriptedRequest) -> ScriptedLanguageModel.Reply {
        state.withLock { state in
            state.requests.append(request)
            guard !state.replies.isEmpty else {
                return .failure(ScriptedLanguageModelError.exhausted(requestNumber: state.requests.count))
            }
            return state.replies.removeFirst()
        }
    }
}

extension ScriptedRequest {
    fileprivate init(_ request: LanguageModelExecutorGenerationRequest) {
        var instructions: [String] = []
        var lastPrompt: [Transcript.Segment] = []
        for entry in request.transcript {
            switch entry {
            case .instructions(let value): instructions.append(text(of: value.segments))
            case .prompt(let value): lastPrompt = value.segments
            default: continue
            }
        }
        let images = lastPrompt.filter {
            if case .attachment = $0 { return true }
            return false
        }
        self.init(
            instructions: instructions.joined(separator: "\n\n"), prompt: text(of: lastPrompt),
            imageCount: images.count, hasSchema: request.schema != nil)
    }
}

private func text(of segments: [Transcript.Segment]) -> String {
    segments.compactMap { segment in
        switch segment {
        case .text(let text): text.content
        case .structure(let structure): structure.content.jsonString
        default: nil
        }
    }
    .joined(separator: "\n")
}
