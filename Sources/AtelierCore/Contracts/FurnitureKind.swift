import Foundation

/// What a placed or intended item is.
public enum FurnitureKind: String, Codable, Sendable, CaseIterable {
    case sofa
    case loveseat
    case sectional
    case armchair
    case ottoman
    case bench
    case coffeeTable
    case sideTable
    case consoleTable
    case tvStand
    case tv
    case bookshelf
    /// Open shelving that is not a bookcase: cube storage, low shelving, an étagère, utility shelving (decision 836).
    case shelvingUnit
    case rug
    case floorLamp
    case tableLamp
    /// A sconce: a lamp hung on a wall, at the height of a person's face or higher (decision 930).
    case wallLamp
    case ceilingLight
    case plant
    case bed
    /// A baby's crib, from a mini crib to a full-size one, sized as a bed is: width across, depth head to foot
    /// (decision 837).
    case crib
    case nightstand
    case dresser
    case wardrobe
    case desk
    case deskChair
    case diningTable
    case diningChair
    case sideboard
    case wallArt
    case mirror
    case other

    /// The kinds added after the first versions of the files that carry a kind (decisions 836, 837 and 930, amended): a build
    /// before them cannot decode one. A file holding one is written at a version those builds refuse as newer, rather
    /// than one they read as malformed: a layout at 4, a piece catalog at 3, a history line at 7, a design intent, a
    /// brief and a studio run record at 2. A file without one is written as before.
    public static let laterKinds: Set<FurnitureKind> = [.shelvingUnit, .crib, .wallLamp]

    /// Whether this is one of `laterKinds`.
    public var isLaterKind: Bool { Self.laterKinds.contains(self) }

    /// Something a person sits on, facing its front.
    public var isSeating: Bool {
        switch self {
        case .sofa, .loveseat, .sectional, .armchair, .bench, .deskChair, .diningChair: true
        default: false
        }
    }

    /// A lamp a person reads or works by: a floor, table or wall lamp. A ceiling light is ambient light, not a lamp
    /// (`lightingLayers`).
    public var isLamp: Bool {
        switch self {
        case .floorLamp, .tableLamp, .wallLamp: true
        default: false
        }
    }

    /// Whether a floor-mounted item of this kind occupies the floor. Rugs never do, so they never collide.
    public var occupiesFloor: Bool {
        self != .rug
    }

    /// Whether the way this kind faces matters, so a plan draws a front marker on it and a 3D export a front strip.
    /// Round or flat things (rugs, plants, lamps, ceiling lights) have no front.
    public var hasFront: Bool {
        switch self {
        case .rug, .plant, .floorLamp, .tableLamp, .wallLamp, .ceilingLight: false
        default: true
        }
    }

    /// Kinds whose back belongs against a wall (spec section 6, `wallAnchoring`). The sofa has its own rule.
    public var wantsWallAnchoring: Bool {
        switch self {
        case .bookshelf, .shelvingUnit, .dresser, .tvStand, .sideboard, .consoleTable, .bed, .crib: true
        default: false
        }
    }

    /// The generic range of sizes for this kind, in meters. The designer prompts quote this table until real products
    /// arrive.
    public var typicalSize: (width: ClosedRange<Double>, depth: ClosedRange<Double>, height: ClosedRange<Double>) {
        switch self {
        case .sofa: (1.8...2.4, 0.85...1.0, 0.75...0.9)
        case .loveseat: (1.3...1.7, 0.8...0.95, 0.75...0.9)
        case .sectional: (2.4...3.4, 1.6...2.4, 0.75...0.9)
        case .armchair: (0.7...0.95, 0.75...0.95, 0.75...1.0)
        case .ottoman: (0.45...0.9, 0.45...0.9, 0.4...0.46)
        case .bench: (1.0...1.6, 0.35...0.5, 0.43...0.5)
        case .coffeeTable: (0.9...1.4, 0.5...0.8, 0.4...0.46)
        case .sideTable: (0.4...0.6, 0.4...0.6, 0.5...0.66)
        case .consoleTable: (0.9...1.6, 0.3...0.45, 0.7...0.85)
        case .tvStand: (1.2...2.0, 0.4...0.5, 0.45...0.65)
        case .tv: (0.95...1.75, 0.03...0.1, 0.55...1.0)
        case .bookshelf: (0.7...1.2, 0.3...0.4, 1.5...2.1)
        case .shelvingUnit: (0.4...2.0, 0.25...0.5, 0.4...2.2)
        case .rug: (1.5...3.7, 1.2...2.8, 0.005...0.02)
        case .floorLamp: (0.3...0.5, 0.3...0.5, 1.5...1.8)
        case .tableLamp: (0.2...0.4, 0.2...0.4, 0.4...0.7)
        case .wallLamp: (0.1...0.3, 0.08...0.25, 0.15...0.5)
        case .ceilingLight: (0.3...0.8, 0.3...0.8, 0.1...0.6)
        case .plant: (0.3...0.8, 0.3...0.8, 0.5...1.8)
        case .bed: (1.0...2.1, 2.0...2.25, 0.5...1.3)
        case .crib: (0.6...0.85, 1.0...1.5, 0.8...1.15)
        case .nightstand: (0.4...0.65, 0.35...0.5, 0.5...0.7)
        case .dresser: (0.9...1.6, 0.45...0.55, 0.75...1.3)
        case .wardrobe: (0.9...2.0, 0.55...0.65, 1.8...2.2)
        case .desk: (1.0...1.6, 0.5...0.8, 0.72...0.76)
        case .deskChair: (0.55...0.7, 0.55...0.7, 0.85...1.2)
        case .diningTable: (1.2...2.4, 0.8...1.1, 0.72...0.76)
        case .diningChair: (0.42...0.55, 0.5...0.6, 0.8...1.0)
        case .sideboard: (1.2...2.0, 0.4...0.5, 0.75...0.9)
        case .wallArt: (0.4...1.5, 0.02...0.05, 0.3...1.2)
        case .mirror: (0.4...1.0, 0.02...0.05, 0.6...1.8)
        case .other: (0.3...2.0, 0.3...2.0, 0.3...2.0)
        }
    }
}
