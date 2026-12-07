#if os(macOS)
    import AtelierDesigner
    import Testing

    @testable import AtelierStudioUI

    /// The Critique sheet's stepper stops at the loop's own limit: `AtelierStudioUI` cannot import `AtelierDesigner`, so
    /// it keeps a copy, and this target, which links both, holds the copy to the loop's.
    struct CritiqueRoundLimitTests {
        @Test func theSheetsLimitIsTheLoops() {
            #expect(CritiqueLoopLimit.rounds == CritiqueLoop.roundLimit)
        }
    }
#endif
