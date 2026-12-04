#if os(macOS)
    import AppKit
    import AtelierStudio
    import SwiftUI

    /// The Edit menu's Undo and Redo in place of the standard items (decision 259), and Delete, which removes the
    /// selected item (decision 268). They undo the active layout's steps,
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
            // The layout edited and the one drawn beside it, chosen here rather than in the toolbar (decision 270).
            CommandMenu("Layout") {
                if let model = launch.model {
                    LayoutMenu(model: model)
                }
            }
            // The View menu's standard place for it; the window's split is plain panes, not a split view controller, so
            // the system's own Toggle Sidebar would find nothing to toggle (decision 269).
            CommandGroup(replacing: .sidebar) {
                Button(launch.model?.showsSidebar == false ? "Show Sidebar" : "Hide Sidebar") {
                    launch.model?.toggleSidebar()
                }
                .keyboardShortcut("s", modifiers: [.control, .command])
                .disabled(launch.model == nil)
            }
            // The pasteboard group, so Delete is one item: the system's own Delete would stand beside it. Cut, Copy,
            // Paste and Select All go to the inspector's text fields, the only text the window edits.
            CommandGroup(replacing: .pasteboard) {
                textCommand("Cut", "cut:", key: "x")
                textCommand("Copy", "copy:", key: "c")
                textCommand("Paste", "paste:", key: "v")
                // Off while a text field has focus, so the key reaches the field and deletes a character there.
                Button("Delete") {
                    guard let model = launch.model, model.canRemoveSelection else { return }
                    Task { await model.removeSelected() }
                }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(launch.model?.canRemoveSelection != true)
                textCommand("Select All", "selectAll:", key: "a")
            }
        }

        /// A standard text command sent through the responder chain, on while a text field has focus.
        private func textCommand(_ title: String, _ action: String, key: KeyEquivalent) -> some View {
            Button(title) { NSApp.sendAction(Selector(action), to: nil, from: nil) }
                .keyboardShortcut(key, modifiers: .command)
                .disabled(!isEditingText)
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

    /// The Layout menu: Editing and Reference, the layout edited and the one drawn beside it, each a submenu of the
    /// room's layouts with the chosen one checked; Improve…, which proposes a layout whose warnings score higher (decision
    /// 271); and Next Layout and Previous Layout (⌘] and ⌘[), which edit the
    /// strip's neighbors.
    struct LayoutMenu: View {
        @Bindable var model: StudioModel

        var body: some View {
            Picker("Editing", selection: edited) {
                ForEach(model.variants) { variant in
                    Text(variant.id).tag(Optional(variant.id))
                }
            }
            .disabled(model.variants.isEmpty || model.isDragging)
            Picker("Reference", selection: $model.referenceVariant) {
                Text("None").tag(String?.none)
                Divider()
                ForEach(model.variants) { variant in
                    Text(variant.id).tag(Optional(variant.id))
                }
            }
            .disabled(model.variants.isEmpty)
            Divider()
            Button("Improve…") { Task { await model.proposeImprovement() } }
                .disabled(
                    model.session == nil || model.isImproving || model.isDragging || model.mode == .compareAll)
            Divider()
            Button("Next Layout") { model.selectAdjacentVariant(1) }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(model.variants.count < 2 || model.isDragging)
            Button("Previous Layout") { model.selectAdjacentVariant(-1) }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(model.variants.count < 2 || model.isDragging)
        }

        private var edited: Binding<String?> {
            Binding(
                get: { model.activeVariant },
                set: { name in
                    if let name, name != model.activeVariant { model.selectVariant(name) }
                })
        }
    }
#endif
