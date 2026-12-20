import AtelierCore
import AtelierDesigner
import AtelierStudio
import Foundation
import FoundationModels
import ImageIO

/// `StyleJudge` behind the studio's `ProductJudging` seam (decision 869): the photo read from its file with ImageIO,
/// the profiles the playbook loads, and the prompt version asked for.
struct StyleJudgeAdapter: ProductJudging {
    let model: any LanguageModel
    let modelName: String
    let billing: Billing
    let profiles: [DesignProfile]
    let promptVersion: Int
    /// The descriptor's reading of its model's errors, such as the Claude API's.
    var classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)?

    var promptHash: String { StyleJudgePrompt.hash(profiles: profiles, version: promptVersion) }
    var profileVersions: [String: Int] {
        Dictionary(profiles.map { ($0.id, $0.version) }, uniquingKeysWith: { first, _ in first })
    }

    func judge(_ request: ProductJudgingRequest) async -> ProductJudgingOutcome {
        let photo = request.photoFile.flatMap { file in
            CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        }
        let product = JudgeProduct(
            itemID: request.productID, name: request.name, brand: request.maker, bulletText: request.text,
            photo: photo)
        let outcome = await StyleJudge.judge(
            product, profiles: profiles, withPhoto: photo != nil, model: model, modelName: modelName,
            billing: billing, promptVersion: promptVersion, classifyFailure: classifyFailure)
        return ProductJudgingOutcome(
            judgment: outcome.judgment, errorKind: outcome.errorKind, latencySeconds: outcome.record.latencySeconds,
            errorMessage: outcome.refusal ?? outcome.errorMessage, refused: outcome.refused)
    }
}

/// `KindProposer` behind the studio's `KindProposing` seam (decision 869).
struct KindProposerAdapter: KindProposing {
    let model: any LanguageModel
    let modelName: String
    let billing: Billing

    func propose(name: String, category: String?, text: String) async -> KindProposalOutcome {
        let proposal = await KindProposer.propose(
            name: name, category: category, text: text, model: model, modelName: modelName, billing: billing)
        let reading: SuggestionKindReading? =
            switch proposal.kind {
            case .kind(let kind): .kind(kind)
            case .notFurniture: .notFurniture
            case nil: nil
            }
        return KindProposalOutcome(
            reading: reading, errorKind: proposal.errorKind, latencySeconds: proposal.record.latencySeconds,
            errorMessage: proposal.errorMessage, refused: proposal.refused)
    }
}

/// `StyleJudge` behind the studio's `PieceStyleJudging` seam for `atelier pieces judge-styles` (decision 1064): the
/// image read from its file with ImageIO, each call counted by `accounting` as it is made.
struct PieceStyleJudgeAdapter: PieceStyleJudging {
    let descriptor: ModelDescriptor
    let model: any LanguageModel
    let promptVersion: Int
    let accounting: CallAccounting

    var modelNames: [String] { [descriptor.name] }

    func judge(_ request: PieceStyleRequest, profiles: [DesignProfile], modelName: String) async -> PieceStyleOutcome {
        // An image that does not decode makes no call: a reading is never made from the text alone (decision 1072).
        guard
            let photo = CGImageSourceCreateWithURL(request.imageFile as CFURL, nil).flatMap({
                CGImageSourceCreateImageAtIndex($0, 0, nil)
            })
        else { return .unreadableImage }
        let product = JudgeProduct(
            itemID: request.pieceID, name: request.name, brand: request.maker, bulletText: request.text, photo: photo)
        let outcome = await StyleJudge.judge(
            product, profiles: profiles, withPhoto: true, model: model, modelName: descriptor.name,
            billing: descriptor.billing, promptVersion: promptVersion, accounting: accounting,
            classifyFailure: descriptor.classifyFailure)
        if let refusal = outcome.refusal { return PieceStyleOutcome(judged: nil, errorKind: .setup, refusal: refusal) }
        guard let judgment = outcome.judgment else {
            return PieceStyleOutcome(judged: nil, errorKind: outcome.errorKind ?? .other)
        }
        return PieceStyleOutcome(
            judged: PieceStyle.Judged(
                origin: request.origin, judgment: judgment, model: descriptor.name, promptVersion: promptVersion,
                profileVersions: Dictionary(profiles.map { ($0.id, $0.version) }, uniquingKeysWith: { a, _ in a }),
                sourceSHA256: request.sourceSHA256, date: Date()))
    }
}
