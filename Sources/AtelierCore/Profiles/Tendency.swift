import Foundation

/// One of the twelve ways a design profile describes a room's arrangement, each read from a layout by Core: the spec's
/// ten, and `storage` and `zones`, added for the mid-century modern profile (decisions log entry 237).
public enum TendencyDimension: String, Codable, Sendable, CaseIterable {
    case openFloor
    case symmetry
    case floated
    case seatingGroups
    case lowness
    case tallPieces
    case lightSources
    case rugs
    case plants
    case angledPieces
    case storage
    case zones
}

/// The unit a tendency's reading and its target are in.
public enum TendencyUnit: String, Codable, Sendable, CaseIterable {
    /// A share, from 0 to 1.
    case ratio
    /// A number of things, 0 or more.
    case count
    /// A number of things per 10 m² of floor, 0 or more.
    case perTenSquareMeters
    /// A distance in meters, 0 or more.
    case meters
}

/// One reading of a layout that a profile can target. Seven dimensions have two parts, so the twelve dimensions are
/// measured as nineteen readings: `symmetry` and `focalAxisOffset`, `seatingGroups` and `seatsServed`, `tallPieces`
/// and `tallPiecesAgainstWalls`, `lampsPerTenSquareMeters` and `ceilingLightShare`, `rugs` and `rugsOffDirections`,
/// `storageWalls` and `casesUnderWindows` (`storage`), `naturalFocalZones` and `diningGap` (`zones`).
public enum TendencyMeasure: String, Codable, Sendable, CaseIterable {
    case openFloor
    case symmetry
    case focalAxisOffset
    case floated
    case seatingGroups
    case seatsServed
    case lowness
    case tallPieces
    case tallPiecesAgainstWalls
    case lampsPerTenSquareMeters
    case ceilingLightShare
    case rugs
    case rugsOffDirections
    case plants
    case angledPieces
    case storageWalls
    case casesUnderWindows
    case naturalFocalZones
    case diningGap

    /// The reading's name in words for people, which the studio's style fit section and `atelier profiles fit` both
    /// print (decision 292): "Seats with a table and lamp" for `seatsServed`.
    public var displayName: String {
        switch self {
        case .openFloor: "Open floor"
        case .symmetry: "Symmetry about the focal point"
        case .focalAxisOffset: "Group off the focal axis"
        case .floated: "Seats floated off the walls"
        case .seatingGroups: "Seating groups"
        case .seatsServed: "Seats with a table and lamp"
        case .lowness: "Low seats and tables"
        case .tallPieces: "Tall pieces"
        case .tallPiecesAgainstWalls: "Tall pieces against walls"
        case .lampsPerTenSquareMeters: "Lamps for the floor area"
        case .ceilingLightShare: "Ceiling lights' share"
        case .rugs: "Rugs"
        case .rugsOffDirections: "Rugs turned off the room's lines"
        case .plants: "Plants"
        case .angledPieces: "Angled pieces"
        case .storageWalls: "Walls with storage"
        case .casesUnderWindows: "Low cases under windows"
        case .naturalFocalZones: "Seating facing a window or fire"
        case .diningGap: "Dining apart from lounge seats"
        }
    }

    /// The dimension this reading is a part of.
    public var dimension: TendencyDimension {
        switch self {
        case .openFloor: .openFloor
        case .symmetry, .focalAxisOffset: .symmetry
        case .floated: .floated
        case .seatingGroups, .seatsServed: .seatingGroups
        case .lowness: .lowness
        case .tallPieces, .tallPiecesAgainstWalls: .tallPieces
        case .lampsPerTenSquareMeters, .ceilingLightShare: .lightSources
        case .rugs, .rugsOffDirections: .rugs
        case .plants: .plants
        case .angledPieces: .angledPieces
        case .storageWalls, .casesUnderWindows: .storage
        case .naturalFocalZones, .diningGap: .zones
        }
    }

    /// Whether the reading depends on where and how the placed pieces stand rather than on which pieces there are, so
    /// its value on a partial layout estimates the complete one's: `floated`, `symmetry`, `focalAxisOffset`,
    /// `angledPieces`, `rugsOffDirections`, `tallPiecesAgainstWalls`, `lowness`, `storageWalls`, `casesUnderWindows`
    /// and `diningGap`. The solver's beam judges partial layouts on these alone; the counts, `openFloor` and
    /// `naturalFocalZones` (which reads the zones' focal points, fixed by the intent) enter only on complete layouts,
    /// since the intent, not the search, decides what is placed.
    public var isPoseMeasure: Bool {
        switch self {
        case .floated, .symmetry, .focalAxisOffset, .angledPieces, .rugsOffDirections, .tallPiecesAgainstWalls,
            .lowness, .storageWalls, .casesUnderWindows, .diningGap:
            true
        case .openFloor, .seatingGroups, .seatsServed, .tallPieces, .lampsPerTenSquareMeters, .ceilingLightShare,
            .rugs, .plants, .naturalFocalZones:
            false
        }
    }

    public var unit: TendencyUnit {
        switch self {
        case .openFloor, .symmetry, .floated, .seatsServed, .lowness, .tallPiecesAgainstWalls, .ceilingLightShare,
            .angledPieces:
            .ratio
        case .seatingGroups, .tallPieces, .rugs, .rugsOffDirections, .plants, .storageWalls, .casesUnderWindows,
            .naturalFocalZones:
            .count
        case .lampsPerTenSquareMeters: .perTenSquareMeters
        case .focalAxisOffset, .diningGap: .meters
        }
    }
}

/// A profile's target for one reading: at least `minimum`, at most `maximum`, either open. Both bounds are inclusive
/// and in the measure's unit.
public struct Tendency: Codable, Sendable, Equatable {
    public var measure: TendencyMeasure
    public var minimum: Double?
    public var maximum: Double?

    public init(measure: TendencyMeasure, minimum: Double?, maximum: Double?) {
        self.measure = measure
        self.minimum = minimum
        self.maximum = maximum
    }

    /// How far past a bound a value may lie and still meet the target: a reading computed on the bound, such as a
    /// share of 0.75 stored as 0.7499999999999998, is the target met, as Core's other comparisons treat a rounding
    /// error.
    public static let tolerance = 1e-9

    /// Whether `value` meets the target, within `tolerance` of each bound.
    public func contains(_ value: Double) -> Bool {
        if let minimum, value < minimum - Self.tolerance { return false }
        if let maximum, value > maximum + Self.tolerance { return false }
        return true
    }

    /// The least whole number that meets a minimum of `bound`, within `tolerance`: what a count's minimum asks for.
    public static func wholeMinimum(_ bound: Double) -> Double {
        // Adding 0 turns the -0 that rounding up can give into 0.
        (bound - tolerance).rounded(.up) + 0
    }

    /// The greatest whole number that meets a maximum of `bound`, within `tolerance`.
    public static func wholeMaximum(_ bound: Double) -> Double { (bound + tolerance).rounded(.down) }
}
