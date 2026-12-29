import Testing

@testable import AtelierStudio

/// The words that lead an owner to a room's update, and back to the import (decisions 2060 and 2061).
struct ImportTextTests {
    @Test func thePanelSaysANewerPlanUpdatesRooms() {
        #expect(ImportText.panel.contains("choose the newer plan"))
        #expect(ImportText.addHelp.contains("update those already in the house"))
        #expect(ImportText.updatePanel("Den").contains("Den does not change until you review the update."))
        // Find Built-Ins reads the plan the room came from, and says where a newer one goes.
        #expect(ImportText.findBuiltInsHelp.contains(ImportText.updateItem))
        #expect(ImportText.noMatch("Den").contains("which room of this plan is Den"))
    }

    @Test func theRoomsLeftToUpdateAreCounted() {
        #expect(ImportText.moreToUpdate(0, source: "plan.xml") == nil)
        #expect(ImportText.moreToUpdate(1, source: "plan.xml") == "1 more room of plan.xml can be updated.")
        #expect(ImportText.moreToUpdate(3, source: "plan.xml") == "3 more rooms of plan.xml can be updated.")
    }

    @Test func furnitureWithNoKindSaysHowToAddIt() {
        #expect(ImportText.noMatchingKind.contains("New Piece…"))
    }
}
