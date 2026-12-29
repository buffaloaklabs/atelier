#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The piece picker (concept D's check of a piece against every layout): the catalog's pieces of the selected
    /// item's kind as columns over the room's layouts as rows. Each cell is a small plan of the layout with the piece
    /// in place, the item outlined, and its verdict, measured by `PieceFit` off the main actor; a spinner until it
    /// lands.
    /// Under each column, for the active layout: Use, and Use and Move Others when repair made room.
    struct PiecePicker: View {
        /// As tall as its one line with no piece to show, else as the window allows (decision 1910).
        private struct PickerHeight: ViewModifier {
            let isEmpty: Bool

            func body(content: Content) -> some View {
                if isEmpty { content } else { content.sheetHeight(640) }
            }
        }

        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.PiecePickerState

        static let cellWidth: CGFloat = 190
        static let rowHeaderWidth: CGFloat = 130

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Choose a Piece for \(state.itemID)").font(.title3.weight(.semibold))
                    if state.isChecking { ProgressView().controlSize(.small) }
                    Spacer()
                }
                if state.pieces.isEmpty {
                    Text(
                        "The catalog has no \(InspectorText.kind(state.kind).lowercased()) yet. Add one with New Piece."
                    )
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 360, minHeight: 80)
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 10) {
                            GridRow {
                                Color.clear.frame(width: PiecePicker.rowHeaderWidth, height: 1)
                                ForEach(state.pieces) { piece in header(piece) }
                            }
                            ForEach(state.variants, id: \.self) { variant in
                                GridRow {
                                    rowHeader(variant)
                                    ForEach(state.pieces) { piece in
                                        cell(StudioModel.CellKey(variant: variant, pieceID: piece.id))
                                    }
                                }
                            }
                        }
                        .padding(2)
                    }
                    .frame(minHeight: 300, idealHeight: 560)
                }
                HStack {
                    Spacer()
                    Button("Close") { model.closePiecePicker() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(18)
            .frame(width: width)
            .modifier(PickerHeight(isEmpty: state.pieces.isEmpty))
        }

        /// Wide enough for every column, up to a window's width; the grid scrolls past that.
        private var width: CGFloat {
            let columns = CGFloat(max(state.pieces.count, 1))
            let grid = PiecePicker.rowHeaderWidth + columns * (PiecePicker.cellWidth + 10) + 40
            return min(max(grid, 560), 1280)
        }

        private func header(_ piece: Piece) -> some View {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(piece.name).font(.headline).lineLimit(1)
                    if piece.modelFile != nil { Image(systemName: "cube").foregroundStyle(.secondary) }
                }
                Text(PieceText.size(piece.size)).font(.caption).monospacedDigit()
                Text(PieceText.status(piece.status)).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Button("Use") { Task { await model.usePiece(piece.id) } }
                        .controlSize(.small)
                        .help("Put this piece on \(state.itemID) in the layout being edited, whatever its verdict")
                    if let active = model.activeVariant,
                        case .fitsAfterMoving = state.cells[StudioModel.CellKey(variant: active, pieceID: piece.id)]?
                            .verdict
                    {
                        Button("Use and Move Others") { Task { await model.usePieceAndMoveOthers(piece.id) } }
                            .controlSize(.small)
                            .help("Put this piece on \(state.itemID) and make the moves repair found")
                    }
                }
            }
            .frame(width: PiecePicker.cellWidth, alignment: .leading)
        }

        private func rowHeader(_ variant: String) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.layoutName(variant)).font(.callout.weight(.medium)).lineLimit(2).truncationMode(.middle)
                if variant == model.activeVariant {
                    Text("Editing").font(.caption2).foregroundStyle(.secondary)
                }
                if let entry = model.variants.first(where: { $0.id == variant }) {
                    Text(String(format: "%.2f", entry.softScore) + (entry.isValid ? "" : " · invalid"))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(entry.isValid ? Color.secondary : colors.hard)
                    if let style = entry.profileID {
                        Text(style).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: PiecePicker.rowHeaderWidth, alignment: .leading)
        }

        @ViewBuilder
        private func cell(_ key: StudioModel.CellKey) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                if let cell = state.cells[key] {
                    PieceCellPlan(cell: cell, scene: state.scenes[key])
                        .frame(width: PiecePicker.cellWidth, height: 130)
                    Text(PieceFitText.verdict(cell))
                        .help(PiecePicker.reason(cell.verdict))
                        .font(.caption)
                        .foregroundStyle(PiecePicker.color(cell.verdict, colors: colors))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ProgressView().controlSize(.small)
                        .frame(width: PiecePicker.cellWidth, height: 130)
                    Text("Checking…").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: PiecePicker.cellWidth, alignment: .leading)
        }

        /// The longer reason behind a verdict, as help; empty for most.
        static func reason(_ verdict: PieceFitCell.Verdict) -> String {
            if case .cannotPlace(let reason) = verdict { return reason }
            return ""
        }

        static func color(_ verdict: PieceFitCell.Verdict, colors: StudioColors) -> Color {
            switch verdict {
            case .fits, .fitsAfterMoving: colors.done
            case .doesNotFit, .tooTall: colors.hard
            case .notCheckedFully, .layoutAlreadyFails, .noItem, .itemLocked, .cannotPlace: .secondary
            }
        }
    }

    /// A cell's plan: the layout with the piece in place, drawn as a thumbnail with its hard failures, the item
    /// outlined in the accent color.
    private struct PieceCellPlan: View {
        @Environment(\.studioColors) private var colors
        let cell: PieceFitCell
        let scene: PlanScene?

        var body: some View {
            if let scene {
                ZStack {
                    PlanCanvas(scene: scene, detail: .thumbnail)
                    Canvas { context, size in
                        guard let id = cell.itemID, let item = cell.layout.item(id) else { return }
                        let region = PlanPainter(scene: scene, detail: .thumbnail, theme: .light, drag: nil).region
                        let mapping = PlanMapping(scene: scene, size: size, region: region)
                        let points = item.footprint.corners.compactMap(mapping.viewPoint)
                        guard points.count == 4 else { return }
                        var path = Path()
                        path.addLines(points)
                        path.closeSubpath()
                        context.stroke(path, with: .color(colors.accent), lineWidth: 2)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
            }
        }
    }
#endif
