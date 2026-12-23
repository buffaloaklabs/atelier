import AtelierCore
import Testing

@testable import AtelierStudio

/// The finish sheet's form over a built-in's scopes (decision 1377), over `dining-cabinets`: four base cabinets in
/// Made-up Navy, the rest of their run in nothing.
struct BuiltInFinishDraftTests {
    private let room: Room
    private let navy: SurfaceFinish
    private let sage = SurfaceFinish(
        kind: .paint, color: LabColor(l: 70, a: -8, b: 10), name: "Made-up Sage", source: .lab)

    init() throws {
        room = try fixtureCatalog.room("dining-cabinets")
        navy = try #require(room.fixedFeature("baseCabinet-1")?.bodyFinish)
    }

    private func draft(_ reach: FeatureFinishScope.Reach? = .kindInRun, in room: Room? = nil) -> BuiltInFinishDraft {
        BuiltInFinishDraft(featureID: "baseCabinet-1", reach: reach, in: room ?? self.room)
    }

    /// The navy the base cabinets have was entered by nobody here, so a wider, mixed scope does not take it.
    @Test func aLoadedFinishIsNotCarriedIntoAMixedScope() throws {
        var draft = draft()
        #expect(draft.form == FinishForm(navy) && !draft.isEdited)
        draft.select(.run, in: room)
        #expect(draft.scope(in: room)?.featureIDs.count == 8)
        #expect(draft.form == nil && draft.shown(in: room) == .mixed && draft.save(in: room) == nil)
        draft.select(.feature, in: room)
        #expect(draft.form == FinishForm(navy))
        draft.select(.run, in: room)
        #expect(draft.form == nil && draft.shown(in: room) == .mixed && draft.save(in: room) == nil)
    }

    @Test func aClearIsForItsScopeAlone() throws {
        var draft = draft()
        draft.clear()
        #expect(draft.form == nil && draft.shown(in: room) == .notSet)
        let cleared = try #require(draft.save(in: room))
        #expect(cleared.finish == nil && cleared.scope.reach == .kindInRun)
        // The scope already chosen, chosen again, changes nothing.
        draft.select(.kindInRun, in: room)
        #expect(draft.isCleared && draft.save(in: room) == cleared)
        draft.select(.run, in: room)
        #expect(!draft.isCleared && draft.shown(in: room) == .mixed && draft.save(in: room) == nil)
        draft.select(.kindInRun, in: room)
        #expect(!draft.isCleared && draft.form == FinishForm(navy))
    }

    @Test func clearAllSavesOverAMixedScope() throws {
        var draft = draft(.run)
        #expect(draft.save(in: room) == nil)
        draft.clear()
        let save = try #require(draft.save(in: room))
        #expect(save.finish == nil && save.scope.reach == .run && save.scope.featureIDs.count == 8)
    }

    @Test func settingAFinishAfterClearTakesTheClearBack() throws {
        var draft = draft()
        draft.clear()
        draft.setFinish()
        #expect(!draft.isCleared && draft.form == FinishForm(nil))
        draft.form = FinishForm(sage)
        #expect(draft.save(in: room)?.finish == sage)
    }

    /// The base cabinets' color typed once can be given to the whole run.
    @Test func anEditedFormIsKeptOverAScopeChange() throws {
        var draft = draft()
        draft.form?.name = "Made-up Dusk"
        let edited = draft.form
        draft.select(.run, in: room)
        #expect(draft.form == edited)
        let save = try #require(draft.save(in: room))
        #expect(save.finish?.name == "Made-up Dusk" && save.finish?.color == navy.color)
        #expect(save.scope == BuiltInFinishes.scopes(for: "baseCabinet-1", in: room).first { $0.reach == .run })
    }

    @Test func aMistakeInTheFormTurnsSaveOff() {
        var draft = draft()
        draft.form?.lrv = "dark"
        #expect(draft.save(in: room) == nil)
        #expect(draft.finish() == .failure(.notANumber(field: "LRV")))
    }

    /// A cabinet that lost its run cannot be saved as the run: neither the narrowest scope nor another is taken instead.
    @Test func aChosenReachThatIsGoneIsNotReplaced() {
        #expect(draft(nil).scope(in: room)?.reach == .feature)
        var alone = room
        alone.fixedFeatures.removeAll { $0.id != "baseCabinet-1" && $0.id != "island-1" }
        let draft = draft(.kindInRun)
        #expect(draft.scope(in: alone) == nil && draft.save(in: alone) == nil && draft.shown(in: alone) == nil)
        alone.fixedFeatures.removeAll { $0.id == "baseCabinet-1" }
        #expect(self.draft(nil).scope(in: alone) == nil)
    }

    /// A built-in's form takes no image. One already there stays until the finish is edited, and stays on its own scope.
    @Test func anImageGoesOnceTheFinishIsEdited() throws {
        let (room, tiled) = tiledRoom()
        var draft = draft(in: room)
        #expect(draft.save(in: room)?.finish == tiled)
        draft.form?.name = "Made-up Dusk"
        #expect(draft.save(in: room)?.finish?.image == nil)
        draft.select(.run, in: room)
        let save = try #require(draft.save(in: room))
        #expect(save.finish?.image == nil && save.finish?.name == "Made-up Dusk")
    }

