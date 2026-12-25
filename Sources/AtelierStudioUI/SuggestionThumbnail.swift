#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// A Suggest… row's thumbnail (decision 1013): the product's main photo fitted into a fixed square, asked for when
    /// the row comes on screen and let go when it leaves. With no photo, while it loads and after a failure it shows the
    /// same quiet placeholder, with no words, so every row keeps its shape. A click on a photo opens it larger beside
    /// the row (`SuggestionLargerPhoto`, decision 1540).
    struct SuggestionThumbnail: View {
        static let side: CGFloat = 56

        let cache: SuggestionThumbnailCache
        let request: SuggestionThumbnailRequest?
        let name: String
        /// The credits the source's terms ask for near the product, shown with the larger photo too.
        var credits: [String] = []
        @State private var showsLarger = false

        var body: some View {
            let image = request.flatMap { cache.slot(for: $0).image }
            Group {
                if image != nil, cache.enlarged != nil {
                    Button {
                        showsLarger = true
                    } label: {
                        square(image)
                    }
                    .buttonStyle(.plain)
                    .help("Show a larger photo")
                    .accessibilityLabel("Photo of \(name)")
                    .accessibilityHint("Shows it larger")
                } else {
                    square(image)
                        .accessibilityElement()
                        .accessibilityLabel(image == nil ? "" : "Photo of \(name)")
                        .accessibilityHidden(image == nil)
                }
            }
            .popover(isPresented: $showsLarger, arrowEdge: .trailing) {
                if let request, let larger = cache.enlarged {
                    SuggestionLargerPhoto(
                        cache: larger, request: request, thumbnail: image, name: name, credits: credits)
                }
            }
            .onAppear {
                guard let request else { return }
                cache.want(request)
            }
            .onChange(of: request.map { cache.slot(for: $0).opensLarger } ?? false, initial: true) { _, opens in
                guard opens, let request else { return }
                cache.slot(for: request).opensLarger = false
                showsLarger = true
            }
            .onDisappear { if let request { cache.release(request) } }
            .onChange(of: request) { old, new in
                // Another product's photo now: the larger one shown was the last one's.
                showsLarger = false
                if let old { cache.release(old) }
                if let new { cache.want(new) }
            }
        }

        private func square(_ image: CGImage?) -> some View {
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
            .contentShape(Rectangle())
        }
    }

    /// A product's photo opened larger from its row (decision 1540): asked for through the row's own loader when it
    /// opens, the small photo standing in for it meanwhile, and held in memory only while it is open.
    struct SuggestionLargerPhoto: View {
        static let side: CGFloat = 360

        let cache: SuggestionThumbnailCache
        let request: SuggestionThumbnailRequest
        /// The row's image, shown until the larger one arrives and after it fails.
        let thumbnail: CGImage?
        let name: String
        let credits: [String]

        var body: some View {
            let slot = cache.slot(for: request)
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    if let image = slot.image ?? thumbnail {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                    }
                    if slot.image == nil, !slot.hasFailed, cache.hasLoader {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(width: Self.side, height: Self.side)
                .accessibilityElement()
                .accessibilityLabel("Photo of \(name)")
                Text(name).font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if slot.hasFailed {
                    Text("The larger photo did not load.").font(.caption).foregroundStyle(.secondary)
                }
                if !credits.isEmpty {
                    Text(credits.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: Self.side)
            .padding(14)
            .onAppear { cache.open(request) }
            .onDisappear { cache.release(request) }
        }
    }
#endif
