#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// The sidebar's PIECES section: the house's catalog by status (owned, chosen, considering), each piece with its
    /// kind, its size in feet and inches, a model badge and where it is placed. A double click opens the piece, and a
    /// `.usdz` dropped on a row attaches it.
    struct PiecesSection: View {
        @Bindable var model: StudioModel

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text("Pieces")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("New Piece", systemImage: "plus") { model.openNewPiece() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("New Piece (⇧⌘N)")
                }
                .padding(.horizontal, 8)
                .padding(.top, 14)
                .padding(.bottom, 4)
                Picker("Show", selection: $model.piecesFilter) {
                    Text("All").tag(StudioModel.PiecesFilter.all)
                    Text("Chosen").tag(StudioModel.PiecesFilter.chosen)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
                if model.pieceGroups.isEmpty {
                    Text(model.piecesFilter == .chosen ? "No chosen pieces yet." : "No pieces yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                }
                ForEach(model.pieceGroups, id: \.status) { group in
                    Text(PiecesSection.title(group.status))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                        .padding(.top, 6)
                    ForEach(group.pieces) { piece in
                        PieceRow(model: model, piece: piece)
                    }
                }
            }
        }

        static func title(_ status: Piece.Status) -> String {
            switch status {
            case .owned: "OWNED"
            case .chosen: "CHOSEN"
            case .considering: "CONSIDERING"
            }
        }
    }

    /// One piece in the sidebar.
    private struct PieceRow: View {
        let model: StudioModel
        let piece: Piece
        @State private var isTargeted = false

        var body: some View {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "sofa")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(piece.name).lineLimit(1).truncationMode(.middle)
                        badge
                    }
                    Text("\(InspectorText.kind(piece.kind)) · \(PieceText.size(piece.size))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(PiecePlacements.summary(model.piecePlacements[piece.id] ?? []))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 5).fill(isTargeted ? Color.accentColor.opacity(0.2) : .clear))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.openPiece(piece.id) }
            .help("Double-click to edit; drop a .usdz model here to attach it")
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: { $0.pathExtension.lowercased() == "usdz" }) else { return false }
                Task { await model.attachModel(from: url, to: piece.id) }
                return true
            } isTargeted: {
                isTargeted = $0
            }
        }

        @ViewBuilder
        private var badge: some View {
            if piece.modelFile != nil {
                switch model.modelChecks[piece.id] {
                case .success(let check) where check.isFlagged:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .help("Its model's size differs from the piece's: " + check.differences.joined(separator: "; "))
                case .failure(let error):
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .help(error.description)
                default:
                    Image(systemName: "cube")
                        .foregroundStyle(.secondary)
                        .help("Has a 3D model")
                }
            }
        }
    }

    /// A piece's numbers in words.
    enum PieceText {
        /// `W × D × H` in feet and inches.
        static func size(_ size: ItemSize) -> String {
            [size.width, size.depth, size.height].map(Length.feetAndInches).joined(separator: " × ")
        }

        static func status(_ status: Piece.Status) -> String {
            switch status {
            case .considering: "Considering"
            case .chosen: "Chosen"
            case .owned: "Owned"
            }
        }
    }
#endif
