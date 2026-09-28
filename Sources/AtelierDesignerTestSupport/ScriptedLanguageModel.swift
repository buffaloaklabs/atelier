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

/// Token counts a scripted reply reports, as a CLI-backed model would.
public struct ScriptedUsage: Sendable, Equatable {
    public var inputTokens: Int
    public var cachedInputTokens: Int
    public var outputTokens: Int
    public var reasoningTokens: Int

    public init(inputTokens: Int, cachedInputTokens: Int = 0, outputTokens: Int, reasoningTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = reasoningTokens
    }
}

/// A `LanguageModel` for tests: it answers each request with the next scripted reply, or with what a responder
/// returns for it, and records what it was asked.
///
/// A text reply is sent as the whole response, so for guided generation it must be JSON that decodes to the requested
/// type; its usage, when given, is reported after it. Copies share one script and one request log.
public struct ScriptedLanguageModel: LanguageModel, Hashable {
    public enum Reply: Sendable {
        case text(String, usage: ScriptedUsage? = nil)
        case failure(any Error)
    }

    private let script: Script

    /// A model that gives `replies` in order and fails once they run out. By default it has vision and guided
    /// generation.
    public init(
        _ replies: [Reply],
        capabilities: LanguageModelCapabilities = LanguageModelCapabilities([.vision, .guidedGeneration])
    ) {
        script = Script(source: .queue(replies), capabilities: capabilities)
    }

    /// A model that answers with `responses`, in order.
    public init(
        responses: [String],
        capabilities: LanguageModelCapabilities = LanguageModelCapabilities([.vision, .guidedGeneration])
    ) {
        self.init(responses.map { .text($0) }, capabilities: capabilities)
    }

    /// A model that answers each request with what `responder` returns for it, for tests whose requests arrive
    /// concurrently in no fixed order.
    public init(
        capabilities: LanguageModelCapabilities = LanguageModelCapabilities([.vision, .guidedGeneration]),
        responder: @escaping @Sendable (ScriptedRequest) async -> Reply
    ) {
        script = Script(source: .responder(responder), capabilities: capabilities)
    }

    /// Every request received so far, in order.
    public var requests: [ScriptedRequest] {
        script.state.withLock { $0.requests }
    }

    public var capabilities: LanguageModelCapabilities {
        script.capabilities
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
            switch await model.script.next(recording: ScriptedRequest(request)) {
            case .text(let text, let usage):
                await channel.send(.response(action: .appendText(text, tokenCount: usage?.outputTokens ?? 0)))
                if let usage {
                    await channel.send(
                        .response(
                            action: .updateUsage(
                                input: .init(
                                    totalTokenCount: usage.inputTokens, cachedTokenCount: usage.cachedInputTokens),
                                output: .init(
                                    totalTokenCount: usage.outputTokens, reasoningTokenCount: usage.reasoningTokens))))
                }
            case .failure(let error):
                throw error
            }
        }
    }
}

/// The replies still to give, or the responder, and the requests seen, shared by every copy of one model.
private final class Script: Sendable {
    enum Source {
        case queue([ScriptedLanguageModel.Reply])
        case responder(@Sendable (ScriptedRequest) async -> ScriptedLanguageModel.Reply)
    }

    struct State {
        var source: Source
        var requests: [ScriptedRequest] = []
    }

    let state: Mutex<State>
    let capabilities: LanguageModelCapabilities

    init(source: Source, capabilities: LanguageModelCapabilities) {
        state = Mutex(State(source: source))
        self.capabilities = capabilities
    }

    func next(recording request: ScriptedRequest) async -> ScriptedLanguageModel.Reply {
        let reply: ScriptedLanguageModel.Reply? = state.withLock { state in
            state.requests.append(request)
            guard case .queue(var replies) = state.source else { return nil }
            guard !replies.isEmpty else {
                return .failure(ScriptedLanguageModelError.exhausted(requestNumber: state.requests.count))
            }
            let reply = replies.removeFirst()
            state.source = .queue(replies)
            return reply
        }
        if let reply { return reply }
        guard case .responder(let responder) = state.withLock({ $0.source }) else {
            return .failure(ScriptedLanguageModelError.exhausted(requestNumber: 0))
        }
        return await responder(request)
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
