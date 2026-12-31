import AtelierCore
import Foundation

/// The fixed, matte colors of an export: neutral for the room's shell, one per group of furniture kinds, and a darker
/// shade of each for the strip on an item's front.
enum Palette {
    /// A linear RGB color, each channel in [0, 1].
    struct Color: Equatable, Sendable {
        var red: Double
        var green: Double
        var blue: Double

        /// This color at 45% brightness: the strip on an item's front.
        var darker: Color { Color(red: red * 0.45, green: green * 0.45, blue: blue * 0.45) }
    }

    static let floor = Color(red: 0.76, green: 0.71, blue: 0.64)
    static let wall = Color(red: 0.92, green: 0.91, blue: 0.88)
    static let ceiling = Color(red: 0.96, green: 0.96, blue: 0.95)
    /// A drapery's rod: a dark bronze (decision 2129).
    static let rod = Look(color: Color(red: 0.06, green: 0.05, blue: 0.045), roughness: 0.45)
    /// A roller's metal fascia (decision 2130): a satin off-white, whatever the cloth.
    static let fascia = Look(color: Color(red: 0.80, green: 0.80, blue: 0.78), roughness: 0.5)
    static let feature = Color(red: 0.60, green: 0.60, blue: 0.62)

    /// How rough a surface of `kind` is drawn: `SurfaceKind.roughness`, Core's table (decision 840).
    static func roughness(of kind: SurfaceKind) -> Double { kind.roughness }

    /// How rough a window covering of `type` is drawn (decision 884): made-up starting values, changeable. Fabric is
    /// matte; a wood blind has a little sheen, a roller and a sheer blind a little less.
    static func roughness(of type: CoveringType) -> Double {
        switch type {
        case .honeycomb, .roman, .drapery, .none: 1.0
        case .roller: 0.9
        case .sheerBlind, .zebra, .vertical, .panel: 0.95
        case .woodBlind: 0.6
        }
    }

    /// How a surface is drawn: its linear color and its roughness. Two finishes that differ only in name or source
    /// look the same, and share a material.
    struct Look: Equatable, Sendable {
        var color: Color
        var roughness: Double
        /// Below 1 for a cloth one can see through (decision 2129).
        var opacity = 1.0

        /// A finish's look: its color (or its kind's default) in linear sRGB, and its kind's roughness; `fallback`
        /// with roughness 1 when there is no finish.
        init(_ finish: SurfaceFinish?, fallback: Color) {
            guard let finish else {
                self.init(color: fallback, roughness: 1)
                return
            }
            let linear = finish.shownColor.linearSRGB
            self.init(
                color: Color(red: linear.red, green: linear.green, blue: linear.blue),
                roughness: Palette.roughness(of: finish.kind))
        }

        /// A covering's look: its color (or its type's default) in linear sRGB, its type's roughness, and how much of
        /// what is behind it shows when it is sheer. `isSolid` leaves that out, for a sheer blind's vanes and rails.
        init(_ covering: WindowCovering, isSolid: Bool = false) {
            let linear = covering.shownColor.linearSRGB
            self.init(
                color: Color(red: linear.red, green: linear.green, blue: linear.blue),
                roughness: Palette.roughness(of: covering.type))
            guard !isSolid, covering.type != .woodBlind else { return }
            // Made-up values, changeable. A sheer blind and a zebra shade have two cloths, one behind the other.
            if covering.type == .sheerBlind || covering.type == .zebra {
                opacity = 0.35
            } else if let openness = covering.construction?.openness, openness > 0 {
                // One sees through a screen better than its open share suggests, since outside is brighter (decision
                // 2130).
                opacity = max(0.5, 1 - 4 * openness)
            } else if covering.opacity == .sheer {
                opacity = 0.6
            }
        }

        init(color: Color, roughness: Double) {
            self.color = color
            self.roughness = roughness
        }
    }

    /// A group of kinds that share a color. The cases' order is the order of their materials in the file.
    enum Group: String, CaseIterable, Sendable {
        case seating, tables, storage, beds, rugs, lighting, plants, screens, decor, other

        var color: Color {
            switch self {
            case .seating: Color(red: 0.40, green: 0.50, blue: 0.62)
            case .tables: Color(red: 0.58, green: 0.43, blue: 0.30)
            case .storage: Color(red: 0.74, green: 0.61, blue: 0.44)
            case .beds: Color(red: 0.84, green: 0.80, blue: 0.72)
            case .rugs: Color(red: 0.66, green: 0.40, blue: 0.36)
            case .lighting: Color(red: 0.95, green: 0.84, blue: 0.52)
            case .plants: Color(red: 0.34, green: 0.56, blue: 0.34)
            case .screens: Color(red: 0.22, green: 0.22, blue: 0.25)
            case .decor: Color(red: 0.60, green: 0.52, blue: 0.70)
            case .other: Color(red: 0.62, green: 0.62, blue: 0.62)
            }
        }

        /// The material's name in the file: `Seating`, `SeatingFront`, ….
        var materialName: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    static func group(of kind: FurnitureKind) -> Group {
        switch kind {
        case .sofa, .loveseat, .sectional, .armchair, .ottoman, .bench, .deskChair, .diningChair: .seating
        case .coffeeTable, .sideTable, .consoleTable, .nightstand, .desk, .diningTable: .tables
        case .tvStand, .bookshelf, .shelvingUnit, .dresser, .wardrobe, .sideboard: .storage
        case .bed, .crib: .beds
        case .rug: .rugs
        case .floorLamp, .tableLamp, .wallLamp, .ceilingLight: .lighting
        case .plant: .plants
        case .tv: .screens
        case .wallArt, .mirror: .decor
        case .other: .other
        }
    }
}
