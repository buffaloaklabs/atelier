import AtelierCore
import Foundation

/// A photo prepared for a generation, cut out or edited: the photo chosen, the image to send, the instruction and the parts kept, and
/// the record a generation stores of it (`GenerationInput`).
public struct PreparedPhoto: Sendable, Equatable {
    /// The photo chosen, downloaded or the owner's own.
    public var source: URL
    /// The prepared image, in the import's work folder.
    public var file: URL
    /// The owner's instruction, cleaned; `nil` when the parts were chosen by hand alone.
    public var instruction: String?
    /// The photo's objects; `nil` when none were found, and for an edit, which keeps no parts.
    public var subjects: PhotoSubjects?
    /// The numbers of the objects kept; empty for an edit.
    public var kept: Set<Int>
    /// Whether the instruction asks for what a cut-out cannot do, such as removing something that covers the product.
    public var needsEdit: Bool
    /// The lines shown under the result, each one of `PhotoInstructionText`'s sentences.
    public var notes: [String]
    /// What the generation records of the preparation.
    public var input: GenerationInput

    public init(
        source: URL, file: URL, instruction: String? = nil, subjects: PhotoSubjects? = nil, kept: Set<Int> = [],
        needsEdit: Bool = false, notes: [String] = [], input: GenerationInput
    ) {
        self.source = source
        self.file = file
        self.instruction = instruction
        self.subjects = subjects
        self.kept = kept
        self.needsEdit = needsEdit
        self.notes = notes
        self.input = input
    }
}
