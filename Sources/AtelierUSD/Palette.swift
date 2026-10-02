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
    static let feature = Color(red: 0.60, green: 0.60, blue: 0.62)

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
        case .tvStand, .bookshelf, .dresser, .wardrobe, .sideboard: .storage
        case .bed: .beds
        case .rug: .rugs
        case .floorLamp, .tableLamp, .ceilingLight: .lighting
        case .plant: .plants
        case .tv: .screens
        case .wallArt, .mirror: .decor
        case .other: .other
        }
    }
}
