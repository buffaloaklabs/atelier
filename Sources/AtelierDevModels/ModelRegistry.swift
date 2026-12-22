#if os(macOS)
    import AtelierDesigner
    import ClaudeForFoundationModels
    import Foundation
    import FoundationModels

    /// Maps a model name to a `ModelDescriptor`.
    ///
    /// Names: `pcc` (Private Cloud Compute), `on-device` (Apple's on-device model; decision 781), `stand-in` (made-up answers to the suggestion index's judge and kind proposer, no
    /// call and no charge; decision 934), `claude-code:<model-id>`, `codex:<model-id>` and `antigravity:<model-id>`
    /// (the CLIs, billed to subscriptions), and `claude-api:<model-id>` (the Claude API, which needs
    /// `ANTHROPIC_API_KEY`).
    public enum ModelRegistry {
        /// The Claude API models this build knows, by ID.
        static let claudeAPIModels: [String: ClaudeModel] = [
            opusFivePointSix.id: opusFivePointSix,
            sonnetFivePointSix.id: sonnetFivePointSix,
            ClaudeModel.opus5_5.id: .opus5_5,
            ClaudeModel.sonnet5_5.id: .sonnet5_5,
            fableFivePointTwo.id: fableFivePointTwo,
            ClaudeModel.haiku5_5.id: .haiku5_5,
        ]

        /// Fable 5.2, which `ClaudeForFoundationModels` 0.2.3 does not yet list, with Fable 5.1's capabilities.
        static let fableFivePointTwo = ClaudeModel(
            id: "claude-fable-5-2", capabilities: ClaudeModel.fable5_1.capabilities)

        /// Opus 5.6, which `ClaudeForFoundationModels` 0.2.3 does not yet list, with Opus 5.5's capabilities (decision 1391).
        static let opusFivePointSix = ClaudeModel(
            id: "claude-opus-5-6", capabilities: ClaudeModel.opus5_5.capabilities)

        /// Sonnet 5.6, likewise, with Sonnet 5.5's capabilities (decision 1391).
        static let sonnetFivePointSix = ClaudeModel(
            id: "claude-sonnet-5-6", capabilities: ClaudeModel.sonnet5_5.capabilities)

        /// Names worth listing: every form, with the latest model IDs, and Opus 5.5 and Sonnet 5.5 kept so a choice
        /// saved in the app still names a listed model (decision 1391). `claude-code:`, `codex:` and `antigravity:`
        /// accept other model IDs too, such as the earlier ones recorded runs name, or a Gemini model at low effort
        /// (`agy models` lists them). Gemini's high and medium efforts are both listed (decision 729).
        public static let knownNames: [String] =
            ["pcc", "on-device", StandInLanguageModel.name]
            + ["claude-opus-5-6", "claude-sonnet-5-6", "claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5"]
            .map { "claude-code:\($0)" }
            + ["codex:gpt-6-astra"]
            + ["neon", "carbon", "hydrogen"].flatMap { family in
                ["high", "medium"].map { "antigravity:gemini-4-\(family)-\($0)" }
            }
            + claudeAPIModels.keys.sorted().map { "claude-api:\($0)" }

        /// The descriptor for `name`, or an error that says what to do instead.
        public static func descriptor(
            named name: String,
            environment: [String: String] = ProcessInfo.processInfo.environment
        ) throws(ModelRegistryError) -> ModelDescriptor {
            if name == "pcc" {
                return ModelDescriptor(name: name, billing: .privateCloudCompute, concurrency: 2) {
                    PrivateCloudComputeLanguageModel()
                }
            }
            if name == StandInLanguageModel.name {
                return ModelDescriptor(name: name, billing: .none, concurrency: 4) { StandInLanguageModel() }
            }
            if name == "on-device" {
                return ModelDescriptor(
                    name: name, billing: .onDevice, concurrency: 1, make: { SystemLanguageModel.default },
                    isAvailable: { SystemLanguageModel.default.isAvailable })
            }
            guard let colon = name.firstIndex(of: ":") else { throw .unknownName(name) }
            let prefix = String(name[..<colon])
            let modelID = String(name[name.index(after: colon)...])
            guard !modelID.isEmpty, !modelID.contains(where: \.isWhitespace) else { throw .unknownName(name) }
            switch prefix {
            case "claude-code":
                return ModelDescriptor(name: name, billing: .subscription, concurrency: 3) {
                    ClaudeCodeLanguageModel(model: modelID)
                }
            case "codex":
                return ModelDescriptor(name: name, billing: .subscription, concurrency: 3) {
                    CodexLanguageModel(model: modelID)
                }
            case "antigravity":
                return ModelDescriptor(name: name, billing: .subscription, concurrency: 2) {
                    AntigravityLanguageModel(model: modelID)
                }
            case "claude-api":
                guard let model = claudeAPIModels[modelID] else {
                    throw .unknownClaudeAPIModel(modelID, known: claudeAPIModels.keys.sorted())
                }
                guard let key = environment["ANTHROPIC_API_KEY"], !key.isEmpty else {
                    throw .missingAPIKey(name: name)
                }
                return ModelDescriptor(
                    name: name, billing: .api, concurrency: 4,
                    make: { ClaudeLanguageModel(name: model, auth: .apiKey(key), timeout: 180) },
                    classifyFailure: ClaudeAPIFailures.kind(of:))
            default:
                throw .unknownName(name)
            }
        }
    }

    public enum ModelRegistryError: Error, Equatable, CustomStringConvertible {
        case unknownName(String)
        case unknownClaudeAPIModel(String, known: [String])
        case missingAPIKey(name: String)

        public var description: String {
            switch self {
            case .unknownName(let name):
                "Unknown model '\(name)'. Use pcc, on-device, stand-in, claude-code:<model-id>, codex:<model-id>, "
                    + "antigravity:<model-id> or claude-api:<model-id>; `atelier models` lists known names."
            case .unknownClaudeAPIModel(let id, let known):
                "Unknown Claude API model '\(id)'. Known IDs: \(known.joined(separator: ", "))."
            case .missingAPIKey(let name):
                "\(name) needs an API key: set ANTHROPIC_API_KEY in the environment, or use claude-code:<model-id> "
                    + "to bill the Claude subscription instead."
            }
        }
    }
#endif
