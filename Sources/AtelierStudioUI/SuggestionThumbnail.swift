#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// A Suggest… row's thumbnail (decision 1013): the product's main photo fitted into a fixed square, asked for when
    /// the row comes on screen and let go when it leaves. With no photo, while it loads and after a failure it shows the
    /// same quiet placeholder, with no words, so every row keeps its shape.
    struct SuggestionThumbnail: View {
        static let side: CGFloat = 56

        let cache: SuggestionThumbnailCache
        let request: SuggestionThumbnailRequest?
        let name: String

        var body: some View {
            let image = request.flatMap { cache.slot(for: $0).image }
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .padding(2)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: Self.side, height: Self.side)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
            .accessibilityElement()
            .accessibilityLabel(image == nil ? "" : "Photo of \(name)")
            .accessibilityHidden(image == nil)
            .onAppear { if let request { cache.want(request) } }
            .onDisappear { if let request { cache.release(request) } }
            .onChange(of: request) { old, new in
                if let old { cache.release(old) }
                if let new { cache.want(new) }
            }
        }
    }
#endif
