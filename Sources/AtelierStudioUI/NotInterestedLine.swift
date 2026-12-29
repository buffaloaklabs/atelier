#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The quiet line under Suggest…'s list and Products' rows: how many products are hidden as Not Interested, and
    /// Show…, which lists them, each with Show Again (decision 2100). Nothing with none hidden.
    struct NotInterestedLine: View {
        let products: [SuggestionCandidate]
        let profile: DesignProfile?
        let outOfDate: Set<String>
        let credits: [String: [String]]
        let thumbnails: [String: SuggestionThumbnailRequest]
        let cache: SuggestionThumbnailCache
        /// Off while a choice made is being taken in.
        var isEnabled = true
        @Binding var isShown: Bool
        let showAgain: (String) -> Void

        /// The most products shown without scrolling, and the height a longer list scrolls in.
        static let shownWhole = 4
        static let listHeight: CGFloat = 300

        var body: some View {
            if let words = SuggestionText.notInterested(products.count) {
                HStack(spacing: 8) {
                    Text(words).foregroundStyle(.secondary)
                    Button("Show…") { isShown = true }
                        .controlSize(.small)
                        .help("See the products you marked Not Interested, and show any of them again")
                        .popover(isPresented: $isShown, arrowEdge: .top) { list }
                }
                .font(.caption)
            }
        }

        private var list: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text("Not Interested").font(.headline)
                Text(SuggestionText.notInterestedNote(profile: profile))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                if products.count <= Self.shownWhole {
                    VStack(alignment: .leading, spacing: 10) { rows }
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) { rows }
                    }
                    .frame(height: Self.listHeight)
                }
            }
            .padding(14)
            .frame(width: 380)
            // Not the line's own small type.
            .font(.body)
        }

        private var rows: some View {
            ForEach(products) { row($0) }
        }

        private func row(_ candidate: SuggestionCandidate) -> some View {
            let product = candidate.product
            let credits = credits[product.id] ?? []
            return HStack(alignment: .center, spacing: 10) {
                SuggestionThumbnail(cache: cache, request: thumbnails[product.id], name: product.name, credits: credits)
                VStack(alignment: .leading, spacing: 2) {
                    Text(product.name).font(.headline)
                    if let maker = product.maker { Text(maker).foregroundStyle(.secondary) }
                    Text(SuggestionText.price(product, outOfDate: outOfDate.contains(product.id))).monospacedDigit()
                    if !credits.isEmpty {
                        Text(credits.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Show Again") { showAgain(product.id) }
                    .controlSize(.small)
                    .disabled(!isEnabled)
                    .accessibilityLabel("Show \(product.name) again")
            }
            .accessibilityElement(children: .contain)
        }
    }
#endif
