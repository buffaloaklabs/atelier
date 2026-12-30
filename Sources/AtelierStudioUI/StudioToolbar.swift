#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The window's toolbar: the sidebar's button; then Undo and Redo, Compare All, Products (decision 1233), Repair,
    /// Designer… (decision 376) and the 3D view's toggle (decision 834), whose view holds Send to Vision Pro (decision
    /// 392). The sidebar picks the room and the Layout menu the layouts edited and drawn beside it (decision 270).
    struct StudioToolbar: ToolbarContent {
        @Bindable var model: StudioModel

        var body: some ToolbarContent {
            ToolbarItem(placement: .navigation) {
                Button(model.showsSidebar ? "Hide Sidebar" : "Show Sidebar", systemImage: "sidebar.left") {
                    model.toggleSidebar()
                }
                .help(model.showsSidebar ? "Hide the rooms" : "Show the rooms")
                // Where a sheet over an import shrinks to while the sidebar is hidden (decision 701).
                .importShrinkMarker(ImportShrinkMarkers.sidebarButton)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                ControlGroup {
                    Button("Undo", systemImage: "arrow.uturn.backward") { model.requestUndo() }
                        .disabled(model.session?.canUndo != true || model.undoIsOff)
                        .help(model.session?.undoName.map { "Undo \($0)" } ?? "Undo")
                    Button("Redo", systemImage: "arrow.uturn.forward") { model.requestRedo() }
                        .disabled(model.session?.canRedo != true || model.undoIsOff)
                        .help(model.session?.redoName.map { "Redo \($0)" } ?? "Redo")
                }
                Toggle(isOn: compareAll) {
                    Label("Compare All", systemImage: "rectangle.split.3x1")
                }
                .toggleStyle(.button)
                .disabled(model.mode != .compareAll && !model.canCompareAll)
                .help(
                    model.mode == .importing
                        ? "Leave the import first." : "Every layout of the room over one table of the rules")
                Toggle(isOn: StudioToolbar.showsProducts(model)) {
                    Label("Products", systemImage: "tag")
                }
                .toggleStyle(.button)
                .disabled(model.mode != .products && !model.canShowProducts)
                .help(StudioToolbar.productsHelp(model))
            }
            // Repair is an item of its own, since a group's buttons take the toolbar's style and not their own.
            ToolbarItem(placement: .primaryAction) {
                let repair = Button("Repair", systemImage: "wrench.adjustable") {
                    Task { await model.proposeRepair() }
                }
                .disabled(!model.canRepair)
                .help("Clear the layout's hard failures by the nearest moves")
                if StudioToolbar.repairStyle(isValid: model.session?.report.isValid) == .prominent {
                    repair.buttonStyle(.borderedProminent)
                } else {
                    repair
                }
            }
            if let anchored = model.anchoredSession {
                // While a session is on: where, with Stop (ruling 19).
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 0) {
                            Label(SendSheetText.toolbarWords(anchored.headsetName), systemImage: "visionpro")
                                .labelStyle(.titleAndIcon)
                                .font(.callout)
                            // An older headset shows the pieces but not the finishes (decision 846).
                            if let note = model.anchoredFinishesNote {
                                Text(note)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button("Stop") { Task { await model.stopAnchoredSession() } }
                            .disabled(model.sendState?.isBusy == true)
                            .help("End the anchored session; the Vision Pro keeps showing the room")
                    }
                }
            }
            if let lost = model.spoken.lost {
                // Its connection dropped, and it is looked for while the changes asked for in it go on.
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 6) {
                        Label("Looking for \(lost.headsetName)…", systemImage: "visionpro")
                            .labelStyle(.titleAndIcon)
                            .font(.callout)
                        Button("Stop") { model.headsetGivenUp() }
                            .help("Stop looking for the Vision Pro; changes not kept stay here")
                    }
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Designer…", systemImage: "wand.and.stars") { model.openDesigner() }
                    .disabled(!model.canDesign)
                    .help(model.designBlock ?? "Ask a model for new layouts of the room, one per style")
                // The room in 3D in the canvas's place, where Send to Vision Pro now is; pressed while it shows
                // (decision 834).
                Toggle(isOn: room3D) {
                    Label("3D", systemImage: "cube")
                }
                .toggleStyle(.button)
                .disabled(!model.showsRoom3D && !model.canShowRoom3D)
                .help(StudioToolbar.room3DHelp(showing: model.showsRoom3D))
            }
        }

        enum RepairStyle: Equatable {
            case prominent
            case plain
        }

        /// Repair stands out while the layout edited is invalid (decision 413).
        static func repairStyle(isValid: Bool?) -> RepairStyle {
            isValid == false ? .prominent : .plain
        }

        /// The 3D toggle's help: what pressing it does.
        static func room3DHelp(showing: Bool) -> String {
            showing ? "Back to the plan" : "Show the room in 3D"
        }

        /// Whether Products shows, for its toolbar and menu toggles.
        static func showsProducts(_ model: StudioModel) -> Binding<Bool> {
            Binding(
                get: { model.mode == .products },
                set: { on in
                    if on { model.enterProducts() } else { model.leaveProducts() }
                })
        }

        static func productsHelp(_ model: StudioModel) -> String {
            if model.mode == .products { return "Back to editing" }
            if model.suggestionStore == nil { return "Not available in this build" }
            return "Real products for the layout, with their total"
        }

        private var room3D: Binding<Bool> {
            Binding(get: { model.showsRoom3D }, set: { on in if on != model.showsRoom3D { model.toggleRoom3D() } })
        }

        private var compareAll: Binding<Bool> {
            Binding(
                get: { model.mode == .compareAll },
                set: { on in
                    if on {
                        Task { await model.enterCompareAll() }
                    } else {
                        model.leaveCompareAll()
                    }
                })
        }
    }
#endif
