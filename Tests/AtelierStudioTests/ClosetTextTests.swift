import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Every word about a closet that a person reads (decisions 1322 and 1323).
struct ClosetTextTests {
    private let closet = ClosetSamples.hallCloset()

    @Test func aClosetIsNamedMeasuredAndPlaced() throws {
        let room = try ClosetSamples.hallWithCloset()
        #expect(ClosetText.title(ClosetSamples.hallCloset(name: "Linen closet")) == "Linen closet")
        #expect(ClosetText.title(closet) == "closet-1")
        #expect(ClosetText.size(closet, in: room) == "9′ 10″ × 6′ 6½″")
        #expect(ClosetText.detail(closet, in: room) == "9′ 10″ × 6′ 6½″ · through door-6, door-7")
        #expect(ClosetText.itemPlace(closet) == "In closet-1")
        #expect(ClosetText.doorDetail(closet) == "Closet door, into closet-1")
        #expect(ClosetText.doorDetail(closet, through: .passage) == "Passage, into closet-1")
    }

    @Test func theSheetNamesADoorAndSaysARefusalInWords() throws {
        let bedroom = try fixtureCatalog.room("bedroom-closets").validated()
        #expect(
            ClosetText.doorChoice(try #require(bedroom.opening("closetDoor-1"))) == "closetDoor-1 · 5′ 0″ on wall-3")
        // Validation's words name a path and meters.
        let issue = ValidationIssue(path: "/closets/0/outline", problem: "is 1.93 m from the room")
        #expect(ClosetText.refusal(.invalid([issue])) == ClosetText.cannotBeSaved)
        #expect(ClosetText.refusal(.unknownElement("door-9")) == "The room has no 'door-9'.")
        #expect(
            ClosetText.layoutNoLongerFits("good")
                == "The layout “good” would no longer fit the room, so the closet was not saved.")
    }

    @Test func aProposalSaysWhatItIs() {
        let proposal = ClosetProposal(
            foundIndex: 3, closet: closet, recognized: true, ceilingUnconfirmed: false, gap: 0.12)
        #expect(
            ClosetText.foundRow(proposal, in: ClosetSamples.hall())
                == "Closet · 9′ 10″ × 6′ 6½″ · through door-6, door-7")
        #expect(ClosetText.closetOf("Made-up Hall") == "Closet of Made-up Hall")
        #expect(
            ClosetText.alreadyAttached("closet-1", "Made-up Hall") == "Already attached to Made-up Hall as closet-1.")
    }

    @Test func theSummaryIsInWholeSquareFeet() {
        var reachIn = closet
        reachIn.outline = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 0.6), Vec2(x: 1.92, z: 0.6), Vec2(x: 1.92, z: 0)]
        #expect(ClosetText.summary([closet, reachIn]) == "2 · 77 sq ft")
    }

    @Test func theFixtureBedroomsClosetsAreSummarized() throws {
        let closets = try #require(try fixtureCatalog.room("bedroom-closets").closets)
        #expect(ClosetText.summary(closets) == "2 · 43 sq ft")
        #expect(ClosetText.itemPlace(closets[1]) == "In Walk-in")
        #expect([0, 1, 2].map(ClosetText.itemCount) == ["No items", "1 item", "2 items"])
        #expect(ClosetText.removeQuestion(closets[0]) == "Remove closet-1 from the room?")
    }

    @Test func aClosetHoldingItemsSaysSo() {
        #expect(
            ClosetText.holdsItems(closet, 2)
                == "closet-1 holds 2 items. Move them into the room before removing it.")
        #expect(
            ClosetText.holdsItems(closet, 1) == "closet-1 holds 1 item. Move it into the room before removing it.")
    }

    @Test func theNotesReadAsWritten() {
        #expect(
            ClosetText.noWayInWarning
                == "With these closets attached the room has no door or passage left. Add the way in after adding the "
                + "room.")
        #expect(ClosetText.separateRoomNote == "It will be a separate room, not part of another room's plan.")
        #expect(
            ClosetText.unconnectedNote
                == "No door to another room was found. Add it as a room.")
        #expect(
            ClosetText.removeNote
                == "Its doors stay in the room. You can't undo this here. You can add the closet again, or attach it again "
                + "if it came from an imported room.")
    }

    @Test func improveSaysAClosetComesFirst() {
        var named = closet
        named.name = "Walk-in"
        #expect(
            ClosetText.improveNeeds([closet])
                == "closet-1 fails a hard rule, and Improve leaves a closet's items where they stand, so fix it first.")
        #expect(
            ClosetText.improveNeeds([closet, named])
                == "closet-1 and Walk-in fail a hard rule, and Improve leaves a closet's items where they stand, so fix "
                + "them first.")
    }

    @Test func aClosetAnUpdateLeavesBehindIsNamed() {
        #expect(
            ClosetText.droppedInUpdate(closet, reason: "door-6 is no longer in the room", items: 0)
                == "closet-1 was not carried: door-6 is no longer in the room.")
        #expect(
            ClosetText.droppedInUpdate(closet, reason: "it no longer fits behind its wall", items: 1)
                == "closet-1 was not carried: it no longer fits behind its wall. 1 item stood in it.")
        #expect(
            ClosetText.droppedInUpdate(closet, reason: "it no longer fits behind its wall", items: 2)
                .hasSuffix(" 2 items stood in it."))
    }

    /// The closet sheet's words that `ClosetFormTests` does not reach (decision 1439).
    @Test func theSheetsWordsReadAsWritten() {
        #expect(ClosetText.sheetTitle(changing: nil) == "Add a Closet")
        #expect(ClosetText.sheetTitle(changing: closet) == "Change closet-1")
        #expect(ClosetText.leftNote == "Seen from inside the room, facing the closet.")
        #expect(
            ClosetText.addHelp
                == "Draw a closet behind one of the room's walls. This can't be undone, but the closet can be removed.")
        #expect(
            ClosetText.notARectangle
                == "This closet isn't a rectangle square to its wall, so its shape can't be changed here. You can rename "
                + "it and set its ceiling.")
        #expect(
            ClosetText.strands(variant: "good", count: 1)
                == "The layout “good” has 1 item in this closet that would no longer be inside it. Move it first.")
        #expect(
            ClosetText.strands(variant: "good", count: 2)
                == "The layout “good” has 2 items in this closet that would no longer be inside it. Move them first.")
        #expect(
            ClosetText.changedElsewhere
                == "The room changed while you were editing, so the closet was not saved.")
    }
}
