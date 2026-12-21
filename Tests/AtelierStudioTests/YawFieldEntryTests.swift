import Testing

@testable import AtelierStudio

/// The inspector's yaw field: which item a typed yaw goes to, whatever order SwiftUI reports focus and selection in
/// (decision 1398).
struct YawFieldEntryTests {
    @Test func aTypedYawGoesToTheItemItWasTypedFor() {
        var entry = YawFieldEntry()
        entry.fill("270")
        entry.edited("27", item: "armchair-1")
        entry.edited("275", item: "armchair-1")
        // The selection moved before the focus change was reported: the yaw still goes to the armchair.
        #expect(entry.take("275") == YawFieldEntry.Submission(itemID: "armchair-1", text: "275"))
        #expect(entry.take("275") == nil)
    }

    @Test func fillingIsNotTyping() {
        var entry = YawFieldEntry()
        entry.fill("22.5")
        entry.edited("22.5", item: "sofa-1")
        #expect(entry.take("22.5") == nil)
    }

    /// Retyping the text shown still counts: it passed through other text on the way.
    @Test func retypingTheShownTextSubmits() {
        var entry = YawFieldEntry()
        entry.fill("22.5")
        entry.edited("2", item: "sofa-1")
        entry.edited("22.5", item: "sofa-1")
        #expect(entry.take("22.5")?.itemID == "sofa-1")
    }

    /// Filling the field for another item drops nothing already taken, and a fill clears an untaken target.
    @Test func aFillClearsTheTarget() {
        var entry = YawFieldEntry()
        entry.fill("270")
        entry.edited("10", item: "armchair-1")
        entry.fill("180")
        #expect(entry.take("180") == nil)
    }

    /// The first item edited keeps the target, though later edits report another item.
    @Test func theFirstItemEditedKeepsTheTarget() {
        var entry = YawFieldEntry()
        entry.fill("270")
        entry.edited("10", item: "armchair-1")
        entry.edited("15", item: "sofa-1")
        #expect(entry.take("15")?.itemID == "armchair-1")
    }
}
