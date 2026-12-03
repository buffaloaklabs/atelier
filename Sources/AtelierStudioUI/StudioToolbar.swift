#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The window's toolbar: the layout edited and the reference beside it, each labeled; then Undo and Redo, Compare All
    /// and Repair. The sidebar picks the room.
    struct StudioToolbar: ToolbarContent {
        @Bindable var model: StudioModel

        var body: some ToolbarContent {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 6) {
                    labeled("Editing", value: model.activeVariant ?? "None") {
                        Picker("Editing", selection: layoutSelection) {
                            ForEach(model.variants) { variant in
                                Text(variant.id).tag(Optional(variant.id))
                            }
                        }
                    }
                    .help("The layout edited")
                    labeled("Reference", value: model.referenceVariant ?? "None") {
                        Picker("Reference", selection: $model.referenceVariant) {
                            Text("None").tag(String?.none)
                            Divider()
                            ForEach(model.variants) { variant in
                                Text(variant.id).tag(Optional(variant.id))
                            }
                        }
                    }
                    .help("A layout drawn beside the edited one, at the same scale")
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                ControlGroup {
                    Button("Undo", systemImage: "arrow.uturn.backward") { Task { await model.undo() } }
                        .disabled(model.session?.canUndo != true)
                        .help(model.session?.undoName.map { "Undo \($0)" } ?? "Undo")
                    Button("Redo", systemImage: "arrow.uturn.forward") { Task { await model.redo() } }
                        .disabled(model.session?.canRedo != true)
                        .help(model.session?.redoName.map { "Redo \($0)" } ?? "Redo")
                }
                Button("Compare All", systemImage: "rectangle.split.3x1") {}
                    .disabled(true)
                    .help("Every layout over one table of the rules (coming soon)")
                Button("Repair", systemImage: "wrench.adjustable") { Task { await model.proposeRepair() } }
                    .disabled(model.session == nil || model.isRepairing || model.isDragging)
                    .help("Clear the layout's hard failures by the nearest moves")
            }
        }

        /// A menu with its label to its left, as a toolbar shows a picker's name. The menu is as wide as the value it
        /// shows, so its chevron sits beside the value rather than past the widest choice.
        private func labeled(_ label: String, value: String, @ViewBuilder picker: () -> some View) -> some View {
            HStack(spacing: 4) {
                Text(label)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                Menu {
                    picker()
                        .labelsHidden()
                        .pickerStyle(.inline)
                } label: {
                    Text(value)
                }
                .menuStyle(.button)
                .menuIndicator(.visible)
                .fixedSize()
            }
        }

        private var layoutSelection: Binding<String?> {
            Binding(
                get: { model.activeVariant },
                set: { name in
                    if let name, name != model.activeVariant { model.selectVariant(name) }
                })
        }
    }
#endif
