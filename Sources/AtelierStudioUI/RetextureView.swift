#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// Retexture with Tripo… (decision 568), in place of the placing step or a piece's form: the price and what is asked
    /// for, the progress, then Drawing Room's finish beside Tripo's, one of which the owner keeps.
    struct RetextureView: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.RetextureState

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Retexture with Tripo").font(.title3.weight(.semibold))
                switch state.phase {
                case .asking:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Reading the price…").foregroundStyle(.secondary)
                    }
                case .offering(let offer): offering(offer)
                case .running(let progress):
                    ProgressView(value: progress.fraction) {
                        Text("Tripo is painting the textures…")
                    } currentValueLabel: {
                        Text(progress.status.capitalized)
                    }
                    Text(
                        "It is charged once sent. Canceled now, it stays pending and the next try downloads it "
                            + "without paying again."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                case .comparing(let comparison): comparing(comparison)
                case .failed(let reason):
                    Label(reason, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
                buttons
            }
        }

        private func offering(_ offer: RetextureOffer) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(RetextureText.explanation)
                    .fixedSize(horizontal: false, vertical: true)
                Text(RetextureText.askLine(offer.prompt))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                if let image = offer.prompt.image, let picture = NSImage(contentsOf: image) {
                    Image(nsImage: picture).resizable().scaledToFill()
                        .croppedThumbnail(width: 64, height: 64, cornerRadius: 6)
                        .accessibilityLabel("The page's image of the fabric")
                }
                Text(RetextureText.priceLine(offer))
                    .font(.callout.monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                if RetextureText.overCap(offer) {
                    Text("It would pass this month's cap, which Settings sets.")
                        .font(.callout).foregroundStyle(colors.hard)
                }
            }
        }

        private func comparing(_ comparison: StudioModel.RetextureState.Comparison) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    picture(comparison.local, "Drawing Room's finish")
                    picture(comparison.retextured, "Tripo's texture")
                }
                Text("Tripo charged \(comparison.record.cost.words). Keep one; the other is dropped.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        private func picture(_ image: CGImage?, _ title: String) -> some View {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(PieceSheet.modelBackdrop(isDrawn: image != nil, colors))
                    if let image {
                        Image(decorative: image, scale: 2).resizable().scaledToFit()
                    } else {
                        Text("Not drawn").font(.caption).foregroundStyle(colors.secondaryText)
                    }
                }
                .frame(width: 230, height: 190)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                Text(title).font(.callout.weight(.medium))
            }
            .accessibilityElement(children: .combine)
        }

        private var buttons: some View {
            HStack {
                Spacer()
                switch state.phase {
                case .offering(let offer):
                    Button("Cancel", role: .cancel) { model.dismissRetexture() }
                        .keyboardShortcut(.cancelAction)
                    if offer.earlier != nil {
                        DestructiveButton("Discard") { model.discardEarlierRetexture() }
                            .help("Counted as charged; then a new retexture is offered.")
                    }
                    Button(offer.earlier?.canRetry == true ? "Download" : "Retexture for \(offer.estimate.words)") {
                        model.confirmRetexture()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(RetextureText.overCap(offer) || RetextureText.mustDiscard(offer))
                case .comparing:
                    // Escape closes and loses nothing; only a click gives the paid result up (decision 1610).
                    Button("Close", role: .cancel) { model.dismissRetexture() }
                        .keyboardShortcut(.cancelAction)
                        .help("Tripo's result can be downloaded again without paying, within 7 days.")
                    Button("Keep Drawing Room's") { model.declineRetexture() }
                    Button("Keep Tripo's") { Task { await model.keepRetexture() } }
                        .keyboardShortcut(.defaultAction)
                case .failed:
                    Button("Close") { model.dismissRetexture() }.keyboardShortcut(.defaultAction)
                case .asking, .running:
                    Button("Cancel", role: .cancel) { model.dismissRetexture() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
    }
#endif