    /// The room with a tiled image on its base cabinets' finish.
    private func tiledRoom() -> (Room, SurfaceFinish) {
        var tiled = navy
        tiled.image = SurfaceImage(
            digest: String(repeating: "c3", count: 32), fileExtension: .png,
            tile: SurfaceTile(
                width: 0.3, height: 0.3, match: .straight, repeatWidth: 0.3, repeatHeight: 0.3, widthSource: .owner,
                heightSource: .owner,
                original: SurfaceTile.Original(
                    digest: String(repeating: "a1", count: 32), fileExtension: .png, pixelWidth: 600,
                    pixelHeight: 600),
                crop: SurfaceTile.PixelRect(x: 0, y: 0, width: 600, height: 600)))
        var room = room
        for index in room.fixedFeatures.indices where room.fixedFeatures[index].kind == .baseCabinet {
            room.fixedFeatures[index].bodyFinish = tiled
        }
        return (room, tiled)
    }

    /// A form carried to a wider scope is the owner's for it, though it is edited back to the finish it was loaded with,
    /// and its image stayed behind (decision 1377).
    @Test func aCarriedFormEditedBackIsStillTheOwners() throws {
        let (room, tiled) = tiledRoom()
        var draft = draft(in: room)
        draft.form?.name = "Made-up Dusk"
        draft.select(.run, in: room)
        #expect(draft.form?.image == nil)
        draft.form?.name = "Made-up Navy"
        #expect(draft.isEdited)
        let save = try #require(draft.save(in: room))
        var plain = tiled
        plain.image = nil
        #expect(save.finish == plain && save.scope.reach == .run)
        // Another scope takes it too, where a loaded finish would have been replaced.
        draft.select(.feature, in: room)
        #expect(draft.isEdited && draft.save(in: room)?.finish == plain)
        // Clear and Set a Finish start over.
        draft.clear()
        draft.setFinish()
        #expect(!draft.isEdited)
    }

    /// The same without an image: edited back, the navy is still what the owner chose for the run.
    @Test func aCarriedNavyEditedBackIsKeptForTheNextScope() throws {
        var draft = draft()
        draft.form?.name = "Made-up Dusk"
        draft.select(.run, in: room)
        draft.form = FinishForm(navy)
        #expect(draft.isEdited)
        draft.select(.feature, in: room)
        #expect(draft.form == FinishForm(navy) && draft.save(in: room)?.finish == navy)
    }

    /// What was started for a form is for that form alone (decision 1377).
    @Test func aTicketEndsWithItsScopeItsClearAndItsDraft() {
        var draft = draft()
        let first = draft.ticket
        draft.form?.name = "Made-up Dusk"
        draft.select(.kindInRun, in: room)
        #expect(draft.ticket == first)
        draft.select(.run, in: room)
        let second = draft.ticket
        #expect(second != first)
        // Back on the first scope the form may be another one, so the first ticket stays ended.
        draft.select(.kindInRun, in: room)
        #expect(draft.ticket != first && draft.ticket != second)
        let third = draft.ticket
        draft.clear()
        #expect(draft.ticket != third)
        draft.setFinish()
        #expect(draft.ticket != third)
        #expect(self.draft().ticket != self.draft().ticket)
    }

    // MARK: A designer's mark (decision 1271)

    private let suggested = SurfaceFinish(
        kind: .paint, color: LabColor(l: 55, a: -20, b: 15), name: "Made-up Moss", source: .designer)

    /// A room records what is there, so a built-in's finish is never the designer's: not as loaded, given, edited or
    /// carried to another scope.
    @Test func aBuiltInsFinishIsNeverTheDesigners() throws {
        // No valid room holds one; a draft over a room that does still claims nothing.
        var marked = room
        for index in marked.fixedFeatures.indices where marked.fixedFeatures[index].kind == .baseCabinet {
            marked.fixedFeatures[index].bodyFinish = suggested
        }
        var draft = draft(in: marked)
        func check(_ step: String) throws {
            #expect(draft.form?.isDesigners == false, "\(step)")
            #expect(try draft.finish().get()?.source == .lab, "\(step)")
            #expect(try draft.finish().get()?.color == suggested.color, "\(step)")
        }
        try check("loaded")
        #expect(!draft.isEdited)
        draft.form?.name = "Made-up Dusk"
        try check("edited")
        draft.select(.run, in: marked)
        try check("carried")
        draft.form = FinishForm(suggested)
        try check("given")
        draft.select(.feature, in: marked)
        try check("carried again")
        draft.clear()
        draft.setFinish()
        #expect(draft.form?.isDesigners == false)
        // The walls' and the floor's forms keep the mark.
        #expect(FinishForm(suggested).isDesigners)
    }

    /// Nor when a page, a Nix reading, a photo's sample or an image fills the form with the very color suggested.
    @Test func whatFillsABuiltInsFormIsNotTheDesigners() throws {
        let color = try #require(suggested.color)
        var draft = draft()
        draft.form = FinishForm(suggested)
        let start = try #require(draft.form)
        var sampled = start
        sampled.entry = .photo
        sampled.sampled = color
        var pictured = start
        pictured.image = tiledRoom().1.image
        let fills = [
            ("page", start.importing(PaintColor(name: "Made-up Moss", lab: color)).form),
            ("page's hex", start.importing(PaintColor(name: "Made-up Moss", hex: "#6F8A6A")).form),
            ("Nix", start.importing(NixReading(lab: color, illuminant: .d65)).form),
            ("sample", sampled), ("image", pictured),
        ]
        for (name, form) in fills {
            draft.form = form
            #expect(draft.form?.isDesigners == false, "\(name)")
            let finish = try #require(try draft.finish().get())
            #expect(finish.source != .designer && finish.image == nil, "\(name)")
        }
    }
}
