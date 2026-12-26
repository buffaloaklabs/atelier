#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// A new layout's name and what it starts from; Return adds it (decision 1863).
    struct NewLayoutSheet: View {
        let model: StudioModel
        @State private var name: String
        @State private var source: String?
        /// The name last proposed; while the field still holds it, another start proposes another.
        @State private var proposed: String
        @FocusState private var isFocused: Bool
        @Environment(\.studioColors) private var colors

        init(model: StudioModel, source: String?) {
            self.model = model
            let proposal = NewLayoutSheet.proposal(model, copying: source)
            _source = State(initialValue: source)
            _name = State(initialValue: proposal)
            _proposed = State(initialValue: proposal)
        }

        /// A free name, clear of what each layout is called and was first named.
        static func proposal(_ model: StudioModel, copying source: String?) -> String {
            LayoutNaming.suggestion(
                copying: source.map { model.layoutName($0) }, taken: model.layoutNames + model.variants.map(\.id))
        }

        private var isSaving: Bool { model.newLayout?.isSaving == true }
        private var problem: String? { isSaving ? nil : model.layoutNameProblem(name) }
        private var canAdd: Bool { !isSaving && problem == nil && !LayoutNaming.trimmed(name).isEmpty }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("New Layout")
                    .font(.headline)
                    .foregroundStyle(colors.text)
                Form {
                    Picker("Start from:", selection: $source) {
                        ForEach(model.variants) { variant in
                            Text("A copy of \(model.layoutName(variant.id))").tag(Optional(variant.id))
                        }
                        Divider()
                        Text("An empty room").tag(String?.none)
                    }
                    TextField("Name:", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .focused($isFocused)
                        .onSubmit(add)
                }
                .disabled(isSaving)
                if let message = problem ?? model.newLayout?.error {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.dismissNewLayout() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(isSaving)
                    Button("Add", action: add)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canAdd)
                }
            }
            .padding(20)
            .frame(width: 380)
            .interactiveDismissDisabled(isSaving)
            .onAppear { isFocused = true }
            .onChange(of: source) {
                let proposal = NewLayoutSheet.proposal(model, copying: source)
                if name == proposed { name = proposal }
                proposed = proposal
            }
        }

        private func add() {
            guard canAdd else { return }
            let (name, source) = (name, source)
            Task { await model.addLayout(named: name, copying: source) }
        }
    }
#endif
