import AtelierCore
import Foundation

/// The bounds of one cell's check.
public struct PieceFitOptions: Sendable, Equatable {
    /// The most evaluations one cell's repair may make: 400.
    public var evaluationCap: Int
    /// Candidates judged at once in a repair: 2, two cores, as the inspector's repair.
    public var batchSize: Int

    public init(evaluationCap: Int, batchSize: Int) {
        self.evaluationCap = evaluationCap
        self.batchSize = batchSize
    }

    public static let standard = PieceFitOptions(evaluationCap: 400, batchSize: 2)
}

/// A piece checked in one layout: the verdict and the layout to draw (decision 311).
public struct PieceFitCell: Sendable, Equatable {
    public enum Verdict: Sendable, Equatable {
        /// Placed as it is, every hard rule passes; the plain score of the layout with the piece.
        case fits(plainScore: Double)
        /// Repair, with the piece's item held still, moved the items named (not the riders they carried); the plain
        /// score after.
        case fitsAfterMoving(itemIDs: [String], plainScore: Double)
        /// Placed as it is, this hard finding fails, and repair could not clear it.
        case doesNotFit(RuleFinding)
        /// Repair stopped at `evaluationCap` before it could say; the finding placed as it is.
        case notCheckedFully(RuleFinding)
        /// Placed as it is, the piece's top is this many meters above the ceiling of the room, or of the closet its item
        /// stands in. No rule checks it, so the report may still be valid (decision 1999).
        case tooTall(by: Double)
        /// The layout fails a hard rule naming an item other than the piece's before the piece goes in; no repair runs.
        case layoutAlreadyFails
        /// The layout has no item of the piece's kind.
        case noItem(FurnitureKind)
        /// The item the piece would replace is locked, or carries a locked rider.
        case itemLocked(String)
        /// The piece cannot be put on the item for another reason, said here: a size that is not finite, or a layout
        /// that would not validate with it (the review's M4).
        case cannotPlace(String)
    }

    public var variant: String
    public var pieceID: String
    /// The item the piece replaces, when there is one.
    public var itemID: String?
    public var verdict: Verdict
    /// The layout drawn in the cell: with the piece (and repair's moves); the layout as it is when nothing was placed.
    public var layout: Layout
    /// Its report, for the cell's plan.
    public var report: RuleReport

    public init(
        variant: String, pieceID: String, itemID: String?, verdict: Verdict, layout: Layout, report: RuleReport
    ) {
        self.variant = variant
        self.pieceID = pieceID
        self.itemID = itemID
        self.verdict = verdict
        self.layout = layout
        self.report = report
    }
}

/// A piece put on an item of its kind in a layout, checked by the hard rules and, when it fails, by one capped repair
/// with the item held still (decision 311).
public enum PieceFit {
    /// The item `piece` replaces in `layout`: `preferredItemID` when it names an item of the piece's kind, else the
    /// first item of that kind in layout order; `nil` when there is none.
    public static func target(for piece: Piece, in layout: Layout, preferring preferredItemID: String?) -> String? {
        if let preferredItemID, layout.item(preferredItemID)?.kind == piece.kind { return preferredItemID }
        return layout.items.first { $0.kind == piece.kind }?.id
    }

    /// The score the studio shows: without deferrals when the report has them.
    public static func plainScore(_ report: RuleReport) -> Double {
        report.softScoreWithoutDeferrals ?? report.softScore
    }

