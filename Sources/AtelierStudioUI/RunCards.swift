#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// A designer or critique run's card in the layout strip: the style's title and its call's stage, a spinner while it
    /// works, Stop on the first card while the run is under way, and a close button once a call failed or was not made
    /// (decision 376).
    struct RunCard: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let card: DesignRunState.Card
        let run: DesignRunState
        let width: CGFloat
        /// Whether the card carries the run's Stop button: the first card shown while the run is under way.
        let showsStop: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(colors.inspector)
                    if !card.stage.isEnded {
                        ProgressView().controlSize(.small)
                    } else {
                        VStack(spacing: 4) {
                            Image(systemName: symbol)
                                .font(.title2)
                                .foregroundStyle(tint)
                            if run.hasReview {
                                Button(DesignerText.showReview) { model.showCritiqueResult() }
                                    .controlSize(.small)
                                    .disabled(!model.canShowCritiqueResult)
                                    .help(DesignerText.showReviewHelp)
                            }
                        }
                    }
                }
                .frame(width: width, height: 70)
                .overlay(alignment: .topTrailing) { trailingButton.padding(3) }
                Text(card.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(DesignerText.stage(card.stage, model: run.modelName, now: context.date))
                        .font(.caption2)
                        .foregroundStyle(isInvalid ? colors.hard : Color.secondary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
                if model.stripHoldsProducts, let products = card.products {
                    CardProductsLine(text: products) { model.openCardProducts(card.id) }
                }
            }
            .frame(width: width)
            .padding(LayoutStrip.cardPadding)
            .background(colors.card, in: RoundedRectangle(cornerRadius: 9))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(colors.border, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            )
            .help(DesignerText.stage(card.stage, model: run.modelName, now: .now))
        }

        @ViewBuilder
        private var trailingButton: some View {
            if showsStop {
                Button("Stop") { model.stopRun() }
                    .controlSize(.small)
                    .help("Stop the run: the calls under way end, and no other starts")
            } else if card.stage.isEnded, !isSaved {
                Button {
                    model.dismissRunCard(card.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Take the card off the strip")
                .accessibilityLabel("Dismiss \(card.title)")
            }
        }

        private var isSaved: Bool {
            if case .saved = card.stage { return true }
            if case .chose = card.stage { return run.kind == .design }
            return false
        }

        private var isInvalid: Bool {
            if case .saved(false, _) = card.stage { return true }
            return false
        }

        private var symbol: String {
            switch card.stage {
            case .saved(let isValid, _): isValid ? "checkmark.circle" : "exclamationmark.triangle"
            case .chose: "checkmark.circle"
            case .canceled: "stop.circle"
            default: "xmark.circle"
            }
        }

        private var tint: Color {
            switch card.stage {
            case .saved(true, _), .chose: colors.done
            case .saved(false, _): colors.hard
            case .canceled: .secondary
            default: colors.soft
            }
        }
    }

    /// "Products: 9 of 14 items, $6,240" on a saved result's card, which opens Products over its layout (decision
    /// 1234).
    struct CardProductsLine: View {
        let text: String
        let open: () -> Void
        @Environment(\.studioColors) private var colors

        var body: some View {
            Button(action: open) {
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(colors.accent)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(text). Open Products for this layout")
        }
    }
#endif
