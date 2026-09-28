#if os(macOS)
    import AtelierDesigner
    import ClaudeForFoundationModels
    import Foundation

    /// The kinds of the Claude API's own failures, which `ClaudeForFoundationModels` does not map onto
    /// `LanguageModelError`. Rate limits, overloads and oversized requests already arrive as `LanguageModelError` and are
    /// left to the general rules.
    public enum ClaudeAPIFailures {
        /// `setup` for failures that will recur: no credential, an unsupported device, and API errors for
        /// authentication, permission, a model that is not found, or an invalid request. `transport` for an attestation
        /// that failed this time. `nil` for anything else.
        ///
        /// The API error type is package-scoped in `ClaudeForFoundationModels`, so it is recognized by its description,
        /// which the package writes as `<error type>: <message>`.
        public static func kind(of error: any Error) -> GenerationRecord.Failure.Kind? {
            if let claude = error as? ClaudeError {
                switch claude {
                case .missingCredential, .attestationUnsupported: return .setup
                case .attestationFailed: return .transport
                }
            }
            let description = error.localizedDescription
            let recurring = ["authentication_error", "permission_error", "not_found_error", "invalid_request_error"]
            return recurring.contains(where: { description.hasPrefix($0 + ":") }) ? .setup : nil
        }
    }
#endif
