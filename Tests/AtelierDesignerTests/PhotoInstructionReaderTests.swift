import AtelierCore
import AtelierDesignerTestSupport
import CoreGraphics
import Foundation
import FoundationModels
import Testing

@testable import AtelierDesigner

/// The model that reads or writes a photo's instruction and names the objects to keep (decision 1333), against
/// `ScriptedLanguageModel` and drawn photos. No test calls a real model.
struct PhotoInstructionReaderTests {
    static func photo() -> CGImage? {
        let context = CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.setFillColor(red: 0.5, green: 0.4, blue: 0.3, alpha: 1)
        context?.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return context?.makeImage()
    }

    static func answer(instruction: String, keep: [Int], needsEdit: Bool = false) throws -> String {
        let data = try JSONSerialization.data(
            withJSONObject: ["instruction": instruction, "keep": keep, "needsEdit": needsEdit], options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    static func read(
        _ model: ScriptedLanguageModel, numbers: [Int] = [1, 2, 3], instruction: String? = nil,
        selectionLines: [String] = ["Color: Oatmeal.", "Legs: Walnut."]
    ) async throws -> PhotoInstructionOutcome {
        let photo = try #require(photo())
        return await PhotoInstructionReader.read(
            productName: "Made-Up Harbor Lounge Chair", kind: "armchair", selectionLines: selectionLines,
            numbers: numbers, instruction: instruction, photo: photo, markedPhoto: photo, model: model,
            modelName: "scripted", billing: .subscription)
    }

    @Test func thePromptCarriesTheNumbersAndNoMeasurement() async throws {
        let model = ScriptedLanguageModel(responses: [
            try Self.answer(instruction: "Isolate the chair; remove the plant.", keep: [1])
        ])
        _ = try await Self.read(model, numbers: [4, 7, 9], instruction: "Isolate the chair; remove the plant.")
        let request = try #require(model.requests.first)
        #expect(request.imageCount == 2)
        for number in ["4", "7", "9"] { #expect(request.prompt.contains(number)) }
        #expect(request.prompt.contains("Made-Up Harbor Lounge Chair"))
        #expect(request.prompt.contains("Isolate the chair; remove the plant."))
        #expect(request.prompt.contains("Color: Oatmeal."))
        let measurement = try Regex(#"\d\s*(%|cm|mm|m\b|in\b|inch|ft|feet|foot|px|pixel|″|′|")"#)
        #expect(request.prompt.firstMatch(of: measurement) == nil)
        #expect(request.instructions.firstMatch(of: measurement) == nil)
    }

    @Test func thePromptAsksForAmericanEnglishAndOneSentence() async throws {
        let model = ScriptedLanguageModel(responses: [try Self.answer(instruction: "Isolate the chair.", keep: [1])])
        _ = try await Self.read(model)
        let request = try #require(model.requests.first)
        #expect(request.instructions.contains("American English"))
        #expect(request.instructions.contains("one imperative sentence"))
        #expect(request.instructions.contains("data"))
        #expect(request.prompt.contains("No instruction was given"))
    }

    @Test func unknownNumbersAreDropped() async throws {
        let model = ScriptedLanguageModel(responses: [try Self.answer(instruction: "Isolate the chair.", keep: [2, 9])])
        let outcome = try await Self.read(model)
        #expect(outcome.answer?.keep == [2])
        #expect(outcome.errorKind == nil)
        #expect(outcome.record.path == PhotoInstructionReader.path)
    }

    /// An answer whose numbers are all unknown keeps none; what to keep then is the caller's (Task 5).
    @Test func anAnswerOfOnlyUnknownNumbersKeepsNone() async throws {
        let model = ScriptedLanguageModel(responses: [try Self.answer(instruction: "Isolate the chair.", keep: [8, 9])])
        let outcome = try await Self.read(model)
        #expect(outcome.answer?.keep == [])
    }

    @Test func anOverlongAnswerIsCutToOneLine() async throws {
        let written = String(repeating: "a", count: 350) + "\n" + String(repeating: "b", count: 349)
        #expect(written.count == 700)
        let model = ScriptedLanguageModel(responses: [try Self.answer(instruction: written, keep: [1])])
        let instruction = try #require(try await Self.read(model).answer?.instruction)
        #expect(instruction.count == GenerationInput.maximumInstructionLength)
        #expect(!instruction.contains("\n"))
    }

    @Test func aWrittenInstructionIsReturnedWhenNoneWasGiven() async throws {
        let model = ScriptedLanguageModel(responses: [
            try Self.answer(instruction: "Isolate the lounge chair; remove the side table.", keep: [1, 3])
        ])
        let answer = try #require(try await Self.read(model).answer)
        #expect(answer.instruction == "Isolate the lounge chair; remove the side table.")
        #expect(answer.keep == [1, 3])
        #expect(!answer.needsEdit)
    }

    /// With no instruction given, an answer that writes none is an answer failure: the template stays.
    @Test func anEmptyWrittenInstructionIsAnAnswerFailure() async throws {
        let model = ScriptedLanguageModel(responses: [try Self.answer(instruction: " \n ", keep: [1])])
        let outcome = try await Self.read(model)
        #expect(outcome.answer == nil)
        #expect(outcome.errorKind == .answer)
        #expect(outcome.counted)
    }

    @Test func anOwnersInstructionIsReturnedUnchanged() async throws {
        let model = ScriptedLanguageModel(responses: [
            try Self.answer(instruction: "Isolate the lounge chair only.", keep: [1], needsEdit: true)
        ])
        let answer = try #require(
            try await Self.read(model, instruction: "  Keep the chair,\nlose the books on it ").answer)
        #expect(answer.instruction == "Keep the chair, lose the books on it")
        #expect(answer.needsEdit)
        #expect(answer.keep == [1])
    }

    @Test func aModelThatCannotSeeIsNeverCalled() async throws {
        let model = ScriptedLanguageModel(
            responses: [try Self.answer(instruction: "Isolate the chair.", keep: [1])],
            capabilities: LanguageModelCapabilities([.guidedGeneration]))
        let outcome = try await Self.read(model)
        #expect(outcome.answer == nil)
        #expect(outcome.refusal != nil)
        #expect(model.requests.isEmpty)
    }
}
