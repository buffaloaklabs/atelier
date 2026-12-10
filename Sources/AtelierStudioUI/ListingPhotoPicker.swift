#if os(macOS)
    import AppKit
    import AtelierStudio
    import SwiftUI

    /// The offer's photos in a row, the chosen one ringed; a photo that is not clean is dimmed (P13, decision 445).
    struct ListingPhotoPicker: View {
        @Environment(\.studioColors) private var colors
        let offer: GenerationOffer
        let selected: Int?
        let choose: (Int) -> Void

        var body: some View {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(offer.photos.enumerated()), id: \.offset) { index, url in
                        Button {
                            choose(index)
                        } label: {
                            VStack(spacing: 2) {
                                thumbnail(url)
                                    .frame(width: 96, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(
                                                index == selected ? colors.accent : Color.secondary.opacity(0.3),
                                                lineWidth: index == selected ? 3 : 1)
                                    )
                                    .opacity(isClean(index) ? 1 : 0.6)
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
                        }
                        .buttonStyle(.plain)
                        .help(isClean(index) ? "The product alone on white" : "Not the product alone on white")
                        .accessibilityLabel("Photo \(index + 1)\(index == selected ? ", chosen" : "")")
                    }
                }
                .padding(2)
            }
            .frame(height: 134)
        }

        private func isClean(_ index: Int) -> Bool {
            guard offer.stats.indices.contains(index), let stats = offer.stats[index] else { return false }
            return ProductPhotoRanking.isClean(stats)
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
