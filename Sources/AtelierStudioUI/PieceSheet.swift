#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import SwiftUI
    import UniformTypeIdentifiers

    /// The piece sheet: the form in inches or centimeters, each field a model proposed tinted with a Confirm button
    /// until the owner confirms it; the paste area, whose description one counted call reads; the model's drop target
    /// and its check; and Save, which waits until the form validates.
    struct PieceSheet: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.PieceSheetState
        @State private var description = ""
        @AppStorage("pieceExtractionModel") private var extractionModel = ""
        @State private var isTargeted = false
        @State private var pageAddress = ""

        private var form: PieceForm { state.form }
        private var problems: [PieceForm.Field: String] {
            if case .failure(let problems) = form.validated() { return problems.byField }
            return [:]
        }

        var body: some View {
            if let retexture = model.retexture, case .piece(let id) = retexture.target, id == state.pieceID {
                RetextureView(model: model, state: retexture)
                    .padding(20)
                    .frame(width: 520, alignment: .leading)
            } else {
                content
            }
        }

        private var content: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(state.pieceID == nil ? "New Piece" : "Edit Piece")
                    .font(.title3.weight(.semibold))
                HStack(alignment: .top, spacing: 18) {
                    fields.frame(width: 380)
                    // The column scrolls when it is taller than the window leaves room for, as wall art's crop under
                    // the model and the style makes it, so Save stays on screen (decision 1200).
                    // A crop proposed, on opening or later, is scrolled into view.
                    ScrollViewReader { reader in
                        ScrollView(.vertical) {
                            VStack(alignment: .leading, spacing: 12) {
                                if model.canExtract { pasteArea }
                                modelArea
                                // The piece's style (decisions 1060 and 1066), for a piece already in the catalog.
                                if let id = state.pieceID, let piece = model.pieces.first(where: { $0.id == id }) {
                                    PieceStyleArea(model: model, piece: piece)
                                }
                                // A rug's or wall art's image (decisions 827 and 1198), and any image or crop left on
                                // a piece whose kind changed.
                                if Piece.imageKinds.contains(form.kind) || state.surfaceImage != nil
                                    || state.art != nil
                                {
                                    imageArea.id(Self.imageAreaID)
                                }
                            }
                            .frame(width: 300)
                            // The points around it keep a field's border and focus ring from being cut off.
                            .padding(.vertical, 2)
                            .padding(.leading, 2)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .onAppear { if state.art != nil { reader.scrollTo(Self.imageAreaID, anchor: .bottom) } }
                        .onChange(of: state.art?.chosen) { _, chosen in
                            if chosen != nil { reader.scrollTo(Self.imageAreaID, anchor: .bottom) }
                        }
                    }
                    .frame(width: 316)
                }
                if let id = state.pieceID, let piece = model.pieces.first(where: { $0.id == id }),
                    let words = model.suggestionOriginWords(of: piece)
                {
                    Text(words).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let problem = state.saveProblem {
                    Text(problem).font(.callout).foregroundStyle(colors.hard)
                }
                HStack {
                    // Away from Save, and only for a piece already in the catalog (decision 665).
                    if let id = state.pieceID {
                        Button("Delete Piece…", role: .destructive) { model.requestPieceDeletion(id) }
                            .disabled(!model.canDeletePiece(id))
                    }
                    Spacer()
                    // Every proposed field at once; the fields stay as proposed, their marks go (decision 705).
                    if !form.proposed.isEmpty {
                        Button("Confirm All (\(form.proposed.count))") { model.updateForm { $0.confirmAll() } }
                            .help("Confirm every field the model proposed, as they stand")
                    }
                    Button("Cancel", role: .cancel) { model.dismissPieceSheet() }
                        .keyboardShortcut(.cancelAction)
                        // Not while Save stores the crop, which would leave its file unnamed (decision 1198).
                        .disabled(state.isSaving)
                    Button("Save") { Task { await model.savePieceSheet() } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(
                            !problems.isEmpty || state.isExtracting || state.isAttaching || state.isSaving
                                || state.artRequest != nil)
                }
            }
            .padding(20)
            .modifier(PieceDeletionDialog(model: model, onPieceSheet: true))
        }

        // MARK: Image

        /// The image area's identity in the right column's scroll view.
        private static let imageAreaID = "piece-sheet-image"

        private var imageArea: some View {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeading("IMAGE")
                if let art = state.art {
                    // A wall art photo's crop, stored on Save (decision 1198).
                    ArtCropView(model: model, art: art, isEnabled: !state.isAttaching && !state.isSaving)
                    if let problem = state.imageProblem {
                        Text(problem).font(.caption).foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    storedImage
                }
                if state.artRequest != nil {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(PieceSheetText.readingPhoto).font(.caption).foregroundStyle(colors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }

        /// The stored image, a rug's or wall art's: Turn turns it, and a photo dropped on wall art opens the crop.
        private var storedImage: some View {
            VStack(alignment: .leading, spacing: 6) {
                SurfaceImageControl(
                    image: state.surfaceImage,
                    thumbnail: state.surfaceImage.flatMap {
                        model.surfaceImageCache.image(for: $0, in: model.surfaceImageLibrary)
                    },
                    problem: state.imageProblem ?? model.surfaceImageProblem(state.surfaceImage),
                    isEnabled: !state.isAttaching && !state.isSaving,
                    onSource: { source in Task { await model.setPieceSheetImage(from: source) } },
                    onTurn: { model.turnPieceSheetImage() },
                    onRemove: { model.removePieceSheetImage() })
                if let note = model.pieceSheetImageNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note = model.pieceSheetArtAspectNote {
                    Label(note, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(colors.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        // MARK: Fields

        private var fields: some View {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 6) {
                row(.name, "Name") { textField(.name, "Name") }
                row(.maker, "Maker") { textField(.maker, "Maker") }
                row(.kind, "Kind") {
                    Picker("Kind", selection: kindBinding) {
                        ForEach(FurnitureKindSymbol.alphabetized(FurnitureKind.allCases), id: \.self) { kind in
                            Label(InspectorText.kind(kind), systemImage: FurnitureKindSymbol.name(for: kind)).tag(kind)
                        }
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
                row(.price, "Price") { textField(.price, "$1,899") }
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
                                    .fill(form.proposed.contains(field) ? colors.accent.opacity(0.18) : .clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(form.proposed.contains(field) ? colors.accent : .clear, lineWidth: 2))
                        if form.proposed.contains(field) {
                            Button("Confirm") { model.updateForm { $0.confirm(field) } }
                                .controlSize(.small)
                                .help("Proposed by the model from the description; confirm it, or type over it")
                        }
                    }
                    if field == .height, form.heightUnconfirmed {
                        HStack(spacing: 6) {
                            Text("Not measured yet; measure it.")
                                .font(.caption)
                                .foregroundStyle(colors.soft)
                            Button("Confirm") { model.updateForm { $0.confirmHeight() } }
                                .controlSize(.small)
                                .help(
                                    "The height was never measured; confirm it as it stands, or type the measured one")
                        }
                    }
                    if let problem = problems[field], !(problem == PieceFormProblems.confirmProposed) {
                        Text(problem).font(.caption).foregroundStyle(colors.hard)
                    } else if let warning = form.warnings[field] {
                        Text(warning).font(.caption).foregroundStyle(colors.soft)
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
                SectionHeading("PRODUCT DESCRIPTION")
                TextEditor(text: $description)
                    .font(.callout)
                    .frame(height: 120)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
                HStack {
                    Picker("Model", selection: modelBinding) {
                        ForEach(model.extractionModelNames, id: \.self) {
                            Text(ModelNameText.readable($0, among: model.extractionModelNames)).tag($0)
                        }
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
                // A saved piece's page is not read again from its sheet (decision 2008).
                if model.listingServices != nil, state.pieceID == nil {
                    HStack {
                        TextField("Product page", text: $pageAddress, prompt: Text("https://"))
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .onChange(of: pageAddress) {
                                if model.pieceSheet?.pageProblem != nil { model.pieceSheet?.pageProblem = nil }
                            }
                        Button("Read Page") { model.readListingFromPieceSheet(address: pageAddress) }
                            .controlSize(.small)
                            .disabled(
                                state.readPageBlock != nil
                                    || pageAddress.trimmingCharacters(in: .whitespaces).isEmpty
                            )
                            .help(
                                "Reads the page for its fields and its model, as Add from Product Page… does. The import "
                                    + "takes this sheet's place, and what you typed here is not kept.")
                    }
                    if let block = state.readPageBlock {
                        Text(block).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let problem = state.pageProblem {
                        Text(problem).font(.caption).foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
                SectionHeading("3D MODEL") {
                    Button("Import Capture…") { CapturePanel.run(model) }
                        .controlSize(.small)
                        .disabled(!model.canImportCapture)
                        .help("Make this piece's model from an object capture, a folder of photos or a .usdz")
                }
                if state.pendingModel != nil || state.pieceID != nil {
                    modelPicture
                }
                if let pending = state.pendingModel {
                    pendingModelView(pending)
                    if let note = model.pieceSheetModelNote {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if let id = state.pieceID {
                    let piece = model.pieces.first { $0.id == id }
                    // A model a save or a drop is still adding counts, whichever sheet started it (decision 2012).
                    let isAttaching = state.isAttaching || model.isAttachingModel(to: id)
                    VStack(spacing: 4) {
                        if isAttaching {
                            ProgressView().controlSize(.small)
                            Text(PieceSheetText.attaching).font(.caption).foregroundStyle(.secondary)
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
                            .foregroundStyle(isTargeted ? colors.accent : Color.secondary.opacity(0.5))
                    )
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let url = urls.first, !state.isSaving else { return false }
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
                                .foregroundStyle(colors.soft)
                        }
                        if check.convertedFromZUp {
                            Text("Turned from Z up to Y up; check which way it faces.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        heavyNote(check.triangles)
                    }
                    if let problem = state.modelProblem {
                        Text(problem).font(.caption).foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let problem = model.attachProblems[id] {
                        let isKept = model.attachRetries[id] != nil
                        let words =
                            piece?.modelFile == nil && !isKept ? PieceSheetText.attachProblem(problem) : problem
                        Label(words, systemImage: "exclamationmark.triangle.fill").font(.caption)
                            .foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                        if isKept {
                            Button("Try Again") { model.retryAttach(of: id) }
                                .controlSize(.small)
                                .disabled(model.attachesUnderWay > 0 || isAttaching)
                                .help("Attach the captured model again; it is kept until Drawing Room quits")
                        }
                    }
                    if state.savedModel != nil, piece?.modelFile == nil, !isAttaching {
                        Text(PieceSheetText.savedModelLine).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Use the Saved Model…") { model.useSavedModel() }
                            .controlSize(.small)
                            .disabled(!model.canImportCapture)
                    }
                    if let piece, piece.modelFile != nil {
                        // Wall art's picture is drawn over its model (decisions 1193 and 1198).
                        if let note = model.pieceSheetModelNote {
                            Text(note).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let line = PieceSheetText.finishLine(piece) {
                            Text(line).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 8) {
                            Button("Remove Model") { try? model.detachModel(from: id) }
                                .disabled(isAttaching)
                            if model.canRetexturePiece(id) {
                                Button("Retexture with Tripo…") { model.retexturePiece(id) }
                                    .help("Not right? Have Tripo paint the textures instead, paid, and compare the two")
                            }
                        }
                        .controlSize(.small)
                    }
                } else {
                    Text("Import a capture, or save the piece and drop a .usdz model on it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .task(id: model.pieceSheetModelKey) { model.drawPieceSheetPreview() }
        }

        /// The model as the house has it, on the floor with its front arrow, drawn off the main actor with its textures
        /// (decision 682); a placeholder while it draws, and when there is no model.
        private var modelPicture: some View {
            let preview = model.pieceSheetPreview
            let size = StudioModel.pieceSheetPreviewSize
            let image = preview?.key == model.pieceSheetModelKey ? preview?.image : nil
            return ZStack {
                RoundedRectangle(cornerRadius: 8).fill(PieceSheet.modelBackdrop(isDrawn: image != nil, colors))
                if let image {
                    Image(decorative: image, scale: 2).resizable().scaledToFit()
                        .accessibilityLabel("The piece's model")
                } else if preview?.isDrawing == true || state.isAttaching {
                    ProgressView().controlSize(.small)
                } else {
                    VStack(spacing: 4) {
                        Image(systemName: "cube").font(.title2)
                        Text(preview == nil ? "No model" : "The model could not be drawn").font(.caption)
                    }
                    .foregroundStyle(colors.secondaryText)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }

        /// What is behind the model: the light gray `ModelPreview` draws it on, or, with nothing drawn, the card's own
        /// fill, which follows the window's appearance (decisions 2087 and 2124).
        static func modelBackdrop(isDrawn: Bool, _ colors: StudioColors) -> Color {
            isDrawn ? Color(white: 0.93) : colors.card
        }

        /// What a model with many triangles costs, however it came to the piece (decision 1782).
        @ViewBuilder private func heavyNote(_ triangles: Int) -> some View {
            if let note = LevelsOfDetail.heavyNote(triangles: triangles) {
                Text(note).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        /// A model imported for this sheet, attached when the piece is saved (decision 427).
        private func pendingModelView(_ pending: StudioModel.PendingModel) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                Label(PieceSheetText.pendingLine(pending), systemImage: "cube")
                    .font(.callout)
                // A model made from a photo measures nothing real (decision 2103).
                if !pending.isFromPhoto { Text("Measures \(PieceText.size(pending.size))").font(.caption) }
                if let full = pending.fullBytes {
                    Text(
                        "Full-detail model kept for Quick Look and AirDrop: "
                            + ByteCountFormatter.string(fromByteCount: full, countStyle: .file)
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if pending.isPhoneModel {
                    Text("The iPhone's own lower-detail model.").font(.caption).foregroundStyle(.secondary)
                }
                heavyNote(pending.triangles)
                if pending.outline == nil {
                    Text("No outline could be traced, so the plan draws its box.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Saved with the piece.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    /// The piece sheet's STYLE section (decisions 1060, 1066, 1069 and 1399): the reading in force as a settled result,
    /// where it came from and what it does, then controls named for the state: the owner's marks per style, the way back
    /// to the judge's reading, and the judge, which asks for its model first when none is chosen.
    struct PieceStyleArea: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let piece: Piece

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeading("STYLE")
                VStack(alignment: .leading, spacing: 3) {
                    if let style = piece.style {
                        Text(PieceStyleText.headline(style, profiles: model.pieceStyleProfiles))
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(colors.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if let also = PieceStyleText.alsoLine(style, profiles: model.pieceStyleProfiles) {
                            caption(also)
                        }
                        caption(PieceStyleText.origin(style))
                    } else {
                        Text(PieceStyleText.noStyle)
                            .font(.callout)
                            .foregroundStyle(colors.secondaryText)
                    }
                    caption(PieceStyleText.effect).help(PieceStyleText.effectHelp)
                }
                controls
                if model.judgingPieceIDs.contains(piece.id) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Judging…").font(.caption).foregroundStyle(colors.secondaryText)
                    }
                }
                if let unusable = model.unusableStyleJudgeModel {
                    Text(unusable)
                        .font(.caption)
                        .foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note = model.pieceStyleNotes[piece.id] {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .onAppear { model.refreshStyleJudgeModel() }
            // A model chosen or cleared in Settings shows here at once (decision 1076).
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
                model.refreshStyleJudgeModel()
            }
        }

        private func caption(_ words: String) -> some View {
            Text(words)
                .font(.caption)
                .foregroundStyle(colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }

        /// With no reading the judge comes first, the main control; over a reading nothing needs doing, so every
        /// control is quiet (decision 1399).
        @ViewBuilder
        private var controls: some View {
            if piece.style == nil {
                HStack(spacing: 8) {
                    judgeControl.buttonStyle(.borderedProminent)
                    choiceMenu
                }
            } else {
                // One row when it fits, else the way back to the judge's reading on a row of its own.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        choiceMenu
                        clearButton
                        Spacer(minLength: 0)
                        judgeControl
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            choiceMenu
                            Spacer(minLength: 0)
                            judgeControl
                        }
                        clearButton
                    }
                }
                .buttonStyle(.borderless)
            }
        }

        @ViewBuilder
        private var clearButton: some View {
            if let clear = PieceStyleText.clearLabel(piece.style) {
                Button(clear) { model.clearPieceStyleChoice(of: piece.id) }
                    .controlSize(.small)
                    .fixedSize()
                    .help("Remove your choice; the judge's reading, if any, shows again")
            }
        }

        /// One submenu per style, marking it typical, compatible or neither; the owner's choice wins over the judge's.
        private var choiceMenu: some View {
            Menu(PieceStyleText.changeLabel(piece.style)) {
                ForEach(model.pieceStyleProfiles, id: \.id) { profile in
                    let verdict = piece.style?.verdict(for: profile.id)
                    Menu(
                        PieceStyleText.title(of: profile, starts: true)
                            + (verdict == .typical ? " — typical" : verdict == .compatible ? " — compatible" : "")
                    ) {
                        Button("Typical") { model.markPieceStyle(profile.id, as: .typical, of: piece.id) }
                        Button("Compatible") { model.markPieceStyle(profile.id, as: .compatible, of: piece.id) }
                        Button("Neither") { model.markPieceStyle(profile.id, as: nil, of: piece.id) }
                    }
                }
            }
            .controlSize(.small)
            .fixedSize()
            .help("Mark the styles this piece is typical of or compatible with. Your choice always wins.")
        }

        @ViewBuilder
        private var judgeControl: some View {
            let block = model.judgeStyleBlock(for: piece.id)
            if let chosen = model.chosenStyleJudgeModel {
                Button(PieceStyleText.judgeLabel(piece.style, asksForModel: false)) {
                    model.judgePieceStyle(piece.id)
                }
                .controlSize(.small)
                .disabled(block != nil)
                .help(
                    block
                        ?? "Ask \(ModelNameText.readable(chosen)) for this piece's style: one model call, counted "
                        + "in the ledger.")
            } else {
                // No model chosen yet: the judge's control asks for one first, and the choice is kept (decision 1069).
                Menu(PieceStyleText.judgeLabel(piece.style, asksForModel: true)) {
                    Section("Judge with") {
                        ForEach(model.styleJudgeModelNames, id: \.self) { name in
                            Button(ModelNameText.readable(name)) {
                                model.judgePieceStyle(piece.id, modelName: name)
                            }
                        }
                    }
                }
                .controlSize(.small)
                .fixedSize()
                .disabled(block != nil || model.styleJudgeModelNames.isEmpty)
                .help(
                    block
                        ?? "Choose the model that judges styles; it is kept in Settings. Each judgment is one model "
                        + "call, counted in the ledger.")
            }
        }
    }

    /// The piece sheet's words for a model imported from a capture (decision 427).
    enum PieceSheetText {
        /// What a sheet back from a capture says of a description that was being read (decision 2007).
        static let readingStopped =
            "The description was not read: placing the model stopped it. Paste it again and choose Read Description."

        /// Why Read Page waits on a new piece with a model or a picture (decision 2008).
        static let pageWouldReplaceModel =
            "This sheet has a model that is not saved yet, and the page's import would replace it. Save the piece first."
        static let pageWouldReplacePicture =
            "This sheet has a picture that is not saved yet, and the page's import would replace it. Save the piece first, "
            + "or remove the picture."

        /// A photo entered and not read yet, which Save waits for (decision 2009).
        static let readingPhoto = "Reading the photo. Save waits for it."
        static let photoStillRead = "The photo is still being read. Save again in a moment."

        /// A model being added to the piece, which another one waits for (decision 2012).
        static let attaching = "Adding a model. Drop another once it is in."

        /// Why a model dropped on a piece is refused while another is being added to it (decision 2012).
        static let stillAttaching =
            "A model is still being added to this piece. Drop this one again once that one is in."

        /// Why the style judge gave no reading (decision 1062).
        static func judgeFailure(_ kind: JudgeErrorKind) -> String {
            switch kind {
            case .answer: "The judge's answer did not name a verdict for every style; judge it again."
            case .rateLimited, .quotaLimitReached, .serviceUnavailable, .concurrentRequests:
                "The judge's model is busy or at its limit; judge it again later."
            case .network: "The judge's model could not be reached; judge it again."
            case .setup:
                "The judge's model could not be started, perhaps because it is signed out, or the piece's model could "
                    + "not be drawn. Settings > Accounts shows Claude's sign-in; then judge it again."
            case .other: "The judge gave no reading; judge it again."
            }
        }

        /// What the piece's model wears: the Mac's finish of the page's fabric and legs, or a retexture kept in its
        /// place (decision 568); `nil` for neither.
        static func finishLine(_ piece: Piece) -> String? {
            if let record = piece.retexture { return RetextureText.keptLine(record) }
            let finishes = piece.finishes ?? []
            guard !finishes.isEmpty else { return nil }
            let parts = finishes.map { finish in
                finish.part == .legs ? "\(finish.optionValue.lowercased()) legs" : finish.optionValue
            }
            return "Finished on the Mac: " + parts.joined(separator: ", ") + "."
        }

        /// Why Save refuses a piece whose page model its size would stretch past what saving allows (decision 835):
        /// the piece is not saved, so it is never left linked to a model it lacks.
        static func stretchedSave(_ stretch: PieceModelNormalizer.Stretch) -> String {
            "The model at its turn does not fit this size: fitting it would make it " + stretch.words
                + " as it was made. Check the width and depth, or press Cancel and place the model again with its "
                + "front toward the arrow."
        }

        /// Why Save stopped for a piece deleted while its sheet was open (decision 835).
        static let deletedMeanwhile =
            "This piece was deleted while its sheet was open. Save again to add it as a new piece, or Cancel."

        /// Why Save stopped for a piece given a model while its sheet was open (decision 835).
        static let gainedModelMeanwhile =
            "This piece was given a model while its sheet was open. Save again to replace that model with this one, "
            + "or Cancel to keep it."

        /// Why Save stopped for a piece whose `fields` were changed while its sheet was open, to other values than the
        /// sheet's (decision 1564).
        static func changedMeanwhile(_ fields: [String]) -> String {
            let names = fields.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
            return "This piece's \(names) \(fields.count == 1 ? "was" : "were") changed while its sheet was open. Save "
                + "again to use what the sheet has, or Cancel to keep the change."
        }

        /// What a piece whose model did not attach says until one does (decision 835).
        static func attachProblem(_ reason: String) -> String {
            "\(reason) Use the Saved Model… to place it again."
        }

        /// What a capture's model that did not attach adds to its notice (decision 1852).
        static let attachKept = "The model is kept until Drawing Room quits: open the piece and choose Try Again."

        /// What a piece linked to a saved model it lacks is offered (decision 835).
        static let savedModelLine =
            "A model for this product is already saved, but this piece does not have it. Place it to add it."

        static func pendingLine(_ pending: StudioModel.PendingModel) -> String {
            let size = ByteCountFormatter.string(fromByteCount: pending.workingBytes, countStyle: .file)
            if pending.isFromPhoto { return "Model from your photo, \(size)" }
            return pending.isPhoneModel ? "The iPhone's model, \(size)" : "Model from the capture, \(size)"
        }
    }
#endif
