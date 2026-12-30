import AtelierCore
import Foundation

/// The layouts judged, by what decides each one. A layout counts once, by its digest, so the three add up to the
/// layouts `TasteEvidence.samples(from:)` gives.
public struct TasteCounts: Sendable, Equatable {
    /// The layouts whose stars decide, three stars included.
    public var rated: Int
    public var kept: Int
    public var discarded: Int

    public init(rated: Int, kept: Int, discarded: Int) {
        self.rated = rated
        self.kept = kept
        self.discarded = discarded
    }
}

/// What the taste log's events say of each layout, for `TasteFit` (decision 1245).
///
/// "Latest" is by an event's date, and of two with one date the later line of the log. The rules, in order:
/// - Of a designer result's `kept` and `discarded` events (one house, room, run and variant), only the latest counts,
///   whatever their digests: a result kept at its first hand edit and deleted later is one layout, disliked.
/// - A digest whose latest rating has stars is judged by them.
/// - Any other digest, a cleared rating's included, is judged by its latest `kept` or `discarded` event that counts,
///   and has no sample when there is none.
public enum TasteEvidence {
    /// One sample per digest, sorted by digest: 4 or 5 stars or kept is liked, 1 or 2 stars or discarded is disliked,
    /// and 3 stars is neutral. The readings and the room type are the deciding event's.
    public static func samples(from events: [TasteEvent]) -> [TasteSample] {
        judgments(from: events).map { judgment in
            TasteSample(
                digest: judgment.snapshot.digest, verdict: judgment.basis.verdict, roomType: judgment.roomType,
                readings: judgment.snapshot.readings)
        }
    }

    /// Every session of hand edits, oldest first, two with one date in the log's order.
    public static func handEdits(from events: [TasteEvent]) -> [HandEditSample] {
        inOrder(events).compactMap { event in
            guard case .handEdited(let edit) = event.kind else { return nil }
            return HandEditSample(before: edit.before, after: edit.after)
        }
    }

    /// The products the owner still has no interest in: each dismissal, oldest first, less those taken back (decision
    /// 2101). Nothing learns from dismissals yet; whatever does reads them here, never from the events. The log keeps no
    /// product's name or ID, so a product shown again takes back the latest earlier dismissal of the same kind and
    /// maker, one judged typical of the same styles first, since a product may be judged again in between. The house does
    /// not matter: a dismissal hides the product in every house.
    public static func dismissedProducts(from events: [TasteEvent]) -> [TasteEvent.Product] {
        var kept: [TasteEvent.Product] = []
        for event in inOrder(events) {
            switch event.kind {
            case .suggestionDismissed(let product): kept.append(product)
            case .suggestionShownAgain(let product):
                let alike = kept.lastIndex { $0.kind == product.kind && $0.maker == product.maker }
                if let index = kept.lastIndex(of: product) ?? alike { kept.remove(at: index) }
            case .kept, .discarded, .rated, .handEdited, .suggestionUsed, .pieceStyleChosen, .pieceThumb: break
            }
        }
        return kept
    }

    /// The samples counted by what decides each: its stars, being kept or being discarded.
    public static func counts(from events: [TasteEvent]) -> TasteCounts {
        judgments(from: events).reduce(into: TasteCounts(rated: 0, kept: 0, discarded: 0)) { counts, judgment in
            switch judgment.basis {
            case .stars: counts.rated += 1
            case .kept: counts.kept += 1
            case .discarded: counts.discarded += 1
            }
        }
    }

    /// A layout's latest rating, which has stars.
    struct RatedLayout {
        var event: TasteEvent
        var stars: Int
        var snapshot: TasteSnapshot
    }

    /// Each digest's latest rating, sorted by digest; one whose latest rating was cleared is left out.
    static func ratedLayouts(from events: [TasteEvent]) -> [RatedLayout] {
        var latest: [String: RatedLayout] = [:]
        for event in inOrder(events) {
            guard case .rated(let rating) = event.kind else { continue }
            latest[rating.snapshot.digest] = rating.stars.map {
                RatedLayout(event: event, stars: $0, snapshot: rating.snapshot)
            }
        }
        return latest.values.sorted { $0.snapshot.digest < $1.snapshot.digest }
    }

    private enum Basis {
        case stars(Int)
        case kept
        case discarded

        var verdict: TasteSample.Verdict {
            switch self {
            case .stars(3): .neutral
            case .stars(let stars): stars > 3 ? .liked : .disliked
            case .kept: .liked
            case .discarded: .disliked
            }
        }
    }

    private struct Judgment {
        var basis: Basis
        var snapshot: TasteSnapshot
        var roomType: RoomType
    }

    /// A designer's or a critic's result: what one `kept` or `discarded` event is about.
    private struct DesignerResult: Hashable {
        var house: String
        var room: String
        var run: String
        var variant: String?
    }

    /// The deciding event of each digest, sorted by digest.
    private static func judgments(from events: [TasteEvent]) -> [Judgment] {
        var results: [DesignerResult: (position: Int, judgment: Judgment)] = [:]
        for (position, event) in inOrder(events).enumerated() {
            func record(_ basis: Basis, _ snapshot: TasteSnapshot, run: String) {
                let result = DesignerResult(house: event.house, room: event.room, run: run, variant: event.variant)
                results[result] = (position, Judgment(basis: basis, snapshot: snapshot, roomType: event.roomType))
            }
            switch event.kind {
            case .kept(let snapshot, let run): record(.kept, snapshot, run: run)
            case .discarded(let snapshot, let run): record(.discarded, snapshot, run: run)
            case .rated, .handEdited, .suggestionUsed, .suggestionDismissed, .suggestionShownAgain, .pieceStyleChosen,
                .pieceThumb:
                break
            }
        }
        var judgments: [String: Judgment] = [:]
        for (_, judgment) in results.values.sorted(by: { $0.position < $1.position }) {
            judgments[judgment.snapshot.digest] = judgment
        }
        // A cleared rating is not among them, so its digest keeps its result's event.
        for layout in ratedLayouts(from: events) {
            judgments[layout.snapshot.digest] = Judgment(
                basis: .stars(layout.stars), snapshot: layout.snapshot, roomType: layout.event.roomType)
        }
        return judgments.values.sorted { $0.snapshot.digest < $1.snapshot.digest }
    }

    /// The events by date, two with one date in the log's order.
    private static func inOrder(_ events: [TasteEvent]) -> [TasteEvent] {
        events.enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }.map(\.element)
    }
}
