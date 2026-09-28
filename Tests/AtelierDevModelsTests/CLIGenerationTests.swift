#if os(macOS)
    import CoreGraphics
    import Foundation
    import FoundationModels
    import Testing

    @testable import AtelierDevModels

    @Generable(description: "A labeled color")
    struct LabeledColor {
        @Guide(description: "A title that must survive schema cleanup")
        var title: String
        @Guide(description: "A color name")
        var name: String
        var shade: Shade?
    }

    @Generable(description: "A shade")
    struct Shade {
        var lightness: Double
    }

    struct CLIGenerationTests {
        private func text(_ value: String) -> Transcript.Segment {
            .text(Transcript.TextSegment(content: value))
        }

        private func request(
            _ entries: [Transcript.Entry],
            tools: [Transcript.ToolDefinition] = [],
            schema: GenerationSchema? = nil,
            reasoning: ContextOptions.ReasoningLevel? = nil
        ) -> LanguageModelExecutorGenerationRequest {
            LanguageModelExecutorGenerationRequest(
                id: UUID(), transcript: Transcript(entries: entries), enabledTools: tools, schema: schema,
                generationOptions: GenerationOptions(), contextOptions: ContextOptions(reasoningLevel: reasoning),
                metadata: [:])
        }

        private func instructions(_ value: String) -> Transcript.Entry {
            .instructions(Transcript.Instructions(segments: [text(value)], toolDefinitions: []))
        }

        private func prompt(_ segments: [Transcript.Segment]) -> Transcript.Entry {
            .prompt(Transcript.Prompt(segments: segments))
        }

        private func response(_ value: String) -> Transcript.Entry {
            .response(Transcript.Response(assetIDs: [], segments: [text(value)]))
        }

        private func tinyImage() throws -> CGImage {
            let context = try #require(
                CGContext(
                    data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            return try #require(context.makeImage())
        }

        @Test func strictSchemaDropsXOrderAndTitleAndRequiresEveryProperty() throws {
            let encoded = String(decoding: try JSONEncoder().encode(LabeledColor.generationSchema), as: UTF8.self)
            #expect(encoded.contains("x-order"))

            let strict = StrictSchema.from(encoded)
            #expect(!strict.contains("x-order"))
            var objects = 0
            func check(_ value: Any) {
                if let array = value as? [Any] { array.forEach(check) }
                guard let dictionary = value as? [String: Any] else { return }
                if let properties = dictionary["properties"] as? [String: Any] {
                    objects += 1
                    #expect(dictionary["title"] == nil)
                    #expect(dictionary["required"] as? [String] == properties.keys.sorted())
                    #expect(dictionary["additionalProperties"] as? Bool == false)
                    properties.values.forEach(check)
                }
                for (key, child) in dictionary where key != "properties" { check(child) }
            }
            let object = try JSONSerialization.jsonObject(with: Data(strict.utf8))
            check(object)
            #expect(objects == 2)
            // A property named `title` is data, not the schema keyword, and stays.
            let root = try #require(object as? [String: Any])
            let properties = try #require(root["properties"] as? [String: Any])
            #expect(Set(properties.keys) == ["title", "name", "shade"])
        }

        @Test func strictSchemaClosesObjectsWithoutProperties() throws {
            let strict = StrictSchema.from(#"{"type":"object","properties":{"empty":{"type":"object"}}}"#)
            let root = try #require(try JSONSerialization.jsonObject(with: Data(strict.utf8)) as? [String: Any])
            let properties = try #require(root["properties"] as? [String: Any])
            let empty = try #require(properties["empty"] as? [String: Any])
            #expect(empty["additionalProperties"] as? Bool == false)
            #expect(empty["required"] as? [String] == [])
        }

        @Test func strictSchemaPassesUnparseableTextThrough() {
            #expect(StrictSchema.from("not json") == "not json")
        }

        @Test func flattenPutsInstructionsInSystemAndLastPromptInMessage() throws {
            let image = try tinyImage()
            let flattened = try CLIGeneration.flatten(
                request(
                    [
                        instructions("You design rooms."),
                        prompt([
                            text("Place a sofa."),
                            .attachment(Transcript.AttachmentSegment(content: .image(.init(image)))),
                        ]),
                    ],
                    schema: LabeledColor.generationSchema, reasoning: .deep))
            #expect(flattened.instructions == "You design rooms.")
            #expect(flattened.prompt == "Place a sofa.\n[image 1]")
            #expect(flattened.images.count == 1)
            #expect(flattened.reasoning == .deep)
            let schema = try #require(flattened.schema)
            #expect(schema.contains("\"name\""))
        }

        @Test func flattenReplaysEarlierTurnsAsLabeledText() throws {
            let flattened = try CLIGeneration.flatten(
                request([
                    instructions("Be brief."),
                    prompt([text("Name a color.")]),
                    response("Blue."),
                    prompt([text("Another?")]),
                ]))
            #expect(flattened.instructions == "Be brief.")
            #expect(
                flattened.prompt == "Earlier conversation:\n\nUser: Name a color.\n\nAssistant: Blue.\n\nUser: Another?"
            )
            #expect(flattened.schema == nil)
        }

        @Test func flattenRejectsToolCalls() throws {
            let tool = Transcript.ToolDefinition(
                name: "measure", description: "Measures", parameters: Shade.generationSchema)
            #expect(throws: CLIModelError.self) {
                _ = try CLIGeneration.flatten(request([prompt([text("Hi")])], tools: [tool]))
            }
            let call = Transcript.ToolCall(id: "call-1", toolName: "measure", arguments: GeneratedContent("x"))
            #expect(throws: CLIModelError.self) {
                _ = try CLIGeneration.flatten(
                    request([prompt([text("Hi")]), .toolCalls(Transcript.ToolCalls([call])), prompt([text("Go")])]))
            }
        }

        @Test func flattenRejectsATranscriptThatDoesNotEndWithAPrompt() {
            #expect(throws: CLIModelError.self) {
                _ = try CLIGeneration.flatten(request([prompt([text("Hi")]), response("Hello")]))
            }
        }
    }
#endif
