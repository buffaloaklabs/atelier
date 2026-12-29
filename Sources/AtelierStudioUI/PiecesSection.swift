#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// The sidebar's PIECES section: the house's catalog grouped by kind in disclosure sections (decision 901), each
    /// piece with its status dot, thumbnail (its kind's icon until one is ready; decision 1395), size in feet and
    /// inches, model badge and where it is placed. A double
    /// click opens the piece, a `.usdz` dropped on a row attaches it, a row dragged onto the plan places the piece, and
    /// a row's Add to Room puts it where the rules find room (decisions 490 and 492). The search field filters the pieces
    /// as it is typed in (decision 1416).
    struct PiecesSection: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors
        @State private var isTargeted = false

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                SectionHeading("Pieces") {
                    Menu {
                        Button("New Piece…") { model.openNewPiece() }
                            .disabled(!model.canOpenNewPiece)
                        Button("Import Capture…") { CapturePanel.run(model) }
                            .disabled(!model.canImportCapture)
                        Button("Add from Product Page…") { model.openListing() }
                            .disabled(!model.canAddFromProductPage)
                            .help(model.listingServices == nil ? "Not available in this build" : "")
                        Button(PhotoPieceText.command) { model.openPhotoPiece() }
                            .disabled(!model.canAddFromProductPage)
                            .help(model.listingServices == nil ? "Not available in this build" : "")
                        Divider()
                        // Every piece without a reading, after a question (decision 1396).
                        Button(JudgeAllStylesText.command) { Task { await model.requestJudgeAllStyles() } }
                            .disabled(!model.canJudgeAllStyles)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .foregroundStyle(colors.accent)
                    .help("New Piece (⇧⌘N), Import Capture…, Add from Product Page (⌥⌘N) or New Piece from a Photo…")
                    .accessibilityLabel("Add a Piece")
                }
                .padding(.horizontal, 8)
                .padding(.top, 14)
                .padding(.bottom, 8)
                if !model.pieces.isEmpty {
                    PieceSearchField(text: $model.pieceSearch)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 6)
                }
                // Judge Styles of All Pieces…'s progress, then its summary (decision 1396).
                if let run = model.judgeAllStyles {
                    JudgeAllStylesLine(model: model, run: run)
                }
                // iCloud's copies of the catalog or a model (decision 757).
                if !model.pieceConflictCopies.isEmpty {
                    ConflictCopyRow(copies: model.pieceConflictCopies)
                }
                Picker("Show", selection: $model.piecesFilter) {
                    Text("All").tag(StudioModel.PiecesFilter.all)
                    Text("Chosen").tag(StudioModel.PiecesFilter.chosen)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
                // Pages Send to Drawing Room captured, waiting to be imported (decision 506).
                if !model.waitingListings.isEmpty || !model.listingRows.isEmpty || model.unreadableWaitingCount > 0 {
                    WaitingListingsSection(model: model)
                }
                // Pieces saved from a suggestion's import, each offered for its item (decision 873).
                ForEach(model.savedSuggestions) { saved in
                    SavedSuggestionRow(model: model, saved: saved)
                }
                if model.pieceGroups.isEmpty {
                    Text(PieceSearch.emptyText(model.pieceSearch, chosenOnly: model.piecesFilter == .chosen))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                }
                if isTargeted {
                    Text("Drop to make a piece from this capture or model.")
                        .font(.caption)
                        .foregroundStyle(colors.accent)
                        .padding(.horizontal, 8)
                }
                ForEach(model.pieceGroups, id: \.kind) { group in
                    DisclosureGroup(
                        isExpanded: Binding(
                            get: { model.isKindGroupExpanded(group.kind) },
                            set: { model.setKindGroup(group.kind, expanded: $0) }
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(group.pieces) { piece in
                                PieceRow(model: model, piece: piece)
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            // One width for every symbol, so the titles line up; the title names the kind (decision 1418).
                            Image(systemName: FurnitureKindSymbol.name(for: group.kind))
                                .frame(width: 18)
                                .accessibilityHidden(true)
                            Text(group.title)
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(colors.secondaryText)
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
                }
            }
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in
                PiecesSection.importDropped(urls, into: model)
            } isTargeted: {
                isTargeted = $0
            }
        }

        /// A drop on the section, not on a piece's row: an object capture, a folder of photos or a `.usdz` becomes a new
        /// piece's model (decision 427). A row takes a `.usdz` dropped on it for that piece, as before.
        static func importDropped(_ urls: [URL], into model: StudioModel) -> Bool {
            guard let url = urls.first, model.canImportCapture else { return false }
            model.importCapture(from: url)
            return true
        }
    }

    /// A piece's 7 pt status mark, its shape and its color both telling it: owned a filled square in the text color,
    /// chosen a filled circle in the accent, considering a hollow ring (decision 1711).
    private struct GroupDot: View {
        let status: Piece.Status
        @Environment(\.studioColors) private var colors

        var body: some View {
            Group {
                switch status {
                case .owned: Rectangle().fill(colors.text)
                case .chosen: Circle().fill(colors.accent)
                case .considering: Circle().strokeBorder(colors.secondaryText, lineWidth: 1.5)
                }
            }
            .frame(width: 7, height: 7)
            .help(PieceText.status(status))
            .accessibilityLabel(PieceText.status(status))
        }
    }

    /// One piece in the sidebar.
    private struct PieceRow: View {
        let model: StudioModel
        let piece: Piece
        @State private var isTargeted = false
        @State private var isOnScreen = false
        @Environment(\.studioColors) private var colors

        var body: some View {
            HStack(alignment: .top, spacing: 6) {
                GroupDot(status: piece.status)
                    .padding(.top, 4)
                PieceThumbnailView(kind: piece.kind, thumbnail: model.pieceThumbnails.thumbnail(for: piece.id))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(piece.name).lineLimit(1).truncationMode(.middle)
                        badge
                    }
                    Text("\(InspectorText.kind(piece.kind)) · \(PieceText.size(piece.size))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text(PiecePlacements.summary(model.piecePlacements[piece.id] ?? []))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                        if let placement = (model.piecePlacements[piece.id] ?? []).first(where: \.isActive) {
                            Text(placement.itemID)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(colors.secondaryText)
                                .padding(.horizontal, 4)
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(colors.border, lineWidth: 1))
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 5).fill(isTargeted ? colors.accent.opacity(0.2) : .clear))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.openPiece(piece.id) }
            // Without a mouse (decision 1703).
            .focusable()
            .onKeyPress(.return) {
                model.openPiece(piece.id)
                return .handled
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.openPiece(piece.id) }
            .accessibilityActions {
                if model.canPlacePiece {
                    Button("Add to Room") { Task { await model.addPieceToRoom(piece.id) } }
                }
                if model.canDeletePiece(piece.id) {
                    Button("Delete Piece…") { model.requestPieceDeletion(piece.id) }
                }
            }
            .help(StandingHint.rowHelp)
            // Dragged onto the plan, the piece goes on the item of its kind under the drop, or stands there as a new
            // item (decision 490). The model learns the piece as the drag begins, since the canvas cannot read the
            // drag's data until the drop; the data is of a private type no other app's drag carries (decision 498).
            .onDrag {
                model.beginPieceDrag(piece.id)
                return PieceDrag.provider(for: piece.id)
            } preview: {
                PieceDragPreview(piece: piece, thumbnail: model.pieceThumbnails.thumbnail(for: piece.id))
            }
            .contextMenu {
                Button("Add to Room") { Task { await model.addPieceToRoom(piece.id) } }
                    .disabled(!model.canPlacePiece)
                // What Option does as the piece is dragged onto the plan (decision 1835).
                let supports = model.standingChoices(forPiece: piece.id)
                let builtIns = model.builtInChoices(forPiece: piece.id)
                Menu("Add on Top of") {
                    ForEach(supports, id: \.self) { id in
                        Button(id) { Task { await model.standPiece(piece.id, on: id) } }
                    }
                    if !builtIns.isEmpty {
                        Section(StandingMenuItems.builtIns) {
                            ForEach(builtIns, id: \.self) { id in
                                Button(id) { Task { await model.standPiece(piece.id, on: id) } }
                            }
                        }
                    }
                }
                .disabled(supports.isEmpty && builtIns.isEmpty)
                Button("Edit Piece…") { model.openPiece(piece.id) }
                Divider()
                Button("Delete Piece…", role: .destructive) { model.requestPieceDeletion(piece.id) }
                    .disabled(!model.canDeletePiece(piece.id))
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: { $0.pathExtension.lowercased() == "usdz" }) else { return false }
                Task { await model.attachModel(from: url, to: piece.id) }
                return true
            } isTargeted: {
                isTargeted = $0
            }
            // The thumbnail loads while the row is on screen, and again when the catalog is read again, so a model
            // dropped on the row is drawn anew (decision 1395).
            .onScrollVisibilityChange(threshold: 0.01) { isOnScreen = $0 }
            .task(id: ThumbnailRequest(piece: piece, revision: model.pieceThumbnails.revision, isOnScreen: isOnScreen))
            {
                guard isOnScreen else { return }
                await model.loadPieceThumbnail(piece)
            }
        }

        private var spokenLabel: String {
            let placements = PiecePlacements.summary(model.piecePlacements[piece.id] ?? [])
            return PieceText.spoken(piece, placements: placements, modelNote: modelNote)
        }

        /// What the badge says when the piece's model is wrong; `nil` when it is not.
        private var modelNote: String? {
            guard piece.modelFile != nil else { return nil }
            return switch model.modelChecks[piece.id] {
            case .success(let check) where check.isFlagged: "Its model's size differs from the piece's"
            case .failure(let error): error.description
            default: nil
            }
        }

        private struct ThumbnailRequest: Equatable {
            var piece: Piece
            var revision: Int
            var isOnScreen: Bool
        }

        @ViewBuilder
        private var badge: some View {
            if piece.modelFile != nil {
                switch model.modelChecks[piece.id] {
                case .success(let check) where check.isFlagged:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(colors.soft)
                        .help("Its model's size differs from the piece's: " + check.differences.joined(separator: "; "))
                case .failure(let error):
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(colors.soft)
                        .help(error.description)
                default:
                    Image(systemName: "cube")
                        .foregroundStyle(.secondary)
                        .help("Has a 3D model")
                }
            }
        }
    }

    /// A piece's 32-point thumbnail (decision 1395): its image or photo filling the square, its drawn model fitted
    /// into it, or its kind's symbol while none is ready and when it has none. Decorative: the row's words name the
    /// piece and its kind.
    struct PieceThumbnailView: View {
        static let side: CGFloat = 32
        let kind: FurnitureKind
        let thumbnail: PieceThumbnails.Thumbnail?
        var side: CGFloat = PieceThumbnailView.side
        @Environment(\.studioColors) private var colors

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
            ZStack {
                shape.fill(colors.card)
                if let thumbnail {
                    Image(decorative: thumbnail.image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: thumbnail.kind == .model ? .fit : .fill)
                        .frame(width: side, height: side)
                } else {
                    Image(systemName: FurnitureKindSymbol.name(for: kind))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay(shape.strokeBorder(colors.border, lineWidth: 1))
            .accessibilityHidden(true)
        }
    }

    /// What a piece dragged from the sidebar shows under the pointer: its thumbnail and its name.
    private struct PieceDragPreview: View {
        let piece: Piece
        let thumbnail: PieceThumbnails.Thumbnail?

        var body: some View {
            HStack(spacing: 6) {
                PieceThumbnailView(kind: piece.kind, thumbnail: thumbnail, side: 48)
                Text(piece.name).lineLimit(1)
            }
            .padding(6)
        }
    }

    /// The confirmation before a piece is deleted (decision 665): the question names the piece, the message says where
    /// it is placed and what becomes of those items, and Delete Piece is destructive. It is shown over the window, or
    /// over the piece sheet when the sheet asked, since a window's sheet covers what the window would show.
    struct PieceDeletionDialog: ViewModifier {
        @Bindable var model: StudioModel
        /// Whether this one is the piece sheet's, which shows while the sheet is up; the window's shows otherwise.
        let onPieceSheet: Bool

        private var isPresented: Binding<Bool> {
            Binding(
                get: { model.pendingPieceDeletion != nil && (model.pieceSheet != nil) == onPieceSheet },
                set: { if !$0 { model.pendingPieceDeletion = nil } })
        }

        func body(content: Content) -> some View {
            content.confirmationDialog(
                model.pieceDeletionText?.question ?? "", isPresented: isPresented,
                presenting: model.pendingPieceDeletion
            ) { id in
                Button("Delete Piece", role: .destructive) { Task { await model.deletePiece(id) } }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(model.pieceDeletionText?.message ?? "")
            }
        }
    }

    /// The open panel for Import Capture…: a Reality Composer object capture, a folder of photos or a `.usdz`,
    /// starting in Reality Composer's iCloud Drive folder when it exists (decision 427).
    enum CapturePanel {
        @MainActor static func run(_ model: StudioModel) {
            guard model.canImportCapture else { return }
            let panel = NSOpenPanel()
            panel.title = "Import Capture"
            panel.message = "Choose an object capture (.objcap), a folder of photos, or a .usdz model."
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
            // An `.objcap` is a package; it is chosen as a whole, not opened.
            panel.treatsFilePackagesAsDirectories = false
            panel.allowsMultipleSelection = false
            let folder = PieceCapture.realityComposerFolder()
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue {
                panel.directoryURL = folder
            }
            guard panel.runModal() == .OK, let url = panel.url else { return }
            model.importCapture(from: url)
        }
    }

    /// A piece's numbers in words.
    enum PieceText {
        /// `W × D × H` in feet and inches, or `W × D` for a rug too thin to have a height in them.
        static func size(_ size: ItemSize) -> String {
            SuggestionText.size(size)
        }

        /// A row for VoiceOver: "Harbor sofa, sofa, chosen, 7 feet by 3 feet by 2 feet 9 inches, In living-rect".
        static func spoken(_ piece: Piece, placements: String, modelNote: String?) -> String {
            let parts = [
                piece.name, InspectorText.kind(piece.kind).lowercased(), status(piece.status).lowercased(),
                SpokenText.lengths(in: size(piece.size)), placements, modelNote,
            ]
            return parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
        }

        static func status(_ status: Piece.Status) -> String {
            switch status {
            case .considering: "Considering"
            case .chosen: "Chosen"
            case .owned: "Owned"
            }
        }
    }

    /// What a piece row's drag carries (decision 498): the piece's ID as UTF-8, under a private type seen only in this
    /// process, so text or files dragged from elsewhere never look like a piece to the plan.
    enum PieceDrag {
        static let type = UTType(exportedAs: "com.buffaloak.atelier.piece-id", conformingTo: .data)

        static func provider(for pieceID: String) -> NSItemProvider {
            let provider = NSItemProvider()
            provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) {
                completion in
                completion(Data(pieceID.utf8), nil)
                return nil
            }
            return provider
        }
    }
#endif
