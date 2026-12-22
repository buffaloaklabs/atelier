import Foundation
import FoundationModels

// The model-facing shape of a photo's reading (decision 1333). Its one number field names objects by the numbers
// Vision gave them, which `PhotoInstructionReader` checks against that list; its text is only ever shown to the owner,
// so nothing a model writes is measured (the generation-prompt design, "Anti-goals").

/// A product photo's instruction read or written, and the objects it keeps.
@Generable(description: "Which numbered objects of a product photo to keep, and the instruction that says so")
struct PhotoReadingWire: Sendable, Equatable, Codable {
    @Guide(
        description: "The instruction as given; or, when none was given, one imperative sentence saying what to keep "
            + "and what to remove")
    var instruction: String
    @Guide(description: "The numbers of the objects to keep, each one of the listed numbers")
    var keep: [Int]
    @Guide(description: "true when the instruction asks to remove something on or in front of the product")
    var needsEdit: Bool
}
