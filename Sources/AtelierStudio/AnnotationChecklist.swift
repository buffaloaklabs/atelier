import AtelierCore
import Foundation

/// A room's annotation checklist: what a person still has to answer, then what has been answered, each row with the
/// editor that answers it (decision 362).
///
/// Problems come first (a found room that does not validate yet, decision 357), each with the editor that fixes it;
/// then the open gaps in `Room.annotationGaps`' order, an open door and the room type carrying MagicPlan's proposal
/// when there is one (decision 355); then To Measure, each value MagicPlan never had (decision 356), open until
/// confirmed or corrected, which does not count as a gap; then Answered: the ceiling height (always, never open), the
/// room type when set, the main entry when set, each door with a swing, each passage (so it can be made a door; decision
/// 862, never a gap), each `annotated` wall, opening and fixed feature, and each closet (decision 1322), whose ceiling is
/// To Measure when MagicPlan did not have it. A door into a closet says so, open or answered.
public struct AnnotationChecklist: Sendable, Equatable {
    public enum Editor: Sendable, Equatable {
        /// Through `setRoomType`, not a `RoomAnswer`.
        case roomType
        case ceilingHeight
        case mainEntry(candidates: [String])
        case door(openingID: String)
        case addWayIn
        case confirmWall(String)
        case confirmOpening(String)
        case confirmFixedFeature(String)
        /// An opening's sill and height, to confirm, correct or fix.
        case measurement(openingID: String)
        /// The room's highest point under a vault (decision 364).
        case ceilingPeak
        /// A closet of the room, to look at or remove (decision 1322).
        case closet(closetID: String)
        /// A closet's ceiling, to confirm or correct (decision 1322).
        case closetCeiling(closetID: String)
        /// Nothing here fixes it: the file itself has to be corrected in MagicPlan and imported again.
        case reimport
    }

    public enum Proposal: Sendable, Equatable {
        case swing(DoorSwing)
        case roomType(RoomType)
    }

    public enum Group: Sendable, Equatable {
        /// An opening that reaches the ceiling, whose height must come down before the ceiling can (decision 368).
        case problem, gap, toMeasure, answered, atCeiling
    }

    public struct Row: Sendable, Equatable, Identifiable {
        /// "roomType", "mainEntry", "door-1", "wall-3", "confirm-window-1", "wayIn", "problem-1", "measure-window-1",
        /// "measure-ceiling", "ceilingHeight".
        public var id: String
        public var title: String
        /// The gap's description, the proposal, or the answer in words when answered.
        public var detail: String
        public var editor: Editor
        /// The wall or opening the row is about, for the plan.
        public var subject: String?
        public var isOpen: Bool
        public var group: Group
        /// MagicPlan's proposal for an open door or room-type row, as the editor's starting value; `nil` when there is
        /// none or the row is answered.
        public var proposal: Proposal?
        /// A second way to answer the row: a problem of an opening above the ceiling offers the room's highest point.
        public var alternative: Editor? = nil
    }

    public private(set) var open: [Row] = []
    public private(set) var answered: [Row] = []
    /// Each opening whose top reaches the ceiling, with its sill and height editor: the ceiling cannot be lowered
    /// below it until its height comes down (decision 368). Not open, never counted.
    public private(set) var atCeiling: [Row] = []
    /// The room's annotation gaps, the sidebar's badge: To Measure rows and problems do not count.
    public let gapCount: Int

    public init(
        room: Room, issues: [ValidationIssue] = [], unconfirmed: [UnconfirmedValue] = [],
        proposals: MagicPlanProposals = .none
    ) {
        let gaps = room.annotationGaps
        gapCount = gaps.count
        for (index, issue) in issues.enumerated() {
            open.append(Self.problemRow(issue, number: index + 1, in: room))
        }
        for gap in gaps {
            open.append(Self.row(for: gap, in: room, proposals: proposals))
        }
        open += Self.measureRows(room: room, unconfirmed: unconfirmed)
        answered = Self.answeredRows(room: room)
        let listed = Set(open.compactMap(\.subject))
        // Under a highest point a window answers to the peak, so only doors and passages bound the ceiling.
        atCeiling = room.openings.filter {
            !listed.contains($0.id) && $0.sillHeight + $0.height >= room.ceilingHeight - 1e-6
                && (room.ceilingPeakHeight == nil || $0.kind != .window)
        }.map { opening in
            Row(
                id: "top-\(opening.id)", title: opening.id,
                detail: "Reaches the ceiling, at \(Length.feetAndInches(opening.sillHeight + opening.height)); lower "
                    + "its height before lowering the ceiling below it",
                editor: .measurement(openingID: opening.id), subject: opening.id, isOpen: false, group: .atCeiling,
                proposal: nil)
        }
    }

