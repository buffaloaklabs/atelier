#if os(macOS)
    import AppKit
    import AtelierStudio
    import SwiftUI

    /// The Edit menu's Undo and Redo in place of the standard items (decision 259). They undo the active layout's steps,
    /// named for them ("Undo Move armchair-1"); while one of the inspector's text fields has focus they go to the
    /// field's text instead, through the responder chain, so ⌘Z still undoes typing.
    struct StudioCommands: Commands {
        let launch: StudioLaunch

        var body: some Commands {
            CommandGroup(replacing: .undoRedo) {
                Button(title("Undo", launch.model?.session?.undoName)) { perform(undo: true) }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!isEditingText && (launch.model?.session?.canUndo != true || isComparing))
                Button(title("Redo", launch.model?.session?.redoName)) { perform(undo: false) }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!isEditingText && (launch.model?.session?.canRedo != true || isComparing))
            }
        }

        /// Compare All edits nothing, so its table cannot go stale under it.
        private var isComparing: Bool {
            launch.model?.mode == .compareAll
        }

        private var isEditingText: Bool {
            launch.model?.isEditingText == true
        }

        private func title(_ verb: String, _ step: String?) -> String {
            guard !isEditingText, let step else { return verb }
            return "\(verb) \(step)"
        }

        private func perform(undo: Bool) {
            if NSApp.keyWindow?.firstResponder is NSTextView {
                NSApp.sendAction(Selector(undo ? "undo:" : "redo:"), to: nil, from: nil)
                return
            }
            guard let model = launch.model, model.mode == .edit else { return }
            Task { undo ? await model.undo() : await model.redo() }
        }
    }
#endif
