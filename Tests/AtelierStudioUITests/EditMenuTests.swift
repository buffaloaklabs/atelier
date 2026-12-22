#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// The Edit menu's state with a sheet up, the studio's window not key, or text being typed in: Delete never reaches
    /// the plan behind a sheet, and Undo stays on for the text (decision 670).
    @MainActor
    struct EditMenuTests {
        /// A sheet the window can present, and how a test puts it up.
        enum Sheet: String, CaseIterable, CustomTestStringConvertible {
            case pieceSheet, listingRowSheet, listingAddress, styleGallery, repair, designer, critique
            case critiqueResult, modelCalls, generationSettings, renameHouse, variantDeletion, quickLook

            var testDescription: String { rawValue }

            @MainActor func present(on model: StudioModel) async {
                switch self {
                case .pieceSheet: model.openNewPiece()
                case .listingRowSheet:
                    // A row's sheet, as opening a row from PIECES puts it up (decision 670).
                    let row = StudioModel.ListingRow(
                        url: URL(string: "https://shop.example.com/p/made-up-lamp/")!, name: "Made-up Lamp",
                        phase: .reading, workFolder: FileManager.default.temporaryDirectory)
                    model.listingRows.append(row)
                    model.openListingRowID = row.id
                    #expect(model.listingSheet != nil)
                case .listingAddress: model.listingAddress = StudioModel.ListingAddressState()
                case .styleGallery: model.showsStyleGallery = true
                case .repair: await model.proposeRepair()
                case .designer: model.openDesigner()
                case .critique:
                    model.referenceVariant = "no-lamps"
                    model.openCritique()
                case .critiqueResult: model.showsCritiqueResult = true
                case .modelCalls: model.showsModelCalls = true
                case .generationSettings: model.showsGenerationSettings = true
                case .renameHouse: model.openRenameHouse()
                case .variantDeletion: model.pendingVariantDeletion = "no-lamps"
                case .quickLook: model.quickLookURL = URL(fileURLWithPath: "/tmp/made-up.usdz")
                }
            }
        }

        private func model() async throws -> StudioModel {
            let playbook = try? Playbook.load(from: repoRoot.appending(path: "Playbook"))
            let model = StudioModel(
                house: try smallFixtureHouse(), playbook: playbook,
                designer: StandIn([:]), critic: StandInCriticUI(), calls: StandInLedger(remaining: 96))
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectedItemID = "armchair-1"
            return model
        }

        @Test(arguments: Sheet.allCases)
        func deleteNeverReachesThePlanBehindASheet(_ sheet: Sheet) async throws {
            let model = try await model()
            #expect(model.canRemoveSelection && model.menuDeleteIsOn && !model.isPresentingSheet)
            await sheet.present(on: model)
            #expect(model.isPresentingSheet)
            #expect(!model.canRemoveSelection)
            #expect(!model.menuDeleteIsOn)
            #expect(!model.editMenuReachesLayout)
            // Nothing to undo in the layout, but the sheet's text may have typing to undo.
            #expect(model.session?.canUndo == false)
            #expect(model.menuUndoIsOn && model.menuRedoIsOn)
        }

        /// A sheet or Settings key leaves the menu's Delete off and Undo on, while the inspector's own Remove (which
        /// reads `canRemoveSelection`) is unchanged.
        @Test func anotherKeyWindowTakesTheMenuFromTheLayout() async throws {
            let model = try await model()
            #expect(!model.menuUndoIsOn && !model.menuRedoIsOn)
            model.studioWindowIsKey = false
            #expect(model.canRemoveSelection)
            #expect(!model.menuDeleteIsOn)
            #expect(model.menuUndoIsOn && model.menuRedoIsOn)
            model.studioWindowIsKey = true
            #expect(model.menuDeleteIsOn)
        }

        /// Undo is on for the inspector's text, and for the layout only when it has a step to undo.
        @Test func undoFollowsTheTextOrTheLayout() async throws {
            let model = try await model()
            #expect(!model.menuUndoIsOn)
            model.isEditingText = true
            #expect(model.menuUndoIsOn && !model.menuDeleteIsOn)
            model.isEditingText = false
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.325, z: 3.325)))
            #expect(model.menuUndoIsOn && !model.menuRedoIsOn)
            model.mode = .compareAll
            #expect(!model.menuUndoIsOn)
        }

        /// The Designer's help names the mode to leave.
        @Test func theDesignerNamesTheModeToLeave() async throws {
            let model = try await model()
            #expect(model.designBlock == nil)
            model.mode = .products
            #expect(model.designBlock == "Leave Products first.")
            model.mode = .compareAll
            #expect(model.designBlock == "Leave Compare All first.")
        }
    }
#endif
