#if os(macOS)
    import AtelierDesigner
    import ClaudeForFoundationModels
    import Foundation
    import Testing

    @testable import AtelierDevModels

    /// The Claude API's own failures that will recur. `ClaudeError` is public and matched by name; the API error type
    /// is package-scoped in `ClaudeForFoundationModels`, so it is recognized by the description it gives, which starts
    /// with the API's error type. This stands in for it.
    private struct APIErrorLookalike: LocalizedError {
        var errorDescription: String?
    }

    struct ClaudeAPIFailureTests {
        @Test func claudeErrorsAreClassifiedByName() {
            #expect(ClaudeAPIFailures.kind(of: ClaudeError.missingCredential) == .setup)
            #expect(ClaudeAPIFailures.kind(of: ClaudeError.attestationUnsupported) == .setup)
            #expect(ClaudeAPIFailures.kind(of: ClaudeError.attestationFailed) == .transport)
        }

        @Test func apiErrorsThatWillRecurAreSetup() {
            for type in ["authentication_error", "permission_error", "not_found_error", "invalid_request_error"] {
                let error = APIErrorLookalike(errorDescription: "\(type): something (request_id: req_0)")
                #expect(ClaudeAPIFailures.kind(of: error) == .setup, "\(type)")
            }
            // Rate limits and overloads reach the generator as `LanguageModelError.rateLimited`; anything else here is
            // left to the general rules.
            #expect(ClaudeAPIFailures.kind(of: APIErrorLookalike(errorDescription: "api_error: internal")) == nil)
            #expect(ClaudeAPIFailures.kind(of: CancellationError()) == nil)
        }

        @Test func registryAttachesTheClassifierToClaudeAPIModels() throws {
            let api = try ModelRegistry.descriptor(
                named: "claude-api:claude-sonnet-5-5", environment: ["ANTHROPIC_API_KEY": "sk-ant-test"])
            #expect(api.classifyFailure?(ClaudeError.missingCredential) == .setup)
            let code = try ModelRegistry.descriptor(named: "claude-code:claude-sonnet-5", environment: [:])
            #expect(code.classifyFailure == nil)
        }
    }
#endif
