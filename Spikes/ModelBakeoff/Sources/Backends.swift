import ClaudeForFoundationModels
import CoreGraphics
import Foundation
import FoundationModels

struct Usage: Codable, Sendable {
    var inputTokens: Int
    var cachedInputTokens: Int
    var outputTokens: Int
    var reasoningTokens: Int
}

struct Generation<T: Sendable>: Sendable {
    var value: T
    var rawJSON: String
    var usage: Usage
}

/// One model configuration under test. Every contender runs through `LanguageModelSession`,
/// the same code path the apps will use.
enum Contender: String, CaseIterable, Sendable {
    case pccDefault = "pcc-default"
    case pccDeep = "pcc-deep"
    case opus = "claude-api-opus-5-5"
    case sonnet = "claude-api-sonnet-5"
    case claudeCodeOpus = "claude-code-opus-5-5"
    case claudeCodeSonnet = "claude-code-sonnet-5"
    case claudeCodeFable = "claude-code-fable-5-1"
    case codexAstra = "codex-gpt-6-astra"

    var concurrency: Int {
        switch self {
        case .pccDefault, .pccDeep: 2
        case .opus, .sonnet: 4
        case .claudeCodeOpus, .claudeCodeSonnet, .claudeCodeFable, .codexAstra: 3
        }
    }

    var needsAnthropicKey: Bool { self == .opus || self == .sonnet }

    private var reasoning: ContextOptions.ReasoningLevel? { self == .pccDeep ? .deep : nil }

    private func model(anthropicKey: String) -> any LanguageModel {
        switch self {
        case .pccDefault, .pccDeep: PrivateCloudComputeLanguageModel()
        case .opus: ClaudeLanguageModel(name: .opus5_5, auth: .apiKey(anthropicKey), timeout: 180)
        case .sonnet: ClaudeLanguageModel(name: .sonnet5, auth: .apiKey(anthropicKey), timeout: 180)
        case .claudeCodeOpus: ClaudeCodeLanguageModel(model: "claude-opus-5-5")
        case .claudeCodeSonnet: ClaudeCodeLanguageModel(model: "claude-sonnet-5")
        case .claudeCodeFable: ClaudeCodeLanguageModel(model: "claude-fable-5-1")
        case .codexAstra: CodexLanguageModel(model: "gpt-6-astra")
        }
    }

    func generate<T: Generable & Sendable>(
        _ type: T.Type, instructions: String, prompt: String, image: CGImage?, anthropicKey: String
    ) async throws -> Generation<T> {
        let session = LanguageModelSession(model: model(anthropicKey: anthropicKey), instructions: instructions)
        let options = ContextOptions(includeSchemaInPrompt: true, reasoningLevel: reasoning)
        let response: LanguageModelSession.Response<T>
        if let image {
            response = try await session.respond(generating: T.self, contextOptions: options) {
                prompt
                Attachment(image)
            }
        } else {
            response = try await session.respond(generating: T.self, contextOptions: options) {
                prompt
            }
        }
        return Generation(
            value: response.content,
            rawJSON: response.rawContent.jsonString,
            usage: Usage(
                inputTokens: response.usage.input.totalTokenCount,
                cachedInputTokens: response.usage.input.cachedTokenCount,
                outputTokens: response.usage.output.totalTokenCount,
                reasoningTokens: response.usage.output.reasoningTokenCount))
    }
}
