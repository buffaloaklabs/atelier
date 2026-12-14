import AtelierCore
import Foundation
import FoundationModels

/// The kind proposer's answer (decision 869): one word from `FurnitureKind`'s cases or `notFurniture`, nothing else.
@Generable(description: "What one product is, in the listed words only")
struct KindProposalWire: Sendable, Equatable, Codable {
    @Guide(
        description: "One of the listed kinds, or notFurniture",
        .anyOf(FurnitureKind.allCases.map(\.rawValue) + [StyleJudgment.notFurnitureWord]))
    var kind: String
}
