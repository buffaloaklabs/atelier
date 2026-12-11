#if os(macOS)
    import AppKit
    import AtelierStudio
    import SwiftUI

    /// The menu bar's commands: the Edit menu's Undo and Redo in place of the standard items (decision 259), its Delete,
    /// which removes the selected item (decision 268), the View menu's sidebar item (decision 269) and the Layout menu
    /// (decisions 270 and 271). Undo and Redo undo the active layout's steps, named for them ("Undo Move armchair-1");
    /// while one of the inspector's text fields has focus they go to the field's text instead, through the responder
    /// chain, so ⌘Z still undoes typing.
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
            CommandGroup(after: .newItem) {
                Button("New Piece…") { launch.model?.openNewPiece() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(launch.model?.canOpenNewPiece != true)
                // An object capture, a folder of photos or a model, made into a piece's model (decision 427).
                Button("Import Capture…") {
                    if let model = launch.model { CapturePanel.run(model) }
                }
                .disabled(launch.model?.canImportCapture != true)
                // A product page's model found or made, then placed (decision 448).
                Button("Add from Product Page…") { launch.model?.openListing() }
                    .keyboardShortcut("n", modifiers: [.option, .command])
                    .disabled(launch.model?.canAddFromProductPage != true)
                // A MagicPlan plan.xml, its folder, or a capture file (decision 363).
                Button("Import…") {
                    if let model = launch.model { ImportPanel.run(model) }
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(launch.model?.canImport != true)
                // Off in the import mode, which says why (decision 473); no tooltip otherwise (decision 476).
                if let reason = launch.model?.renameHouseUnavailableReason {
                    Button("Rename House…") {}
                        .disabled(true)
                        .help(reason)
                } else {
                    Button("Rename House…") { launch.model?.openRenameHouse() }
                        .disabled(launch.model?.canRenameHouse != true)
                }
                // The layout as it stands, written as USDZ wherever the save panel says (decision 392).
                Button("Export USDZ…") {
                    if let model = launch.model { ExportPanel.run(model) }
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(launch.model?.canSend != true)
            }
            CommandMenu("Layout") {
                if let model = launch.model {
                    LayoutMenu(model: model)
                }
            }
            // Designer runs and critiques (decision 376).
            CommandMenu("Designer") {
                if let model = launch.model {
                    DesignerMenu(model: model)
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

        /// Compare All edits nothing, so its table cannot go stale under it; nor does the piece picker, whose cells
        /// describe the layouts it opened over (decision 316), nor the Send sheet, which names the layout it sent
        /// (decision 398).
        private var isComparing: Bool {
            launch.model?.editsAreOff ?? false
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
            guard let model = launch.model, !model.editsAreOff else { return }
            // Asked for now, not in a task, so a room-type step's layout is shown before the next press (decision 330).
            if undo { model.requestUndo() } else { model.requestRedo() }
        }
    }

    /// The Layout menu: Editing and Reference, the layout edited and the one drawn beside it, each a submenu of the
    /// room's layouts with the chosen one checked; Style, the edited layout's style with the style gallery (decisions
    /// 285 and 289); Repair… and Improve… (decision 271); and Next Layout and Previous Layout (⌘] and ⌘[), which edit
    /// the strip's neighbors.
    struct LayoutMenu: View {
        @Bindable var model: StudioModel

        var body: some View {
            Picker("Editing", selection: edited) {
                ForEach(model.variants) { variant in
                    Text(variant.id).tag(Optional(variant.id))
                }
            }
            .disabled(!model.canChooseLayout)
            Picker("Reference", selection: $model.referenceVariant) {
                Text("None").tag(String?.none)
                Divider()
                ForEach(model.variants) { variant in
                    Text(variant.id).tag(Optional(variant.id))
                }
            }
            .disabled(!model.canChooseLayout)
            // The active layout's style, as the inspector's gallery sets it (decisions 285 and 289).
            Menu("Style") {
                Picker("Style", selection: StyleChoices.selection(model)) {
                    StyleChoices(model: model)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Divider()
                Button("Style Gallery…") { model.openStyleGallery() }
            }
            .disabled(!model.canChangeStyle)
            Button("Choose Piece…") { model.openPiecePicker() }
                .disabled(!model.canChoosePiece)
            Divider()
            Button("Send to Vision Pro") { Task { await model.sendToVisionPro() } }
                .disabled(!model.canSend)
            // The next send then tries Mac Virtual Display's headset alone, then offers the picker (decision 401).
            Button("Forget Vision Pro") { model.forgetVisionPro() }
                .disabled(!model.remembersVisionPro || model.sendState?.isBusy == true)
            // The anchored session's (ruling 19).
            Button("Stop Anchored Session") { Task { await model.stopAnchoredSession() } }
                .disabled(model.anchoredSession == nil || model.sendState?.isBusy == true)
            Button("Unpair Vision Pro") { model.unpairVisionPro() }
                .disabled(model.sendState?.isBusy == true)
            Divider()
            // Repair and Improve never run together (decision 271).
            Button("Repair…") { Task { await model.proposeRepair() } }
                .disabled(!model.canRepair)
            Button("Improve…") { Task { await model.proposeImprovement() } }
                .disabled(!model.canImprove)
            Divider()
            Button("Next Layout") { model.selectAdjacentVariant(1) }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!model.canChooseLayout || model.variants.count < 2)
            Button("Previous Layout") { model.selectAdjacentVariant(-1) }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!model.canChooseLayout || model.variants.count < 2)
        }

        private var edited: Binding<String?> {
            Binding(
                get: { model.activeVariant },
                set: { name in
                    if let name, name != model.activeVariant { model.selectVariant(name) }
                })
        }
    }

    /// The Designer menu: Designer… (⌥⌘D), Critique Layouts… (⌥⌘C), Stop Run (⌘.) and Model Calls… (decision 376).
    struct DesignerMenu: View {
        @Bindable var model: StudioModel

        var body: some View {
            Button("Designer…") { model.openDesigner() }
                .keyboardShortcut("d", modifiers: [.option, .command])
                .disabled(!model.canDesign)
            Button("Critique Layouts…") { model.openCritique() }
                .keyboardShortcut("c", modifiers: [.option, .command])
                .disabled(!model.canCritique)
            Divider()
            Button("Stop Run") { model.stopRun() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(model.designRun.map { $0.isFinished } ?? true)
            Divider()
            Button("Model Calls…") { model.showsModelCalls = true }
                .disabled(!model.canShowModelCalls)
        }
    }
#endif
