#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// The piece sheet: the form in inches or centimeters, each field a model proposed tinted with a Confirm button
    /// until the owner confirms it; the paste area, whose description one counted call reads; the model's drop target
    /// and its check; and Save, which waits until the form validates.
    struct PieceSheet: View {
        @Bindable var model: StudioModel
        let state: StudioModel.PieceSheetState
        @State private var description = ""
        @AppStorage("pieceExtractionModel") private var extractionModel = ""
        @State private var isTargeted = false

        private var form: PieceForm { state.form }
        private var problems: [PieceForm.Field: String] {
            if case .failure(let problems) = form.validated() { return problems.byField }
            return [:]
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(state.pieceID == nil ? "New Piece" : "Edit Piece")
                    .font(.title3.weight(.semibold))
                HStack(alignment: .top, spacing: 18) {
                    fields.frame(width: 380)
                    VStack(alignment: .leading, spacing: 12) {
                        if model.canExtract { pasteArea }
                        modelArea
                    }
                    .frame(width: 300)
                }
                if let problem = state.saveProblem {
                    Text(problem).font(.callout).foregroundStyle(.red)
                }
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.dismissPieceSheet() }
                        .keyboardShortcut(.cancelAction)
                    Button("Save") { try? model.savePiece() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!problems.isEmpty || state.isExtracting)
                }
            }
            .padding(20)
        }

        // MARK: Fields

        private var fields: some View {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 6) {
                row(.name, "Name") { textField(.name, "Name") }
                row(.maker, "Maker") { textField(.maker, "Maker") }
                row(.kind, "Kind") {
                    Picker("Kind", selection: kindBinding) {
                        ForEach(FurnitureKind.allCases, id: \.self) { Text(InspectorText.kind($0)).tag($0) }
                    }
                    .labelsHidden()
                }
                GridRow {
                    Text("Unit").foregroundStyle(.secondary)
                    Picker("Unit", selection: unitBinding) {
                        Text("Inches").tag(PieceForm.Unit.inches)
                        Text("Centimeters").tag(PieceForm.Unit.centimeters)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                row(.width, "Width") { textField(.width, unitHint) }
                row(.depth, "Depth") { textField(.depth, unitHint) }
                row(.height, "Height") { textField(.height, unitHint) }
                row(.productURL, "Product page") { textField(.productURL, "https://…") }
                row(.notes, "Notes") { textField(.notes, "Notes") }
                GridRow {
                    Text("Status").foregroundStyle(.secondary)
                    Picker("Status", selection: statusBinding) {
                        ForEach(Piece.Status.allCases, id: \.self) { Text(PieceText.status($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            .font(.callout)
        }

        private var unitHint: String { form.unit == .inches ? "inches, or 7′ 0″" : "cm, or 7′ 0″" }

        /// A field's row: its label, the control (tinted while proposed, with Confirm beside it), and under it a
        /// problem or a warning.
        private func row(_ field: PieceForm.Field, _ label: String, @ViewBuilder control: () -> some View)
            -> some View
        {
            GridRow {
                Text(label).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        control()
                            .padding(2)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(form.proposed.contains(field) ? Color.accentColor.opacity(0.18) : .clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(form.proposed.contains(field) ? Color.accentColor : .clear, lineWidth: 2))
                        if form.proposed.contains(field) {
                            Button("Confirm") { model.updateForm { $0.confirm(field) } }
                                .controlSize(.small)
                                .help("Proposed by the model from the description; confirm it, or type over it")
                        }
                    }
                    if let problem = problems[field], !(problem == PieceFormProblems.confirmProposed) {
                        Text(problem).font(.caption).foregroundStyle(.red)
                    } else if let warning = form.warnings[field] {
                        Text(warning).font(.caption).foregroundStyle(.orange)
                    }
                }
            }
        }

        private func textField(_ field: PieceForm.Field, _ prompt: String) -> some View {
            TextField(
                prompt,
                text: Binding(
                    get: { model.pieceSheet?.form.text(field) ?? "" },
                    // Only a real change confirms: a field taking focus writes its own text back.
                    set: { text in
                        guard text != model.pieceSheet?.form.text(field) else { return }
                        model.updateForm { $0.set(field, to: text) }
                    })
            )
            .textFieldStyle(.roundedBorder)
        }

        private var kindBinding: Binding<FurnitureKind> {
            Binding(get: { form.kind }, set: { kind in model.updateForm { $0.setKind(kind) } })
        }

        private var unitBinding: Binding<PieceForm.Unit> {
            Binding(get: { form.unit }, set: { unit in model.updateForm { $0.setUnit(unit) } })
        }

        private var statusBinding: Binding<Piece.Status> {
            Binding(get: { form.status }, set: { status in model.updateForm { $0.status = status } })
        }

        // MARK: Paste and extract

        private var pasteArea: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text("PRODUCT DESCRIPTION")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextEditor(text: $description)
                    .font(.callout)
                    .frame(height: 120)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
                HStack {
                    Picker("Model", selection: modelBinding) {
                        ForEach(model.extractionModelNames, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    Button("Read Description") {
                        let text = description
                        let name = modelBinding.wrappedValue
                        Task { await model.proposeFromDescription(text, modelName: name) }
                    }
                    .controlSize(.small)
                    .disabled(state.isExtracting || description.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("One counted model call; every value it proposes stays marked until you confirm it")
                    if state.isExtracting { ProgressView().controlSize(.small) }
                }
                ForEach(state.extractionNotes, id: \.self) { note in
                    Label(note, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        private var modelBinding: Binding<String> {
            Binding(
                get: {
                    let names = model.extractionModelNames
                    return names.contains(extractionModel) ? extractionModel : (names.first ?? "")
                },
                set: { extractionModel = $0 })
        }

        // MARK: The model

        private var modelArea: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text("3D MODEL")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                if let id = state.pieceID {
                    let piece = model.pieces.first { $0.id == id }
                    VStack(spacing: 4) {
                        if state.isAttaching {
                            ProgressView().controlSize(.small)
                        } else if piece?.modelFile != nil {
                            Label(piece?.modelFile ?? "", systemImage: "cube")
                        } else {
                            Text("Drop a .usdz model here").foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
                            .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary.opacity(0.5))
                    )
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let url = urls.first else { return false }
                        Task { await model.attachModel(from: url, to: id) }
                        return true
                    } isTargeted: {
                        isTargeted = $0
                    }
                    if let check = state.modelCheck {
                        Text("Model measures \(PieceText.size(check.bounds))")
                            .font(.caption)
                        ForEach(check.differences, id: \.self) { difference in
                            Label(difference, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        if check.convertedFromZUp {
                            Text("Turned from Z up to Y up; check which way it faces.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let problem = state.modelProblem {
                        Text(problem).font(.caption).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if piece?.modelFile != nil {
                        Button("Remove Model") { try? model.detachModel(from: id) }
                            .controlSize(.small)
                    }
                } else {
                    Text("Save the piece, then drop a .usdz model on it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
#endif
