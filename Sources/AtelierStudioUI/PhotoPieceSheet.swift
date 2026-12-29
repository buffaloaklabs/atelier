#if os(macOS)
    import AppKit
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// New Piece from a Photo… (decision 2103): the photos chosen, dropped or pasted, and nothing else. They become an
    /// import, whose sheet takes this one's place.
    struct PhotoPieceSheet: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let state: StudioModel.PhotoPieceState
        @State private var isTargeted = false

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Text(PhotoPieceText.title).font(.title2.weight(.semibold))
                Text(PhotoPieceText.explanation)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                well
                if let problem = state.problem {
                    Text(problem).font(.callout).foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Paste", action: paste)
                        .keyboardShortcut("v", modifiers: .command)
                        .help("Use the photo you copied (⌘V)")
                    Spacer()
                    Button("Cancel", role: .cancel) { model.cancelPhotoPiece() }.keyboardShortcut(.cancelAction)
                    Button("Choose Photos…", action: choose).keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 480, alignment: .leading)
        }

        private var well: some View {
            VStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle.angled").font(.largeTitle)
                Text(PhotoPieceText.dropHere)
            }
            .foregroundStyle(isTargeted ? colors.accent : .secondary)
            .frame(maxWidth: .infinity, minHeight: 150)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(
                        isTargeted ? colors.accent : Color.secondary.opacity(0.5),
                        style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: [5, 4]))
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .onDrop(of: [.fileURL, .image], isTargeted: $isTargeted) { providers in drop(providers) }
            .accessibilityElement(children: .combine)
        }

        private func choose() {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = false
            panel.message = "Choose one or more photos of the same piece."
            guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
            model.startPhotoPiece(files: panel.urls)
        }

        private func paste() {
            switch SurfaceImageControl.source(from: .general) {
            case .file(let url)?: model.startPhotoPiece(files: [url])
            case .data(let data, _)?: model.startPhotoPiece(pasted: data)
            case nil: model.photoPiece?.problem = StudioModel.photoPieceRefused
            }
        }

        private func drop(_ providers: [NSItemProvider]) -> Bool {
            let files = providers.filter { $0.canLoadObject(ofClass: URL.self) }
            if !files.isEmpty {
                ListingSheet.loadFiles(files) { model.startPhotoPiece(files: $0) }
                return true
            }
            guard
                let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) })
            else { return false }
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data else { return }
                Task { @MainActor in model.startPhotoPiece(pasted: data) }
            }
            return true
        }
    }
#endif
