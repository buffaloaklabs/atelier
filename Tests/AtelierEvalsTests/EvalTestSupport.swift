import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import Foundation
import FoundationModels

@testable import AtelierEvals

/// The repository root, found from this file's path.
let repositoryRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()

let fixtures = FixtureCatalog(root: repositoryRoot.appending(path: "Fixtures"))

/// A fresh directory under the temporary directory; the caller removes it.
func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appending(path: "atelier-evals-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

/// A case in `living-rect` whose brief text carries `marker`, so a responder can tell cases apart.
func livingRectCase(_ id: String, marker: String? = nil, minimumSoftScore: Double = 0.0) -> EvalCase {
    EvalCase(
        id: id, room: "living-rect",
        brief: DesignBrief(
            text: "Case \(marker ?? id): a media room.", roomType: .livingRoom, requiredZones: [.media],
            requiredKinds: [.sofa, .tv], keptItems: []),
        minimumSoftScore: minimumSoftScore)
}

/// A transport failure, as a rate limit would be.
func transport(_ message: String) -> GenerationRecord.Failure {
    GenerationRecord.Failure(kind: .transport, message: message)
}

/// The vendor's usage limit, as a CLI-backed model reports it: no model work was done.
struct UsageLimit: GenerationFailureClassifying, CustomStringConvertible {
    var failureKind: GenerationRecord.Failure.Kind { .limit }
    var rawAnswer: String? { nil }
    var precedesModelCall: Bool { true }
    var description: String { "You've hit your usage limit. … try again at 8:00 PM." }
}

struct ModelFailure: Error, CustomStringConvertible {
    var description: String { "rate limited" }
}

/// A scripted model that answers every request with the living-room proposal, except that it fails any request whose
/// prompt contains "FAIL".
func scriptedModel() -> ScriptedLanguageModel {
    ScriptedLanguageModel { request in
        request.prompt.contains("FAIL") ? .failure(ModelFailure()) : .text(ScriptedProposals.livingRect)
    }
}

func descriptor(
    _ name: String,
    model: ScriptedLanguageModel,
    billing: Billing = .subscription,
    concurrency: Int = 2
) -> ModelDescriptor {
    ModelDescriptor(name: name, billing: billing, concurrency: concurrency) { model }
}
