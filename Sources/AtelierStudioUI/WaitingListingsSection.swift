#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// "Waiting to import (n)" in the sidebar's PIECES: every import from a product page, pasted or sent from Safari,
    /// newest first (decisions 506 and 610). A row's icon is its state and the line under its name its step; clicking
    /// it opens its sheet at that step, or starts a waiting product. Nothing expires.
    struct WaitingListingsSection: View {
        let model: StudioModel
        @State private var isExpanded = true
        @Environment(\.studioColors) private var colors

        static func title(count: Int) -> String {
            "Waiting to import (\(count))"
        }

        /// A row's tooltip: the whole name, then what clicking does (decision 515).
        static func help(name: String, open: String) -> String {
            "\(name)\n\(open)"
        }

        var body: some View {
            let items = model.importItems
            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        ImportRowView(model: model, item: item)
                    }
                    if model.unreadableWaitingCount > 0 {
                        UnreadableWaitingRow(model: model)
                    }
                }
            } label: {
                Text(WaitingListingsSection.title(count: items.count))
                    .font(.system(size: 11.5, weight: .semibold))
                    // With the rows collapsed, the heading lights up for the row a sheet shrank into (decision 702).
                    .foregroundStyle(
                        !isExpanded && model.highlightedImportRowID != nil ? colors.accent : colors.secondaryText
                    )
                    .animation(.easeOut(duration: 0.25), value: model.highlightedImportRowID)
                    .importShrinkMarker(ImportShrinkMarkers.sectionHeader)
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
        }
    }

    /// One import: its state's icon, its name, and its step or, for a waiting product, when it was sent and its site,
    /// all from summaries, so drawing the row reads no page (decision 509).
    private struct ImportRowView: View {
        let model: StudioModel
        let item: StudioModel.ImportItem
        @Environment(\.studioColors) private var colors

        var body: some View {
            HStack(alignment: .top, spacing: 6) {
                ImportStatusIcon(status: item.status)
                    .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    // Cut at the end, as the sidebar's other names are; the tooltip has it whole (decision 515).
                    Text(item.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(detailStyle)
                        .lineLimit(1)
                    // Whether a catalog plugin took the page (decision 999).
                    if item.status == .waiting, let note = item.waiting?.catalogNote {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    model.removeImport(item)
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(removeHelp)
                .disabled(item.status == .placing)
            }
            .padding(.vertical, 4)
            .background {
                // Where a sheet over this import shrinks to, lit up as it lands (decision 702).
                RoundedRectangle(cornerRadius: 6)
                    .fill(colors.accent.opacity(isHighlighted ? 0.2 : 0))
                    .padding(.horizontal, -4)
                    .animation(.easeOut(duration: 0.25), value: isHighlighted)
            }
            .importShrinkMarker(item.rowID.map(ImportShrinkMarkers.row) ?? "")
            .contentShape(Rectangle())
            .focusable()
            .onKeyPress(.return) {
                model.openImport(item)
                return .handled
            }
            .onTapGesture { model.openImport(item) }
            .help(WaitingListingsSection.help(name: item.name, open: openHelp))
            .contextMenu {
                Button(item.status == .waiting ? "Import" : "Open") { model.openImport(item) }
                    .disabled(!model.canOpenImport(item))
                // A waiting page as a surface, not a piece (decision 1191).
                if item.rowID == nil, let waiting = item.waiting {
                    Button("Use as Floor or Wall Image…") { Task { await model.useSentPageAsSurface(waiting.id) } }
                        .disabled(!model.canUseSentPageAsSurface(waiting.id))
                }
                Button(removeTitle) { model.removeImport(item) }
                    .disabled(item.status == .placing)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                ImportRowText.accessibilityLabel(
                    name: item.name, status: item.status, detail: item.status == .waiting ? detail : nil)
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.openImport(item) }
            .accessibilityAction(named: removeTitle) { model.removeImport(item) }
        }

        private var isHighlighted: Bool {
            item.rowID != nil && item.rowID == model.highlightedImportRowID
        }

        /// The step in a few words, or for a waiting product when it was sent first, so the narrow sidebar cuts the
        /// site rather than the age.
        private var detail: String {
            if let hint = ImportRowText.hint(item.status) { return hint }
            guard let waiting = item.waiting else { return "" }
            return "\(waiting.sentText(now: model.waitingListingsClock())) · \(waiting.site)"
        }

        private var detailStyle: AnyShapeStyle {
            switch item.status {
            case .needsYou: AnyShapeStyle(colors.accent)
            case .failed: AnyShapeStyle(colors.hard)
            default: AnyShapeStyle(.secondary)
            }
        }

        private var removeTitle: String {
            switch item.status {
            case .waiting: "Remove Without Importing"
            case .generating, .retexturing: "Stop Waiting"
            default: "Stop Importing"
            }
        }

        private var removeHelp: String {
            switch item.status {
            case .waiting: "Remove without importing"
            case .generating, .retexturing: "Stop waiting; Tripo still finishes and charges for it"
            default: item.queuedID == nil ? "Stop importing" : "Stop importing; it waits here again"
            }
        }

        private var openHelp: String {
            if model.listingServices == nil { return "Not available in this build" }
            if !model.canOpenImport(item) { return "Finish the open sheet first" }
            if case .failed(_, let reason) = item.status { return reason + "\nClick to see the ways on" }
            switch item.status {
            case .waiting: return "Click to import"
            case .needsYou: return "Click to decide"
            case .placing: return "Placing in the open sheet"
            default: return "Click to see its progress"
            }
        }
    }

    /// A row's state as an icon (decision 610): the arrow while waiting, a spinner while working, a gauge while
    /// generating, a badge when it needs the owner, a triangle when it failed. The hint beside it says the same in
    /// words, so the icon's color is never the only cue.
    struct ImportStatusIcon: View {
        let status: ImportRowStatus
        @Environment(\.studioColors) private var colors

        var body: some View {
            switch status {
            case .waiting:
                Image(systemName: "arrow.down.circle").foregroundStyle(colors.accent)
            case .working:
                ProgressView().controlSize(.mini)
            case .waitingToRead, .waitingToGenerate, .waitingToEdit:
                Image(systemName: "clock").foregroundStyle(.secondary)
            case .generating(let fraction), .retexturing(let fraction):
                ImportGauge(fraction: fraction, color: colors.accent)
            case .needsYou:
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(colors.accent)
            case .placing:
                Image(systemName: "cube").foregroundStyle(colors.accent)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(colors.hard)
            }
        }
    }

    /// A circular gauge filled to `fraction`, or a turning arc when the service has given none yet.
    private struct ImportGauge: View {
        let fraction: Double?
        let color: Color

        var body: some View {
            ZStack {
                Circle().stroke(color.opacity(0.25), lineWidth: 2.5)
                if let fraction {
                    Circle()
                        .trim(from: 0, to: min(max(fraction, 0.02), 1))
                        .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                } else {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(1.5)
        }
    }

    /// The waiting files that did not read, set aside in `catalog/queue/unreadable/`, and a way to remove them
    /// (decision 510).
    struct UnreadableWaitingRow: View {
        let model: StudioModel

        var body: some View {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(UnreadableWaitingRow.text(count: model.unreadableWaitingCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Remove") { model.removeUnreadableWaitingFiles() }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Remove unreadable files")
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "Remove unreadable files") { model.removeUnreadableWaitingFiles() }
        }

        static func text(count: Int) -> String {
            count == 1
                ? "1 page sent from Safari could not be read. Send it again."
                : "\(count) pages sent from Safari could not be read. Send them again."
        }
    }
#endif