    /// Every row, open first.
    public var rows: [Row] { open + answered + atCeiling }

    /// A problem's row: an opening above the ceiling offers its sill and height and the room's highest point; one
    /// that cannot be fixed here (a value the file got wrong, overlapping openings) says to import again.
    static func problemRow(_ issue: ValidationIssue, number: Int, in room: Room) -> Row {
        let id = "problem-\(number)"
        let title = "Problem \(number)"
        if let opening = opening(named: issue, in: room), issue.path.hasSuffix("/height") {
            let top = opening.sillHeight + opening.height
            // A window may rise into a vault; a door or passage stops at the walls (decision 369).
            guard opening.kind == .window else {
                return Row(
                    id: id, title: title,
                    detail: "\(opening.id) rises to \(Length.feetAndInches(top)), above the "
                        + "\(Length.feetAndInches(room.ceilingHeight)) ceiling: correct the opening, or the ceiling",
                    editor: .measurement(openingID: opening.id), subject: opening.id, isOpen: true, group: .problem,
                    proposal: nil, alternative: .ceilingHeight)
            }
            let limit = room.ceilingPeakHeight == nil ? "ceiling" : "highest point"
            return Row(
                id: id, title: title,
                detail: "\(opening.id) rises to \(Length.feetAndInches(top)), above the "
                    + "\(Length.feetAndInches(room.openingLimit)) \(limit): set the room's highest point, or correct "
                    + "the opening",
                editor: .measurement(openingID: opening.id), subject: opening.id, isOpen: true, group: .problem,
                proposal: nil, alternative: .ceilingPeak)
        }
        if issue.path == "/ceilingPeakHeight" {
            return Row(
                id: id, title: title, detail: issue.problem, editor: .ceilingPeak, subject: nil, isOpen: true,
                group: .problem, proposal: nil)
        }
        if issue.path == "/ceilingHeight" || issue.path.hasPrefix("/walls") {
            return Row(
                id: id, title: title, detail: issue.problem, editor: .ceilingHeight, subject: nil, isOpen: true,
                group: .problem, proposal: nil)
        }
        let opening = opening(named: issue, in: room)
        return Row(
            id: id, title: title,
            detail: (opening.map { "\($0.id) " } ?? "") + issue.problem
                + ". Correct it in MagicPlan and import the plan again",
            editor: .reimport, subject: opening?.id, isOpen: true, group: .problem, proposal: nil)
    }

    public func row(_ id: String) -> Row? {
        rows.first { $0.id == id }
    }

    // MARK: Rows

    private static func row(for gap: RoomAnnotationGap, in room: Room, proposals: MagicPlanProposals) -> Row {
        switch gap {
        case .roomTypeUnspecified:
            let proposal = proposals.roomType
            return Row(
                id: "roomType", title: "Room type",
                detail: proposal.map { "Proposed by MagicPlan: \(RoomTypeText.name($0).lowercased())" }
                    ?? gap.description,
                editor: .roomType, subject: nil, isOpen: true, group: .gap, proposal: proposal.map { .roomType($0) })
        case .noDoorOrPassage:
            return Row(
                id: "wayIn", title: "A way in", detail: gap.description, editor: .addWayIn, subject: nil, isOpen: true,
                group: .gap, proposal: nil)
        case .mainEntryUnchosen(let candidates):
            return Row(
                id: "mainEntry", title: "Main entry", detail: gap.description,
                editor: .mainEntry(candidates: candidates), subject: nil, isOpen: true, group: .gap, proposal: nil)
        case .inferredWall(let wallID):
            return Row(
                id: wallID, title: wallID, detail: gap.description, editor: .confirmWall(wallID), subject: wallID,
                isOpen: true, group: .gap, proposal: nil)
        case .inferredOpening(let openingID):
            return Row(
                id: "confirm-\(openingID)", title: openingID, detail: gap.description,
                editor: .confirmOpening(openingID), subject: openingID, isOpen: true, group: .gap, proposal: nil)
        case .doorWithoutSwing(let openingID):
            let proposal = proposals.swings[openingID]
            return Row(
                id: openingID, title: openingID,
                detail: closetDetail(of: openingID, in: room)
                    ?? proposal.map { "Proposed by MagicPlan: " + lowercasedFirst(DoorText.describe($0)) }
                    ?? gap.description,
                editor: .door(openingID: openingID), subject: openingID, isOpen: true, group: .gap,
                proposal: proposal.map { .swing($0) })
        case .inferredFixedFeature(let featureID):
            return Row(
                id: featureID, title: featureID, detail: gap.description, editor: .confirmFixedFeature(featureID),
                subject: featureID, isOpen: true, group: .gap, proposal: nil)
        }
    }

