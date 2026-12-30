import Testing

@testable import AtelierStudio

/// The names of layouts added by hand (decision 1863).
struct LayoutNamingTests {
    @Test func aCopyIsNamedForItsOriginal() {
        #expect(LayoutNaming.suggestion(copying: "good", taken: ["good"]) == "good copy")
        #expect(LayoutNaming.suggestion(copying: "good", taken: ["good", "Good Copy"]) == "good copy 2")
        #expect(LayoutNaming.suggestion(copying: "good copy 2", taken: ["good copy", "good copy 2"]) == "good copy 3")
        #expect(LayoutNaming.suggestion(copying: nil, taken: ["new layout"]) == "new layout 2")
        let long = String(repeating: "a", count: 80)
        let name = LayoutNaming.suggestion(copying: long, taken: [long])
        #expect(LayoutNaming.problem(with: name, taken: [long]) == nil)
    }

    @Test func aTakenOrLongNameIsRefused() {
        #expect(LayoutNaming.problem(with: " Good ", taken: ["good"]) != nil)
        #expect(LayoutNaming.problem(with: String(repeating: "a", count: 81), taken: []) != nil)
        #expect(LayoutNaming.problem(with: "reading corner", taken: ["good"]) == nil)
    }

    /// Deleting a layout says where it goes and both ways to get it back (decision 2093, amending 2068).
    @Test func deletingSaysHowToGetTheLayoutBack() {
        #expect(LayoutDeletionText.note.hasPrefix("The layout moves to the Trash."))
        #expect(LayoutDeletionText.note.contains("Undo"))
        #expect(LayoutDeletionText.note.contains(LayoutDeletionText.restoreCommand))
    }
}
