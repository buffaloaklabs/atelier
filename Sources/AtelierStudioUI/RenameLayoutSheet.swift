#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// A layout's new name; Return saves it (decision 1865).
    struct RenameLayoutSheet: View {
        let model: StudioModel
        let layout: String
        @State private var name: String
        @FocusState private var isFocused: Bool
        @Environment(\.studioColors) private var colors

        init(model: StudioModel, layout: String) {
            self.model = model
            self.layout = layout
            _name = State(initialValue: model.layoutName(layout))
        }

        private var isSaving: Bool { model.layoutRename?.isSaving == true }
        private var problem: String? { isSaving ? nil : model.layoutNameProblem(name, renaming: layout) }
        private var canRename: Bool {
            let trimmed = LayoutNaming.trimmed(name)
            return !isSaving && problem == nil && !trimmed.isEmpty && trimmed != model.layoutName(layout)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Rename Layout")
                    .font(.headline)
                    .foregroundStyle(colors.text)
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                    .onSubmit(rename)
                    .disabled(isSaving)
                if let message = problem ?? model.layoutRename?.error {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Its history, stars, budgets and pinned products stay with it.")
                        .font(.callout)
                        .foregroundStyle(colors.secondaryText)
                }
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.dismissRenameLayout() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(isSaving)
                    Button("Rename", action: rename)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canRename)
                }
            }
            .padding(20)
            .frame(width: 380)
            .interactiveDismissDisabled(isSaving)
            .onAppear { isFocused = true }
        }

        private func rename() {
            guard canRename else { return }
            let name = name
            Task { await model.renameLayout(to: name) }
        }
    }
#endif
