import AtelierCore
import AtelierDesignerTestSupport
import CoreGraphics
import Foundation
import FoundationModels
import Testing

@testable import AtelierDesigner

/// The style judge (decision 784), against `ScriptedLanguageModel` and made-up products.
struct StyleJudgeTests {
    /// Two made-up profiles, enough to tell the rules apart.
    static let profiles: [DesignProfile] = [
        profile(id: "made-up-calm", title: "Made-Up Calm", materials: ["oak", "Linen"], version: 1),
        profile(id: "made-up-bold", title: "Made-Up Bold", materials: ["brass", "oak"], version: 3),
    ]

    static func profile(id: String, title: String, materials: [String], version: Int) -> DesignProfile {
        DesignProfile(
            id: id, title: title, kind: .style, summary: "A made-up summary of \(title).", version: version,
            sources: [], tendencies: [], allowsRugsOffDirections: false, allowsAngledFurniture: false,
            selection: ProfileSelection(favoredKinds: [], avoidedKinds: [], heightBias: nil),
            palette: [NamedColor(name: "Made-Up Sand", hex: "#E0D0B0")], materials: materials, arrangement: [],
            avoid: [])
    }

    static let product = JudgeProduct(
        itemID: "B0MADEUP01", name: "Made-Up Harbor Sofa", brand: "Northwind Home",
        bulletText: "A made-up sofa in oak and linen.", photo: photo())

    static func photo() -> CGImage? {
        let context = CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.setFillColor(red: 0.5, green: 0.4, blue: 0.3, alpha: 1)
        context?.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return context?.makeImage()
    }