    private static func measureRows(room: Room, unconfirmed: [UnconfirmedValue]) -> [Row] {
        var rows: [Row] = []
        if unconfirmed.contains(.ceiling) {
            rows.append(
                Row(
                    id: "measure-ceiling", title: "Ceiling height",
                    detail: "Ceiling \(Length.feetAndInches(room.ceilingHeight)) is not the room's own in MagicPlan; "
                        + "measure it",
                    editor: .ceilingHeight, subject: nil, isOpen: true, group: .toMeasure, proposal: nil))
        }
        for opening in room.openings {
            let sill = unconfirmed.contains(.sill(openingID: opening.id))
            let height = unconfirmed.contains(.height(openingID: opening.id))
            guard sill || height else { continue }
            var parts: [String] = []
            if sill { parts.append("sill \(Length.feetAndInches(opening.sillHeight))") }
            if height { parts.append("height \(Length.feetAndInches(opening.height))") }
            let detail =
                "\(opening.id): \(parts.joined(separator: " and ")) "
                + (parts.count == 1 ? "is MagicPlan's default; measure it" : "are MagicPlan's defaults; measure them")
            rows.append(
                Row(
                    id: "measure-\(opening.id)", title: opening.id, detail: detail,
                    editor: .measurement(openingID: opening.id), subject: opening.id, isOpen: true, group: .toMeasure,
                    proposal: nil))
        }
        for closet in room.closets ?? [] where unconfirmed.contains(.closetCeiling(closetID: closet.id)) {
            rows.append(
                Row(
                    id: "measure-\(closet.id)-ceiling", title: ClosetText.title(closet),
                    detail: ClosetText.ceilingToMeasure(closet), editor: .closetCeiling(closetID: closet.id),
                    subject: closet.id, isOpen: true, group: .toMeasure, proposal: nil))
        }
        return rows
    }

    private static func answeredRows(room: Room) -> [Row] {
        var rows = [
            Row(
                id: "ceilingHeight", title: "Ceiling height", detail: Length.feetAndInches(room.ceilingHeight),
                editor: .ceilingHeight, subject: nil, isOpen: false, group: .answered, proposal: nil),
            Row(
                id: "ceilingPeak", title: "Highest point",
                detail: room.ceilingPeakHeight.map { "\(Length.feetAndInches($0)), under a vault or slope" }
                    ?? "None: a flat ceiling",
                editor: .ceilingPeak, subject: nil, isOpen: false, group: .answered, proposal: nil),
        ]
        if room.roomType != .unspecified {
            rows.append(
                Row(
                    id: "roomType", title: "Room type", detail: RoomTypeText.name(room.roomType), editor: .roomType,
                    subject: nil, isOpen: false, group: .answered, proposal: nil))
        }
        let entries = room.waysIn().map(\.id)
        if let main = room.mainEntryID {
            rows.append(
                Row(
                    id: "mainEntry", title: "Main entry", detail: main, editor: .mainEntry(candidates: entries),
                    subject: main, isOpen: false, group: .answered, proposal: nil))
        }
        for opening in room.openings {
            // A passage is listed with the doors, so its kind can be changed (decision 862); it is no gap.
            if (opening.isDoor && opening.swing != nil) || opening.kind == .passage {
                rows.append(
                    Row(
                        id: opening.id, title: opening.id,
                        detail: closetDetail(of: opening.id, in: room) ?? DoorText.describe(opening),
                        editor: .door(openingID: opening.id), subject: opening.id, isOpen: false, group: .answered,
                        proposal: nil))
            }
            if !opening.isDoor, opening.origin == .annotated {
                rows.append(
                    Row(
                        id: "confirm-\(opening.id)", title: opening.id,
                        detail: "\(Length.feetAndInches(opening.width)) wide, sill "
                            + "\(Length.feetAndInches(opening.sillHeight)), "
                            + "\(Length.feetAndInches(opening.height)) tall",
                        editor: .measurement(openingID: opening.id), subject: opening.id, isOpen: false,
                        group: .answered, proposal: nil))
            }
        }
        for wall in room.walls where wall.origin == .annotated {
            rows.append(
                Row(
                    id: wall.id, title: wall.id, detail: "Confirmed", editor: .confirmWall(wall.id), subject: wall.id,
                    isOpen: false, group: .answered, proposal: nil))
        }
        for feature in room.allFixedFeatures where feature.origin == .annotated {
            rows.append(
                Row(
                    id: feature.id, title: feature.id, detail: "Confirmed", editor: .confirmFixedFeature(feature.id),
                    subject: feature.id, isOpen: false, group: .answered, proposal: nil))
        }
        for closet in room.closets ?? [] {
            rows.append(
                Row(
                    id: "closet-\(closet.id)", title: ClosetText.title(closet),
                    detail: ClosetText.detail(closet, in: room), editor: .closet(closetID: closet.id),
                    subject: closet.id, isOpen: false, group: .answered, proposal: nil))
        }
        return rows
    }

