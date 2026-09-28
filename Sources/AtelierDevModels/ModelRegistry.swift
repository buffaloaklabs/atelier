#if os(macOS)
    import AtelierDesigner
    import ClaudeForFoundationModels
    import Foundation
    import FoundationModels

    /// Maps a model name to a `ModelDescriptor`.
    ///
    /// Names: `pcc` (Private Cloud Compute), `claude-code:<model-id>` and `codex:<model-id>` (the CLIs, billed to
    /// subscriptions), and `claude-api:<model-id>` (the Claude API, which needs `ANTHROPIC_API_KEY`).
    public enum ModelRegistry {
        /// The Claude API models this build knows, by ID.
        static let claudeAPIModels: [String: ClaudeModel] = [
            ClaudeModel.opus5_5.id: .opus5_5,
            ClaudeModel.sonnet5.id: .sonnet5,
            ClaudeModel.fable5_1.id: .fable5_1,
            ClaudeModel.haiku4_5.id: .haiku4_5,
        ]

        /// Names worth listing: every form, with the model IDs the bake-off used. `claude-code:` and `codex:` accept
        /// other model IDs too.
        public static let knownNames: [String] =
            ["pcc"]
            + ["claude-opus-5-5", "claude-sonnet-5", "claude-fable-5-1"].map { "claude-code:\($0)" }
            + ["codex:gpt-6-astra"]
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
                "Unknown model '\(name)'. Use pcc, claude-code:<model-id>, codex:<model-id> or "
                    + "claude-api:<model-id>; `atelier models` lists known names."
            case .unknownClaudeAPIModel(let id, let known):
                "Unknown Claude API model '\(id)'. Known IDs: \(known.joined(separator: ", "))."
            case .missingAPIKey(let name):
                "\(name) needs an API key: set ANTHROPIC_API_KEY in the environment, or use claude-code:<model-id> "
                    + "to bill the Claude subscription instead."
            }
        }
    }
#endif