    static func answer(
        verdicts: [(String, String)] = [("made-up-calm", "typical"), ("made-up-bold", "off")], kind: String = "sofa",
        materials: [String] = ["oak", "linen"]
    ) -> String {
        let verdictJSON = verdicts.map { #"{"profileID": "\#($0.0)", "verdict": "\#($0.1)"}"# }.joined(separator: ", ")
        let materialJSON = materials.map { "\"\($0)\"" }.joined(separator: ", ")
        return #"{"verdicts": [\#(verdictJSON)], "kind": "\#(kind)", "materials": [\#(materialJSON)], "#
            + #""visualWeight": "medium", "legs": "exposed", "ornament": "none"}"#
    }

    static func judge(
        _ model: ScriptedLanguageModel, withPhoto: Bool = true, product: JudgeProduct = product
    ) async -> StyleJudgeOutcome {
        await StyleJudge.judge(
            product, profiles: profiles, withPhoto: withPhoto, model: model, modelName: "pcc",
            billing: .privateCloudCompute)
    }

    @Test func judgmentConvertsEveryProfile() async throws {
        let outcome = await Self.judge(ScriptedLanguageModel(responses: [Self.answer()]))
        let judgment = try #require(outcome.judgment)
        #expect(judgment.verdicts == ["made-up-calm": .typical, "made-up-bold": .off])
        #expect(judgment.kind == .sofa)
        #expect(!judgment.notFurniture)
        #expect(judgment.materials == ["oak", "linen"])
        #expect(judgment.visualWeight == .medium)
        #expect(judgment.legs == .exposed)
        #expect(judgment.ornament == Ornament.none)
        #expect(judgment.droppedMaterials == 0)
        #expect(outcome.errorKind == nil)
        #expect(outcome.record.path == "style-judge")
    }

    @Test func missingProfileIsAnAnswerFailure() async {
        let outcome = await Self.judge(
            ScriptedLanguageModel(responses: [Self.answer(verdicts: [("made-up-calm", "typical")])]))
        #expect(outcome.judgment == nil)
        #expect(outcome.errorKind == .answer)
        #expect(outcome.record.failure?.kind == .answer)
    }

    /// The personal profile's verdict alone may be left out: the style verdicts are still good (decision 1594).
    @Test func anAnswerWithoutThePersonalProfileIsKept() async throws {
        var owner = Self.profile(id: "owner", title: "Made-Up Owner", materials: ["oak"], version: 2)
        owner.kind = .personal
        func judge(_ verdicts: [(String, String)]) async -> StyleJudgeOutcome {
            await StyleJudge.judge(
                Self.product, profiles: Self.profiles + [owner], withPhoto: true,
                model: ScriptedLanguageModel(responses: [Self.answer(verdicts: verdicts)]), modelName: "pcc",
                billing: .privateCloudCompute)
        }
        let outcome = await judge([("made-up-calm", "typical"), ("made-up-bold", "off")])
        let judgment = try #require(outcome.judgment)
        #expect(judgment.verdicts == ["made-up-calm": .typical, "made-up-bold": .off])
        #expect(outcome.errorKind == nil && outcome.record.failure == nil)
        // A style left out is still an answer failure, and a personal verdict given is kept.
        #expect(await judge([("made-up-calm", "typical"), ("owner", "typical")]).errorKind == .answer)
        let full = await judge([("made-up-calm", "typical"), ("made-up-bold", "off"), ("owner", "compatible")])
        #expect(full.judgment?.verdicts["owner"] == .compatible)
    }

    @Test func unknownProfileIsAnAnswerFailure() async {
        let outcome = await Self.judge(
            ScriptedLanguageModel(responses: [
                Self.answer(verdicts: [
                    ("made-up-calm", "typical"), ("made-up-bold", "off"), ("made-up-other", "compatible"),
                ])
            ]))
        #expect(outcome.judgment == nil)
        #expect(outcome.errorKind == .answer)
    }

    @Test func repeatedProfileIsAnAnswerFailure() async {
        let outcome = await Self.judge(
            ScriptedLanguageModel(responses: [
                Self.answer(verdicts: [("made-up-calm", "typical"), ("made-up-calm", "off"), ("made-up-bold", "off")])
            ]))
        #expect(outcome.judgment == nil)
        #expect(outcome.errorKind == .answer)
    }

    @Test func unknownMaterialIsDroppedAndCounted() async throws {
        let outcome = await Self.judge(
            ScriptedLanguageModel(responses: [Self.answer(materials: ["Oak", "velvet", "brass", "made-up foam"])]))
        let judgment = try #require(outcome.judgment)
        #expect(judgment.materials == ["oak", "brass"])
        #expect(judgment.droppedMaterials == 2)
    }

    @Test func unknownKindIsAnAnswerFailure() async {
        let outcome = await Self.judge(ScriptedLanguageModel(responses: [Self.answer(kind: "chaiseLongue")]))
        #expect(outcome.judgment == nil)
        #expect(outcome.errorKind == .answer)
        let notFurniture = await Self.judge(ScriptedLanguageModel(responses: [Self.answer(kind: "notFurniture")]))
        #expect(notFurniture.judgment?.notFurniture == true)
        #expect(notFurniture.judgment?.kind == nil)
    }

    @Test func photoIsAttachedOnlyWhenAsked() async {
        let model = ScriptedLanguageModel(responses: [Self.answer(), Self.answer()])
        _ = await Self.judge(model, withPhoto: true)
        _ = await Self.judge(model, withPhoto: false)
        #expect(model.requests.map(\.imageCount) == [1, 0])
        #expect(model.requests[0].prompt.contains("photo is attached"))
        #expect(!model.requests[1].prompt.contains("photo is attached"))
    }

    @Test func promptCarriesEachProfilesMaterialsAndPinsAmericanEnglish() async throws {
        let model = ScriptedLanguageModel(responses: [Self.answer()])
        _ = await Self.judge(model)
        let request = try #require(model.requests.first)
        #expect(request.instructions.contains("American English"))
        #expect(request.prompt.contains("made-up-calm: Made-Up Calm. A made-up summary of Made-Up Calm."))
        #expect(request.prompt.contains("Materials: oak, Linen."))
        #expect(request.prompt.contains("Materials: brass, oak."))
        #expect(request.prompt.contains("Palette: Made-Up Sand."))
        #expect(request.prompt.contains("Name: Made-Up Harbor Sofa"))
        #expect(request.prompt.contains("Brand: Northwind Home"))
        #expect(
            StyleJudgment.materialWords(profiles: Self.profiles)
                == ["oak", "linen", "brass"] + StyleJudgment.generalMaterials)
    }

    @Test func textIsCutTo1200Characters() async throws {
        var long = Self.product
        long.bulletText = String(repeating: "a", count: 1200) + "MADE-UP-TAIL"
        let model = ScriptedLanguageModel(responses: [Self.answer()])
        _ = await Self.judge(model, product: long)
        let prompt = try #require(model.requests.first?.prompt)
        #expect(prompt.contains(String(repeating: "a", count: 1200)))
        #expect(!prompt.contains("MADE-UP-TAIL"))
    }

