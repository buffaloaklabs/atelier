#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// Where an image is entered for a wall or a rug (decision 826): a 96-point thumbnail, turned as it will lie, with
    /// Turn and Remove; a drop target for a file or an image; Paste (⌘V while the control is focused, or the button) and
    /// Choose Image…. The image is prepared and stored by the caller when it arrives, before any Save.
    struct SurfaceImageControl: View {
        let image: SurfaceImage?
        /// The stored image decoded, when it is.
        let thumbnail: CGImage?
        /// Why the last image could not be entered, or why this one is not drawn.
        let problem: String?
        var isEnabled = true
        /// Whether Turn is offered: not for a tiled image, which a floor's direction turns (decision 1190).
        var canTurn = true
        let onSource: @MainActor (SurfaceImageSource) -> Void
        let onTurn: () -> Void
        let onRemove: () -> Void
        @State private var isTargeted = false
        @Environment(\.studioColors) private var colors

        static let thumbnailSize: CGFloat = 96

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 10) {
                    well
                    VStack(alignment: .leading, spacing: 4) {
                        Button("Choose Image…", action: choose)
                        Button("Paste") { paste() }
                        if image != nil {
                            if canTurn { Button("Turn", action: onTurn) }
                            Button("Remove", role: .destructive, action: onRemove)
                        }
                    }
                    .controlSize(.small)
                    .disabled(!isEnabled)
                }
                if let problem {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        private var well: some View {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(
                    isTargeted ? colors.accent : colors.border,
                    style: StrokeStyle(lineWidth: 1.5, dash: image == nil ? [5, 4] : [])
                )
                .background {
                    if let thumbnail {
                        Image(decorative: thumbnail, scale: 1)
                            .resizable()
                            .interpolation(.medium)
                            .scaledToFit()
                            .rotationEffect(.degrees(Double(90 * (image?.quarterTurns ?? 0))))
                            .padding(4)
                    } else if image != nil {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Drop or paste an image")
                            .font(.caption)
                            .foregroundStyle(colors.secondaryText)
                            .multilineTextAlignment(.center)
                            .padding(6)
                    }
                }
                .frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
                .contentShape(Rectangle())
                .focusable(isEnabled)
                .onPasteCommand(of: [.fileURL, .png, .tiff, .image]) { _ in paste() }
                .onDrop(of: [.fileURL, .image], isTargeted: $isTargeted) { providers in
                    guard isEnabled else { return false }
                    return Self.load(providers, onSource: onSource)
                }
                .accessibilityLabel(image == nil ? "No image" : "The surface's image")
        }

        private func choose() {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let url = panel.url else { return }
            onSource(.file(url))
        }

        private func paste() {
            guard isEnabled, let source = Self.source(from: .general) else { return }
            onSource(source)
        }

        /// The first of a drop's `providers` as an image source, handed to `onSource` on the main actor: a file, else
        /// image bytes with the provider's name. False when there is nothing to take.
        static func load(_ providers: [NSItemProvider], onSource: @escaping @MainActor (SurfaceImageSource) -> Void)
            -> Bool
        {
            guard let provider = providers.first else { return false }
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in onSource(.file(url)) }
                }
                return true
            }
            let name = provider.suggestedName
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data else { return }
                Task { @MainActor in onSource(.data(data, name: name)) }
            }
            return true
        }

        /// What the clipboard holds as an image: a copied file, else PNG or TIFF bytes with the file's name if any.
        static func source(from pasteboard: NSPasteboard) -> SurfaceImageSource? {
            if let url =
                (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                as? [URL])?.first
            {
                return .file(url)
            }
            for type in [NSPasteboard.PasteboardType.png, .tiff] {
                if let data = pasteboard.data(forType: type) { return .data(data, name: nil) }
            }
            return nil
        }
    }
#endif
