import Foundation

/// The look of a design: palette, materials and lighting.
public struct StyleDirection: Codable, Sendable, Equatable {
    public var name: String
    public var palette: Palette
    public var materials: [String]
    public var lightingLayers: LightingLayers

    public init(name: String, palette: Palette, materials: [String], lightingLayers: LightingLayers) {
        self.name = name
        self.palette = palette
        self.materials = materials
        self.lightingLayers = lightingLayers
    }
}

/// A 60/30/10 palette.
public struct Palette: Codable, Sendable, Equatable {
    /// About 60% of the room.
    public var dominant: NamedColor
    /// About 30% of the room.
    public var secondary: NamedColor
    /// About 10% of the room.
    public var accent: NamedColor

    public init(dominant: NamedColor, secondary: NamedColor, accent: NamedColor) {
        self.dominant = dominant
        self.secondary = secondary
        self.accent = accent
    }
}

public struct NamedColor: Codable, Sendable, Equatable {
    public var name: String
    /// `#RRGGBB`.
    public var hex: String

    public init(name: String, hex: String) {
        self.name = name
        self.hex = hex
    }

    /// The pattern `hex` must match.
    public static let hexPattern = "^#[0-9A-Fa-f]{6}$"

    public var hasValidHex: Bool {
        hex.utf8.count == 7 && hex.first == "#" && hex.dropFirst().allSatisfy(\.isHexDigit)
    }
}

/// A note for each lighting layer.
public struct LightingLayers: Codable, Sendable, Equatable {
    public var ambient: String
    public var task: String
    public var accent: String

    public init(ambient: String, task: String, accent: String) {
        self.ambient = ambient
        self.task = task
        self.accent = accent
    }
}