    /// What the row of an opening into a closet says; `nil` for any other opening.
    private static func closetDetail(of openingID: String, in room: Room) -> String? {
        guard let closet = room.closet(behind: openingID), let opening = room.opening(openingID) else { return nil }
        return ClosetText.doorDetail(closet, through: opening.kind)
    }

    /// The opening an issue's path names (`/openings/<n>…`), if any.
    static func opening(named issue: ValidationIssue, in room: Room) -> Opening? {
        let parts = issue.path.split(separator: "/")
        guard parts.count >= 2, parts[0] == "openings", let index = Int(parts[1]), room.openings.indices.contains(index)
        else { return nil }
        return room.openings[index]
    }

    private static func lowercasedFirst(_ text: String) -> String {
        text.prefix(1).lowercased() + text.dropFirst()
    }
}

/// Each wall's and opening's mark on the plan, and the ceiling's: where it came from and what is still open
/// (decision 362).
public struct AnnotationMarks: Sendable, Equatable {
    public enum Mark: Sendable, Equatable {
        case detected, inferred, open, proposed, unconfirmed, problem, annotated, unknown
    }

    /// By wall and opening ID, and `ceiling`.
    public private(set) var marks: [String: Mark] = [:]

    /// `problem` for an opening an issue names; `proposed` for a door without a swing that has a proposal; `open` for
    /// any other element with a gap (an inferred element, a door without a swing or proposal); `unconfirmed` for an
    /// opening or the ceiling with an unconfirmed value and no gap; else its origin (`inferred` never shows alone, since
    /// an inferred element always has a gap), `unknown` for none. The ceiling is `unconfirmed` or `detected`.
    public init(
        room: Room, issues: [ValidationIssue] = [], unconfirmed: [UnconfirmedValue] = [],
        proposals: MagicPlanProposals = .none
    ) {
        let problems = Set(issues.compactMap { AnnotationChecklist.opening(named: $0, in: room)?.id })
        for wall in room.walls {
            marks[wall.id] = wall.origin == .inferred ? .open : Self.mark(of: wall.origin)
        }
        for opening in room.openings {
            let id = opening.id
            if problems.contains(id) {
                marks[id] = .problem
            } else if opening.origin == .inferred {
                marks[id] = .open
            } else if opening.isDoor && opening.swing == nil {
                marks[id] = proposals.swings[id] != nil ? .proposed : .open
            } else if unconfirmed.contains(.sill(openingID: id)) || unconfirmed.contains(.height(openingID: id)) {
                marks[id] = .unconfirmed
            } else {
                marks[id] = Self.mark(of: opening.origin)
            }
        }
        marks["ceiling"] = unconfirmed.contains(.ceiling) ? .unconfirmed : .detected
    }

    public subscript(_ id: String) -> Mark {
        marks[id] ?? .unknown
    }

    private static func mark(of origin: ElementOrigin?) -> Mark {
        switch origin {
        case .detected: .detected
        case .inferred: .inferred
        case .annotated: .annotated
        case nil: .unknown
        }
    }
}
