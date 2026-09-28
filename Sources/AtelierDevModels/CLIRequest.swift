#if os(macOS)
    import AtelierDesigner
    import CoreGraphics
    import FoundationModels

    /// What an executor extracts from a generation request, independent of which CLI runs it.
    public struct CLIRequest: Sendable {
        /// The system prompt.
        public var instructions: String
        /// The message: the last prompt, with any earlier turns replayed above it.
        public var prompt: String
        public var images: [CGImage]
        /// JSON Schema text for guided generation, or nil for free text.
        public var schema: String?
        public var reasoning: ContextOptions.ReasoningLevel?

        public init(
            instructions: String,
            prompt: String,
            images: [CGImage],
            schema: String?,
            reasoning: ContextOptions.ReasoningLevel?
        ) {
            self.instructions = instructions
            self.prompt = prompt
            self.images = images
            self.schema = schema
            self.reasoning = reasoning
        }
    }

    /// A CLI's answer and token usage.
    public struct CLIResult: Sendable, Equatable {
        /// The response text; JSON when the request had a schema.
        public var text: String
        /// Every input token, cached or not.
        public var inputTokens: Int
        public var cachedInputTokens: Int
        public var outputTokens: Int
        public var reasoningTokens: Int

        public init(text: String, inputTokens: Int, cachedInputTokens: Int, outputTokens: Int, reasoningTokens: Int) {
            self.text = text
            self.inputTokens = inputTokens
            self.cachedInputTokens = cachedInputTokens
            self.outputTokens = outputTokens
            self.reasoningTokens = reasoningTokens
        }
    }

    public enum CLIModelError: Error, CustomStringConvertible {
        case launch(String)
        /// The CLI exited non-zero, or exited zero but reported an error in its output (status 0).
        case failed(status: Int32, stderr: String)
        case unparseable(String)
        case unsupported(String)
        case timedOut(Duration)

        public var description: String {
            switch self {
            case .launch(let message): "could not launch CLI: \(message)"
            case .failed(let status, let stderr): "CLI exited \(status): \(stderr.suffix(800))"
            case .unparseable(let output): "could not find a result in CLI output: \(output.suffix(800))"
            case .unsupported(let what): "not supported by CLI-backed models: \(what)"
            case .timedOut(let limit): "CLI did not finish within \(limit)"
            }
        }
    }

    extension CLIModelError: GenerationFailureClassifying {
        /// Output with no usable result is the model's answer; every other error is a failed call.
        public var failureKind: GenerationRecord.Failure.Kind {
            if case .unparseable = self { return .answer }
            return .transport
        }

        public var rawAnswer: String? {
            if case .unparseable(let output) = self { return output }
            return nil
        }
    }
#endif
