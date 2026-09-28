import Foundation

/// `project.json` in a `<Name>.atelier/` project package: the project's name and its design variants.
public struct ProjectManifest: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var createdAt: Date
    public var modifiedAt: Date
    /// The `name` of the variant being worked on.
    public var activeVariant: String
    public var variants: [VariantInfo]

    public init(
        schemaVersion: Int = ProjectManifest.currentSchemaVersion,
        id: String,
        name: String,
        createdAt: Date,
        modifiedAt: Date,
        activeVariant: String,
        variants: [VariantInfo]
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.activeVariant = activeVariant
        self.variants = variants
    }
}

/// One design variant of a project.
public struct VariantInfo: Codable, Sendable, Equatable {
    public var name: String
    /// The layout file's path inside the project package, such as `designs/cozy.json`.
    public var file: String
    public var createdAt: Date
    public var note: String?

    public init(name: String, file: String, createdAt: Date, note: String? = nil) {
        self.name = name
        self.file = file
        self.createdAt = createdAt
        self.note = note
    }
}

/// One applied edit, as a line of a project's `history.jsonl`.
public struct HistoryEntry: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public enum Actor: String, Codable, Sendable, CaseIterable {
        case user
        case designer
        case solver
    }

    /// Carried on every line, since each line of `history.jsonl` stands alone.
    public var schemaVersion: Int
    public var timestamp: Date
    /// The `name` of the variant the edit was applied to.
    public var variant: String
    public var operation: EditOperation
    public var actor: Actor

    public init(
        schemaVersion: Int = HistoryEntry.currentSchemaVersion,
        timestamp: Date,
        variant: String,
        operation: EditOperation,
        actor: Actor
    ) {
        self.schemaVersion = schemaVersion
        self.timestamp = timestamp
        self.variant = variant
        self.operation = operation
        self.actor = actor
    }
}
