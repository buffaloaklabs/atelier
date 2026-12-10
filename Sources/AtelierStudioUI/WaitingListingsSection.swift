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

        var body: some View {
            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.waitingListings) { queued in
                        WaitingListingRow(model: model, queued: queued)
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

    /// One waiting product: its name, its site and when it was sent.
    private struct WaitingListingRow: View {
        let model: StudioModel
        let queued: QueuedProductPage
        @Environment(\.studioColors) private var colors

        var body: some View {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(colors.accent)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(queued.displayName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    // When it was sent first, so the narrow sidebar cuts the site rather than the age.
                    Text(
                        "\(queued.sentText(now: model.waitingListingsClock())) · \(ProductPage.site(of: queued.page.finalURL))"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button {
                    model.removeWaitingListing(queued.id)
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
                model.openWaitingListing(queued.id)
                return .handled
            }
            .onTapGesture(count: 2) { model.openWaitingListing(queued.id) }
            .help(openHelp)
            .contextMenu {
                Button("Open") { model.openWaitingListing(queued.id) }
                    .disabled(!model.canOpenWaitingListing)
                Button("Remove Without Importing") { model.removeWaitingListing(queued.id) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "Open") { model.openWaitingListing(queued.id) }
            .accessibilityAction(named: "Remove Without Importing") { model.removeWaitingListing(queued.id) }
        }

        private var openHelp: String {
            if model.listingServices == nil { return "Not available in this build" }
            if !model.canOpenWaitingListing { return "Finish the open sheet first" }
            return "Double-click to import"
        }
    }
#endif
