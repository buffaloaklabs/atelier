#if os(macOS)
    import AtelierStudio
    import DrawingRoomLink
    import Testing

    /// The tile area's note and the anchored viewer's send say the same thing in the same words. `AtelierStudio` may
    /// not import `DrawingRoomLink`, so `TileText.headsetShowsColor` is a copy of `SceneMessage.tiledFinishesNote`, and
    /// this target, which links both, keeps the copy equal (decisions 1186 and 1192).
    struct TiledFinishesNoteTests {
        @Test func theTileAreaSaysWhatTheSendSays() {
            #expect(TileText.headsetShowsColor == SceneMessage.tiledFinishesNote)
        }
    }
#endif
