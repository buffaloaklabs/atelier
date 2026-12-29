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
        /// The CLI could not be started, or the shell could not find or run it (exit 126 or 127).
        case launch(String)
        /// The CLI refused its command line before starting a session, as one too old to know a flag does.
        case rejectedArguments(String)
        /// The CLI exited non-zero.
        case failed(status: Int32, stderr: String)
        /// The output ended without the result it should end with.
        case truncated(String)
        /// A result arrived without the structured output the request's schema asked for; the text is the result.
        case unparseable(String)
        /// The CLI reported an error in its result, classified by `classify(subtype:message:)`.
        case reported(kind: GenerationRecord.Failure.Kind, subtype: String?, message: String)
        case unsupported(String)
        case timedOut(Duration)

        public var description: String {
            switch self {
            case .launch(let message): "could not launch CLI: \(message)"
            case .rejectedArguments(let message): "CLI refused its arguments: \(message.suffix(800))"
            case .failed(let status, let stderr): "CLI exited \(status): \(stderr.suffix(800))"
            case .truncated(let output): "CLI output ended without a result: \(output.suffix(800))"
            case .unparseable(let text):
                "a schema was requested but the result has no structured output: \(text.suffix(800))"
            case .reported(_, let subtype, let message):
                "CLI reported an error\(subtype.map { " (\($0))" } ?? ""): \(message.suffix(800))"
            case .unsupported(let what): "not supported by CLI-backed models: \(what)"
            case .timedOut(let limit): "CLI did not finish within \(limit)"
            }
        }

        /// The kind of an error a CLI reports. Call it only with text from stderr or from an event that carries an
        /// error, never with the model's own text.
        ///
        /// Structured-output retries or turns exhausted (Claude result `subtype`) are the model's answer. An API
        /// status, when the CLI reports one, decides next: 401, 403 and 404 (credential, permission, unknown model)
        /// will recur and are setup; 429 and 5xx are transport. Otherwise an exact setup phrase makes it setup, and
        /// anything else, rate and usage limits and overloads included, is transport: under a capped budget a wrong
        /// setup loses a data point for the whole run directory, and a wrong transport costs one call.
        ///
        /// The phrases are the CLIs' and APIs' known wordings; `CLIFailureTests` records the ones seen in real calls.
        static func classify(subtype: String?, message: String, apiStatus: Int? = nil) -> GenerationRecord.Failure.Kind
        {
            if subtype == "error_max_structured_output_retries" || subtype == "error_max_turns" { return .answer }
            if let apiStatus {
                if [401, 403, 404].contains(apiStatus) { return .setup }
                if apiStatus == 429 || apiStatus >= 500 { return .transport }
            }
            let text = message.lowercased()
            return setupPhrases.contains(where: text.contains) ? .setup : .transport
        }

        /// Lowercased phrases of `codex`'s usage-limit message. Seen in a real call on 2026-09-28: "You've hit your
        /// usage limit. Upgrade to Pro (…), visit … to purchase more credits or try again at 8:00 PM." Matched in its
        /// error events and on stderr, with either apostrophe.
        static let codexLimitPhrases = ["you've hit your usage limit", "you’ve hit your usage limit"]

        /// Lowercased phrases of a `claude` usage-limit message, beside the ones `isClaudeLimit(_:)` reads as a sentence.
        static let claudeLimitPhrases = [
            "usage limit reached", "spend limit reached", "out of usage", "out of extra usage",
        ]

        /// Whether `message`, from a `result` event that carries an error, says that a `claude` limit is spent: one of
        /// `claudeLimitPhrases`, or "hit your" or "reached your" and then "limit" in the same sentence. A rate limit is
        /// not one, since it passes in seconds.
        ///
        /// No such message has been seen arriving in a call. The wordings are strings read from the installed `claude`
        /// 2.1.358 on 2026-12-28 (decision 1995): "You've hit your session limit", "You've hit your monthly spend
        /// limit", "You've reached your Fable limit for this week", "spend limit reached · resets …", "You're out of
        /// usage credits", "Your org is out of usage" and "You're out of extra usage"; and the older "Claude AI usage
        /// limit reached|<reset time>".
        static func isClaudeLimit(_ message: String) -> Bool {
            mentions(message, claudeLimitPhrases)
                || message.lowercased().contains(#/(?:hit|reached) your (?:(?!rate limit|[.!?]\s).)*?limit/#)
        }

        /// Lowercased phrases of an `agy` usage limit, matched in a failed result's error and on stderr. Seen in a real
        /// eval run on 2026-12-11: "Individual quota reached. Please upgrade your subscription to increase your limit…"
        /// (decision 717). The others are `agy` 1.5.29's own wordings, read from its binary and release notes: "You
        /// have exhausted your quota on this model.", the `NON_RETRYABLE_QUOTA_EXCEEDED` status, and the "Quota
        /// exhausted" its usage panel shows. "Quota" alone is not enough: "disc quota exceeded" is a full disk.
        static let agyLimitPhrases = [
            "quota reached", "you have exhausted your quota", "non_retryable_quota_exceeded", "quota exhausted",
            "upgrade your subscription to increase your limit",
        ]

        /// Whether `message` holds one of `phrases`, ignoring case.
        static func mentions(_ message: String, _ phrases: [String]) -> Bool {
            let text = message.lowercased()
            return phrases.contains(where: text.contains)
        }

        /// Lowercased exact phrases that mark a failure that will recur. Words that also occur in unrelated errors
        /// ("unauthorized", "does not exist", "unknown model") are not enough on their own.
        static let setupPhrases = [
            // The prompt does not fit the model's context.
            "prompt is too long", "exceeds the context window", "context_length_exceeded", "maximum context length",
            // No login, or a rejected one.
            "not logged in", "please run /login", "invalid api key", "authentication_error", "401 unauthorized",
            "oauth token has expired", "permission_error", "claude_code_version_too_old",
            // A model that does not exist or is not available to this account.
            "not_found_error", "model_not_found", "may not exist or you may not have access",
            "does not exist or you do not have access",
            // `agy` 1.5.29: a model ID it does not know or an effort that conflicts with it, a schema it refuses, and
            // no sign-in.
            "is not recognized as a known model", "invalid model selection", "invalid --json-schema",
            "you are currently not signed in",
        ]
    }

    extension CLIModelError: GenerationFailureClassifying {
        public var failureKind: GenerationRecord.Failure.Kind {
            switch self {
            case .launch, .rejectedArguments, .unsupported: .setup
            case .failed, .truncated: .transport
            case .timedOut: .timeout
            case .unparseable: .answer
            case .reported(let kind, _, _): kind
            }
        }

        public var rawAnswer: String? {
            if case .unparseable(let text) = self { return text }
            return nil
        }

        /// A CLI that could not be launched, that refused its arguments, or a request it cannot take, never reached the
        /// model, and a usage limit did no model work.
        public var precedesModelCall: Bool {
            switch self {
            case .launch, .rejectedArguments, .unsupported: true
            case .reported(.limit, _, _): true
            default: false
            }
        }
    }
#endif
