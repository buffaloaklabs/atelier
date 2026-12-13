import Foundation

/// A sofa does not turn its back to the way in: where the main entry's approach area lies straight behind a sofa,
/// loveseat or sectional, the clear floor from its back to that area is ideally at least 0.91 m and scores 0 at 0.61 m.
///
/// The entry is the room's main entry (`mainEntryID`) when it names one, else the door or passage whose point 0.30 m
/// inside the room is nearest the sofa's center, as `groupOpensToEntry` picks a group's (the lower ID on a tie). Its
/// approach area is the one `doorApproachClear` keeps clear, `doorApproachDepth` in from the opening. The back is read
/// in the band straight out behind the back edge, 0.91 m deep (`EdgeBand`): the gap is how far out the approach area
/// begins, and the area counts by how much of the back's length it lies behind, fully from `edgeOverlapRamp` (0.10 m),
/// so a door off to the side of the sofa's back is not read and one sliding behind it has no step. The finding scores
/// `1 − share × (1 − score)`.
///
/// What lets a sofa stand with its back to the door, in every source: something standing behind it. A console table,
/// sideboard, bookshelf or shelving unit standing between the back and the approach area (clipped to the band as deep as the
/// approach's gap) screens the stretch of the back it stands along, and only the stretch of the approach area left
/// unscreened counts. A screen counts by how far it stands nearer the back than the approach, fully from
/// `edgeOverlapRamp`, so one crossing into that band, as a turned sofa's parallel console may, has no step; where
/// screens overlap along the back, the one counting most counts. A seat facing a focal point the room fixes (a fireplace, a window, any
/// fixed feature or opening its zone names) counts by `groupOpensToEntry`'s ramp on its facing angle, since the room
/// gives it no other way to stand. A window behind the sofa is not an entry and is not read.
///
/// A sofa in a conversation, media or reading zone with two or more lounge seats is `groupOpensToEntry`'s, which marks
/// down the seat backs its group turns to the entry; this rule judges the sofas it does not, so one back is not charged
/// twice for one fault. The overlay draws, for a sofa scoring under 1, the gap to the approach area.
public struct SofaBackToEntryRule: DesignRule {
    public let id: RuleID = "sofaBackToEntry"
    public let name = "Sofa's back not to the way in"
    public let severity = Severity.soft(weight: 2)
    public let rationale =
        "Coming into a room, a person should not walk straight into the back of a sofa; a console or shelf behind it, "
        + "or floor enough to walk around it, makes the arrival welcoming."

    public init() {}

