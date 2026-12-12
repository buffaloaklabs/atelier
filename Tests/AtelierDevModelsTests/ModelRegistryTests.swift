#if os(macOS)
    import AtelierDesigner
    import ClaudeForFoundationModels
    import FoundationModels
    import Testing

    @testable import AtelierDevModels

    struct ModelRegistryTests {
        private let withKey = ["ANTHROPIC_API_KEY": "sk-test-not-a-real-key"]

        @Test func registryResolvesEveryDocumentedNameForm() throws {
            let pcc = try ModelRegistry.descriptor(named: "pcc", environment: [:])
            #expect(pcc.name == "pcc")
            #expect(pcc.billing == .privateCloudCompute)
            #expect(try pcc.make() is PrivateCloudComputeLanguageModel)

            let claudeCode = try ModelRegistry.descriptor(named: "claude-code:claude-opus-5-5", environment: [:])
            #expect(claudeCode.billing == .subscription)
            #expect((try claudeCode.make() as? ClaudeCodeLanguageModel)?.model == "claude-opus-5-5")

            let codex = try ModelRegistry.descriptor(named: "codex:gpt-6-astra", environment: [:])
            #expect(codex.billing == .subscription)
            #expect((try codex.make() as? CodexLanguageModel)?.model == "gpt-6-astra")

            let antigravity = try ModelRegistry.descriptor(named: "antigravity:gemini-4-neon-high", environment: [:])
            #expect(antigravity.billing == .subscription)
            #expect(antigravity.concurrency == 2)
            #expect((try antigravity.make() as? AntigravityLanguageModel)?.model == "gemini-4-neon-high")
            // Medium effort, which writes less reasoning a turn (decision 729), is its own model ID.
            let medium = try ModelRegistry.descriptor(named: "antigravity:gemini-4-neon-medium", environment: [:])
            #expect(medium.billing == .subscription)
            #expect(medium.concurrency == 2)
            #expect((try medium.make() as? AntigravityLanguageModel)?.model == "gemini-4-neon-medium")

            for id in ["claude-opus-5-5", "claude-sonnet-5-5", "claude-fable-5-2", "claude-haiku-5-5"] {
                let api = try ModelRegistry.descriptor(named: "claude-api:\(id)", environment: withKey)
                #expect(api.name == "claude-api:\(id)")
                #expect(api.billing == .api)
                #expect(try api.make() is ClaudeLanguageModel)
            }

            for name in ModelRegistry.knownNames {
                let descriptor = try ModelRegistry.descriptor(named: name, environment: withKey)
                #expect(descriptor.name == name)
                #expect(descriptor.concurrency > 0)
            }
            #expect(ModelRegistry.knownNames.contains("pcc"))
            #expect(ModelRegistry.knownNames.contains("codex:gpt-6-astra"))
            for family in ["neon", "carbon", "hydrogen"] {
                for effort in ["high", "medium"] {
                    #expect(ModelRegistry.knownNames.contains("antigravity:gemini-4-\(family)-\(effort)"))
                }
            }
        }

        /// The on-device model is free, runs one call at a time and is listed after `pcc`; `make()` is not called, so no
        /// test reaches the system model (decision 781).
        @Test func onDeviceIsFreeAndSerial() throws {
            let onDevice = try ModelRegistry.descriptor(named: "on-device", environment: [:])
            #expect(onDevice.name == "on-device")
            #expect(onDevice.billing == .onDevice)
            #expect(onDevice.concurrency == 1)
            #expect(ModelRegistry.knownNames.contains("on-device"))
            let pcc = try #require(ModelRegistry.knownNames.firstIndex(of: "pcc"))
            #expect(ModelRegistry.knownNames.firstIndex(of: "on-device") == pcc + 1)
        }

        @Test func registryExplainsMissingAPIKey() {
            #expect {
                _ = try ModelRegistry.descriptor(named: "claude-api:claude-sonnet-5-5", environment: [:])
            } throws: { error in
                error as? ModelRegistryError == .missingAPIKey(name: "claude-api:claude-sonnet-5-5")
                    && "\(error)".contains("ANTHROPIC_API_KEY")
            }
        }

        @Test func registryExplainsUnknownNames() {
            for name in ["gpt", "claude-api:claude-opus-9", "claude-code:", "codex: gpt", "antigravity:", "gemini:x"] {
                #expect(throws: ModelRegistryError.self, "\(name)") {
                    _ = try ModelRegistry.descriptor(named: name, environment: withKey)
                }
            }
            let error = ModelRegistryError.unknownName("gpt")
            #expect("\(error)".contains("claude-code:<model-id>"))
        }
    }
#endif
