import AtelierCore
import Testing

@testable import AtelierStudio

/// The inspector's size fields: which item a typed size goes to, and what is sent (decision 1644).
struct SizeFieldEntryTests {
    /// 6 ft 6 in wide, in a size that is no whole number of inches deep.
    private let sofa = ItemSize(width: 1.9812, depth: 0.913, height: 0.8128)
    private let chair = ItemSize(width: 0.7112, depth: 0.7112, height: 0.8128)

    private func filled(_ size: ItemSize) -> SizeFieldEntry {
        var entry = SizeFieldEntry()
        entry.fill(size)
        return entry
    }

    @Test func theFieldsShowTheItemsSize() {
        let entry = filled(sofa)
        #expect(entry.text(.width) == Length.feetAndInches(sofa.width))
        #expect(entry.text(.depth) == Length.feetAndInches(sofa.depth))
        #expect(entry.text(.height) == Length.feetAndInches(sofa.height))
        #expect(!entry.isTyped(.width))
    }

    @Test func aTypedSizeGoesToTheItemItWasTypedForOnce() {
        var entry = filled(sofa)
        entry.edited(.width, "6′", item: "sofa-1")
        // The selection moved before the focus change was reported.
        entry.edited(.width, "6′ 2", item: "armchair-1")
        #expect(entry.take() == SizeFieldEntry.Submission(itemID: "sofa-1", width: "6′ 2"))
        #expect(entry.take() == nil)
    }

    /// A field left as shown keeps that dimension exactly, though it shows a rounded one, and so does one typed back.
    @Test func onlyWhatChangedIsSent() {
        var entry = filled(sofa)
        entry.edited(.height, "3′", item: "sofa-1")
        entry.edited(.depth, "3", item: "sofa-1")
        entry.edited(.depth, Length.feetAndInches(sofa.depth), item: "sofa-1")
        #expect(entry.take() == SizeFieldEntry.Submission(itemID: "sofa-1", height: "3′"))
        #expect(!entry.isTyped(.depth))
    }

    @Test func leavingOneFieldSendsThatFieldAlone() {
        var entry = filled(sofa)
        entry.edited(.width, "6′", item: "sofa-1")
        entry.edited(.depth, "3′", item: "sofa-1")
        #expect(entry.take([.width]) == SizeFieldEntry.Submission(itemID: "sofa-1", width: "6′"))
        // The width lands and the size is filled again while the depth is still typed.
        entry.fill(ItemSize(width: 1.8288, depth: sofa.depth, height: sofa.height))
        #expect(entry.text(.width) == Length.feetAndInches(1.8288))
        #expect(entry.text(.depth) == "3′")
        #expect(entry.take([.depth]) == SizeFieldEntry.Submission(itemID: "sofa-1", depth: "3′"))
    }

    /// Text that is not a length is sent, refused by the model, and gone once the fields are filled again.
    @Test func anUnreadableSizeGoesBack() {
        var entry = filled(sofa)
        entry.edited(.width, "wide", item: "sofa-1")
        #expect(entry.take([.width])?.width == "wide")
        entry.fill(sofa)
        #expect(entry.text(.width) == Length.feetAndInches(sofa.width))
    }

    /// The field may set its text once more as editing ends, after Return sent it.
    @Test func theSameTextSetAgainIsNotTyping() {
        var entry = filled(sofa)
        entry.edited(.width, "6′", item: "sofa-1")
        #expect(entry.take([.width])?.width == "6′")
        entry.edited(.width, "6′", item: "sofa-1")
        #expect(entry.take([.width]) == nil)
        entry.fill(chair)
        #expect(entry.text(.width) == Length.feetAndInches(chair.width))
    }

    @Test func anotherItemsSizeFillsTheFields() {
        var entry = filled(sofa)
        entry.edited(.width, "6′", item: "sofa-1")
        _ = entry.take()
        entry.fill(chair)
        #expect(entry.text(.width) == Length.feetAndInches(chair.width))
    }
}
