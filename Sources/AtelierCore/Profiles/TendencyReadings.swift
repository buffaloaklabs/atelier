import Foundation

/// The nineteen readings a layout gives on the twelve tendency dimensions (`TendencyMeasure`), measured by Core.
///
/// A reading with nothing to measure is `nil`: a share whose whole is empty (no lounge seat, no tall piece, no light),
/// `symmetry` and `focalAxisOffset` without a main group (and the second with no lounge seat in it), and the storage
/// and zone readings where they do not apply (fewer than two case pieces, no case piece or no window, no conversation
/// or reading zone with a lounge seat, no dining piece beside a lounge seat). Any other count is never `nil`; a layout
/// with nothing in it counts 0. The definitions are in the doc comments of `SpaceTendencies` (`openFloor`,
/// `floated`, `tallPieces`, `tallPiecesAgainstWalls`, `angledPieces`), `GroupTendencies` (`symmetry`,
/// `focalAxisOffset`, `seatingGroups`, `seatsServed`), `PieceTendencies` (`lowness`, `lampsPerTenSquareMeters`,
/// `ceilingLightShare`, `rugs`, `rugsOffDirections`, `plants`), `StorageTendencies` (`storageWalls`,
/// `casesUnderWindows`) and `ZoneTendencies` (`naturalFocalZones`, `diningGap`).
///
/// The items are read in order of their IDs, so the readings do not depend on the order of the layout's items, to the
/// last bit. No reading changes a rule's finding: a profile's only effect on scoring is the deferral of a few soft
/// findings, which reads these.
public struct TendencyReadings: Codable, Sendable, Equatable {
    /// Each measured reading by its measure's raw value.
    private var values: [String: Double]

    /// No reading measured.
    public init() {
        values = [:]
    }

    public init(_ readings: [TendencyMeasure: Double]) {
        values = Dictionary(uniqueKeysWithValues: readings.map { ($0.key.rawValue, $0.value) })
    }

    public subscript(_ measure: TendencyMeasure) -> Double? {
        get { values[measure.rawValue] }
        set { values[measure.rawValue] = newValue }
    }

    public init(from decoder: any Decoder) throws {
        let decoded = try [String: Double](from: decoder)
        for key in decoded.keys where TendencyMeasure(rawValue: key) == nil {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unknown tendency '\(key)'."))
        }
        values = decoded
    }

    public func encode(to encoder: any Encoder) throws {
        try values.encode(to: encoder)
    }

    /// These readings with every one that is not a pose measure (`TendencyMeasure.isPoseMeasure`) left out: what the
    /// solver judges a partial layout by.
    public func poseMeasuresOnly() -> TendencyReadings {
        var kept = self
        for measure in TendencyMeasure.allCases where !measure.isPoseMeasure { kept[measure] = nil }
        return kept
    }

    /// Every reading of `layout` in `room`, of the room's items alone: an item standing in a closet changes no
    /// reading (`ClosetRegions.split`; decision 1316).
    public static func measure(_ layout: Layout, in room: PreparedRoom) -> TendencyReadings {
        let input = TendencyInput(layout: ClosetRegions.split(layout, in: room.room).room, room: room)
        var readings = TendencyReadings()
        for (measure, value) in SpaceTendencies.measure(input) { readings[measure] = value }
        for (measure, value) in GroupTendencies.measure(input) { readings[measure] = value }
        for (measure, value) in PieceTendencies.measure(input) { readings[measure] = value }
        for (measure, value) in StorageTendencies.measure(input) { readings[measure] = value }
        for (measure, value) in ZoneTendencies.measure(input) { readings[measure] = value }
        return readings
    }
}

/// What every tendency reads, derived once per layout.
struct TendencyInput {
    let layout: Layout
    let room: PreparedRoom
    let constants: RuleConstants
    /// The layout's items in order of their IDs.
    let items: [PlacedItem]
    /// The items that occupy the floor (floor-mounted and not rugs), in order of their IDs.
    let floorItems: [PlacedItem]
    /// The floor-mounted lounge seats (seating other than desk and dining chairs), in order of their IDs.
    let loungeSeats: [PlacedItem]
    /// The room's outline area, in m².
    let area: Double

    init(layout: Layout, room: PreparedRoom) {
        self.layout = layout
        self.room = room
        self.constants = room.constants
        let items = layout.items.sorted { $0.id < $1.id }
        self.items = items
        self.floorItems = items.filter(\.occupiesFloor)
        self.loungeSeats = items.filter { $0.kind.isLoungeSeat && $0.mount == .floor }
        self.area = room.outline.area
    }

    /// `part / whole`, `nil` when `whole` is 0.
    static func share(_ part: Int, of whole: Int) -> Double? {
        whole == 0 ? nil : Double(part) / Double(whole)
    }
}
