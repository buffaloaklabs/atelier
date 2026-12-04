#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The window's toolbar: the sidebar's button; then Undo and Redo, Compare All and Repair. The sidebar picks the
    /// room and the Layout menu the layouts edited and drawn beside it (decision 270).
    struct StudioToolbar: ToolbarContent {
        @Bindable var model: StudioModel

        var body: some ToolbarContent {
            ToolbarItem(placement: .navigation) {
                Button(model.showsSidebar ? "Hide Sidebar" : "Show Sidebar", systemImage: "sidebar.left") {
                    model.toggleSidebar()
                }
                .help(model.showsSidebar ? "Hide the rooms" : "Show the rooms")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                ControlGroup {
                    Button("Undo", systemImage: "arrow.uturn.backward") { Task { await model.undo() } }
                        .disabled(model.session?.canUndo != true || comparing)
                        .help(model.session?.undoName.map { "Undo \($0)" } ?? "Undo")
                    Button("Redo", systemImage: "arrow.uturn.forward") { Task { await model.redo() } }
                        .disabled(model.session?.canRedo != true || comparing)
                        .help(model.session?.redoName.map { "Redo \($0)" } ?? "Redo")
                }
                Toggle(isOn: compareAll) {
                    Label("Compare All", systemImage: "rectangle.split.3x1")
                }
                .toggleStyle(.button)
                .disabled(model.selectedRoom == nil || model.isDragging)
                .help("Every layout of the room over one table of the rules")
                Button("Repair", systemImage: "wrench.adjustable") { Task { await model.proposeRepair() } }
                    .disabled(model.session == nil || model.isRepairing || model.isDragging || comparing)
                    .help("Clear the layout's hard failures by the nearest moves")
            }
        }

        private var comparing: Bool { model.mode == .compareAll }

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
