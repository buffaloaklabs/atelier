import AtelierCore
import Foundation

/// A room update's review in words, shared by the studio's sheet and `atelier capture magicplan --update` (decision
/// 1048). Lengths in feet and inches; scores as Core computed them.
public enum RoomUpdateText {
    /// One section of the review: "Walls", and its parts.
    public struct Section: Sendable, Equatable, Identifiable {
        public var label: String
        public var parts: [String]

        public var id: String { label }
    }

    /// "Update Made-up Living from the plan of Dec 18".
    public static func title(_ review: RoomUpdateReview) -> String {
        let date = review.importedAt.formatted(
            Date.FormatStyle(locale: Locale(identifier: "en_US")).month(.abbreviated).day())
        return "Update \(review.plan.before.name) from the plan of \(date)"
    }

    /// "Matched by MagicPlan's room ID · 2 openings agree · 1 removed".
    public static func match(_ review: RoomUpdateReview) -> String {
        let how =
            switch review.plan.match.how {
            case .sourceUID: "Matched by MagicPlan's room ID"
            case .importRecord: "Matched by name"
            case .chosen: "Chosen by you"
            }
        let agreement = review.plan.openingAgreement
        var parts = [how, "\(agreement.agree) opening\(agreement.agree == 1 ? " agrees" : "s agree")"]
        if agreement.disagree > 0 {
            parts.append("\(agreement.disagree) disagree\(agreement.disagree == 1 ? "s" : "")")
        }
        if agreement.removed > 0 { parts.append("\(agreement.removed) removed") }
        return parts.joined(separator: " · ")
    }

    /// Whether the match line wants the owner's eye: a kept opening's uid disagrees, or the match came from the import
    /// record or the owner's choice rather than MagicPlan's room ID.
    public static func matchNeedsAttention(_ review: RoomUpdateReview) -> Bool {
        review.plan.openingAgreement.disagree > 0 || review.plan.match.how != .sourceUID
    }

    /// Every section, in the design's order; Problems first when the updated room does not validate.
    public static func sections(_ review: RoomUpdateReview, layoutsChecked: Bool = true) -> [Section] {
        let plan = review.plan
        var sections: [Section] = []
        if !plan.issues.isEmpty {
            sections.append(Section(label: "Problems", parts: plan.issues.map(\.description)))
        }
        sections.append(Section(label: "Walls", parts: walls(plan)))
        sections.append(
            Section(
                label: "Ceiling",
                parts: [
                    plan.ceiling.map { "\(Length.feetAndInches($0.old)) → \(Length.feetAndInches($0.new))" }
                        ?? "unchanged"
                ]))
        sections.append(Section(label: "Openings", parts: openings(plan)))
        sections.append(Section(label: "Features", parts: features(plan)))
        sections.append(Section(label: "Pieces", parts: pieces(review.furniture)))
        sections.append(Section(label: "Answers", parts: answers(plan)))
        sections.append(Section(label: "Finishes", parts: finishes(plan)))
        sections.append(
            Section(label: "Layouts", parts: layoutsChecked ? review.layouts.map(layout) : ["checking…"]))
        return sections
    }

    static func walls(_ plan: RoomUpdatePlan) -> [String] {
        var parts: [String] = []
        if plan.correspondence.alignment == .openings {
            parts.append("aligned by its openings: the room moved on its floor in MagicPlan")
        }
        parts += plan.walls.map { change -> String in
            switch change {
            case .moved(let id, let by): "\(id) moved \(Length.feetAndInches(by))"
            case .split(let id, let into): "\(id) split into \(list(into))"
            case .merged(let ids, let into): "\(list(ids)) merged into \(into)"
            case .added(let id): "\(id) added"
            case .removed(let id): "\(id) removed"
            }
        }
        return parts.isEmpty ? ["unchanged"] : parts
    }

    static func openings(_ plan: RoomUpdatePlan) -> [String] {
        let parts = plan.openings.map { change -> String in
            switch change {
            case .moved(let id, let by): "\(id) moved \(Length.feetAndInches(by))"
            case .resized(let id, let from, let to):
                "\(id) \(Length.feetAndInches(from)) → \(Length.feetAndInches(to)) wide"
            case .added(let id, _, let needsSwing): "\(id) added" + (needsSwing ? " (needs its swing)" : "")
            case .removed(let id, _): "\(id) removed"
            case .kindChanged(let id, let from, let to):
                "\(id) is now a \(RoomUpdatePlan.noun(to)), not a \(RoomUpdatePlan.noun(from))"
            }
        }
        return parts.isEmpty ? ["unchanged"] : parts
    }

