#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    /// The keys the canvas reads, and when the Edit menu's Delete is on.
    @MainActor
    struct CanvasKeysTests {
        /// The Mac's Delete key sends DEL (U+007F), which is not SwiftUI's `.delete` (backspace, U+0008).
        @Test func theMacsDeleteKeyRemoves() {
            #expect(CanvasKeys.removes(key: KeyEquivalent("\u{7F}"), characters: "\u{7F}"))
            #expect(CanvasKeys.removes(key: .delete, characters: "\u{8}"))
            #expect(CanvasKeys.removes(key: .deleteForward, characters: "\u{F728}"))
            #expect(!CanvasKeys.removes(key: KeyEquivalent("r"), characters: "r"))
            #expect(!CanvasKeys.removes(key: .escape, characters: "\u{1B}"))
        }

        /// R turns, and so does Option-R, whose characters on a US keyboard are "®" (and "‰" with Shift); the key is
        /// read from the characters without modifiers (decision 1398).
        @Test func rAndOptionRTurn() {
            #expect(CanvasKeys.rotates(characters: "r", ignoringModifiers: "r"))
            #expect(CanvasKeys.rotates(characters: "R", ignoringModifiers: "r"))
            #expect(CanvasKeys.rotates(characters: "®", ignoringModifiers: "r"))
            #expect(CanvasKeys.rotates(characters: "‰", ignoringModifiers: "R"))
            #expect(CanvasKeys.rotates(characters: "r", ignoringModifiers: nil))
            #expect(!CanvasKeys.rotates(characters: "®", ignoringModifiers: nil))
            #expect(!CanvasKeys.rotates(characters: "x", ignoringModifiers: "x"))
            #expect(CanvasKeys.rotates(characters: "‰", ignoringModifiers: "R", modifiers: [.option, .shift]))
            #expect(CanvasKeys.rotates(characters: "R", ignoringModifiers: "r", modifiers: [.shift, .capsLock]))
            #expect(!CanvasKeys.rotates(characters: "\u{12}", ignoringModifiers: "r", modifiers: [.control]))
            #expect(!CanvasKeys.rotates(characters: "r", ignoringModifiers: "r", modifiers: [.command]))
        }

        @Test func theYawFieldShowsTenthsOnlyWhenNeeded() {
            #expect(InspectorText.yawField(270) == "270")
            #expect(InspectorText.yawField(22.5) == "22.5")
            #expect(InspectorText.yawField(90.04) == "90")
        }

        @Test func shiftOrCommandExtendsTheSelection() {
            #expect(CanvasKeys.extendsSelection([.shift]))
            #expect(CanvasKeys.extendsSelection([.command]))
            #expect(CanvasKeys.extendsSelection([.shift, .option]))
            #expect(!CanvasKeys.extendsSelection([]))
            #expect(!CanvasKeys.extendsSelection([.option, .control]))
        }

        @Test func deleteIsOnOnlyWithASelectionOutsideATextField() async throws {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            #expect(!model.canRemoveSelection)
            model.selectedItemID = "armchair-1"
            #expect(model.canRemoveSelection)
            model.isEditingText = true
            #expect(!model.canRemoveSelection)
            model.isEditingText = false
            model.mode = .compareAll
            #expect(!model.canRemoveSelection)
        }

        /// The Delete key does not reach past a proposal's sheet to the plan behind it.
        @Test func deleteIsOffWhileAProposalIsShown() async throws {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectedItemID = "armchair-1"
            await model.proposeRepair()
            #expect(model.repairProposal != nil)
            #expect(!model.canRemoveSelection)
            model.dismissRepair()
            #expect(model.canRemoveSelection)
        }
    }
#endif
