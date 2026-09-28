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