    public static func features(_ plan: RoomUpdatePlan) -> [String] {
        let byID = Dictionary(plan.proposals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var parts: [String] = []
        for outcome in plan.features {
            switch outcome {
            case .added(let featureID, let proposal):
                let place = byID[proposal].map { " \(self.place(of: $0.feature, in: plan.room))" } ?? ""
                parts.append("+ \(byID[proposal]?.words ?? featureID) as \(featureID)\(place)")
            case .moved(let featureID, let proposal, let by):
                parts.append(
                    "\(featureID) (\(byID[proposal]?.words ?? "feature")) moved \(Length.feetAndInches(by)) to "
                        + "MagicPlan's place")
            case .notBroughtIn(let proposal):
                guard let found = byID[proposal] else { continue }
                let why = whyNotBroughtIn(found.placement)
                let place = found.placement == .placed ? " \(self.place(of: found.feature, in: plan.room))" : ""
                parts.append("\(found.words)\(matchNote(found).map { " (\($0))" } ?? "")\(place): \(why)")
            case .onlyInDrawingRoom(let featureID):
                parts.append("\(featureID) only in Drawing Room, kept")
            }
        }
        parts += notBroughtOver(wallMounted: plan.wallMounted, others: plan.otherObjects)
        return parts.isEmpty ? ["none"] : parts
    }

    /// Why a proposal is not in the room: "outside the room, so not brought in".
    public static func whyNotBroughtIn(_ placement: FeatureProposal.Placement) -> String {
        switch placement {
        case .placed: "not brought in"
        case .outsideRoom: "outside the room, so not brought in"
        case .noPosition: "no position in the plan, so not brought in"
        }
    }

    /// "matched by name" for a proposal known by its catalog name, or by its symbol's stem alone; `nil` for one the table
    /// names exactly, and for a cabinet matched by its stem, since MagicPlan numbers its cabinets by size (decision
    /// 1374).
    public static func matchNote(_ proposal: FeatureProposal) -> String? {
        let isStemMatch = !proposal.isExact && !proposal.feature.kind.isCabinetry
        return proposal.matchedByName || isStemMatch ? "matched by name" : nil
    }

    /// The objects only counted: "2 wall- or ceiling-mounted objects not brought over", "1 other object not brought
    /// over".
    public static func notBroughtOver(wallMounted: Int, others: Int) -> [String] {
        [(wallMounted, "wall- or ceiling-mounted object"), (others, "other object")].filter { $0.0 > 0 }.map {
            "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s") not brought over"
        }
    }

    static func pieces(_ furniture: FurnitureImportPlan) -> [String] {
        var parts: [String] = []
        let count = furniture.additions.count
        if count > 0 {
            let words = furniture.additions.map { $0.name.components(separatedBy: " · ").first ?? $0.name }
            parts.append("\(count) new owned piece\(count == 1 ? "" : "s") for the catalog (\(list(words)))")
        }
        if furniture.alreadyInCatalog > 0 { parts.append("\(furniture.alreadyInCatalog) already in the catalog") }
        return parts.isEmpty ? ["none new"] : parts
    }

    static func answers(_ plan: RoomUpdatePlan) -> [String] {
        var parts = ["carried: \(plan.carried.count)"]
        let closets = plan.closetsCarried.compactMap { plan.room.closet($0) }
        if !closets.isEmpty { parts.append(ClosetText.carriedInUpdate(closets)) }
        let dropped = plan.dropped.filter { $0.sentence == nil }
        if !dropped.isEmpty {
            parts.append("dropped: " + dropped.map { "\($0.what) (\($0.why))" }.joined(separator: ", "))
        }
        parts += plan.dropped.compactMap(\.sentence)
        for conflict in plan.conflicts {
            parts.append(
                "\(value(conflict.value)): yours \(Length.feetAndInches(conflict.old)), MagicPlan's "
                    + "\(Length.feetAndInches(conflict.new)) (\(conflict.keepsOld ? "yours" : "MagicPlan's") kept)")
        }
        return parts
    }

    static func finishes(_ plan: RoomUpdatePlan) -> [String] {
        var parts: [String] = []
        if !plan.finishesCarried.isEmpty { parts.append("carried: \(list(plan.finishesCarried))") }
        if !plan.finishesDropped.isEmpty {
            parts.append("dropped: " + plan.finishesDropped.map { "\($0.what) (\($0.why))" }.joined(separator: ", "))
        }
        return parts.isEmpty ? ["none"] : parts
    }

    /// Where a proposed feature lands (decision 1056): "near wall-4, 0′ 2″ from it, 4′ 2″ along it", the wall nearest
    /// its footprint, the gap between them and how far along the wall from its start the footprint's center is.
    public static func place(of feature: FixedFeature, in room: Room) -> String {
        let corners = feature.footprint.shape.vertices
        func gap(_ wall: Wall) -> Double { corners.map { wall.segment.distance(to: $0) }.min() ?? 0 }
        guard let wall = room.walls.min(by: { gap($0) < gap($1) }) else { return "" }
        let along = min(max((feature.footprint.center - wall.start).dot(wall.segment.direction), 0), wall.length)
        return "near \(wall.id), \(Length.feetAndInches(gap(wall))) from it, \(Length.feetAndInches(along)) along it"
    }

    /// "good: still valid (0.91 → 0.89)".
    public static func layout(_ outcome: LayoutOutcome) -> String {
        let scores =
            outcome.before.flatMap { before in
                outcome.after.map { " (\(score(before)) → \(score($0)))" }
            } ?? ""
        switch outcome.fate {
        case .kept:
            return "\(outcome.variant): still valid\(scores)"
        case .saved(let name, _, let repaired):
            if repaired {
                let why = outcome.failures.isEmpty ? "" : " \(outcome.failures.joined(separator: "; "))"
                return "\(outcome.variant):\(why) → repaired as \(name)\(scores)"
            }
            return "\(outcome.variant): \(list(outcome.changes)) → saved as \(name)\(scores)"
        case .rejected(let reason):
            return "\(outcome.variant): stays as it is, invalid; repair could not clear it: \(reason)"
        case .alreadyUnreadable:
            return "\(outcome.variant): already unreadable; left alone"
        case .alreadyInvalid:
            return "\(outcome.variant): already invalid before the update; left as it is"
        }
    }

    /// "window-1's sill".
    public static func value(_ value: UnconfirmedValue) -> String {
        switch value {
        case .ceiling: "the ceiling"
        case .sill(let id): "\(id)'s sill"
        case .height(let id): "\(id)'s height"
        case .closetCeiling(let id): "\(id)'s ceiling"
        }
    }

    static func score(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    /// "a", "a and b", "a, b and c".
    static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        let rest = items.dropLast()
        return rest.isEmpty ? last : "\(rest.joined(separator: ", ")) and \(last)"
    }
}