    @Test func promptHashChangesWithAProfilesVersion() {
        let hash = StyleJudgePrompt.hash(profiles: Self.profiles)
        #expect(hash.count == 64)
        #expect(hash == StyleJudgePrompt.hash(profiles: Self.profiles))
        var bumped = Self.profiles
        bumped[0].version += 1
        #expect(StyleJudgePrompt.hash(profiles: bumped) != hash)
    }

    @Test func versionTwoDefinesTheStricterVerdicts() async throws {
        let model = ScriptedLanguageModel(responses: [Self.answer()])
        _ = await StyleJudge.judge(
            Self.product, profiles: Self.profiles, withPhoto: true, model: model, modelName: "pcc",
            billing: .privateCloudCompute, promptVersion: 2)
        let instructions = try #require(model.requests.first?.instructions)
        #expect(instructions.contains("plainly and specifically belongs to that style"))
        #expect(instructions.contains("a designer describing the product would name that style for it"))
        #expect(instructions.contains("At most two styles may be typical, and often none is."))
        #expect(instructions.contains("compatible: the product would sit comfortably in a room of that style."))
        #expect(instructions.contains("off: otherwise."))
        #expect(instructions.contains("compatible with many styles but typical of none"))
        #expect(instructions.contains("Write in American English."))
    }

    @Test func versionOneKeepsItsInstructions() async throws {
        let model = ScriptedLanguageModel(responses: [Self.answer()])
        _ = await Self.judge(model)
        let instructions = try #require(model.requests.first?.instructions)
        #expect(instructions == StyleJudgePrompt.instructions)
        #expect(!instructions.contains("At most two styles"))
        #expect(StyleJudgePrompt.instructions(version: 1) == StyleJudgePrompt.instructions)
        #expect(StyleJudgePrompt.version == 1)
    }

    @Test func promptHashChangesWithTheVersion() {
        let first = StyleJudgePrompt.hash(profiles: Self.profiles)
        #expect(StyleJudgePrompt.hash(profiles: Self.profiles, version: 1) == first)
        #expect(StyleJudgePrompt.hash(profiles: Self.profiles, version: 2) != first)
    }

    @Test func rateLimitIsAThrottle() async {
        let outcome = await Self.judge(
            ScriptedLanguageModel([
                .failure(LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "")))
            ]))
        #expect(outcome.errorKind == .rateLimited)
        #expect(outcome.errorKind?.isThrottle == true)
    }

    @Test func quotaLimitIsAThrottle() async {
        let outcome = await Self.judge(
            ScriptedLanguageModel([
                .failure(PrivateCloudComputeLanguageModel.Error.quotaLimitReached(.init(debugDescription: "")))
            ]))
        #expect(outcome.errorKind == .quotaLimitReached)
        #expect(outcome.errorKind?.isThrottle == true)
        #expect(JudgeErrorKind.of(LanguageModelSession.Error.concurrentRequests).isThrottle)
    }

    /// A CLI's usage limit reads as Private Cloud Compute's quota, a usage limit, so the suggestion index moves on to its
    /// next judge (decision 1180).
    @Test func aCLIUsageLimitIsAUsageLimit() async {
        struct UsageLimit: GenerationFailureClassifying {
            var failureKind: GenerationRecord.Failure.Kind { .limit }
            var rawAnswer: String? { nil }
        }
        let outcome = await Self.judge(ScriptedLanguageModel([.failure(UsageLimit())]))
        #expect(outcome.errorKind == .quotaLimitReached)
        #expect(outcome.errorKind?.isUsageLimit == true)
        #expect(!outcome.refused)
        #expect(JudgeErrorKind.rateLimited.isUsageLimit == false)
    }

    @Test func aRefusalIsMarkedRefused() async {
        let outcome = await Self.judge(
            ScriptedLanguageModel([
                .failure(LanguageModelError.guardrailViolation(.init(debugDescription: "May contain unsafe content")))
            ]))
        #expect(outcome.errorKind == .answer)
        #expect(outcome.refused)
    }

    @Test func networkFailureIsNotAThrottle() async {
        let outcome = await Self.judge(
            ScriptedLanguageModel([
                .failure(PrivateCloudComputeLanguageModel.Error.networkFailure(.init(debugDescription: "")))
            ]))
        #expect(outcome.errorKind == .network)
        #expect(outcome.errorKind?.isThrottle == false)
    }
}
