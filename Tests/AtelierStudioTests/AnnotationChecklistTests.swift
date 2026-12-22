import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `AnnotationChecklist` and `AnnotationMarks`: a room's questions and the plan's marks (decision 362).
struct AnnotationChecklistTests {
    private let hinged = DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward)

    private func livingRect() throws -> Room {
        try fixtureCatalog.room("living-rect").validated()
    }

    /// `living-rect` with its type unspecified, `door-1` without a swing and a second door without one.
    private func gapped() throws -> Room {
        var room = try livingRect()
        room.roomType = .unspecified
        room.openings[0].swing = nil
        room.openings.append(
            Opening(id: "door-2", kind: .door, wallID: "wall-2", offset: 1, width: 0.8, sillHeight: 0, height: 2.03))
        return try room.validated()
    }

    @Test func aGappedRoomListsItsQuestionsInOrder() throws {
        let checklist = AnnotationChecklist(room: try gapped())
        #expect(checklist.open.map(\.id) == ["roomType", "mainEntry", "door-1", "door-2"])
        #expect(checklist.open[1].editor == .mainEntry(candidates: ["door-1", "door-2"]))
        #expect(checklist.open[2].editor == .door(openingID: "door-1"))
        #expect(checklist.answered.map(\.id) == ["ceilingHeight", "ceilingPeak"])
        #expect(checklist.gapCount == 4)
    }

    /// Every passage has a row with the door editor, so its kind can be changed, without becoming a gap (decision 862).
    @Test func everyPassageIsListedWithTheDoorEditor() throws {
        let room = try fixtureCatalog.room("living-narrow").validated()
        let checklist = AnnotationChecklist(room: room)
        #expect(checklist.gapCount == room.annotationGaps.count)
        #expect(!checklist.open.contains { $0.subject == "passage-1" })
        let row = try #require(checklist.answered.first { $0.id == "passage-1" })
        #expect(row.editor == .door(openingID: "passage-1") && row.detail == "Passage, no door" && !row.isOpen)
        #expect(checklist.answered.contains { $0.id == "door-1" && $0.editor == .door(openingID: "door-1") })

        // A door made a passage keeps its row, now a passage's, and its sill and height row as an annotated opening.
        var unchosen = room
        unchosen.mainEntryID = nil
        let answered = try unchosen.answering(.door(openingID: "door-1", kind: .passage, swing: nil))
        let after = AnnotationChecklist(room: answered)
        #expect(after.answered.first { $0.id == "door-1" }?.detail == "Passage, no door")
        #expect(after.answered.first { $0.id == "confirm-door-1" }?.editor == .measurement(openingID: "door-1"))
        #expect(after.gapCount == answered.annotationGaps.count)
    }

    /// A closet has a row, its doors say where they lead whether or not how they move is known, and its ceiling is to
    /// measure when MagicPlan did not have it (decision 1322).
    @Test func theChecklistListsClosets() throws {
        let room = try ClosetSamples.hallWithCloset()
        let checklist = AnnotationChecklist(room: room, unconfirmed: [.closetCeiling(closetID: "closet-1")])
        let row = try #require(checklist.answered.first { $0.id == "closet-closet-1" })
        #expect(row.title == "closet-1" && row.detail == "9′ 10″ × 6′ 6½″ · through door-6, door-7")
        #expect(row.editor == .closet(closetID: "closet-1") && !row.isOpen)
        #expect(checklist.open.first { $0.id == "door-6" }?.detail == "Closet door, into closet-1")
        let measure = try #require(checklist.open.first { $0.id == "measure-closet-1-ceiling" })
        #expect(measure.editor == .closetCeiling(closetID: "closet-1") && measure.group == .toMeasure)
        #expect(measure.detail == "Ceiling 8′ 0″ is not the closet's own in MagicPlan; measure it")
        #expect(checklist.gapCount == room.annotationGaps.count)
        let answered = try room.answering(
            .door(openingID: "door-7", kind: .closetDoor, swing: DoorSwing(style: .sliding)))
        #expect(
            AnnotationChecklist(room: answered).answered.first { $0.id == "door-7" }?.detail
                == "Closet door, into closet-1")
        #expect(!AnnotationChecklist(room: answered).open.contains { $0.id == "measure-closet-1-ceiling" })
    }

    /// A passage into a closet is listed as one, and is never offered as the main entry (decision 1313).
    @Test func aClosetPassageIsNoWayIn() throws {
        var hall = ClosetSamples.hall()
        hall.openings.append(
            Opening(
                id: "passage-1", kind: .passage, wallID: "wall-1", offset: 1, width: 1, sillHeight: 0, height: 2.03))
        let open = try hall.answering(.door(openingID: "door-6", kind: .passage, swing: nil))
        #expect(
            AnnotationChecklist(room: open).row("mainEntry")?.editor
                == .mainEntry(candidates: open.waysIn().map(\.id)))
        let room = try open.answering(.addCloset(ClosetSamples.hallCloset(), door: nil))
        let checklist = AnnotationChecklist(room: room)
        #expect(checklist.row("door-6")?.detail == "Passage, into closet-1")
        #expect(checklist.row("passage-1")?.detail == "Passage, no door")
        #expect(checklist.row("mainEntry")?.editor == .mainEntry(candidates: ["door-1", "passage-1"]))
        let chosen = AnnotationChecklist(room: try room.answering(.mainEntry(openingID: "door-1")))
        #expect(chosen.row("mainEntry")?.editor == .mainEntry(candidates: ["door-1", "passage-1"]))
    }

    @Test func answeredRowsStayListed() throws {
        let room = try gapped().answering(.door(openingID: "door-1", kind: .door, swing: hinged))
        let checklist = AnnotationChecklist(room: room)
        #expect(!checklist.open.contains { $0.id == "door-1" })
        let row = try #require(checklist.answered.first { $0.id == "door-1" })
        #expect(row.detail == "Hinged, hinge on the right, opens into the room")
        #expect(!row.isOpen && row.group == .answered)
    }

    @Test func theCeilingIsAlwaysListed() throws {
        for room in [try livingRect(), try gapped()] {
            let checklist = AnnotationChecklist(room: room)
            #expect(checklist.answered.first?.id == "ceilingHeight")
            #expect(checklist.answered.first?.detail == "8′ 0″")
            #expect(checklist.answered.first?.isOpen == false)
        }
    }

    @Test func aRoomWithoutAWayInAsksForOne() throws {
        var room = try livingRect()
        room.openings.removeAll { $0.kind == .door }
        let checklist = AnnotationChecklist(room: try room.validated())
        #expect(checklist.open.first { $0.id == "wayIn" }?.editor == .addWayIn)
    }

    @Test func proposalsPrefillOpenRows() throws {
        let proposals = MagicPlanProposals(roomType: .livingRoom, swings: ["door-1": hinged])
        let room = try gapped()
        let checklist = AnnotationChecklist(room: room, proposals: proposals)
        let door = try #require(checklist.row("door-1"))
        #expect(door.isOpen && door.proposal == .swing(hinged))
        #expect(door.detail == "Proposed by MagicPlan: hinged, hinge on the right, opens into the room")
        #expect(checklist.row("roomType")?.proposal == .roomType(.livingRoom))
        #expect(checklist.row("door-2")?.proposal == nil)
        let answered = AnnotationChecklist(
            room: try room.answering(.door(openingID: "door-1", kind: .door, swing: hinged)), proposals: proposals)
        #expect(answered.row("door-1")?.isOpen == false)
        #expect(answered.row("door-1")?.proposal == nil)
    }

    @Test func unconfirmedValuesAreToMeasure() throws {
        let room = try livingRect()
        let unconfirmed: [UnconfirmedValue] = [.sill(openingID: "window-1"), .ceiling]
        let checklist = AnnotationChecklist(room: room, unconfirmed: unconfirmed)
        let measure = checklist.open.filter { $0.group == .toMeasure }
        #expect(measure.map(\.id) == ["measure-ceiling", "measure-window-1"])
        #expect(measure[1].detail == "window-1: sill 2′ 6″ is MagicPlan's default; measure it")
        #expect(measure[1].editor == .measurement(openingID: "window-1"))
        #expect(checklist.gapCount == room.annotationGaps.count)
        let marks = AnnotationMarks(room: room, unconfirmed: unconfirmed)
        #expect(marks["window-1"] == .unconfirmed)
        #expect(marks["ceiling"] == .unconfirmed)
        #expect(marks["window-2"] == .unknown)
    }

    @Test func problemsComeFirst() throws {
        var room = try livingRect()
        room.openings[1].height = 2.0
        let (normalized, issues) = room.normalized()
        let checklist = AnnotationChecklist(room: normalized, issues: issues)
        let first = try #require(checklist.open.first)
        #expect(first.group == .problem)
        #expect(first.editor == .measurement(openingID: "window-1"))
        #expect(first.subject == "window-1")
        #expect(checklist.answered.first?.editor == .ceilingHeight)
        #expect(AnnotationMarks(room: normalized, issues: issues)["window-1"] == .problem)
    }

    @Test func marksFollowOrigins() throws {
        var room = try gapped()
        room.walls[0].origin = .detected
        room.walls[1].origin = .inferred
        room.openings[1].origin = .inferred
        room.openings[2].origin = .detected
        let marks = AnnotationMarks(room: room, proposals: MagicPlanProposals(swings: ["door-2": hinged]))
        #expect(marks["wall-1"] == .detected)
        #expect(marks["wall-2"] == .open)
        #expect(marks["wall-3"] == .unknown)
        #expect(marks["door-1"] == .open)
        #expect(marks["door-2"] == .proposed)
        #expect(marks["window-1"] == .open)
        let answered = try room.answering(.door(openingID: "door-1", kind: .door, swing: hinged))
        #expect(AnnotationMarks(room: answered)["door-1"] == .annotated)
    }

    // MARK: The fix round (decisions 364 and 368)

    @Test func aProblemAboveTheCeilingOffersTheHighestPoint() throws {
        var room = try livingRect()
        room.openings[1].height = 2.0
        let (normalized, issues) = room.normalized()
        let row = try #require(AnnotationChecklist(room: normalized, issues: issues).open.first)
        #expect(row.editor == .measurement(openingID: "window-1") && row.alternative == .ceilingPeak)
        #expect(row.detail.contains("set the room's highest point"))
        let fixed = try normalized.applying(.ceilingPeak(2.8))
        #expect(fixed.normalized().issues.isEmpty)
        #expect(AnnotationChecklist(room: try fixed.validated()).row("ceilingPeak")?.detail.hasPrefix("9′ 2") == true)
    }

    @Test func aProblemNothingHereFixesSaysToImportAgain() throws {
        let room = try livingRect()
        let issue = ValidationIssue(path: "/import", problem: "A doorhinged has no width, so it was left out.")
        let row = try #require(AnnotationChecklist(room: room, issues: [issue]).open.first)
        #expect(row.editor == .reimport && row.detail.contains("import the plan again"))
        let overlap = ValidationIssue(path: "/openings/1", problem: "overlaps opening 'window-2' on wall 'wall-1'")
        #expect(AnnotationChecklist(room: room, issues: [overlap]).open.first?.editor == .reimport)
    }

    @Test func anOpeningAtTheCeilingGetsARow() throws {
        let room = try livingRect().answering(.ceilingHeight(2.13))
        let checklist = AnnotationChecklist(room: room)
        #expect(Set(checklist.atCeiling.map(\.id)) == ["top-window-1", "top-window-2"])
        #expect(checklist.atCeiling.allSatisfy { !$0.isOpen && $0.group == .atCeiling })
        #expect(checklist.atCeiling.first?.editor == .measurement(openingID: "window-1"))
        #expect(checklist.gapCount == room.annotationGaps.count)
        // Lowering the window lets the ceiling come down.
        let lower = try room.answering(.measurement(openingID: "window-1", sillHeight: nil, height: 1.2))
            .answering(.measurement(openingID: "window-2", sillHeight: nil, height: 1.2))
        #expect(try lower.answering(.ceilingHeight(2.05)).ceilingHeight == 2.05)  // door-1 tops out at 2.03
    }
}
