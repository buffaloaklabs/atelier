#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The window's toolbar: the room, the layout edited and the reference beside it, Compare All, Repair, and Undo and
    /// Redo.
    struct StudioToolbar: ToolbarContent {
        @Bindable var model: StudioModel

        var body: some ToolbarContent {
            ToolbarItemGroup(placement: .navigation) {
                Picker("Room", selection: roomSelection) {
                    ForEach(model.rooms) { room in
                        Text(room.name).tag(Optional(room.id))
                    }
                }
                .pickerStyle(.menu)
                .frame(minWidth: 140)
                .help("The room shown")
                Picker("Layout", selection: layoutSelection) {
                    ForEach(model.variants) { variant in
                        Text(variant.id).tag(Optional(variant.id))
                    }
                }
                .pickerStyle(.menu)
                .frame(minWidth: 160)
                .help("The layout edited")
                Picker("Reference", selection: $model.referenceVariant) {
                    Text("No Reference").tag(String?.none)
                    Divider()
                    ForEach(model.variants) { variant in
                        Text(variant.id).tag(Optional(variant.id))
                    }
                }
                .pickerStyle(.menu)
                .frame(minWidth: 160)
                .help("A layout drawn beside the edited one, at the same scale")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Compare All", systemImage: "rectangle.split.3x1") {}
                    .disabled(true)
                    .help("Every layout over one table of the rules (coming soon)")
                Button("Repair", systemImage: "wrench.adjustable") { Task { await model.proposeRepair() } }
                    .disabled(model.session == nil || model.isRepairing || model.isDragging)
                    .help("Clear the layout's hard failures by the nearest moves")
            }
        }

        private var roomSelection: Binding<String?> {
            Binding(
                get: { model.selectedRoom },
                set: { slug in
                    if let slug, slug != model.selectedRoom { model.selectRoom(slug) }
                })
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
