#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// "Waiting to import (n)" in the sidebar's PIECES: the pages Send to Drawing Room captured in Safari, newest first
    /// (decision 506). Each opens in the listing sheet at its reading step, or is removed without importing; none asks
    /// for confirmation, since the owner can send the page again from Safari. Nothing expires.
    struct WaitingListingsSection: View {
        let model: StudioModel
        @State private var isExpanded = true
        @Environment(\.studioColors) private var colors

        static func title(count: Int) -> String {
            "Waiting to import (\(count))"
        }

        /// A row's tooltip: the whole name, then how to open it (decision 515).
        static func help(name: String, open: String) -> String {
            "\(name)\n\(open)"
        }

        var body: some View {
            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.waitingListings) { listing in
                        WaitingListingRow(model: model, listing: listing)
                    }
                    if model.unreadableWaitingCount > 0 {
                        UnreadableWaitingRow(model: model)
                    }
                }
            } label: {
                Text(WaitingListingsSection.title(count: model.waitingListings.count))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(colors.secondaryText)
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
        }
    }

    /// One waiting product: its name, when it was sent and its site, all from its summary, so drawing the row reads
    /// no page (decision 509).
    private struct WaitingListingRow: View {
        let model: StudioModel
        let listing: WaitingListing
        @Environment(\.studioColors) private var colors

        var body: some View {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(colors.accent)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    // Cut at the end, as the sidebar's other names are; the tooltip has it whole (decision 515).
                    Text(listing.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    // When it was sent first, so the narrow sidebar cuts the site rather than the age.
                    Text("\(listing.sentText(now: model.waitingListingsClock())) · \(listing.site)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button {
                    model.removeWaitingListing(listing.id)
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Remove without importing")
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .focusable()
            .onKeyPress(.return) {
                model.openWaitingListing(listing.id)
                return .handled
            }
            .onTapGesture(count: 2) { model.openWaitingListing(listing.id) }
            .help(WaitingListingsSection.help(name: listing.name, open: openHelp))
            .contextMenu {
                Button("Open") { model.openWaitingListing(listing.id) }
                    .disabled(!model.canOpenWaitingListing)
                Button("Remove Without Importing") { model.removeWaitingListing(listing.id) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "Open") { model.openWaitingListing(listing.id) }
            .accessibilityAction(named: "Remove Without Importing") { model.removeWaitingListing(listing.id) }
        }

        private var openHelp: String {
            if model.listingServices == nil { return "Not available in this build" }
            if !model.canOpenWaitingListing { return "Finish the open sheet first" }
            return "Double-click to import"
        }
    }

    /// The waiting files that did not read, set aside in `catalog/queue/unreadable/`, and a way to remove them
    /// (decision 510).
    private struct UnreadableWaitingRow: View {
        let model: StudioModel

        var body: some View {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(UnreadableWaitingRow.text(count: model.unreadableWaitingCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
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
            count == 1 ? "1 file could not be read" : "\(count) files could not be read"
        }
    }
#endif
