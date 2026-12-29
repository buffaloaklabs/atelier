#if os(macOS)
    import AppKit
    import AtelierStudio
    import SwiftUI

    /// The menu bar's commands: the Edit menu's Undo and Redo in place of the standard items (decision 259), its Delete,
    /// which removes the selected item (decision 268), the View menu's sidebar item (decision 269) and the Layout menu
    /// (decisions 270 and 271). Undo and Redo undo the active layout's steps, named for them ("Undo Move armchair-1");
    /// while text has focus, or a sheet or Settings is key, they go to the text instead, through the responder chain,
    /// so ⌘Z still undoes typing (decisions 259 and 670).
    struct StudioCommands: Commands {
        let launch: StudioLaunch

        var body: some Commands {
            CommandGroup(replacing: .undoRedo) {
                Button(title("Undo", launch.model?.session?.undoName)) { perform(undo: true) }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(launch.model?.menuUndoIsOn != true)
                Button(title("Redo", launch.model?.session?.redoName)) { perform(undo: false) }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(launch.model?.menuRedoIsOn != true)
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
                // The owner's own photo, with no page (decision 2103).
                Button(PhotoPieceText.command) { launch.model?.openPhotoPiece() }
                    .disabled(launch.model?.canAddFromProductPage != true)
                // Every piece without a reading judged, after a question (decision 1396).
                Button(JudgeAllStylesText.command) {
                    if let model = launch.model { Task { await model.requestJudgeAllStyles() } }
                }
                .disabled(launch.model?.canJudgeAllStyles != true)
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
                // The house in a folder of the person's choosing, such as one shared through iCloud Drive (decision 755).
                Button("Move House to Folder…") {
                    if let model = launch.model { HouseFolderPanel.move(model) }
                }
                .disabled(launch.model?.canSwitchHouse != true)
                Button("Open House Folder…") {
                    if let model = launch.model { HouseFolderPanel.open(model) }
                }
                .disabled(launch.model?.canSwitchHouse != true)
                // The house folders opened on this Mac, and the house on this Mac (decision 812).
                Menu("Open Recent House") {
                    if let model = launch.model { RecentHouseMenu(model: model) }
                }
                .disabled(launch.model == nil)
                // The selected room's, as its row's menu has them (decision 1706).
                Button("Find Built-Ins in Its Plan…") { launch.model?.findBuiltInsInSelectedRoom() }
                    .disabled(launch.model?.canFindBuiltInsInSelectedRoom != true)
                Button("Attach to a Room as a Closet…") {
                    if let model = launch.model { Task { await model.requestSelectedRoomClosetAttach() } }
                }
                .disabled(launch.model?.canAttachSelectedRoom != true)
                // The selected room, after its confirmation (decision 720).
                Button("Delete Room…") { launch.model?.requestSelectedRoomDeletion() }
                    .disabled(launch.model?.canDeleteSelectedRoom != true)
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
                // The toolbar's 3D toggle (decision 834).
                Button(launch.model?.showsRoom3D == true ? "Show Plan" : "Show 3D") {
                    launch.model?.toggleRoom3D()
                }
                .keyboardShortcut("3", modifiers: .command)
                .disabled(launch.model.map { !$0.showsRoom3D && !$0.canShowRoom3D } ?? true)
                // The 3D view's camera, which otherwise takes a drag or a scroll (decision 1710).
                cameraCommand("Turn Left", .turnLeft, .leftArrow, [.option, .command])
                cameraCommand("Turn Right", .turnRight, .rightArrow, [.option, .command])
                cameraCommand("Zoom In", .zoomIn, "+", .command)
                cameraCommand("Zoom Out", .zoomOut, "-", .command)
                cameraCommand("Reset View", .reset, "0", .command)
                // The sidebar's rooms by keyboard, as ⌘] and ⌘[ choose a layout (decision 1646).
                Button("Next Room") { launch.model?.selectAdjacentRoom(1) }
                    .keyboardShortcut("]", modifiers: [.control, .command])
                    .disabled(launch.model?.canChooseRoom != true)
                Button("Previous Room") { launch.model?.selectAdjacentRoom(-1) }
                    .keyboardShortcut("[", modifiers: [.control, .command])
                    .disabled(launch.model?.canChooseRoom != true)
            }
            // The pasteboard group, so Delete is one item: the system's own Delete would stand beside it. Cut, Copy,
            // Paste and Select All are always on and go down the key window's responder chain, so they reach the text
            // that has focus in the window, any sheet or Settings (decision 670).
            CommandGroup(replacing: .pasteboard) {
                textCommand("Cut", "cut:", key: "x")
                textCommand("Copy", "copy:", key: "c")
                textCommand("Paste", "paste:", key: "v")
                // On only when it removes the selection, so the key otherwise reaches the text being typed in; should
                // it fire with text first responder all the same, it deletes there (decision 670).
                Button("Delete") {
                    if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
                        Self.deleteInText(text)
                        return
                    }
                    guard let model = launch.model, model.menuDeleteIsOn else { return }
                    Task { await model.removeSelected() }
                }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(launch.model?.menuDeleteIsOn != true)
                textCommand("Select All", "selectAll:", key: "a")
            }
        }

        private func cameraCommand(
            _ title: String, _ move: Room3DCameraMove, _ key: KeyEquivalent, _ modifiers: EventModifiers
        ) -> some View {
            Button(title) { launch.model?.moveRoom3DCamera(move) }
                .keyboardShortcut(key, modifiers: modifiers)
                .disabled(launch.model?.canMoveRoom3DCamera != true)
        }

        /// A standard text command sent through the key window's responder chain; nothing takes it without text that
        /// can, so it beeps then, as a disabled item would (decision 670).
        private func textCommand(_ title: String, _ action: String, key: KeyEquivalent) -> some View {
            Button(title) {
                if !NSApp.sendAction(Selector(action), to: nil, from: nil) { NSSound.beep() }
            }
            .keyboardShortcut(key, modifiers: .command)
        }

        /// The Delete key handed to the text it was pressed in, or the menu's Delete clicked: the selection deleted.
        private static func deleteInText(_ text: NSTextView) {
            if let event = NSApp.currentEvent, event.type == .keyDown {
                text.interpretKeyEvents([event])
            } else {
                text.delete(nil)
            }
        }

        private func title(_ verb: String, _ step: String?) -> String {
            guard launch.model?.editMenuReachesLayout == true, let step else { return verb }
            return "\(verb) \(step)"
        }

        private func perform(undo: Bool) {
            if NSApp.keyWindow?.firstResponder is NSTextView || launch.model?.editMenuReachesLayout == false {
                NSApp.sendAction(Selector(undo ? "undo:" : "redo:"), to: nil, from: nil)
                return
            }
            guard let model = launch.model, !model.undoIsOff else { return }
            // Asked for now, not in a task, so a room-type step's layout is shown before the next press (decision 330).
            if undo { model.requestUndo() } else { model.requestRedo() }
        }
    }

    /// The Layout menu: New Layout… (decision 1863), Rename Layout… and
    /// Restore a Deleted Layout… (decision 2094); Editing and Reference, the layout edited and the one drawn beside it, each a submenu of the
    /// room's layouts with the chosen one checked; Style, the edited layout's style with the style gallery (decisions
    /// 285 and 289); Products (⇧⌘P) and Export Shopping List… (decision 1233); Repair… and Improve… (decision 271);
    /// Select Next Item and Select Previous Item (⌥⌘] and ⌥⌘[; decision 1700); and Next Layout and Previous Layout
    /// (⌘] and ⌘[), which edit the strip's neighbors.
    struct LayoutMenu: View {
        @Bindable var model: StudioModel

        var body: some View {
            Button("New Layout…") { model.openNewLayout() }
                .disabled(!model.canAddLayout)
            Button("Rename Layout…") { model.openRenameLayout() }
                .disabled(!model.canAddLayout || model.activeVariant == nil)
            Button(LayoutDeletionText.restoreCommand) { model.openRestoreLayout() }
                .disabled(!model.canRestoreLayout)
            Divider()
            Picker("Editing", selection: edited) {
                ForEach(model.variants) { variant in
                    Text(model.layoutName(variant.id)).tag(Optional(variant.id))
                }
            }
            .disabled(!model.canChooseLayout)
            Picker("Reference", selection: $model.referenceVariant) {
                Text("None").tag(String?.none)
                Divider()
                ForEach(model.variants) { variant in
                    Text(model.layoutName(variant.id)).tag(Optional(variant.id))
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
            RateMenu(model: model)
            Button("Choose Piece…") { model.openPiecePicker() }
                .disabled(!model.canChoosePiece)
            Button("Suggest…") { model.openSuggestions() }
                .disabled(!model.canSuggest)
            // The layout's proposed window coverings, by MagicPlan uid, for the house project (decision 898).
            Button("Export Proposed Coverings") { Task { await model.exportProposedCoverings() } }
                .disabled(!model.canExportCoverings)
            // The layout's real products, their total and the list to buy them from (decision 1233).
            Toggle("Products", isOn: StudioToolbar.showsProducts(model))
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(model.mode != .products && !model.canShowProducts)
            Button("Export Shopping List…") { ShoppingListPanel.run(model) }
                .disabled(!model.canExportShoppingList)
                .help(model.mode == .products ? "" : "Open Products first")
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
            // The plan's items without a mouse; the arrows, R and Delete then act on the one selected (decision 1700).
            Button("Select Next Item") { step(1) }
                .keyboardShortcut("]", modifiers: [.option, .command])
                .disabled(!model.canStepItems)
            Button("Select Previous Item") { step(-1) }
                .keyboardShortcut("[", modifiers: [.option, .command])
                .disabled(!model.canStepItems)
            Divider()
            Button("Next Layout") { model.selectAdjacentVariant(1) }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!model.canChooseLayout || model.variants.count < 2)
            Button("Previous Layout") { model.selectAdjacentVariant(-1) }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!model.canChooseLayout || model.variants.count < 2)
        }

        private func step(_ offset: Int) {
            if let words = model.selectAdjacentItem(offset) { announce(words) }
        }

        private var edited: Binding<String?> {
            Binding(
                get: { model.activeVariant },
                set: { name in
                    if let name, name != model.activeVariant { model.selectVariant(name) }
                })
        }
    }

    /// File > Open Recent House (decision 812): each house folder opened on this Mac by its house's name, most recent
    /// first, the path in its tooltip, the house shown checked; one that can't be opened now is off, its tooltip saying
    /// why. Then "The House Kept Only on This Mac", its tooltip saying it is a separate house (decision 1939), then
    /// Clear Menu, which empties the list and keeps the house shown.
    struct RecentHouseMenu: View {
        @Bindable var model: StudioModel

        var body: some View {
            ForEach(model.recentHouseEntries) { entry in
                let current = model.isCurrentHouse(entry)
                Toggle(entry.name, isOn: chosen(current) { await model.openRecentHouse(entry) })
                    .disabled(current || !entry.isAvailable || !model.canSwitchHouse)
                    .help(entry.unavailableReason.map { "\(entry.path)\n\($0)" } ?? entry.path)
            }
            if !model.recentHouseEntries.isEmpty { Divider() }
            Toggle(
                StudioModel.thisMacsHouseTitle,
                isOn: chosen(model.showsThisMacsHouse) { await model.openThisMacsHouse() }
            )
            .disabled(model.showsThisMacsHouse || model.thisMacsHouseURL == nil || !model.canSwitchHouse)
            .help(model.thisMacsHouseHelp)
            Divider()
            Button("Clear Menu") { model.clearRecentHouses() }
                .disabled(model.recentHouseEntries.isEmpty)
        }

        /// A checkmark on the house shown; choosing another runs `open`.
        private func chosen(_ isCurrent: Bool, _ open: @escaping @MainActor () async -> Void) -> Binding<Bool> {
            Binding(
                get: { isCurrent },
                set: { isOn in
                    if isOn && !isCurrent { Task { await open() } }
                })
        }
    }

    /// The Designer menu: Designer… (⇧⌘D, since ⌥⌘D hides the Dock; decision 1704), Critique Layouts… (⌥⌘C), Stop Run
    /// (⌘.), Show Last Critique (decision 1645) and Model Calls… (decision 376).
    struct DesignerMenu: View {
        @Bindable var model: StudioModel

        var body: some View {
            Button("Designer…") { model.openDesigner() }
                .keyboardShortcut("d", modifiers: [.shift, .command])
                .disabled(!model.canDesign)
            Button("Critique Layouts…") { model.openCritique() }
                .keyboardShortcut("c", modifiers: [.option, .command])
                .disabled(!model.canCritique)
            Button("Ask the Designer") { model.focusRequest() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(!model.canAsk)
            Divider()
            Button("Stop Run") { model.stopRun() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(model.designRun.map { $0.isFinished } ?? true)
            // The card's Show Review, while the run is held (decision 1645).
            Button("Show Last Critique") { model.showCritiqueResult() }
                .disabled(!model.canShowCritiqueResult)
            Button("Model Calls…") { model.showsModelCalls = true }
                .disabled(!model.canShowModelCalls)
        }
    }
#endif
