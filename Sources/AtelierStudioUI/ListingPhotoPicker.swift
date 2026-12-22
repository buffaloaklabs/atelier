#if os(macOS)
    import AppKit
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// The offer's photos in a row, the chosen one ringed; a photo that is not clean is dimmed (P13, decision 445),
    /// unless the owner added it. A tile pinned at the trailing edge, "Your Photo…", adds the owner's own photos: chosen in an open panel,
    /// dropped on it, or pasted with ⌘V (decision 1280).
    struct ListingPhotoPicker: View {
        @Environment(\.studioColors) private var colors
        let offer: GenerationOffer
        let selected: Int?
        let choose: (Int) -> Void
        /// The owner's image files to add.
        let addFiles: ([URL]) -> Void
        /// Image data to add, pasted or dropped without a file.
        let addData: (Data) -> Void
        @State private var isTargeted = false

        var body: some View {
            // "Your Photo…" is pinned at the row's trailing edge, outside the scrolling photos, so it is always in view.
            HStack(alignment: .top, spacing: 8) {
                ScrollViewReader { reader in
                    ScrollView(.horizontal) { row }
                        // The chosen photo is kept in view: an added one lands at the row's end (decision 1280).
                        .onAppear { reveal(selected, with: reader) }
                        .onChange(of: selected) { _, chosen in reveal(chosen, with: reader) }
                        .onChange(of: offer.photos.count) { reveal(selected, with: reader) }
                }
                ownPhotoTile.padding(.vertical, 2)
            }
            .frame(height: 134)
        }

        private func reveal(_ index: Int?, with reader: ScrollViewProxy) {
            guard let index, offer.photos.indices.contains(index) else { return }
            reader.scrollTo(index, anchor: .center)
        }

        private var row: some View {
            HStack(spacing: 8) {
                ForEach(Array(offer.photos.enumerated()), id: \.offset) { index, url in
                    Button {
                        choose(index)
                    } label: {
                        VStack(spacing: 2) {
                            thumbnail(url)
                                .croppedThumbnail(width: 96, height: 96, cornerRadius: 6)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(
                                            index == selected ? colors.accent : Color.secondary.opacity(0.3),
                                            lineWidth: index == selected ? 3 : 1)
                                )
                                .opacity(offer.isDimmed(index) ? 0.6 : 1)
                                .overlay(alignment: .bottomLeading) {
                                    // The other hand's photo: the model is mirrored after generating (decision 543).
                                    if offer.isMirroredAfter(index) {
                                        Label(
                                            "Mirrored after",
                                            systemImage:
                                                "arrow.left.and.right.righttriangle.left.righttriangle.right"
                                        )
                                        .font(.caption2).labelStyle(.titleAndIcon)
                                        .padding(.horizontal, 4).padding(.vertical, 2)
                                        .background(.thinMaterial, in: Capsule())
                                        .padding(4)
                                    }
                                }
                            Text(offer.line(at: index) ?? " ")
                                .font(.caption2).foregroundStyle(.secondary)
                                .lineLimit(2).multilineTextAlignment(.center)
                                .frame(width: 96, height: 26, alignment: .top)
                        }
                        .contentShape([.interaction, .focusEffect], RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help(help(index))
                    .accessibilityLabel(
                        "\(offer.isOwnPhoto(index) ? "Your photo" : "Photo") \(index + 1)"
                            + (index == selected ? ", chosen" : "")
                    )
                    .id(index)
                }
            }
            .padding(2)
        }

        private func help(_ index: Int) -> String {
            if offer.isOwnPhoto(index) { return "A photo you added" }
            return offer.isDimmed(index) ? "Not the product alone on white" : "The product alone on white"
        }

        /// The tile pinned after the photos: a dashed square that opens a panel for images, takes a drop, and with the sheet in the offer
        /// phase takes ⌘V.
        private var ownPhotoTile: some View {
            Button(action: chooseOwnPhotos) {
                VStack(spacing: 2) {
                    VStack(spacing: 6) {
                        Image(systemName: "plus").font(.title2)
                        Text("Your Photo…").font(.caption)
                    }
                    .foregroundStyle(isTargeted ? colors.accent : .secondary)
                    .frame(width: 96, height: 96)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(
                                isTargeted ? colors.accent : Color.secondary.opacity(0.5),
                                style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: [5, 4]))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6))
                    Text(" ").font(.caption2).frame(width: 96, height: 26)
                }
            }
            .buttonStyle(.plain)
            .help("Add your own photo of the product: choose a file, drop one here, or paste one")
            .accessibilityLabel("Add your own photo")
            .onDrop(of: [.fileURL, .image], isTargeted: $isTargeted) { providers in drop(providers) }
            .background {
                // ⌘V while the offer is shown; text goes on to the instructions field when it has the keyboard.
                Button("Paste Your Photo", action: paste)
                    .keyboardShortcut("v", modifiers: .command)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }

        private func chooseOwnPhotos() {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = false
            panel.message = "Choose photos of the product to generate a model from."
            guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
            addFiles(panel.urls)
        }

        private func paste() {
            switch SurfaceImageControl.source(from: .general) {
            case .file(let url)?: addFiles([url])
            case .data(let data, _)?: addData(data)
            case nil: NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            }
        }

        private func drop(_ providers: [NSItemProvider]) -> Bool {
            let files = providers.filter { $0.canLoadObject(ofClass: URL.self) }
            if !files.isEmpty {
                ListingSheet.loadFiles(files) { urls in if !urls.isEmpty { addFiles(urls) } }
                return true
            }
            guard
                let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) })
            else { return false }
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data else { return }
                Task { @MainActor in addData(data) }
            }
            return true
        }

        @ViewBuilder private func thumbnail(_ url: URL) -> some View {
            if let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary).overlay(Image(systemName: "photo").foregroundStyle(.secondary))
            }
        }
    }
#endif
