#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// See the Room with These's one question (decision 1892): each product with what it will look like and what that
    /// costs, a checkbox for each that costs anything, and one button that says the whole price.
    struct ProductPreviewSheet: View {
        let model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            if let preview = model.productPreview, preview.phase == .asking {
                FittedSheet {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(ProductPreviewText.title).font(.headline)
                        Text(ProductPreviewText.explanation)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            if preview.isFinding { ProgressView().controlSize(.small) }
                            Text(ProductPreviewText.summary(preview)).fixedSize(horizontal: false, vertical: true)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(preview.items) { item in row(item) }
                        }
                        if let month = ProductPreviewText.month(preview) {
                            Text(month)
                                .font(.callout)
                                .monospacedDigit()
                                .foregroundStyle(
                                    preview.isOverCap ? AnyShapeStyle(colors.hard) : AnyShapeStyle(.secondary)
                                )
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } buttons: {
                    Button("Cancel", role: .cancel) { model.endProductPreview() }
                        .keyboardShortcut(.cancelAction)
                    Button(ProductPreviewText.showButton(preview)) {
                        Task { await model.showProductPreview() }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!preview.canShow)
                }
                .frame(width: 520)
            }
        }

        private func row(_ item: ProductPreview.Item) -> some View {
            HStack(alignment: .center, spacing: 12) {
                photo(item)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).lineLimit(2)
                    Text(ProductPreviewText.status(item))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let offer = item.offer, offer.photos.count > 1 {
                        Button("Use Another Photo") { model.useNextPreviewPhoto(of: item.rowID) }
                            .buttonStyle(.link)
                            .font(.caption)
                            .help("Photo \(offer.photo + 1) of \(offer.photos.count)")
                    }
                }
                Spacer(minLength: 8)
                if item.offer != nil {
                    Toggle(
                        "Make a model of \(item.name)",
                        isOn: Binding(
                            get: { item.isChecked }, set: { model.setPreviewChecked($0, row: item.rowID) })
                    )
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                }
            }
        }

        @ViewBuilder private func photo(_ item: ProductPreview.Item) -> some View {
            if let offer = item.offer {
                PreviewPhoto(url: offer.photos[offer.photo], name: item.name)
            } else {
                PreviewThumbnail(model: model, item: item)
            }
        }
    }

    /// The photo a model would be made from, read off the main actor.
    private struct PreviewPhoto: View {
        let url: URL
        let name: String
        @State private var image: NSImage?

        var body: some View {
            Group {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Color.clear
                }
            }
            .frame(width: SuggestionThumbnail.side, height: SuggestionThumbnail.side)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            .accessibilityElement()
            .accessibilityLabel("Photo of \(name)")
            .task(id: url) {
                let bytes = await Task.detached { [url] in try? Data(contentsOf: url) }.value
                image = bytes.flatMap { NSImage(data: $0) }
            }
        }
    }

    /// The product's photo as Products shows it.
    private struct PreviewThumbnail: View {
        let model: StudioModel
        let item: ProductPreview.Item

        var body: some View {
            SuggestionThumbnail(
                cache: model.suggestionThumbnails, request: model.previewThumbnails[item.candidate.product.id],
                name: item.name)
        }
    }

    /// Beside the room in 3D: the products in it, each with Turn and a checkbox, and Keep and Discard (decision 1896).
    struct ProductPreviewPanel: View {
        let model: StudioModel
        let preview: ProductPreview
        @Environment(\.studioColors) private var colors

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeading(ProductPreviewText.panelTitle) { EmptyView() }
                        ForEach(preview.items) { item in row(item) }
                        ForEach(notes, id: \.self) { note in
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                HStack {
                    if preview.phase == .keeping { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Discard") { model.discardProductPreview() }
                        .disabled(preview.phase == .keeping)
                        .help("Go back to Products; the layout stays as it is")
                    Button("Keep") { Task { await model.keepProductPreview() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canKeep)
                        .help(preview.makingCount > 0 ? ProductPreviewText.keepWaits : ProductPreviewText.keepHelp)
                }
                .padding(12)
            }
            .background(colors.card)
        }

        private var canKeep: Bool {
            preview.canKeep && model.turningPreviewRow == nil && model.previewRoom?.placedRows.isEmpty == false
        }

        private var notes: [String] {
            ProductPreviewText.notes(preview, room: model.previewRoom) { model.itemNames[$0] }
        }

        /// A product: a click on its name selects its items, and it is ringed while one of them is selected (decision
        /// 1905). Its buttons stand beside the name, not in it, so each is a button of its own to VoiceOver.
        private func row(_ item: ProductPreview.Item) -> some View {
            let isMarked = model.selectedPreviewRows.contains(item.rowID)
            return HStack(alignment: .top, spacing: 10) {
                PreviewThumbnail(model: model, item: item)
                VStack(alignment: .leading, spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.itemIDs.count > 1 ? "\(item.name) × \(item.itemIDs.count)" : item.name)
                            .font(.callout)
                            .lineLimit(2)
                        Text(ProductPreviewText.status(item))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .rowButton(isSelected: isMarked) { model.selectPreviewProduct(row: item.rowID) }
                    .help(ProductPreviewText.selectHelp)
                    if let retry = item.retry {
                        Button(ProductPreviewText.retryButton(retry)) {
                            Task { await model.retryPreviewModel(row: item.rowID) }
                        }
                        .controlSize(.small)
                        .disabled(preview.phase != .showing)
                        .help(ProductPreviewText.retryHelp(retry))
                        .accessibilityLabel("\(ProductPreviewText.retryButton(retry)), \(item.name)")
                    }
                    if case .model? = item.look {
                        Button("Turn") { Task { await model.turnPreviewModel(row: item.rowID) } }
                            .controlSize(.small)
                            .disabled(model.turningPreviewRow != nil || preview.phase != .showing)
                            .help(ProductPreviewText.turnHelp)
                            .accessibilityLabel("Turn \(item.name)")
                    }
                }
                Toggle(
                    "Show \(item.name)",
                    isOn: Binding(
                        get: { item.isIncluded }, set: { model.setPreviewIncluded($0, row: item.rowID) })
                )
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(preview.phase != .showing)
                .help("In the room, and kept by Keep")
            }
            .padding(6)
            .overlay {
                if isMarked {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(colors.accent, lineWidth: 2)
                }
            }
        }
    }
#endif
