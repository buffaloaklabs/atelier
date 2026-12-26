#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// What a product's row reads besides the candidate itself: the style it is ranked under, whether it is out of date
    /// and the credits its source's terms ask for (decisions 951 and 952).
    struct SuggestionRowContext {
        var profile: DesignProfile?
        var isOutOfDate = false
        var now = Date()
        var credits: [String] = []
    }

    /// The warning that some catalogs behind a list were not fetched lately (decision 1868).
    struct OutOfDateLine: View {
        @Environment(\.studioColors) private var colors
        let words: String

        var body: some View {
            Label(words, systemImage: "clock.badge.exclamationmark")
                .font(.caption)
                .foregroundStyle(colors.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// One suggested product, in Suggest… and in Products alike (decisions 872 and 1233): its thumbnail beside its
    /// name, maker, price, size against the item's, why it ranks there and its credit, with the caller's fit line and
    /// buttons under them. `compact` stacks the name, the maker and the price, for Products' narrower rows; `showsName`
    /// is off where the line above already names the product.
    struct SuggestionProductRow<Actions: View>: View {
        @Environment(\.studioColors) private var colors
        let candidate: SuggestionCandidate
        /// The item's size, for the difference; `nil` for a product whose size is unknown.
        let itemSize: ItemSize?
        let context: SuggestionRowContext
        let cache: SuggestionThumbnailCache
        let request: SuggestionThumbnailRequest?
        var compact = false
        var showsName = true
        /// The nearest of its kind when none is close, so never said to match by size (decision 1235).
        var isNearest = false
        @ViewBuilder let actions: Actions

        private var product: SuggestionProduct { candidate.product }

        var body: some View {
            HStack(alignment: .top, spacing: 12) {
                SuggestionThumbnail(cache: cache, request: request, name: product.name, credits: context.credits)
                VStack(alignment: .leading, spacing: 3) {
                    title
                    size
                    Text(SuggestionText.why(candidate, profile: context.profile, isNearest: isNearest))
                        .foregroundStyle(.secondary)
                    if !context.credits.isEmpty {
                        Text(context.credits.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                    actions
                }
                .fixedSize(horizontal: false, vertical: compact)
                if compact { Spacer(minLength: 0) }
            }
            .accessibilityElement(children: .contain)
        }

        @ViewBuilder private var title: some View {
            if compact {
                if showsName { Text(product.name).font(.headline) }
                if let maker = product.maker {
                    Text(maker).foregroundStyle(.secondary)
                }
                price
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(product.name).font(.headline)
                    if let maker = product.maker {
                        Text(maker).foregroundStyle(.secondary)
                    }
                    Spacer()
                    price
                }
            }
        }

        private var price: some View {
            Text(SuggestionText.price(product, outOfDate: context.isOutOfDate)).monospacedDigit()
                .foregroundStyle(context.isOutOfDate ? AnyShapeStyle(colors.soft) : AnyShapeStyle(.primary))
        }

        @ViewBuilder private var size: some View {
            if let itemSize {
                // A length's feet and inches stay on one line where the row is narrow.
                Text(
                    "\(SuggestionText.size(candidate)) · \(SuggestionText.difference(candidate, item: itemSize))"
                        .replacing("′ ", with: "′\u{00A0}")
                )
                .monospacedDigit()
                if let chosen = SuggestionText.sizeChoice(candidate) {
                    // The size chosen of a product sold in several (decision 1141).
                    Label(chosen, systemImage: "square.resize").font(.caption).foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if let read = SuggestionText.pageSize(candidate) {
                    Label(read, systemImage: "doc.text.magnifyingglass").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(SuggestionText.pageSize(candidate) ?? SuggestionText.size(candidate))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Opens a product's page in the browser: its plain address, never an affiliate link.
    struct OpenProductPageButton: View {
        let product: SuggestionProduct

        var body: some View {
            Button("Open Page") {
                if let url = URL(string: product.pageURL) { NSWorkspace.shared.open(url) }
            }
            .help(product.pageURL)
        }
    }

    /// Read Size from Page for one product whose size is unknown, "Try Again" after a failure (decision 981).
    struct ReadProductSizeButton: View {
        let model: StudioModel
        let productID: String
        /// The item the size is checked for.
        let itemID: String

        var body: some View {
            Button(model.sizeReads[productID]?.isFailed == true ? "Try Again" : "Read Size from Page") {
                model.readSuggestionSize(productID)
            }
            .disabled(!model.canReadSize(productID))
            .help(
                model.listingServices == nil
                    ? "Not available in this build"
                    : "Read this product's size from its page, then check it for \(itemID)")
        }
    }

    /// A read's progress or failure, in an import row's words (decision 982).
    struct SizeReadStatus: View {
        @Environment(\.studioColors) private var colors
        let read: SuggestionSizeRead?

        var body: some View {
            if let read {
                switch read.status {
                case .failed(let hint, let reason):
                    Label(hint, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(colors.hard)
                        .help(reason)
                        .accessibilityLabel(
                            ImportRowText.accessibilityLabel(name: read.name, status: read.status, detail: reason))
                default:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(ImportRowText.hint(read.status) ?? SuggestionSizeRead.reading)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } else {
                Text("Fit not checked").foregroundStyle(.secondary)
            }
        }
    }

    /// "Finding sizes for 7 more products…", a list's last row while sizes are read from pages (decision 1144).
    struct FindingSizesRow: View {
        let words: String

        var body: some View {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(words).foregroundStyle(.secondary)
                Spacer()
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// The one setting for reading sizes from pages on their own, in Suggest… and in Products (decisions 1130 and
    /// 1233).
    struct AutoSizeReadToggle: View {
        let model: StudioModel

        var body: some View {
            Toggle(
                SuggestionAutoSizeRead.settingLabel,
                isOn: Binding(get: { model.autoReadsSizes }, set: { model.setAutoReadsSizes($0) })
            )
            .toggleStyle(.checkbox)
            .help(SuggestionAutoSizeRead.settingHelp)
        }
    }

    /// Says that sizes are being read on their own, while they are.
    struct AutoSizeReadLine: View {
        let model: StudioModel

        var body: some View {
            if model.isAutoReadingSizes {
                Label(SuggestionAutoSizeRead.readingLine, systemImage: "ruler")
                    .foregroundStyle(.secondary)
            }
        }
    }
#endif
