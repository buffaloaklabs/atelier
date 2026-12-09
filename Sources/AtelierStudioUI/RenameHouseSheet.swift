#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The house's name in a text field, with Cancel and Rename; Return renames (decision 417).
    struct RenameHouseSheet: View {
        let model: StudioModel
        @State private var name: String
        @FocusState private var isFocused: Bool
        @Environment(\.studioColors) private var colors

        init(model: StudioModel, name: String) {
            self.model = model
            _name = State(initialValue: name)
        }

        static func canRename(_ name: String) -> Bool {
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Rename House")
                    .font(.headline)
                    .foregroundStyle(colors.text)
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                    .frame(width: 300)
                    .onSubmit(rename)
                if let error = model.houseRenameError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 300, alignment: .leading)
                }
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.dismissRenameHouse() }
                        .keyboardShortcut(.cancelAction)
                    Button("Rename", action: rename)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!RenameHouseSheet.canRename(name))
                }
            }
            .padding(20)
            .onAppear { isFocused = true }
        }

        private func rename() {
            guard RenameHouseSheet.canRename(name) else { return }
            let name = name
            Task { await model.renameHouse(to: name) }
        }
    }
#endif