    /// One cell: `setPiece` through `EditApplier`, held to the ceiling, then judged by the hard rules under
    /// `profile`; when they fail, one `LayoutRepairer.repairCounting` with the item locked (and unlocked again
    /// after), `snapsRugs` and `extraYaws` from the profile as the inspector's repair sets them, and the options' cap and batch size.
    public static func check(
        _ piece: Piece, in layout: Layout, variant: String, room: PreparedRoom, profile: DesignProfile?,
        preferring preferredItemID: String?, options: PieceFitOptions = .standard
    ) -> PieceFitCell {
        func cell(_ verdict: PieceFitCell.Verdict, itemID: String?, layout: Layout, report: RuleReport? = nil)
            -> PieceFitCell
        {
            let report =
                report ?? RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .full, profile: profile)
            return PieceFitCell(
                variant: variant, pieceID: piece.id, itemID: itemID, verdict: verdict, layout: layout, report: report)
        }
        guard let itemID = target(for: piece, in: layout, preferring: preferredItemID) else {
            return cell(.noItem(piece.kind), itemID: nil, layout: layout)
        }
        let tolerance = room.constants.restingTolerance
        if layout.item(itemID)?.locked == true || lockedRider(of: itemID, in: layout, tolerance: tolerance) {
            return cell(.itemLocked(itemID), itemID: itemID, layout: layout)
        }
        let before = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly, profile: profile)
        let othersFail = before.findings.contains { finding in
            finding.severity == .hard && finding.status == .fail && finding.itemIDs.contains { $0 != itemID }
        }
        if othersFail { return cell(.layoutAlreadyFails, itemID: itemID, layout: layout) }

        let applied = EditApplier.apply(
            [.setPiece(itemID: itemID, piece: PieceAssignment(piece))], to: layout, in: room, profile: profile)
        guard let placed = applied.layout, applied.refused.isEmpty else {
            let reason =
                applied.refused.first.map(\.message)
                ?? applied.issues.map { "\($0.path) \($0.problem)" }.joined(separator: "; ")
            let verdict: PieceFitCell.Verdict =
                applied.refused.first?.reason == .lockedItem ? .itemLocked(itemID) : .cannotPlace(reason)
            return cell(verdict, itemID: itemID, layout: layout)
        }
        let placedReport = RuleCatalog.standard.evaluate(prepared: room, layout: placed, mode: .full, profile: profile)
        // No move of another item makes room for it, so no repair runs.
        if let item = placed.item(itemID), let passed = Stacking.ceilingPassed(by: item, in: room.room) {
            return cell(.tooTall(by: passed.depth), itemID: itemID, layout: placed, report: placedReport)
        }
        if placedReport.isValid {
            return cell(
                .fits(plainScore: plainScore(placedReport)), itemID: itemID, layout: placed, report: placedReport)
        }
        let failing = placedReport.findings.filter { $0.severity == .hard && $0.status == .fail }
        let finding = failing.first { $0.itemIDs.contains(itemID) } ?? failing[0]

        var held = placed
        if let index = held.items.firstIndex(where: { $0.id == itemID }) { held.items[index].locked = true }
        let repairOptions = RepairOptions(
            batchSize: options.batchSize, snapsRugs: profile?.allowsRugsOffDirections != true,
            extraYaws: profile?.allowsAngledFurniture == true)
        let (result, _) = LayoutRepairer.repairCounting(
            held, in: room, options: repairOptions, evaluationCap: options.evaluationCap, profile: profile)
        guard var repaired = result.layout, result.rejection == nil else {
            let verdict: PieceFitCell.Verdict =
                result.rejection?.reason == .evaluationBudget ? .notCheckedFully(finding) : .doesNotFit(finding)
            return cell(verdict, itemID: itemID, layout: placed, report: placedReport)
        }
        if let index = repaired.items.firstIndex(where: { $0.id == itemID }) { repaired.items[index].locked = false }
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: repaired, mode: .full, profile: profile)
        let moved = movedItems(result.log, in: placed, tolerance: tolerance)
        return cell(
            .fitsAfterMoving(itemIDs: moved, plainScore: plainScore(report)), itemID: itemID, layout: repaired,
            report: report)
    }

    /// The items repair moved itself: its log's entries that changed an item, other than riders carried with a
    /// support that also moved.
    static func movedItems(_ log: [RepairEntry], in layout: Layout, tolerance: Double) -> [String] {
        let changed = Set(log.filter { $0.action != .kept && $0.action != .rejected }.map(\.itemID))
        let supports = Resting.supports(of: layout.items, tolerance: tolerance)
        // A cycle of supports, which two thin surface items can form, is followed once (decision 517).
        func carried(_ id: String) -> Bool {
            var seen: Set<String> = [id]
            var current = supports[id]
            while let support = current, seen.insert(support).inserted {
                if changed.contains(support) { return true }
                current = supports[support]
            }
            return false
        }
        return layout.items.map(\.id).filter { changed.contains($0) && !carried($0) }
    }

    /// Whether a locked item rests on `itemID`, read as `EditApplier` and repair read riders (`Resting.riders`), so a
    /// cycle of supports ends (decision 517).
    private static func lockedRider(of itemID: String, in layout: Layout, tolerance: Double) -> Bool {
        let locked = Set(layout.items.filter(\.locked).map(\.id))
        return Resting.riders(of: itemID, in: layout, tolerance: tolerance).contains { locked.contains($0) }
    }
}
