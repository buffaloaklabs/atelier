#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    /// The studio without a mouse and with VoiceOver (decisions 1700 to 1702), over `living-rect/good`.
    @MainActor
    struct StudioAccessibilityTests {
        private func openLivingRect() async throws -> StudioModel {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        @Test func theCommandsStepThroughTheItemsAndGiveThePlanTheKeys() async throws {
            let model = try await openLivingRect()
            let ids = try #require(model.session?.layout.items.map(\.id))
            #expect(model.planItems.map(\.id) == ids)
            #expect(model.canStepItems)
            let words = model.selectAdjacentItem(1)
            #expect(model.selectedItemID == ids.first)
            #expect(model.canvasFocusCount == 1)
            #expect(words == model.planItems.first.map { "\($0.name), \($0.place)" })
            model.selectAdjacentItem(-1)
            #expect(model.selectedItemID == ids.last)
            model.selectAdjacentItem(1)
            #expect(model.selectedItemID == ids.first)
            // Off in 3D, where nothing takes the arrows.
            model.showsRoom3D = true
            #expect(!model.canStepItems)
            model.showsRoom3D = false
            #expect(model.canStepItems)
            // Off under a sheet, where the plan is not what the keys reach.
            model.showsStyleGallery = true
            #expect(!model.canStepItems)
            #expect(model.selectAdjacentItem(1) == nil)
            #expect(model.selectedItemID == ids.first)
        }

        @Test func anAddedItemTakesTheKeysUnlessWordsAreTyped() async throws {
            let model = try await openLivingRect()
            await model.add(.armchair)
            #expect(model.canvasFocusCount == 1)
            #expect(!model.canvasFocusIsByPointer)
            // Any text field of the window, such as the piece search's.
            model.textHasFocus = true
            #expect(model.isTyping)
            await model.add(.armchair)
            #expect(model.canvasFocusCount == 1)
            model.textHasFocus = false
            await model.add(.armchair)
            #expect(model.canvasFocusCount == 2)
        }

        /// A drop on the plan is the pointer's, so the plan shows no ring for it (decision 1702).
        @Test func aDropGivesThePlanTheKeysWithoutARing() async throws {
            let model = try await openLivingRect()
            let sofa = try #require(model.session?.layout.item("sofa-1"))
            let piece = Piece(id: "made-up-sofa", name: "Made-up Sofa", kind: .sofa, size: sofa.size, status: .chosen)
            model.pieces = [piece]
            await model.dropPiece(piece.id, at: sofa.position)
            #expect(model.canvasFocusCount == 1 && model.canvasFocusIsByPointer)
            model.selectAdjacentItem(1)
            #expect(model.canvasFocusCount == 2 && !model.canvasFocusIsByPointer)
        }

        /// The window itself says when a text field has the keyboard, so no field has to report it.
        @Test func theWindowTellsWhenAFieldIsTypedIn() async throws {
            let model = try await openLivingRect()
            let window = NSWindow(
                contentRect: NSRect(x: -20_000, y: -20_000, width: 300, height: 100), styleMask: [.titled],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let host = NSHostingView(rootView: Color.clear.background { KeyWindowObserver(model: model) })
            let field = NSSearchField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
            let content = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
            host.frame = content.bounds
            content.addSubview(host)
            content.addSubview(field)
            window.contentView = content
            host.layoutSubtreeIfNeeded()
            #expect(!model.textHasFocus)
            #expect(window.makeFirstResponder(field))
            #expect(model.textHasFocus && model.isTyping)
            #expect(window.makeFirstResponder(nil))
            #expect(!model.textHasFocus)
            let readOnly = NSTextView()
            readOnly.isEditable = false
            #expect(!KeyWindowObserver.takesText(readOnly) && KeyWindowObserver.takesText(NSTextView()))
        }

        @Test func thePlanIsNamedForItsRoom() async throws {
            let model = try await openLivingRect()
            #expect(model.selectedRoomName == model.rooms.first { $0.id == "living-rect" }?.name)
            #expect(model.spokenSummary.contains("feet") && !model.spokenSummary.contains("′"))
        }
    }
#endif
