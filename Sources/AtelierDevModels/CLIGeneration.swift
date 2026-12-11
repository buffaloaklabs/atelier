#if os(macOS)
    import CoreGraphics
    import Foundation
    import FoundationModels
    import ImageIO
    import UniformTypeIdentifiers

    /// Shared executor logic for CLI-backed models: flatten the request, run the CLI, report the result.
    ///
    /// Each call is single-shot: no tool calling, and earlier turns are flattened into the prompt.
    public enum CLIGeneration {
        /// Runs `request` through `run` and sends the text, then the usage, into `channel`.
        public static func respond(
            to request: LanguageModelExecutorGenerationRequest,
            into channel: LanguageModelExecutorGenerationChannel,
            run: (CLIRequest) async throws -> CLIResult
        ) async throws {
            let result = try await run(try flatten(request))
            // FoundationModels traps on a cached count above the total, so a CLI that reports them apart cannot crash
            // the process (decision 716).
            let input = max(result.inputTokens, result.cachedInputTokens)
            await channel.send(.response(action: .appendText(result.text, tokenCount: result.outputTokens)))
            await channel.send(
                .response(
                    action: .updateUsage(
                        input: .init(totalTokenCount: input, cachedTokenCount: result.cachedInputTokens),
                        output: .init(totalTokenCount: result.outputTokens, reasoningTokenCount: result.reasoningTokens)
                    )))
        }

        static let capabilities = LanguageModelCapabilities([.vision, .guidedGeneration, .reasoning])

        /// Instructions become the system prompt. The final prompt is the message; any earlier turns are replayed
        /// above it as labeled text, since each CLI call starts a fresh session. Images are numbered in the text where
        /// they appeared. Tool calling is refused.
        public static func flatten(_ request: LanguageModelExecutorGenerationRequest) throws -> CLIRequest {
            if !request.enabledToolDefinitions.isEmpty { throw CLIModelError.unsupported("tool calling") }
            var instructions: [String] = []
            var turns: [(role: String, text: String)] = []
            var images: [CGImage] = []
            for entry in request.transcript {
                switch entry {
                case .instructions(let value):
                    instructions.append(text(of: value.segments, images: &images))
                case .prompt(let value):
                    turns.append(("User", text(of: value.segments, images: &images)))
                case .response(let value):
                    var ignored: [CGImage] = []
                    turns.append(("Assistant", text(of: value.segments, images: &ignored)))
                case .toolCalls, .toolOutput:
                    throw CLIModelError.unsupported("tool calling")
                case .reasoning:
                    continue
                case .data:
                    throw CLIModelError.unsupported("data entries")
                @unknown default:
                    continue
                }
            }
            guard let last = turns.popLast(), last.role == "User" else {
                throw CLIModelError.unsupported("a transcript that does not end with a prompt")
            }
            let history = turns.map { "\($0.role): \($0.text)" }.joined(separator: "\n\n")
            let prompt = history.isEmpty ? last.text : "Earlier conversation:\n\n\(history)\n\nUser: \(last.text)"
            let schema = try request.schema.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
            return CLIRequest(
                instructions: instructions.joined(separator: "\n\n"), prompt: prompt, images: images, schema: schema,
                reasoning: request.contextOptions.reasoningLevel)
        }

        private static func text(of segments: [Transcript.Segment], images: inout [CGImage]) -> String {
            var parts: [String] = []
            for segment in segments {
                switch segment {
                case .text(let text): parts.append(text.content)
                case .structure(let structure): parts.append(structure.content.jsonString)
                case .attachment(let attachment):
                    if case .image(let image) = attachment.content {
                        images.append(image.cgImage)
                        parts.append("[image \(images.count)]")
                    }
                @unknown default: continue
                }
            }
            return parts.joined(separator: "\n")
        }

        /// The reasoning level as both CLIs spell effort.
        static func effort(_ level: ContextOptions.ReasoningLevel?) -> String? {
            switch level {
            case nil: nil
            case .light?: "low"
            case .moderate?: "medium"
            case .deep?: "high"
            case .custom(let value)?: value
            @unknown default: nil
            }
        }

        /// `image` encoded as PNG. An image that cannot be encoded fails the call rather than being left out.
        static func png(_ image: CGImage) throws -> Data {
            let data = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    data, UTType.png.identifier as CFString, 1, nil)
            else { throw CLIModelError.unsupported("an image that cannot be encoded as PNG") }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else {
                throw CLIModelError.unsupported("an image that cannot be encoded as PNG")
            }
            return data as Data
        }

        /// A fresh, empty directory for one call, so the CLI sees no project files. The caller removes it.
        static func makeScratchDirectory(prefix: String) throws -> URL {
            let scratch = FileManager.default.temporaryDirectory.appending(path: "\(prefix)-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            return scratch
        }
    }
#endif