    static let screenKinds: Set<FurnitureKind> = [.consoleTable, .sideboard, .bookshelf, .shelvingUnit]

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let room = context.room
        let sofas = context.layout.items.filter { $0.mount == .floor && $0.kind.isSofa }
        guard !sofas.isEmpty else { return [notApplicable("No sofa, loveseat or sectional.")] }
        let entries = context.entries.compactMap { entry in
            context.prepared.interiorPoints[entry.id].map { (entry, $0) }
        }
        guard !entries.isEmpty else { return [notApplicable("The room has no door or passage.")] }
        let purposes: Set<ZonePurpose> = [.conversation, .media, .reading]
        let grouped = Set(
            context.layout.zones.filter { purposes.contains($0.purpose) && context.loungeSeats(in: $0).count >= 2 }
                .map(\.id))
        let judged = sofas.filter { sofa in sofa.zoneID.map { !grouped.contains($0) } ?? true }
        guard !judged.isEmpty else {
            return [notApplicable("Every sofa stands in a seating group, which groupOpensToEntry judges.")]
        }
        let screens = context.layout.items.filter { $0.mount == .floor && Self.screenKinds.contains($0.kind) }
        let depth = constants.sofaBackEntryIdeal.lowerBound
        return judged.map { sofa in
            let box = sofa.footprint
            let (entry, _) = GroupOpensToEntryRule.entry(
                for: sofa.position, among: entries, mainEntryID: room.mainEntryID)
            let back = box.backEdge
            let outward = -box.forward
            guard let approach = context.prepared.approachAreas[entry.id],
                let band = EdgeBand.reading(of: approach, beyond: back, outward: outward, depth: depth)
            else {
                return finding(
                    .pass, "\(sofa.name) does not turn its back to \(entry.id).", itemIDs: [sofa.id],
                    openingIDs: [entry.id], score: 1)
            }
            let screened = screens.compactMap { screen -> (range: ClosedRange<Double>, weight: Double)? in
                guard
                    let reading = EdgeBand.reading(
                        of: Polygon(vertices: screen.footprint.corners), beyond: back, outward: outward,
                        depth: band.gap)
                else { return nil }
                let weight = EdgeBand.share(band.gap - reading.gap, ramp: constants.edgeOverlapRamp)
                return weight > 0 && reading.high > reading.low ? (reading.low...reading.high, weight) : nil
            }
            let open = Self.uncovered(band.low...band.high, by: screened)
            var share = EdgeBand.share(open, ramp: constants.edgeOverlapRamp)
            var exempt = ""
            if let zone = context.zone(of: sofa), let focal = context.focalPosition(of: zone) {
                switch zone.focalPoint {
                case .feature, .opening:
                    let counted = GroupOpensToEntryRule.counted(sofa, facing: focal, constants)
                    if counted < 1 { exempt = " (partly exempt as facing the focal point)" }
                    share *= counted
                default: break
                }
            }
            let plain = SoftScore.score(
                band.gap, ideal: constants.sofaBackEntryIdeal, acceptable: constants.sofaBackEntryAcceptable)
            let score = ((1 - share * (1 - plain)) * 1e9).rounded() / 1e9
            var measurements = [
                RuleMeasurement(
                    key: "backGap", name: "clear behind \(sofa.id) to the approach of \(entry.id)", value: band.gap,
                    unit: .meters, ideal: constants.sofaBackEntryIdeal, acceptable: constants.sofaBackEntryAcceptable)
            ]
            if share < 1 - 1e-9 {
                measurements.append(
                    RuleMeasurement(
                        key: "backShare", name: "share of the back turned to \(entry.id)", value: share, unit: .ratio))
            }
            let screenedPhrase = screened.isEmpty ? "" : ", partly screened by what stands behind it"
            var overlays: [Overlay] = []
            if context.buildsDetail, score < 1 {
                let along = (back.b - back.a).normalized
                let start = back.a + along * ((band.low + band.high) / 2)
                overlays.append(Overlay(.segment(Segment(a: start, b: start + outward * band.gap)), kind: .measurement))
            }
            return finding(
                score > 0 ? .pass : .fail,
                "\(sofa.name) has its back to \(entry.id), \(measurements[0].described) from its approach"
                    + "\(screenedPhrase)\(exempt).",
                itemIDs: [sofa.id], openingIDs: [entry.id], measurements: measurements, score: score,
                overlays: overlays)
        }
    }

    /// How much of `range` the `covers` leave uncovered, each cover counting by its weight (0 to 1); where covers
    /// overlap, the heaviest counts.
    static func uncovered(
        _ range: ClosedRange<Double>, by covers: [(range: ClosedRange<Double>, weight: Double)]
    ) -> Double {
        let clipped = covers.compactMap { cover -> (low: Double, high: Double, weight: Double)? in
            let low = max(cover.range.lowerBound, range.lowerBound)
            let high = min(cover.range.upperBound, range.upperBound)
            return high > low ? (low, high, min(max(cover.weight, 0), 1)) : nil
        }
        let cuts = Set([range.lowerBound, range.upperBound] + clipped.flatMap { [$0.low, $0.high] }).sorted()
        var covered = 0.0
        for (low, high) in zip(cuts, cuts.dropFirst()) where high > low {
            let middle = (low + high) / 2
            let weight = clipped.filter { $0.low <= middle && middle <= $0.high }.map(\.weight).max() ?? 0
            covered += (high - low) * weight
        }
        return max(0, range.upperBound - range.lowerBound - covered)
    }
}

extension SofaBackToEntryRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "backGap", unit: .meters, ideal: c.sofaBackEntryIdeal, acceptable: c.sofaBackEntryAcceptable,
                constants: ["sofaBackEntryIdeal", "sofaBackEntryAcceptable"]),
            RuleThreshold(
                key: "backShare", unit: .ratio,
                constants: ["edgeOverlapRamp", "seatingFacingAngleIdeal", "seatingFacingAngleAcceptable"]),
        ]
    }

    public var constantsRead: [String] {
        [
            "sofaBackEntryIdeal", "sofaBackEntryAcceptable", "edgeOverlapRamp", "seatingFacingAngleIdeal",
            "seatingFacingAngleAcceptable", "doorApproachDepth",
        ] + ContextConstants.entries
    }
}
