import Foundation

/// How a generation's photo was prepared before it was sent: the owner's instruction, how it was carried out, the
/// photo it started from and the image sent (decisions 1330 and 1331). `CatalogEntry.generationInput` and
/// `PendingGeneration.input` hold one only when the photo was prepared; a generation from an untouched photo records
/// none, so its entry encodes as it did before.
public struct GenerationInput: Codable, Sendable, Equatable {
    /// How the photo was prepared.
    public enum Method: String, Codable, Sendable, CaseIterable {
        /// The chosen objects cut out on the Mac, on white.
        case cutOut
        /// The photo edited by a paid service from the instruction.
        case edit
    }

    /// A paid edit of the photo: the service, its model, its task and what it cost.
    public struct Edit: Codable, Sendable, Equatable {
        public var service: String
        public var model: String
        public var requestID: String
        /// What the service charged: zero when it charged nothing, never below.
        public var cost: Money

        public init(service: String, model: String, requestID: String, cost: Money) {
            self.service = service
            self.model = model
            self.requestID = requestID
            self.cost = cost
        }
    }

    /// The longest instruction kept, in characters: 500.
    public static let maximumInstructionLength = 500
    /// An instruction as one line, trimmed, at most `maximumInstructionLength` characters: the rule the owner's typed
    /// text and a model's written instruction share (decision 1333).
    public static func cleanedInstruction(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(line.prefix(maximumInstructionLength)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The prepared image's place in a catalog entry's folder.
    public static let preparedFileName = "photos/generation-input.png"

    /// The owner's words; `nil` when the parts were chosen by hand alone.
    public var instruction: String?
    public var method: Method
    /// The SHA-256 of the chosen photo's bytes: 64 lowercase hexadecimal characters.
    public var sourceSHA256: String
    /// The photo's address on the page; absent for the owner's own photo.
    public var sourceURL: String?
    /// `true` when the photo was the owner's own (decision 1280); written only as `true`.
    public var ownPhoto: Bool?
    /// The SHA-256 of the prepared image's bytes, the image sent: 64 lowercase hexadecimal characters.
    public var preparedSHA256: String
    /// `preparedFileName` once the entry holds the image; absent before it is cataloged, or when it was lost.
    public var preparedFile: String?
    /// The registry name of the model that read the instruction; absent when no model read one.
    public var instructionModel: String?
    /// The paid edit; present exactly when `method` is `edit`.
    public var edit: Edit?

    public init(
        instruction: String? = nil, method: Method, sourceSHA256: String, sourceURL: String? = nil,
        ownPhoto: Bool = false, preparedSHA256: String, preparedFile: String? = nil, instructionModel: String? = nil,
        edit: Edit? = nil
    ) {
        self.instruction = instruction
        self.method = method
        self.sourceSHA256 = sourceSHA256
        self.sourceURL = sourceURL
        self.ownPhoto = ownPhoto ? true : nil
        self.preparedSHA256 = preparedSHA256
        self.preparedFile = preparedFile
        self.instructionModel = instructionModel
        self.edit = edit
    }

    /// Whether `text` is a SHA-256 written as 64 lowercase hexadecimal characters, so it can name a file.
    public static func isDigest(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    /// Every problem with the record, each with its JSON Pointer path under `path`.
    public func issues(at path: String) -> [ValidationIssue] {
        var issues = IssueList()
        if let instruction {
            if instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issues.add("\(path)/instruction", "is empty; leave it out when there was no instruction")
            } else if instruction.count > GenerationInput.maximumInstructionLength {
                issues.add(
                    "\(path)/instruction",
                    "is \(instruction.count) characters, more than \(GenerationInput.maximumInstructionLength)")
            }
        }
        for (key, digest) in [("sourceSHA256", sourceSHA256), ("preparedSHA256", preparedSHA256)]
        where !GenerationInput.isDigest(digest) {
            issues.add("\(path)/\(key)", "is '\(digest)', not 64 lowercase hexadecimal characters")
        }
        if let sourceURL {
            if ownPhoto == true {
                issues.add("\(path)/sourceURL", "is set, but the photo was the owner's own")
            } else if !Piece.isWebAddress(sourceURL) {
                issues.add("\(path)/sourceURL", "is '\(sourceURL)', not an http or https address with a host")
            }
        }
        if ownPhoto == false { issues.add("\(path)/ownPhoto", "is false; leave it out unless it is true") }
        if let preparedFile, preparedFile != GenerationInput.preparedFileName {
            issues.add("\(path)/preparedFile", "is '\(preparedFile)', not '\(GenerationInput.preparedFileName)'")
        }
        if let instructionModel, instructionModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.add("\(path)/instructionModel", "is empty")
        }
        switch (method, edit) {
        case (.cutOut, .some):
            issues.add("\(path)/edit", "is set, but the photo was cut out, not edited")
        case (.edit, nil):
            issues.add("\(path)/edit", "is missing; an edited photo records its edit")
        case (.edit, .some(let edit)):
            for (key, value) in [("service", edit.service), ("model", edit.model), ("requestID", edit.requestID)]
            where value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issues.add("\(path)/edit/\(key)", "is empty")
            }
            if !Money.isCurrencyCode(edit.cost.currency) {
                issues.add("\(path)/edit/cost/currency", "is '\(edit.cost.currency)', not three uppercase letters")
            }
            if edit.cost.amount < 0 { issues.add("\(path)/edit/cost/amount", "is below zero") }
        case (.cutOut, nil):
            break
        }
        return issues.items
    }
}
